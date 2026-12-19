import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../core/currency.dart';
import '../core/models.dart';
import '../core/price_service.dart';
import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import '../widgets/price_chart.dart';
import 'detail_screen.dart';

/// 区块浏览器。
///
/// 1) 最新区块：数据按序号倒序，横排时**最新的在最左边**，新块从左侧插入；
/// 2) 顶部是全网概览：SUI 价格、24h 交易笔数、近似活跃地址、实时 TPS；
/// 3) 交易列表直接给出 `module::function`，地址可点、哈希可复制。
class ExplorerScreen extends StatefulWidget {
  const ExplorerScreen({super.key, required this.controller, this.isActive = true});
  final WalletController controller;
  final bool isActive;

  @override
  State<ExplorerScreen> createState() => _ExplorerScreenState();
}

/// 区块流的两种排布。
enum _CheckpointLayout { strip, list }

/// 顶部「实时」指示灯的三态。
enum _LiveStatus { live, syncing, offline }

class _ExplorerScreenState extends State<ExplorerScreen> {
  final searchController = TextEditingController();
  final scroll = ScrollController();
  NetworkOverview? overview;
  ChainMetrics? chain;
  double? suiPrice;
  double? suiChange;
  final List<ActivityItem> transactions = [];
  final List<CheckpointItem> checkpoints = [];

  /// 区块大小 / 签名者数的本地缓存。
  ///
  /// 区块内容是不可变的：同一个 sequenceNumber 的 contentBcs 与签名集合永远不变，
  /// 所以只需要在首次见到该区块时查一次，之后直接复用。
  /// 轮询每 12 秒一次，没有缓存的话每次都要重打节点。
  final Map<int, CheckpointMetrics> blockMetrics = {};

  bool loading = true;
  bool searching = false;
  bool loadingMore = false;
  bool overviewLoading = false;
  bool overviewFailed = false;
  bool moreTransactions = false;
  String? error;
  String? transactionCursor;
  Timer? timer;
  _CheckpointLayout layout = _CheckpointLayout.strip;

  /// 「详细指标」抽屉是否展开。默认收起 —— 展开后 24h 交易数、活跃地址、
  /// 成功率、SUI 价格卡会占掉近 400px，把「最新区块」挤出首屏。
  bool _detailsOpen = false;

  static final Map<String, NetworkOverview> cachedOverview = {};
  static final Map<String, List<ActivityItem>> cachedTransactions = {};
  static final Map<String, List<CheckpointItem>> cachedCheckpoints = {};

  @override
  void initState() {
    super.initState();
    final key = widget.controller.network;
    final cachedTxs = cachedTransactions[key];
    final cachedCps = cachedCheckpoints[key];
    if (cachedTxs != null && cachedCps != null) {
      transactions
        ..clear()
        ..addAll(cachedTxs);
      checkpoints
        ..clear()
        ..addAll(cachedCps);
      overview = cachedOverview[key];
      loading = false;
    }
    load();
    _startTimer();
    scroll.addListener(() {
      if (scroll.position.pixels > scroll.position.maxScrollExtent - 350) loadMore();
    });
  }

  void _startTimer() {
    timer?.cancel();
    timer = null;
    if (!widget.isActive) return;
    timer = Timer.periodic(const Duration(seconds: 12), (_) {
      if (mounted) _poll();
    });
  }

  @override
  void didUpdateWidget(covariant ExplorerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) _startTimer();
  }

  @override
  void dispose() {
    timer?.cancel();
    searchController.dispose();
    scroll.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ 数据

  /// SUI 行情与链上数据解耦：行情挂了只影响价格卡，保留上一次的报价。
  Future<void> _loadPrice() async {
    try {
      final prices = await PriceService.fetchAll().timeout(const Duration(seconds: 8));
      final quote = prices[normalizeCoinType(suiCoinType)];
      if (!mounted || quote == null || quote.usd <= 0) return;
      setState(() {
        suiPrice = quote.usd;
        suiChange = quote.change24h;
      });
    } catch (_) {
      // 行情源全部不可达：继续显示上一次价格，首次进入显示 —。
    }
  }

  /// 概览单独拉取：24h 基准区块与 300 笔采样可能各要几秒，
  /// 不能挡住交易/区块列表的首屏渲染。
  Future<void> _loadOverview() async {
    if (overviewLoading) return;
    setState(() {
      overviewLoading = true;
      overviewFailed = false;
    });
    final net = widget.controller.network;
    try {
      final data = await SuiApi.instance.networkOverview(
        network: net,
        suiPrice: suiPrice,
        suiChange24h: suiChange,
      );
      if (!mounted) return;
      setState(() {
        overview = data;
        overviewFailed = false;
      });
      cachedOverview[net] = data;
    } catch (_) {
      // 概览失败：保留上一次数据，没有旧数据时各字段显示 —，并提供重试。
      if (mounted) setState(() => overviewFailed = true);
    } finally {
      if (mounted) setState(() => overviewLoading = false);
    }
    // 链上实时指标（链高度 / 出块速度 / TPS / Epoch 进度）单独拉。
    unawaited(_loadChain());
  }

  /// 链上实时指标。失败时保留上一次的值（首屏则整块显示 —）。
  Future<void> _loadChain() async {
    final net = widget.controller.network;
    try {
      final data = await SuiApi.instance.chainMetrics(network: net);
      if (!mounted) return;
      setState(() => chain = data);
    } catch (_) {
      // 静默失败：顶部指标显示 —，不影响其它区块。
    }
  }

  /// 补齐区块的「大小 / 签名者数」。
  ///
  /// 只查还没见过的新区块（区块内容不可变，查过一次就永久有效）。
  Future<void> _loadBlockMetrics(List<int> sequences) async {
    final missing = sequences.where((value) => !blockMetrics.containsKey(value)).toList();
    if (missing.isEmpty) return;
    try {
      final data = await SuiApi.instance.checkpointMetrics(
        missing,
        network: widget.controller.network,
      );
      if (!mounted || data.isEmpty) return;
      setState(() => blockMetrics.addAll(data));
    } catch (_) {
      // 指标拿不到就留空，区块其余信息照常显示。
    }
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    final net = widget.controller.network;
    unawaited(_loadPrice());
    unawaited(_loadOverview());
    try {
      final results = await Future.wait([
        SuiApi.instance.transactions(network: net),
        SuiApi.instance.checkpoints(network: net),
      ]);
      if (!mounted) return;
      final txPage = results[0] as PageResult<ActivityItem>;
      final checkpointPage = results[1] as PageResult<CheckpointItem>;
      // 最新区块必须排在最前：列表下标 0 = 序号最大。
      final cpItems = checkpointPage.items.toList()..sort((a, b) => b.sequence.compareTo(a.sequence));
      cachedTransactions[net] = txPage.items;
      cachedCheckpoints[net] = cpItems;
      setState(() {
        transactions
          ..clear()
          ..addAll(txPage.items);
        checkpoints
          ..clear()
          ..addAll(cpItems);
        transactionCursor = txPage.cursor;
        moreTransactions = txPage.hasMore;
        loading = false;
      });
      // 区块的大小 / 签名者数异步补，不挡首屏。
      unawaited(_loadBlockMetrics(cpItems.map((item) => item.sequence).toList()));
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = exception.toString();
      });
    }
  }

  /// 轮询：只取最新一页交易/区块，把新块合并到列表头部。
  /// 只改数据不动 ScrollController，用户滚动位置不会被重置。
  Future<void> _poll() async {
    if (mounted) {
      unawaited(_loadPrice());
      unawaited(_loadOverview());
      // 实时仪表（TPS / 出块速度 / Epoch 进度）也要跟着轮询走。
      // 之前只在首屏取一次，导致这些数字整页都不变。
      unawaited(_loadChain());
    }
    try {
      final results = await Future.wait([
        SuiApi.instance.checkpoints(count: 8, network: widget.controller.network),
        SuiApi.instance.transactions(count: 8, network: widget.controller.network),
      ]);
      if (!mounted) return;
      final freshCheckpoints = (results[0] as PageResult<CheckpointItem>).items;
      final freshTx = (results[1] as PageResult<ActivityItem>).items;
      setState(() {
        final known = checkpoints.map((e) => e.sequence).toSet();
        final additions = freshCheckpoints.where((e) => !known.contains(e.sequence)).toList()
          ..sort((a, b) => b.sequence.compareTo(a.sequence));
        if (additions.isNotEmpty) {
          checkpoints.insertAll(0, additions);
          if (checkpoints.length > 24) checkpoints.removeRange(24, checkpoints.length);
        }
        final knownTx = transactions.map((e) => e.digest).toSet();
        final newTx = freshTx.where((e) => !knownTx.contains(e.digest)).toList();
        if (newTx.isNotEmpty) {
          transactions.insertAll(0, newTx);
          if (transactions.length > 40) transactions.removeRange(40, transactions.length);
        }
        cachedCheckpoints[widget.controller.network] = [...checkpoints];
        cachedTransactions[widget.controller.network] = [...transactions];
      });
      // 只给新出现的区块补指标（老区块的指标已经在缓存里）。
      unawaited(_loadBlockMetrics(freshCheckpoints.map((item) => item.sequence).toList()));
    } catch (_) {
      // 静默失败：下一次轮询会再试，界面上仍有旧数据。
    }
  }

  Future<void> loadMore() async {
    if (loadingMore || loading || !moreTransactions) return;
    setState(() => loadingMore = true);
    try {
      final requestCursor = transactionCursor;
      final net = widget.controller.network;
      final page = await SuiApi.instance.transactions(before: requestCursor, network: net);
      if (!mounted) return;
      final known = transactions.map((e) => e.digest).toSet();
      final fresh = page.items.where((e) => !known.contains(e.digest)).toList();
      setState(() {
        transactions.addAll(fresh);
        transactionCursor = page.cursor;
        moreTransactions = page.hasMore;
        cachedTransactions[net] = [...transactions];
      });
    } catch (exception) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.trArgs('explorer.loadMoreFailedDetail', {'reason': '$exception'}))),
        );
      }
    } finally {
      if (mounted) setState(() => loadingMore = false);
    }
  }

  Future<void> search() async {
    final value = searchController.text.trim();
    if (value.isEmpty) return;
    setState(() => searching = true);
    DetailKind? kind;
    try {
      if (RegExp(r'^\d+$').hasMatch(value)) {
        kind = DetailKind.checkpoint;
      } else if (isSuiAddress(value)) {
        final wallet = await SuiApi.instance.walletOverview(value, network: widget.controller.network);
        if (wallet.balances.isEmpty && wallet.objects.isEmpty) {
          final object = await SuiApi.instance.object(value, network: widget.controller.network);
          kind = object == null ? DetailKind.address : DetailKind.object;
        } else {
          kind = DetailKind.address;
        }
      } else if (RegExp(r'^[1-9A-HJ-NP-Za-km-z]{30,50}$').hasMatch(value)) {
        kind = DetailKind.transaction;
      } else {
        throw const SuiApiException('error.explorerQuery');
      }
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailScreen(controller: widget.controller, kind: kind!, value: value)),
      );
    } catch (exception) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(exception.toString())));
    } finally {
      if (mounted) setState(() => searching = false);
    }
  }

  // ------------------------------------------------------------------ 布局

  @override
  Widget build(BuildContext context) {
    final data = overview ?? const NetworkOverview();
    return AppBackground(
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: load,
          color: context.tone.accent,
          child: CustomScrollView(
            controller: scroll,
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(AppSpace.page, 14, AppSpace.page, 0),
                sliver: SliverToBoxAdapter(
                  child: Entrance(offset: 16, delay: const Duration(milliseconds: 0), child: _topBlock(data)),
                ),
              ),
              // 三块内容错开 ~40ms 浮上来：首帧不再「整页一闪」，
              // 读起来是「数据从上往下铺开」。
              SliverToBoxAdapter(
                child: Entrance(offset: 14, delay: const Duration(milliseconds: 55), child: _checkpointSection()),
              ),
              SliverToBoxAdapter(
                child: Entrance(offset: 12, delay: const Duration(milliseconds: 100), child: _overviewSection(data)),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(AppSpace.page, AppSpace.section, AppSpace.page, 10),
                sliver: SliverToBoxAdapter(child: _transactionHeader()),
              ),
              if (error != null && transactions.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, 10),
                  sliver: SliverToBoxAdapter(
                    child: _inlineError(context.tr('explorer.refreshStale')),
                  ),
                ),
              if (loading && transactions.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 100),
                    child: LoadingView(label: context.tr('explorer.connectingNode')),
                  ),
                )
              else if (error != null && transactions.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 100),
                    child: MessageView(
                      icon: Icons.lan_outlined,
                      title: context.tr('explorer.nodeConnectFailed'),
                      message: error!,
                      actionLabel: context.tr('explorer.reconnectAction'),
                      onAction: load,
                      tone: context.tone.danger,
                    ),
                  ),
                )
              else if (transactions.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 100),
                    child: MessageView(
                      icon: Icons.receipt_long_outlined,
                      title: context.tr('explorer.noTxTitle'),
                      message: context.tr('explorer.noTxMessage'),
                      actionLabel: context.tr('common.refresh'),
                      onAction: load,
                      tone: context.tone.textFaint,
                    ),
                  ),
                )
              else
                SliverPadding(
                  // 底部留出悬浮导航的高度，最后一条不会被压住。
                  padding: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, 120),
                  sliver: SliverList.builder(
                    itemCount: transactions.length + (loadingMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == transactions.length) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 20),
                          child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                        );
                      }
                      return _explorerTxTile(transactions[index]);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------- 顶部区块

  Widget _topBlock(NetworkOverview data) {
    final status = overview != null
        ? _LiveStatus.live
        : (overviewFailed ? _LiveStatus.offline : _LiveStatus.syncing);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // §五.3 区块浏览器左上角 44×44 返回按钮：iOS 没有系统返回键，
        // 这个页面是被 push 进来的独立页面，必须自带返回入口。
        // 仅当确实能 pop 时显示，避免作为根页面时多一个无效按钮。
        if (Navigator.of(context).canPop()) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 44,
              height: 44,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 20,
                icon: Icon(Icons.arrow_back_ios_new_rounded,
                    color: context.tone.text),
                tooltip: context.tr('common.back'),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
          const SizedBox(height: 2),
        ],
        PageIntro(
          title: context.tr('explorer.pageTitle'),
          subtitle: widget.controller.network == 'mainnet'
              ? context.tr('explorer.mainnetSubtitle')
              : context.trArgs('explorer.networkSubtitle', {
                  'network': widget.controller.network,
                }),
          trailing: _LiveIndicator(status: status),
        ),
        const SizedBox(height: 14),
        _searchField(),
        const SizedBox(height: 12),
        _statusStrip(data),
      ],
    );
  }

  /// 链状态条：把原先「价格卡 + 四宫格指标 + 链状态卡」三块压成一行。
  ///
  /// 之前这三块加起来接近 500px，导致「最新区块」标题整个被挤出首屏，
  /// 用户打开区块浏览器第一眼只看到一屏统计数字，看不到一个区块。
  ///
  /// 现在改成 OKX / Suiscan 那种紧凑横条：
  /// 一行放得下的关键数字（链高度 / 出块速度 / TPS / SUI 价格），
  /// 详情指标（24h 交易数、活跃地址、成功率、验证者数）收进一个可展开的抽屉。
  Widget _statusStrip(NetworkOverview data) {
    final tone = context.tone;
    final metrics = chain;
    // 链高度必须与下方「最新区块」卡片**同源**，否则两个数字会自相矛盾。
    //
    // 历史 bug：链高度取自 chainMetrics() 里独立的单数 `checkpoint` 查询，
    // 最新区块取自 checkpoints(last:N) 列表 —— 两次独立 HTTP 请求，
    // Sui 主网约 0.4s 出一个块，实测两者能差 6 个块（341187178 vs 341187172），
    // 而链高度那个还不参与 12 秒轮询，越用越旧。
    //
    // 现在统一以「最新区块列表的最大序号」为准：
    // 列表每 12 秒刷新，链高度就跟着走，两个数字永远一致。
    // 列表为空（首屏还没拿到数据）时才回退到 metrics。
    var listHeight = 0;
    for (final item in checkpoints) {
      if (item.sequence > listHeight) listHeight = item.sequence;
    }
    final height = listHeight > 0 ? listHeight : (metrics?.height ?? 0);
    final speed = metrics?.secondsPerBlock;
    final tps = _finite(data.tps);
    final price = suiPrice;
    final change = suiChange;
    final changeColor = change == null ? tone.textFaint : (change >= 0 ? tone.up : tone.down);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GlassCard(
          radius: AppRadius.md,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _stripStat(
                      _t('explorer.chainHeight', '链高度', 'Height'),
                      height == 0 ? '—' : formatInt(height),
                      Icons.height_rounded,
                    ),
                  ),
                  const SizedBox(width: AppSpace.gap),
                  Expanded(
                    child: _stripStat(
                      _t('explorer.blockSpeed', '出块', 'Block'),
                      speed == null || speed <= 0 ? '—' : '${speed.toStringAsFixed(2)}s',
                      Icons.speed_rounded,
                    ),
                  ),
                  const SizedBox(width: AppSpace.gap),
                  Expanded(
                    child: _stripStat(
                      _t('explorer.tps', 'TPS', 'TPS'),
                      tps == null ? '—' : NumberFormat('#,##0.0').format(tps),
                      Icons.bolt_rounded,
                    ),
                  ),
                  const SizedBox(width: AppSpace.gap),
                  Expanded(
                    child: _stripStat(
                      'SUI',
                      price == null ? '—' : Money.price(price),
                      Icons.water_drop_rounded,
                      valueColor: tone.text,
                      trailing: change == null
                          ? null
                          : Text(
                              '${change >= 0 ? '+' : ''}${change.toStringAsFixed(1)}%',
                              style: context.figure(10, weight: FontWeight.w700, color: changeColor),
                            ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Epoch 进度条：只有一行，藏在主指标下面。
              Row(
                children: [
                  Text(
                    // 指标还没回来时不能显示「Epoch 0」——那是个假的链上数值，
                    // 用户会以为当前真的处于第 0 个 epoch。统一用占位符。
                    metrics?.epoch == null ? 'Epoch —' : 'Epoch ${metrics!.epoch}',
                    style: context.figure(10, color: tone.textFaint),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      child: LinearProgressIndicator(
                        value: metrics?.epochProgressPercent == null
                            ? null
                            : (metrics!.epochProgressPercent! / 100).clamp(0.0, 1.0),
                        minHeight: 3,
                        backgroundColor: tone.surfaceHigh,
                        valueColor: AlwaysStoppedAnimation(tone.accent),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    metrics?.epochRemaining == null
                        ? '—'
                        : _duration(metrics!.epochRemaining!),
                    style: context.figure(10, color: tone.textFaint),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _detailsDrawer(data),
      ],
    );
  }

  /// 紧凑状态条里的一格：图标 + 标签 + 数值（横向，节省纵向空间）。
  Widget _stripStat(
    String label,
    String value,
    IconData icon, {
    Color? valueColor,
    Widget? trailing,
  }) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(icon, size: AppControl.iconXs, color: tone.textFaint),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.micro.copyWith(color: tone.textFaint),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  maxLines: 1,
                  style: context.figure(13, weight: FontWeight.w700, color: valueColor ?? tone.text),
                ),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 3), trailing],
          ],
        ),
      ],
    );
  }

  /// 「详细指标」抽屉：默认收起，把 24h 交易数、活跃地址、成功率等
  /// 留给真正想看的人，避免它们把区块列表挤出首屏。
  Widget _detailsDrawer(NetworkOverview data) {
    final tone = context.tone;
    final open = _detailsOpen;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Pressable(
          onTap: () => setState(() => _detailsOpen = !open),
          borderRadius: BorderRadius.circular(AppRadius.xs),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: AppMotion.fast,
                  child: Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: tone.textFaint),
                ),
                const SizedBox(width: 2),
                Text(
                  open
                      ? context.tr('explorer.hideDetails')
                      : context.tr('explorer.showDetails'),
                  style: context.figure(11, color: tone.textFaint),
                ),
              ],
            ),
          ),
        ),
        AnimatedCrossFade(
          duration: AppMotion.fast,
          crossFadeState: open ? CrossFadeState.showFirst : CrossFadeState.showSecond,
          firstChild: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 6),
              _metricGrid(data),
              const SizedBox(height: 10),
              _priceCard(),
            ],
          ),
          secondChild: const SizedBox.shrink(),
        ),
      ],
    );
  }

  /// 时长缩短成「3h 12m」「45s」。
  String _duration(Duration duration) {
    if (duration.inSeconds < 60) return '${duration.inSeconds}s';
    if (duration.inMinutes < 60) return '${duration.inMinutes}m';
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    if (hours < 24) return '${hours}h ${minutes}m';
    return '${duration.inDays}d ${hours.remainder(24)}h';
  }

  /// 自包含的文案 fallback：i18n key 缺失时用内置的中英文，
  /// 保证界面上不会出现裸露的 key。
  String _t(String key, String zh, String en) {
    final value = context.tr(key);
    if (value != key) return value;
    return context.langCode == 'en' ? en : zh;
  }

  Widget _searchField() {
    final tone = context.tone;
    return TextField(
      controller: searchController,
      onSubmitted: (_) => search(),
      textInputAction: TextInputAction.search,
      autocorrect: false,
      enableSuggestions: false,
      style: context.mono(13),
      decoration: InputDecoration(
        hintText: context.tr('explorer.searchPlaceholder'),
        hintStyle: AppType.body.copyWith(color: tone.textFaint),
        prefixIcon: Icon(Icons.search_rounded, size: AppControl.iconMd, color: tone.textFaint),
        suffixIcon: searching
            ? const Padding(
                padding: EdgeInsets.all(15),
                child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            : IconButton(
                tooltip: context.tr('explorer.searchAction'),
                onPressed: search,
                icon: Icon(Icons.arrow_forward_rounded, size: AppControl.iconMd, color: tone.textSoft),
              ),
      ),
    );
  }

  /// SUI 单价卡：大号价格是视觉焦点，涨跌只用数字着色，不整块染色。
  Widget _priceCard() {
    final tone = context.tone;
    final price = suiPrice;
    final change = suiChange;
    // 涨红跌绿：与首页、图表用同一套 tone.up / tone.down。
    final changeColor = change == null ? tone.textFaint : (change >= 0 ? tone.up : tone.down);
    return GlassCard(
      elevated: true,
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(AppSpace.inset, 15, 14, 15),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: tone.accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Icon(Icons.water_drop_rounded, color: tone.accent, size: AppControl.iconLg),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('SUI', style: AppType.badge.copyWith(color: tone.textSoft)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Sui Network',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.micro.copyWith(color: tone.textFaint),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.hair),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: AnimatedSwitcher(
                    duration: AppMotion.normal,
                    child: Text(
                      price == null ? '—' : Money.price(price),
                      key: ValueKey(price?.toStringAsFixed(6) ?? 'none'),
                      style: context.money(27, color: tone.text),
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    if (change != null) ...[
                      Icon(
                        change >= 0 ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                        size: AppControl.iconXs,
                        color: changeColor,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        '${change >= 0 ? '+' : ''}${change.toStringAsFixed(2)}%',
                        style: context.figure(
                          12,
                          weight: FontWeight.w800,
                          color: changeColor,
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      change == null ? context.tr('explorer.priceUnavailable') : '24h',
                      style: AppType.micro.copyWith(color: tone.textFaint),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (price != null)
            MiniSparkline(symbol: 'SUI', coingeckoId: 'sui', width: 84, height: 44)
          else
            const SizedBox(width: 84, height: 44),
        ],
      ),
    );
  }

  /// 四个实时数字：只有涨跌/负载对比用语义色，数值本身保持中性。
  Widget _metricGrid(NetworkOverview data) {
    final tone = context.tone;
    final txChange = _finite(data.txCountChange);
    final tps = _finite(data.tps);
    final average = _finite(data.tpsAverage);
    final tpsDelta = (tps != null && average != null && average > 0) ? (tps - average) / average * 100 : null;
    final tpsValue = tps == null || tps <= 0 ? null : tps;
    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _MetricTile(
                  label: context.tr('explorer.metricTx24h'),
                  value: data.txCount24h == null ? '—' : _compactCount(data.txCount24h!),
                  icon: Icons.bolt_rounded,
                  delta: txChange,
                  hint: txChange == null
                      ? context.tr('explorer.hintNoCompare')
                      : context.tr('explorer.hintVsPrevDay'),
                ),
              ),
              const SizedBox(width: AppSpace.gap),
              Expanded(
                child: _MetricTile(
                  label: context.tr('explorer.metricActive24h'),
                  value: data.activeAddresses == null ? '—' : _compactCount(data.activeAddresses!),
                  icon: Icons.groups_2_outlined,
                  hint: data.hasSample
                      ? context.trArgs('explorer.hintApproxSample', {
                          'count': '${data.sampleSize}',
                        })
                      : context.tr('explorer.hintApproxUnavailable'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.gap),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _MetricTile(
                  label: context.tr('explorer.tps'),
                  // 涨红跌绿：高于近期均值用红色，低于用绿色。
                  value: tpsValue == null ? '—' : NumberFormat('#,##0.0').format(tpsValue),
                  valueColor: tpsValue == null
                      ? tone.textFaint
                      : (tpsDelta == null ? null : (tpsDelta >= 0 ? tone.up : tone.down)),
                  icon: Icons.speed_rounded,
                  delta: tpsDelta,
                  hint: average == null || average <= 0
                      ? context.tr('explorer.hintNoAverage')
                      : context.trArgs('explorer.hintRecentAverage', {
                          'value': NumberFormat('#,##0.0').format(average),
                        }),
                ),
              ),
              const SizedBox(width: AppSpace.gap),
              Expanded(
                child: _MetricTile(
                  label: context.tr('explorer.metricTotalTx'),
                  value: data.totalTx == null ? '—' : _compactCount(data.totalTx!),
                  icon: Icons.dataset_outlined,
                  hint: context.trArgs('explorer.hintSuccessRate', {
                    'rate': data.successRate == null
                        ? '—'
                        : '${(data.successRate! * 100).toStringAsFixed(1)}%',
                  }),
                  hintColor: data.successRate != null && data.successRate! < 0.9 ? tone.danger : null,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------- 区块流

  Widget _checkpointSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.page, AppSpace.section, AppSpace.page, 10),
          child: _sectionTitle(
            context.tr('explorer.latestBlocks'),
            subtitle: layout == _CheckpointLayout.strip
                ? context.tr('explorer.hintLatestLeft')
                : context.tr('explorer.hintLatestTop'),
            trailing: _layoutSwitch(),
          ),
        ),
        if (layout == _CheckpointLayout.strip)
          _checkpointStrip()
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.page),
            child: _checkpointRows(),
          ),
      ],
    );
  }

  /// 横排 / 竖排切换：一个按钮循环切换，样式对齐 OKX 的紧凑图标键。
  /// 之前是两个带文字的宽按钮，把「最新区块」标题挤得没地方。
  Widget _layoutSwitch() {
    final tone = context.tone;
    final horizontal = layout == _CheckpointLayout.strip;
    return Pressable(
      onTap: () {
        setState(() => layout = horizontal ? _CheckpointLayout.list : _CheckpointLayout.strip);
        HapticFeedback.selectionClick();
      },
      borderRadius: BorderRadius.circular(AppRadius.xs),
      child: Semantics(
        button: true,
        label: horizontal
            ? context.tr('explorer.switchToVertical')
            : context.tr('explorer.switchToHorizontal'),
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.standard,
          width: 38,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tone.surface,
            borderRadius: BorderRadius.circular(AppRadius.xs),
            border: Border.all(color: tone.border),
          ),
          child: AnimatedSwitcher(
            duration: AppMotion.fast,
            child: Icon(
              horizontal ? Icons.view_list_rounded : Icons.view_carousel_rounded,
              key: ValueKey(horizontal),
              size: AppControl.iconSm,
              color: tone.textSoft,
            ),
          ),
        ),
      ),
    );
  }

  /// 横排区块流：最新在最左（数据本身按序号倒序，不用 reverse）。
  Widget _checkpointStrip() {
    if (checkpoints.isEmpty) return _checkpointPlaceholder();
    final items = _orderedCheckpoints.take(14).toList();
    return SizedBox(
      height: 104,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        reverse: false,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.page),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) => _checkpointCard(items[index], index == 0),
      ),
    );
  }

  Widget _checkpointPlaceholder() {
    final tone = context.tone;
    final failed = error != null;
    return Container(
      height: 96,
      margin: const EdgeInsets.symmetric(horizontal: AppSpace.page),
      decoration: BoxDecoration(
        color: tone.surfaceAlt,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: tone.border),
      ),
      child: Center(
        child: loading && !failed
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: tone.accent)),
                  const SizedBox(width: 10),
                  Text(context.tr('explorer.loadingCheckpoints'), style: AppType.body.copyWith(color: tone.textSoft)),
                ],
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.view_stream_outlined, size: AppControl.iconSm, color: tone.textFaint),
                  const SizedBox(width: AppSpace.tight),
                  Text(context.tr('explorer.checkpointUnavailable'), style: AppType.body.copyWith(color: tone.textSoft)),
                  const SizedBox(width: AppSpace.hair),
                  TextButton(onPressed: load, child: Text(context.tr('common.retry'))),
                ],
              ),
      ),
    );
  }

  Widget _checkpointCard(CheckpointItem item, bool latest) {
    final tone = context.tone;
    final metrics = blockMetrics[item.sequence] ?? CheckpointMetrics.empty;
    return TweenAnimationBuilder<double>(
      key: ValueKey('cp-${item.sequence}'),
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.slow,
      curve: AppMotion.standard,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(offset: Offset(-16 * (1 - value), 0), child: child),
      ),
      child: SizedBox(
        width: 150,
        child: Pressable(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.checkpoint, value: '${item.sequence}'),
            ),
          ),
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: AnimatedContainer(
            duration: AppMotion.normal,
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
            decoration: BoxDecoration(
              color: latest ? tone.accent.withValues(alpha: 0.10) : tone.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: latest ? tone.accent.withValues(alpha: 0.45) : tone.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (latest) ...[
                      _NewPulse(color: tone.accent),
                      const SizedBox(width: 5),
                    ],
                    Expanded(
                      child: Text(
                        '#${formatInt(item.sequence)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.figure(
                          13.5,
                          weight: FontWeight.w800,
                          color: latest ? tone.accent : tone.text,
                        ),
                      ),
                    ),
                    if (latest)
                      Text(
                        'NEW',
                        style: AppType.badge.copyWith(color: tone.accent, letterSpacing: 0.6),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  formatTime(item.timestamp, locale: context.langCode),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.figure(10, color: tone.textFaint),
                ),
                const Spacer(),
                Row(
                  children: [
                    Icon(Icons.swap_horiz_rounded, size: AppControl.iconXs, color: tone.textFaint),
                    const SizedBox(width: 3),
                    Text(
                      context.trArgs('explorer.countTx', {'count': '${item.transactionCount}'}),
                      style: AppType.micro.copyWith(color: tone.textSoft, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Icon(Icons.data_usage_rounded, size: AppControl.iconXs, color: tone.textFaint),
                    const SizedBox(width: 3),
                    Flexible(
                      child: Text(
                        metrics.sizeBytes <= 0
                            ? '—'
                            : '${(metrics.sizeBytes / 1024).toStringAsFixed(2)} KB',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.figure(10, color: tone.textFaint),
                      ),
                    ),
                    const SizedBox(width: AppSpace.tight),
                    Icon(Icons.verified_user_outlined, size: AppControl.iconXs, color: tone.textFaint),
                    const SizedBox(width: 3),
                    Text(
                      metrics.signerCount == 0 ? '—' : '${metrics.signerCount}',
                      style: context.figure(10, color: tone.textFaint),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 竖排区块流：一行一个，最新在上。
  /// 渲染前统一按序号降序：最新的一定在最左（横排）/ 最上（竖排）。
  /// 轮询插入、缓存恢复、SDK 返回顺序都可能不一样，不能依赖上游顺序。
  List<CheckpointItem> get _orderedCheckpoints =>
      [...checkpoints]..sort((a, b) => b.sequence.compareTo(a.sequence));

  Widget _checkpointRows() {
    if (checkpoints.isEmpty) return _checkpointPlaceholder();
    final items = _orderedCheckpoints.take(8).toList();
    return Column(
      children: [
        for (var i = 0; i < items.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _checkpointRow(items[i], i == 0),
          ),
      ],
    );
  }

  Widget _checkpointRow(CheckpointItem item, bool latest) {
    final tone = context.tone;
    final metrics = blockMetrics[item.sequence] ?? CheckpointMetrics.empty;
    return TweenAnimationBuilder<double>(
      key: ValueKey('row-${item.sequence}'),
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.normal,
      curve: AppMotion.standard,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(offset: Offset(0, -8 * (1 - value)), child: child),
      ),
      child: GlassCard(
        radius: AppRadius.md,
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.checkpoint, value: '${item.sequence}'),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 3,
              height: 42,
              decoration: BoxDecoration(
                color: latest ? tone.accent : tone.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (latest) ...[
                        _NewPulse(color: tone.accent),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          '#${formatInt(item.sequence)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.figure(
                            13.5,
                            weight: FontWeight.w800,
                            color: latest ? tone.accent : tone.text,
                          ),
                        ),
                      ),
                      if (latest) ...[
                        const SizedBox(width: 6),
                        Text(
                          'NEW',
                          style: AppType.badge.copyWith(color: tone.accent, letterSpacing: 0.6),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.digest.isEmpty ? '—' : shortAddress(item.digest, head: 8, tail: 6),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.mono(10, color: tone.textFaint),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(Icons.swap_horiz_rounded, size: AppControl.iconXs, color: tone.textFaint),
                      const SizedBox(width: 3),
                      Text(
                        context.trArgs('explorer.countTx', {'count': '${item.transactionCount}'}),
                        style: context.figure(10, color: tone.textSoft),
                      ),
                      const SizedBox(width: AppSpace.tight),
                      Icon(Icons.data_usage_rounded, size: AppControl.iconXs, color: tone.textFaint),
                      const SizedBox(width: 3),
                      Text(
                        metrics.sizeBytes <= 0
                            ? '—'
                            : '${(metrics.sizeBytes / 1024).toStringAsFixed(2)} KB',
                        style: context.figure(10, color: tone.textFaint),
                      ),
                      const SizedBox(width: AppSpace.tight),
                      Icon(Icons.verified_user_outlined, size: AppControl.iconXs, color: tone.textFaint),
                      const SizedBox(width: 3),
                      Text(
                        metrics.signerCount == 0 ? '—' : '${metrics.signerCount}',
                        style: context.figure(10, color: tone.textFaint),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.tight),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formatTime(item.timestamp, locale: context.langCode),
                  style: context.figure(10, color: tone.textFaint),
                ),
                const SizedBox(height: 3),
                Icon(Icons.chevron_right_rounded, size: AppControl.iconSm, color: tone.textFaint),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------- 链上概览

  Widget _overviewSection(NetworkOverview data) {
    final missing = overview == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.page, AppSpace.section, AppSpace.page, 0),
          child: _sectionTitle(
            context.tr('explorer.onchainOverview'),
            subtitle: missing
                ? context.tr('explorer.hintNoOverview')
                : context.tr('explorer.hintScrollHint'),
            trailing: missing
                ? TextButton(
                    onPressed: overviewLoading ? null : _loadOverview,
                    child: overviewLoading
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(context.tr('common.retry')),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 10),
        _overviewCards(data),
      ],
    );
  }

  Widget _overviewCards(NetworkOverview data) {
    final tone = context.tone;
    final rate = data.successRate;
    final change = suiChange;
    final gas = data.gasPrice == '0' || data.gasPrice.isEmpty ? '—' : '${data.gasPrice} MIST';
    final cards = [
      (
        context.tr('explorer.txOverview'),
        Icons.swap_horiz_rounded,
        <(String, String, Color?)>[
          (
            context.tr('explorer.avgTxPerBlock'),
            data.avgTxPerBlock == null
                ? '—'
                : context.trArgs('explorer.countTx', {'count': data.avgTxPerBlock!.toStringAsFixed(1)}),
            null,
          ),
          (
            context.tr('explorer.txSuccessRate'),
            rate == null ? '—' : '${(rate * 100).toStringAsFixed(1)}%',
            rate != null && rate < 0.9 ? tone.danger : null,
          ),
          (
            context.tr('explorer.change24h'),
            data.txCountChange == null
                ? '—'
                : '${data.txCountChange! >= 0 ? '+' : ''}${data.txCountChange!.toStringAsFixed(2)}%',
              data.txCountChange == null ? null : (data.txCountChange! >= 0 ? tone.up : tone.down)),
        ],
      ),
      (
        context.tr('explorer.addressOverview'),
        Icons.account_circle_outlined,
        <(String, String, Color?)>[
          (
            context.tr('explorer.activeAddresses'),
            data.activeAddresses == null ? '—' : _compactCount(data.activeAddresses!),
            null,
          ),
          (
            context.tr('explorer.sampleCount'),
            data.sampleSize == 0 ? '—' : context.trArgs('explorer.countTx', {'count': '${data.sampleSize}'}),
            null,
          ),
          (
            context.tr('explorer.sampleSuccessRate'),
            rate == null ? '—' : '${(rate * 100).toStringAsFixed(1)}%',
            null,
          ),
        ],
      ),
      (
        context.tr('explorer.tokenOverview'),
        Icons.toll_rounded,
        <(String, String, Color?)>[
          (
            context.tr('explorer.suiPrice'),
            suiPrice == null ? '—' : Money.price(suiPrice!),
            null,
          ),
          (
            context.tr('explorer.change24hPrice'),
            change == null ? '—' : '${change >= 0 ? '+' : ''}${change.toStringAsFixed(2)}%',
              change == null ? null : (change >= 0 ? tone.up : tone.down)),
          (context.tr('explorer.gasPriceMetric'), gas, null),
        ],
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        // 两列宽：窄屏上正好两张完整卡片 + 第三张露出一角，暗示可滑动。
        final width = ((constraints.maxWidth - AppSpace.page * 2 - 12) / 2).clamp(132.0, 196.0);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.page),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                _GlanceCard(width: width, title: cards[i].$1, icon: cards[i].$2, rows: cards[i].$3),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _transactionHeader() {
    final tone = context.tone;
    final updated = overview?.updatedAt;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.tr('explorer.latestTx'), style: AppType.sectionTitle.copyWith(color: tone.text)),
              const SizedBox(height: 3),
              Text(
                updated == null
                    ? context.trArgs('explorer.countTx', {'count': '${transactions.length}'})
                    : context.trArgs('explorer.countTxUpdated', {
                        'count': '${transactions.length}',
                        'time': DateFormat('HH:mm:ss').format(updated),
                      }),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.micro.copyWith(color: tone.textFaint),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpace.tight),
        IconButton(
          tooltip: context.tr('common.refresh'),
          onPressed: loading ? null : load,
          icon: loading
              ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.refresh_rounded, size: AppControl.iconMd),
          color: tone.textSoft,
        ),
      ],
    );
  }

  Widget _sectionTitle(String title, {String? subtitle, Widget? trailing}) {
    // 复用公共 SectionTitle：之前这里有一份私有的同名实现，
    // 字号 / 字重 / 副标题间距和公共组件各写各的，页面之间会漂。
    return SectionTitle(title, subtitle: subtitle, trailing: trailing);
  }

  Widget _inlineError(String message) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: AppControl.iconSm, color: tone.danger),
          const SizedBox(width: AppSpace.tight),
          Expanded(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.body.copyWith(color: tone.textSoft),
            ),
          ),
          TextButton(onPressed: load, child: Text(context.tr('common.retry'))),
        ],
      ),
    );
  }

  // ------------------------------------------------------------- 交易列表

  /// 浏览器风格交易行：方法名 + 发送（可点）+ 代币变动 + 复制哈希。
  Widget _explorerTxTile(ActivityItem item) {
    final tone = context.tone;
    final method = item.moveCalls.isEmpty ? null : item.moveCalls.first;
    final transfers = _summarizeTransfers(item);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.tight),
      child: GlassCard(
        radius: AppRadius.md,
        padding: const EdgeInsets.fromLTRB(13, 11, 8, 11),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.transaction, value: item.digest)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: (item.success ? tone.accent : tone.danger).withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  child: Icon(
                    method == null ? Icons.hub_rounded : Icons.bolt_rounded,
                    size: AppControl.iconSm,
                    color: item.success ? tone.accent : tone.danger,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          method == null ? item.kindLabel : '${method.module}::${method.function}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.mono(13, weight: FontWeight.w800),
                        ),
                      ),
                      if (method != null) ...[
                        const SizedBox(width: 5),
                        Tag(method.action, color: tone.textSoft),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.micro),
                StatusPill(
                  label: item.success
                      ? context.tr('activity.success')
                      : context.tr('activity.failed'),
                  success: item.success,
                ),
                CopyButton(value: item.digest, tooltip: context.tr('explorer.copyTxDigest')),
              ],
            ),
            const SizedBox(height: AppSpace.micro),
            Padding(
              padding: const EdgeInsets.only(left: 39),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.north_east_rounded, size: AppControl.iconXs, color: tone.textFaint),
                      const SizedBox(width: 3),
                      Flexible(
                        child: item.sender == null
                            ? Text(context.tr('explorer.systemTx'),
                                style: AppType.micro.copyWith(color: tone.textFaint))
                            : AddressLink(address: item.sender!, controller: widget.controller, head: 6, tail: 5),
                      ),
                      const SizedBox(width: AppSpace.micro),
                      Flexible(
                        child: Text(
                          shortAddress(item.digest, head: 8, tail: 6),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.mono(10, color: tone.textFaint),
                        ),
                      ),
                      const SizedBox(width: AppSpace.tight),
                      Text(
                        formatTime(item.timestamp, locale: context.langCode),
                        style: context.figure(10.5, color: tone.textFaint),
                      ),
                    ],
                  ),
                  if (transfers.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.micro),
                    Wrap(
                      spacing: AppSpace.micro,
                      runSpacing: AppSpace.hair,
                      children: [
                        for (final transfer in transfers.take(4))
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: tone.surfaceAlt, borderRadius: BorderRadius.circular(AppRadius.chip)),
                            child: Text(
                              transfer,
                              style: context.figure(
                                10,
                                weight: FontWeight.w700,
                                color: transfer.startsWith('+') ? tone.down : tone.textSoft,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 把余额变动整理成 `-12.3 SUI` / `+4,201 USDC`。
  /// 只保留金额最大的几条，gas 找零等噪音直接忽略。
  List<String> _summarizeTransfers(ActivityItem item) {
    final merged = <String, BigInt>{};
    for (final change in item.changes) {
      final key = change.coinType;
      merged[key] = (merged[key] ?? BigInt.zero) + change.amount;
    }
    final entries = merged.entries.where((e) => e.value != BigInt.zero).toList()
      ..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
    return entries.take(4).map((entry) {
      final sign = entry.value > BigInt.zero ? '+' : '-';
      return '$sign${formatMist(entry.value.abs().toString(), coinType: entry.key)} ${displaySymbol(entry.key)}';
    }).toList();
  }
}

// ---------------------------------------------------------------- 工具函数

/// 只保留有限值，NaN / Infinity 一律当作「没有数据」。
double? _finite(double? value) => value == null || !value.isFinite ? null : value;

/// 链上计数用中文紧凑单位：`12.3万` / `1.24亿`，一万以下保留千分位。
String _compactCount(Object raw) {
  final value = double.tryParse(raw.toString());
  if (value == null || !value.isFinite) return '—';
  final abs = value.abs();
  if (abs >= 100000000) {
    return '${(value / 100000000).toStringAsFixed(2)}${AppLocalizations.tOf('common.unit.hundredMillion')}';
  }
  if (abs >= 10000) {
    return '${(value / 10000).toStringAsFixed(abs >= 100000 ? 0 : 1)}${AppLocalizations.tOf('common.unit.tenThousand')}';
  }
  return formatInt(raw is BigInt ? raw : value.round());
}

/// 统计小卡：只有数字/箭头带语义色，卡片本身不着色。
class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    this.icon,
    this.hint,
    this.hintColor,
    this.valueColor,
    this.delta,
  });

  final String label;
  final String value;
  final IconData? icon;
  final String? hint;
  final Color? hintColor;
  final Color? valueColor;
  final double? delta;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final change = delta;
    // 涨红跌绿：国内行情习惯，涨用红、跌用绿。
    final deltaColor = change == null ? tone.textFaint : (change >= 0 ? tone.up : tone.down);
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[Icon(icon, size: AppControl.iconXs, color: tone.textFaint), const SizedBox(width: 5)],
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.micro.copyWith(color: tone.textSoft),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.tight),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: AnimatedSwitcher(
                    duration: AppMotion.fast,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        // 新值从下方轻轻顶上来，像计数器翻了一格。
                        position: Tween<Offset>(begin: const Offset(0, 0.35), end: Offset.zero).animate(animation),
                        child: child,
                      ),
                    ),
                    child: Text(
                      value,
                      key: ValueKey(value),
                      maxLines: 1,
                      style: context.money(19, color: valueColor ?? tone.text),
                    ),
                  ),
                ),
              ),
              if (change != null) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.fromLTRB(3, 1, 5, 1),
                  decoration: BoxDecoration(
                    color: deltaColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(AppRadius.chip),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        change >= 0 ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                        size: AppControl.iconXs,
                        color: deltaColor,
                      ),
                      Text(
                        '${change.abs().toStringAsFixed(1)}%',
                        style: context.figure(
                          10,
                          weight: FontWeight.w900,
                          color: deltaColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpace.hair),
          Text(
            hint ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.figure(10.5, color: hintColor ?? tone.textFaint),
          ),
        ],
      ),
    );
  }
}

/// 概览小卡（交易 / 地址 / 代币），横向滑动。
class _GlanceCard extends StatelessWidget {
  const _GlanceCard({required this.width, required this.title, required this.icon, required this.rows});

  final double width;
  final String title;
  final IconData icon;
  final List<(String, String, Color?)> rows;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return SizedBox(
      width: width,
      child: GlassCard(
        radius: AppRadius.md,
        padding: const EdgeInsets.fromLTRB(13, 12, 13, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icon, size: AppControl.iconSm, color: tone.accent),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.micro.copyWith(color: tone.textSoft, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.tight),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.micro),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        row.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.micro.copyWith(color: tone.textFaint),
                      ),
                    ),
                    const SizedBox(width: AppSpace.micro),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          row.$2,
                          maxLines: 1,
                          style: context.figure(
                            12,
                            weight: FontWeight.w700,
                            color: row.$3 ?? tone.text,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 最新区块的「呼吸点」。
///
/// 与 NEW 文字标签配套：点会缓慢明暗呼吸，让用户一眼看到
/// 「这一条是刚上链的」。只给最新区块用，其它区块没有动效。
class _NewPulse extends StatefulWidget {
  const _NewPulse({required this.color});
  final Color color;

  @override
  State<_NewPulse> createState() => _NewPulseState();
}

class _NewPulseState extends State<_NewPulse> with SingleTickerProviderStateMixin {
  late final AnimationController animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 0.35, end: 1.0).animate(animation),
      child: Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color),
      ),
    );
  }
}

class _LiveIndicator extends StatefulWidget {
  const _LiveIndicator({required this.status});
  final _LiveStatus status;

  @override
  State<_LiveIndicator> createState() => _LiveIndicatorState();
}

class _LiveIndicatorState extends State<_LiveIndicator> with SingleTickerProviderStateMixin {
  late final AnimationController animation = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);

  @override
  void dispose() {
    animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final (label, color) = switch (widget.status) {
      _LiveStatus.live => (context.tr('common.live'), tone.success),
      _LiveStatus.syncing => (context.tr('common.syncing'), tone.textFaint),
      _LiveStatus.offline => (context.tr('common.offline'), tone.danger),
    };
    return FadeTransition(
      // 只有「活着」的指示灯才呼吸，避免整块标签在闪。
      opacity: widget.status == _LiveStatus.syncing ? Tween(begin: 0.35, end: 0.9).animate(animation) : const AlwaysStoppedAnimation(1.0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(AppRadius.pill)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 6, height: 6, decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
            const SizedBox(width: 5),
            Text(label, style: AppType.badge.copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}

/// 打狗平台首页：新币 / 即将打满 / 已迁移 三分区。
///
/// 数据流：只从 `LaunchpadRepository` 取本平台 core 包发射并准入的币，
/// 假币从源头不进列表（物理隔离，不做「标注降级」）。
/// 搜索按名称/代号命中，但同名币**并列展示**且弹出提示，
/// 绝不合并 —— 这是前面几轮定死的安全约束。
library;

import '../widgets/sheets.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/launchpad_config.dart';
import '../core/launchpad_currency.dart';
import '../core/launchpad_models.dart';
import '../core/launchpad_repository.dart';
import '../core/launchpad_verify.dart';
import '../core/sui_address.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/launch_widgets.dart';
import '../widgets/liquid_tabs.dart';
import '../core/onchain/live_swap_feed.dart';
import '../core/onchain/market_snapshot.dart';
import '../widgets/motion.dart';
import '../widgets/subscript_price.dart';
import 'launch_create_screen.dart';
import 'launch_detail_screen.dart';

enum _Sort { newest, progress, marketcap, volume, holders }

class LaunchpadScreen extends StatefulWidget {
  const LaunchpadScreen({
    super.key,
    required this.controller,
    this.repository,
    this.isActive = true,
  });

  final WalletController controller;
  final LaunchpadRepository? repository;
  final bool isActive;

  @override
  State<LaunchpadScreen> createState() => _LaunchpadScreenState();
}

class _LaunchpadScreenState extends State<LaunchpadScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// 当前分区（0 新币 / 1 即将打满 / 2 已迁移）。
  ///
  /// 不再用 `TabController`：它的 `index` 要等切换动画播完才更新，
  /// 于是会出现「滑块已经到新分区、列表还停在上一个分区」的 300ms 错位。
  /// 这里直接用落点更新，滑块和内容同一帧出发。
  int _stageIndex = 0;
  final _scroll = ScrollController();
  // 配置官方 core 包后需要把数据源切到链上实现，所以不能是 final。
  late LaunchpadRepository _repo;
  final _search = TextEditingController();

  List<LaunchCoin> _coins = const [];
  Map<String, LaunchPosition> _positions = const {};
  bool _loading = true;
  /// 安全说明卡默认收起：整屏被一长段文字占住会把币列表挤到首屏之外。
  bool _safetyExpanded = false;
  String? _error;
  _Sort _sort = _Sort.newest;
  String _query = '';
  final Set<String> _watchlist = {};

  /// §二.3 前台每 20 秒静默轮询：发现新币直接更新，失败保留旧数据。
  Timer? _pollTimer;
  static const _pollInterval = Duration(seconds: 20);
  final LaunchpadCurrency _currency = LaunchpadCurrency.instance;

  /// 每个池子的最新成交（列表卡的价格跟着链上跳）。
  final Map<String, LiveSwap> _liveLatest = <String, LiveSwap>{};
  final List<StreamSubscription<LiveSwap>> _liveSubs = <StreamSubscription<LiveSwap>>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 换分区时把列表带回顶部：用户可能已经滑到第 5 张卡，切过去看到的是
    // 新分区的「半截」，会以为列表坏了。用动画而不是 jumpTo，位置也有过渡。
    _stageIndex = 0;
    _repo = widget.repository ?? launchpadRepository();
    _currency.addListener(_onCurrencyChanged);
    unawaited(_currency.load());
    _load();
    _startLive();
    if (widget.isActive) _startPolling();
  }

  /// 订阅快照里所有池子的实时成交。
  ///
  /// 一个 `LiveSwapHub` 轮询一次就够：`SwapEvent` 是全链事件，
  /// 一次请求的 50 条里混着多个池子，本地按 pool 分发。
  void _startLive() {
    if (_liveSubs.isNotEmpty) return;
    final snap = DexMarkets.snapshot;
    if (snap == null) return;
    for (final m in snap.markets) {
      _liveSubs.add(LiveSwapHub.instance.streamFor(m.poolId).listen((swap) {
        if (!mounted) return;
        setState(() => _liveLatest[swap.poolId] = swap);
      }));
    }
  }

  void _onCurrencyChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant LaunchpadScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 底部导航切走/切回：切走自动停止轮询，切回恢复。
    if (widget.isActive && !oldWidget.isActive) {
      _startPolling();
    } else if (!widget.isActive && oldWidget.isActive) {
      _stopPolling();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 退到后台停止轮询，回前台恢复（只在当前页 active 时）。
    if (state == AppLifecycleState.resumed && widget.isActive) {
      _startPolling();
    } else if (state != AppLifecycleState.resumed) {
      _stopPolling();
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _silentRefresh());
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// 静默轮询：不显示 loading、不清空旧数据；失败保留旧数据，不弹错误。
  Future<void> _silentRefresh() async {
    if (!mounted || !widget.isActive) return;
    try {
      final net = LaunchpadConfig.instance.network;
      final results = await Future.wait([
        _repo.fetchCoins(network: net),
        _repo.fetchPositions(network: net),
      ]);
      if (!mounted) return;
      setState(() {
        _coins = results[0] as List<LaunchCoin>;
        _positions = results[1] as Map<String, LaunchPosition>;
        _error = null;
      });
      // 顺带刷新 SUI/USD 报价，让 $ 计价在有网时自动恢复。
      _currency.refreshSuiUsd();
    } catch (_) {
      // 失败保留旧数据：轮询失败不打断用户当前浏览。
    }
  }

  /// 切分区：立刻换内容 + 把列表带回顶部。
  void _switchStage(int next) {
    if (next == _stageIndex) return;
    setState(() => _stageIndex = next);
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 320), curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    for (final sub in _liveSubs) {
      unawaited(sub.cancel());
    }
    _liveSubs.clear();
    _stopPolling();
    WidgetsBinding.instance.removeObserver(this);
    _currency.removeListener(_onCurrencyChanged);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 网络取自官方 core 包配置（mainnet/testnet/devnet），
      // 不能永远写死 mainnet，否则配置页选 testnet 也不生效。
      final net = LaunchpadConfig.instance.network;
      final results = await Future.wait([
        _repo.fetchCoins(network: net),
        _repo.fetchPositions(network: net),
      ]);
      if (!mounted) return;
      setState(() {
        _coins = results[0] as List<LaunchCoin>;
        _positions = results[1] as Map<String, LaunchPosition>;
        _loading = false;
        // 数据源换了（比如演示数据 → 真实链上），当前分区可能整片是空的。
        // 首屏停在「这个分区还没有币」最伤人：用户会以为功能坏了。
        // 这里只在当前分区**确实为空**时让位给第一个有内容的分区，
        // 用户手动切到空分区不会被弹走（那只在 _load 里，不在轮询里）。
        _stageIndex = _firstNonEmptyStage(_stageIndex);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// 当前分区为空时，返回第一个有币的分区；都空就维持原样。
  int _firstNonEmptyStage(int current) {
    bool has(int i) =>
        _coins.any((c) => c.stage == LaunchStage.values[i]);
    if (has(current)) return current;
    for (var i = 0; i < LaunchStage.values.length; i++) {
      if (has(i)) return i;
    }
    return current;
  }

  List<LaunchCoin> _forStage(LaunchStage stage) {
    var list = _coins.where((c) => c.stage == stage && c.matches(_query)).toList();
    switch (_sort) {
      case _Sort.newest:
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case _Sort.progress:
        list.sort((a, b) => b.progress.compareTo(a.progress));
      case _Sort.marketcap:
        list.sort((a, b) => b.marketCapSui.compareTo(a.marketCapSui));
      case _Sort.volume:
        list.sort((a, b) => b.volume24hMist.compareTo(a.volume24hMist));
      case _Sort.holders:
        list.sort((a, b) => b.holderCount.compareTo(a.holderCount));
    }
    return list;
  }

  /// 同名币提示：按 coinType 分组，找出 name+symbol 重复但类型不同的组。
  List<List<LaunchCoin>> _sameNameGroups(List<LaunchCoin> list) {
    final groups = <String, List<LaunchCoin>>{};
    for (final c in list) {
      final key = '${c.name.toLowerCase()}|${c.symbol.toLowerCase()}';
      groups.putIfAbsent(key, () => []).add(c);
    }
    return groups.values
        .where((g) => g.length > 1 && g.map((e) => e.coinType).toSet().length > 1)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    // 子页面不自带 Scaffold（外层 HomeShell 已有），发射入口放在 header 里，
    // 避免嵌套 Scaffold 导致多一个 floatingActionButton 层级。
    return AppBackground(
      child: SafeArea(
        bottom: false,
        // §二.2 下拉刷新替代右上角刷新按钮。
        child: RefreshIndicator(
          color: tone.accent,
          onRefresh: _load,
          child: CustomScrollView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              SliverToBoxAdapter(
                child: Entrance(
                  enabled: widget.isActive,
                  offset: 16,
                  child: _header(context),
                ),
              ),
              // 数据源横幅保留（真实来源标注，不是营销文案）。
              SliverToBoxAdapter(
                child: Entrance(
                  enabled: widget.isActive,
                  delay: const Duration(milliseconds: 60),
                  offset: 14,
                  child: _banner(context),
                ),
              ),
              // §二.5 顶部横向实时成交卡片。
              SliverToBoxAdapter(
                child: Entrance(
                  enabled: widget.isActive,
                  delay: const Duration(milliseconds: 110),
                  offset: 14,
                  child: _liveTradesStrip(context),
                ),
              ),
              // §二.1 币列表提前到首屏：Tab 与工具栏紧跟 header，
              // 删除占屏营销 hero（_launchHero）与 _stats。
              SliverPersistentHeader(
                pinned: true,
                delegate: _TabHeaderDelegate(
                  // 用液态分段条而不是 Material TabBar：TabBar 的指示器是
                  // 「下划线从 A 跳到 B」，没有位置连续性；这里的滑块有一个
                  // 真实的连续位置，点/拖都是滑过去，松手带弹簧过冲。
                  child: LiquidTabs<int>(
                    key: const ValueKey<String>('launchpad-tabs'),
                    value: _stageIndex,
                    onChanged: _switchStage,
                    height: 38,
                    radius: AppRadius.pill,
                    tabs: [
                      LiquidTab(value: 0, label: context.tr('launch.tab.fresh')),
                      LiquidTab(value: 1, label: context.tr('launch.tab.nearly')),
                      LiquidTab(value: 2, label: context.tr('launch.tab.migrated')),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(child: _toolbar(context)),
              if (_loading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: StateView(
                    icon: Icons.cloud_off_rounded,
                    title: context.tr('launch.empty.title'),
                    message: _error,
                    actionLabel: context.tr('launch.refresh'),
                    onAction: _load,
                  ),
                )
              else
                _currentStageSliver(context),
              // §二.1 安全说明移到最后。
              SliverToBoxAdapter(child: _safetyCard(context)),
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ],
          ),
        ),
      ),
    );
  }

  /// §二.1 发射入口进 header；§二.2 删除右上角刷新按钮（改下拉刷新）；
  /// §二.4 右上角 `$ / SUI` 开关（断网自动回退 SUI，不造假汇率）。
  Widget _header(BuildContext context) {
    final tone = context.tone;
    final cur = _currency;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 14, AppSpace.page, 0),
      child: PageIntro(
        title: context.tr('launch.title'),
        subtitle: context.tr(_repo.kind == LaunchpadSourceKind.dexSnapshot
            ? 'launch.subtitle.dex'
            : 'launch.subtitle'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 发射入口（原占屏营销 hero 的主按钮）。
            Pressable(
              onTap: _openCreate,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: Container(
                constraints: const BoxConstraints(minHeight: 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tone.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add_rounded, size: 16, color: tone.accent),
                    const SizedBox(width: 2),
                    Text(
                      context.tr('launch.launchButton'),
                      style: AppType.badge.copyWith(fontSize: 11.5, color: tone.accent),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 6),
            // $ / SUI 计价开关。断网（无可信报价）时即使选 $ 也回退 SUI，
            // 并给出提示，不造假汇率。
            Pressable(
              onTap: () => unawaited(cur.toggle()),
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: Container(
                constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tone.surfaceAlt,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Text(
                  cur.effectiveUnit == LaunchPriceUnit.fiat ? '\$' : 'SUI',
                  style: AppType.badge.copyWith(
                    fontSize: 11.5,
                    color: cur.isFallback ? tone.warning : tone.textSoft,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// §二.5 顶部横向实时成交卡片。
  ///
  /// 数据来自各币的 [LaunchCoin.trades]（真实成交事件投影），按时间倒序；
  /// 买/卖徽标 + 交易者短地址 + 币符号 + 金额。金额走统一计价：
  /// 有可信 SUI/USD 报价按 `$`，没有就退回 SUI 单位，不写死汇率。
  /// 点任意卡片进该币详情页。
  Widget _liveTradesStrip(BuildContext context) {
    final tone = context.tone;
    // 汇总所有币的最近成交，带上所属币，按时间倒序取前 12 条。
    final entries = <(LaunchCoin, LaunchTrade)>[];
    for (final coin in _coins) {
      for (final t in coin.trades) {
        entries.add((coin, t));
      }
    }
    entries.sort((a, b) => b.$2.time.compareTo(a.$2.time));
    final recent = entries.take(12).toList(growable: false);
    if (recent.isEmpty) return const SizedBox.shrink();

    return SizedBox(
      // 不写死高度：1.3x 大字号下固定 76 会底部溢出。给足最小高度，
      // 由卡片内容 + padding 决定实际高度，ListView 再按最高卡片撑开。
      height: 90,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.page, vertical: 8),
        itemCount: recent.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final (coin, t) = recent[i];
          final buy = t.isBuy;
          final color = buy ? tone.up : tone.down;
          final amountSui = t.amountMist.toDouble() / 1e9;
          final amountText = _currency.formatTrade(amountSui);
          return Pressable(
            onTap: () => _openDetail(context, coin),
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Container(
              constraints: const BoxConstraints(minWidth: 156),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: BoxDecoration(
                color: tone.surface,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: color.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(AppRadius.chip),
                        ),
                        child: Text(
                          buy ? context.tr('launch.trade.buy') : context.tr('launch.trade.sell'),
                          style: AppType.micro.copyWith(fontSize: 9.5, color: color, fontWeight: FontWeight.w800),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '\$${coin.symbol}',
                        maxLines: 1,
                        style: AppType.badge.copyWith(fontSize: 11, color: tone.text),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        shortSuiAddress(t.trader, head: 5, tail: 3),
                        style: context.mono(10, color: tone.textFaint),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        amountText,
                        maxLines: 1,
                        style: context.figure(11, weight: FontWeight.w700, color: tone.textSoft),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openCreate() {
    HapticFeedback.selectionClick();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LaunchCreateScreen(controller: widget.controller),
      ),
    );
  }

  Widget _banner(BuildContext context) {
    final tone = context.tone;
    final live = _repo.isLive;
    // 配了但链上验证没过 → 不能继续显示「链上实时」的绿灯，
    // 否则用户会以为数据是链上实时拉的。
    final probeFailed = live && LaunchpadConfig.instance.probeOk == false;
    final color = probeFailed
        ? tone.warning
        : (live ? tone.success : tone.warning);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 14, AppSpace.page, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: color.withValues(alpha: 0.28)),
        ),
        child: Row(
          children: [
            Icon(live ? Icons.cloud_done_rounded : Icons.info_outline_rounded,
                size: 17, color: color),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr(switch (_repo.kind) {
                      LaunchpadSourceKind.official => 'launch.source.live',
                      LaunchpadSourceKind.dexSnapshot => 'launch.source.dex',
                      LaunchpadSourceKind.demo => 'launch.source.offline',
                    }),
                    style: AppType.micro.copyWith(
                        fontWeight: FontWeight.w700, color: tone.text),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    context.tr(switch (_repo.kind) {
                      LaunchpadSourceKind.official => 'launch.liveBanner',
                      LaunchpadSourceKind.dexSnapshot => 'launch.dexBanner',
                      LaunchpadSourceKind.demo => 'launch.demoBanner',
                    }),
                    style: AppType.micro.copyWith(
                        color: tone.textSoft, fontSize: 10),
                  ),
                  // 链上验证没通过 → 把原因摆出来，不能装作一切正常。
                  if (probeFailed) ...[
                    const SizedBox(height: 3),
                    Text(
                      context.trArgs('launch.config.probeFailedBanner', {
                        'reason': LaunchpadConfig.instance.probeError ?? '未知原因',
                      }),
                      style: AppType.micro.copyWith(
                          color: tone.warning, fontSize: 10),
                    ),
                  ],
                  // 真实数据源必须自曝「少了几条、为什么少」。
                  // 静默少显示会让用户以为链上就这几个币 —— 那是骗人。
                  if (live && _repo.droppedEvents > 0) ...[
                    const SizedBox(height: 3),
                    Text(
                      context.trArgs('launch.diag.dropped', {
                        'n': '${_repo.droppedEvents}',
                      }),
                      style: AppType.micro.copyWith(
                          color: tone.warning, fontSize: 10),
                    ),
                  ],
                  if (live && _repo.rejectedEvents > 0) ...[
                    const SizedBox(height: 3),
                    Text(
                      context.trArgs('launch.diag.rejected', {
                        'n': '${_repo.rejectedEvents}',
                      }),
                      style: AppType.micro.copyWith(
                          color: tone.textFaint, fontSize: 10),
                    ),
                  ],
                ],
              ),
            ),
            // 数据源配置入口：让用户能真正把官方 core 包接进来，
            // 而不是永远停在「离线预览」。
            IconButton(
              onPressed: _openSourceConfig,
              icon: Icon(Icons.tune_rounded, size: 17, color: color),
              tooltip: context.tr('launch.config.entry'),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              padding: EdgeInsets.zero,
            ),
          ],
        ),
      ),
    );
  }

  /// 官方 core 包配置弹层。写入前按 Sui 官方地址规范校验，
  /// 非法 ID 一律拒绝（防索引污染 / 误填 fork 包）。
  Future<void> _openSourceConfig() async {
    final tone = context.tone;
    final cfg = LaunchpadConfig.instance;
    final pkg = TextEditingController(text: cfg.packageId);
    final reg = TextEditingController(text: cfg.registryId);
    var network = cfg.network;
    String? error;
    var probing = false;

    await showLiquidSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheetCtx, setSheet) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(AppSpace.page, 14, AppSpace.page,
                MediaQuery.of(sheetCtx).viewInsets.bottom + 24),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.tr('launch.config.title'),
                      style: AppType.sectionTitle.copyWith(color: tone.text)),
                  const SizedBox(height: 6),
                  Text(context.tr('launch.config.hint'),
                      style: AppType.micro.copyWith(color: tone.textFaint)),
                  const SizedBox(height: 14),
                  TextField(
                    controller: pkg,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: context.tr('launch.config.package'),
                      hintText: context.tr('launch.config.packageHint'),
                    ),
                    style: context.mono(12, color: tone.text),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: reg,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: context.tr('launch.config.registry'),
                      hintText: context.tr('launch.config.packageHint'),
                    ),
                    style: context.mono(12, color: tone.text),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(context.tr('launch.config.network'),
                          style: AppType.micro.copyWith(color: tone.textSoft)),
                      const Spacer(),
                      DropdownButton<String>(
                        value: network,
                        underline: const SizedBox.shrink(),
                        items: [
                          for (final n in const ['mainnet', 'testnet', 'devnet'])
                            DropdownMenuItem<String>(value: n, child: Text(n)),
                        ],
                        onChanged: (v) =>
                            setSheet(() => network = v ?? 'mainnet'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(context.tr('launch.config.advanced'),
                      style: AppType.micro.copyWith(color: tone.warning)),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!,
                        style: AppType.micro.copyWith(color: tone.danger)),
                  ],
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: probing
                          ? null
                          : () async {
                              final ok = await cfg.save(
                                packageId: pkg.text.trim(),
                                registryId: reg.text.trim(),
                                network: network,
                              );
                              if (!ok) {
                                setSheet(() =>
                                    error = context.tr('launch.config.invalid'));
                                return;
                              }
                              // 存下只是「格式对」，**不代表链上真有这个包**。
                              // 必须现场探测一次，把结论如实告诉用户；
                              // 否则用户填错包 ID 只会看到「链上实时 + 空列表」，
                              // 完全无从判断是自己填错了还是链上真没币。
                              setSheet(() => probing = true);
                              final probe = await LaunchpadVerifier().probe(
                                packageId: pkg.text.trim(),
                                registryId: reg.text.trim(),
                                network: network,
                              );
                              await cfg.setProbeResult(
                                ok: probe.ok,
                                error: probe.error,
                              );
                              if (probe.ok) {
                                // 探测到的血缘线索写回配置（链上核对过的才写）。
                                await cfg.addLineage(probe.lineageHints);
                              }
                              if (!mounted || !sheet.mounted) return;
                              _applySource();
                              Navigator.pop(sheet);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    probe.ok
                                        ? context.tr('launch.config.probeOk')
                                        : context.trArgs('launch.config.probeFail', {
                                            'reason': probe.error ?? '未知原因',
                                          }),
                                  ),
                                ),
                              );
                            },
                      child: Text(probing
                          ? context.tr('launch.config.probing')
                          : context.tr('launch.config.save')),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed: () async {
                        await cfg.clear();
                        if (!mounted || !sheet.mounted) return;
                        _applySource();
                        Navigator.pop(sheet);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text(context.tr('launch.config.cleared'))),
                        );
                      },
                      child: Text(context.tr('launch.config.clear')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    pkg.dispose();
    reg.dispose();
  }

  /// 配置变更后重建数据源并重新拉数据。
  /// 测试注入的 repository 保持不变，避免破坏组件测试。
  void _applySource() {
    setState(() {
      _repo = widget.repository ?? launchpadRepository();
    });
    _load();
  }

  Widget _safetyCard(BuildContext context) {
    final tone = context.tone;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 14, AppSpace.page, 0),
      child: GlassCard(
        padding: const EdgeInsets.all(AppSpace.inset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Pressable(
              onTap: () => setState(() => _safetyExpanded = !_safetyExpanded),
              borderRadius: BorderRadius.circular(AppRadius.xs),
              child: Row(
                children: [
                  Icon(Icons.shield_rounded, size: 17, color: tone.success),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      context.tr('launch.safety.title'),
                      style: AppType.cardTitle.copyWith(color: tone.text),
                    ),
                  ),
                  Text(
                    context.tr(_safetyExpanded
                        ? 'launch.create.collapse'
                        : 'launch.create.expand'),
                    style: AppType.micro.copyWith(
                        color: tone.accent, fontWeight: FontWeight.w700),
                  ),
                  Icon(
                    _safetyExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 15,
                    color: tone.accent,
                  ),
                ],
              ),
            ),
            AnimatedCrossFade(
              duration: AppMotion.normal,
              crossFadeState: _safetyExpanded
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              firstChild: const SizedBox(width: double.infinity, height: 0),
              secondChild: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('launch.safety.body'),
                      style: AppType.body.copyWith(color: tone.textSoft),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      context.tr('launch.safety.scope'),
                      style: AppType.micro.copyWith(color: tone.textFaint),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final tone = context.tone;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 10, AppSpace.page, 6),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 40,
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: context.tr('launch.searchHint'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  isDense: true,
                ),
                style: TextStyle(fontSize: 12.5, color: tone.text),
              ),
            ),
          ),
          const SizedBox(width: AppSpace.tight),
          PopupMenuButton<_Sort>(
            onSelected: (v) => setState(() => _sort = v),
            color: tone.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
            itemBuilder: (ctx) => [
              for (final s in _Sort.values)
                PopupMenuItem(
                  value: s,
                  child: Row(
                    children: [
                      Icon(
                        _sort == s ? Icons.radio_button_checked : Icons.radio_button_off,
                        size: 16,
                        color: _sort == s ? tone.accent : tone.textFaint,
                      ),
                      const SizedBox(width: 8),
                      Text(_sortLabel(ctx, s), style: TextStyle(fontSize: 13, color: tone.text)),
                    ],
                  ),
                ),
            ],
            child: Container(
              height: 40,
              // 固定窄宽度，把横向空间让给搜索框；窄屏下排序标签不会把
              // 搜索框压到只剩几个字。文字超长时省略，图标始终可见。
              constraints: const BoxConstraints(maxWidth: 92),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: tone.surface,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: tone.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.swap_vert_rounded, size: 16, color: tone.accent),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      _sortLabel(context, _sort),
                      style: AppType.micro.copyWith(color: tone.text),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Icon(Icons.arrow_drop_down_rounded, size: 14, color: tone.textFaint),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _sortLabel(BuildContext context, _Sort s) => switch (s) {
        _Sort.newest => context.tr('launch.sort.newest'),
        _Sort.progress => context.tr('launch.sort.progress'),
        _Sort.marketcap => context.tr('launch.sort.marketcap'),
        _Sort.volume => context.tr('launch.sort.volume'),
        _Sort.holders => context.tr('launch.sort.holders'),
      };

  /// 只渲染当前选中的分区：三个分区数据都在内存里，切 Tab 由 initState 里
  /// 注册的唯一 listener 触发 setState，不需要维护三份隐藏 widget 树。
  /// 当前分区的列表，以 sliver 形式返回。
  ///
  /// 旧实现是 `SliverToBoxAdapter(Column(for coin in list))`：一个分区里的
  /// 币会**全部**建出来（每张卡还带 K 线画布），首帧接近 2000 个 Element，
  /// 而且滚动时没有任何回收。改成 `SliverList.builder` 后只建视口内几张。
  Widget _currentStageSliver(BuildContext context) {
    const stages = [LaunchStage.fresh, LaunchStage.nearlyFull, LaunchStage.migrated];
    final idx = _stageIndex.clamp(0, 2);
    final stage = stages[idx];
    final list = _forStage(stage);

    if (list.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 36),
          child: StateView(
            icon: Icons.inbox_outlined,
            title: context.tr('launch.empty.title'),
            message: _query.isEmpty
                ? context.tr('launch.empty.sub')
                : context.tr('launch.empty.search'),
          ),
        ),
      );
    }

    final sameName = _sameNameGroups(list);
    return SliverMainAxisGroup(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(AppSpace.page, 4, AppSpace.page, 8),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Text(
                  _stageSub(context, stage),
                  style: AppType.caption.copyWith(color: context.tone.textFaint),
                ),
                const Spacer(),
                Text(
                  context.tr('launch.list.count').replaceFirst('{n}', '${list.length}'),
                  style: context.figure(12, color: context.tone.accent),
                ),
              ],
            ),
          ),
        ),
        if (sameName.isNotEmpty)
          SliverToBoxAdapter(child: _sameNameWarning(context, sameName)),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.page),
          sliver: SliverList.builder(
            itemCount: list.length,
            // 卡片没有需要跨屏保留的内部状态（关注状态在页面里），
            // 关掉自动 keep-alive：滑过去的卡会被真正回收，
            // 长列表滚动时树不会越滚越大。
            addAutomaticKeepAlives: false,
            itemBuilder: (context, i) {
              final coin = list[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.gap),
                child: Entrance(
                  // key 带上分区序号：切 Tab 时整批换 key，卡片重新入场，
                  // 读起来是「新一列币滑上来」，而不是硬替换。
                  // 轮询刷新时 key 不变，不会突然重播动画。
                  key: ValueKey<String>('$idx-${coin.coinType}'),
                  enabled: i < 8,
                  delay: staggerDelay(i),
                  offset: 12,
                  child: _CoinCard(
                    coin: coin,
                    livePrice: _liveLatest[coin.poolId]?.price,
                    position: _positions[coin.coinType],
                    watched: _watchlist.contains(coin.coinType),
                    onWatch: () {
                      setState(() {
                        if (!_watchlist.add(coin.coinType)) {
                          _watchlist.remove(coin.coinType);
                        }
                      });
                    },
                    onTap: () => _openDetail(context, coin),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  String _stageSub(BuildContext context, LaunchStage s) => switch (s) {
        LaunchStage.fresh => context.tr('launch.tab.freshSub'),
        LaunchStage.nearlyFull => context.tr('launch.tab.nearlySub'),
        LaunchStage.migrated => context.tr('launch.tab.migratedSub'),
      };

  Widget _sameNameWarning(BuildContext context, List<List<LaunchCoin>> groups) {
    final tone = context.tone;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, AppSpace.gap),
      child: GlassCard(
        color: tone.warning.withValues(alpha: 0.09),
        padding: const EdgeInsets.all(13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber_rounded, size: 17, color: tone.warning),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${context.tr('launch.sameName.title')} · ${groups.length}',
                    style: AppType.cardTitle.copyWith(color: tone.text),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    context.tr('launch.sameName.body'),
                    style: AppType.micro.copyWith(color: tone.textSoft),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openDetail(BuildContext context, LaunchCoin coin) {
    HapticFeedback.selectionClick();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LaunchDetailScreen(
          controller: widget.controller,
          coin: coin,
          repository: _repo,
          position: _positions[coin.coinType],
          watched: _watchlist.contains(coin.coinType),
          onWatchChanged: (v) => setState(() {
            if (v) {
              _watchlist.add(coin.coinType);
            } else {
              _watchlist.remove(coin.coinType);
            }
          }),
        ),
      ),
    );
  }
}

/// 吸顶的分段条容器。
class _TabHeaderDelegate extends SliverPersistentHeaderDelegate {
  _TabHeaderDelegate({required this.child});
  final Widget child;

  @override
  double get minExtent => 54;
  @override
  double get maxExtent => 54;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final tone = context.tone;
    return Container(
      color: tone.bg,
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 8),
      child: child,
    );
  }

  @override
  bool shouldRebuild(covariant _TabHeaderDelegate old) => old.child != child;
}

/// 币卡片：logo / 名称 / 代号 / 阶段 / 涨跌 / 进度 / 市值 / 持有者 / 标签。
class _CoinCard extends StatelessWidget {
  const _CoinCard({
    required this.coin,
    required this.position,
    required this.watched,
    required this.onWatch,
    required this.onTap,
    this.livePrice,
  });

  final LaunchCoin coin;

  /// 链上最新一笔成交价。null 表示这个池子本轮还没收到实时成交。
  final double? livePrice;
  final LaunchPosition? position;
  final bool watched;
  final VoidCallback onWatch;
  final VoidCallback onTap;

  int get _seed => coin.coinType.hashCode.abs();

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final hasPosition = position != null && !position!.isEmpty;
    return Pressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: GlassCard(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                LaunchLogo(symbol: coin.symbol, seed: _seed, size: 44),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 320dp 下右侧「市值 + 涨跌 + 自选」会挤掉大半宽度，
                      // 名称和代号必须**两边都可伸缩**，否则其中一个会把 Row 撑爆。
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              coin.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.cardTitle.copyWith(color: tone.text),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              '\$${coin.symbol}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.micro.copyWith(color: tone.textFaint),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      // 阶段徽章 + 时间在窄卡片里一行放不下会溢出，
                      // 用 Wrap 让时间自动折到下一行。
                      Wrap(
                        spacing: 6,
                        runSpacing: 3,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          LaunchStagePill(coin.stage, compact: true),
                          Text(
                            // DEX 池子没有「创建时间」，只有快照窗口。
                            // 显示「1 小时前」会让人以为是刚发的新币。
                            coin.windowLabel != null
                                ? context.trArgs('launch.card.snapshot',
                                    {'d': coin.windowLabel!})
                                : ago(context, coin.createdAt),
                            style: AppType.micro.copyWith(color: tone.textFaint),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // 交易场景看的是价格，不是市值：DEX 池子的「市值」
                    // 依赖供应量口径，容易大得离谱。价格可以直接和池子核对。
                    //
                    // 池子价格恒以 SUI 计价（不跟法币切换）：列表里一行 7 个
                    // 字段，换成 `$0.0123` 反而无法和链上储备对账。
                    coin.isDexPool
                        ? PriceText(
                            livePrice ?? coin.priceSui,
                            style: context.figure(13,
                                weight: FontWeight.w800, color: tone.text),
                            digits: 4,
                          )
                        : Text(
                            LaunchpadCurrency.instance.format(coin.marketCapSui),
                            style: context.figure(13,
                                weight: FontWeight.w800, color: tone.text),
                          ),
                    const SizedBox(height: 3),
                    LaunchChange(coin.change24h, fontSize: 11),
                  ],
                ),
                const SizedBox(width: 2),
                GestureDetector(
                  onTap: onWatch,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      watched ? Icons.star_rounded : Icons.star_border_rounded,
                      size: 18,
                      color: watched ? tone.warning : tone.textFaint,
                    ),
                  ),
                ),
              ],
            ),
            // DEX 池子没有 bonding curve：进度条、已募集、距毕业一律不适用。
            // 硬把这些字段填 0 会让人以为「一分钱都没募到」，比不显示更糟。
            if (!coin.isDexPool) ...[
              const SizedBox(height: 11),
              CurveProgress(progress: coin.progress),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 10),
            // 三个统计 + 社交图标在 320dp 下会横向溢出，用 Wrap 自动折行。
            Wrap(
              spacing: 14,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: coin.isDexPool
                  ? [
                      // marketCapSui 对 DEX 池子存的是「双边深度」（见仓库映射），
                      // 不是市值 —— 供应量口径不可靠时，深度是唯一能链上核对的值。
                      _mini(
                        context,
                        context.tr('launch.card.depth'),
                        '${formatSuiAmount(BigInt.from((coin.marketCapSui * 1e9).round()))} SUI',
                      ),
                      _mini(
                        context,
                        context.tr('launch.card.windowVol'),
                        '${formatSuiAmount(coin.volume24hMist)} SUI',
                      ),
                      _mini(
                        context,
                        context.tr('launch.card.activeAddr'),
                        '${coin.activeAddresses}',
                      ),
                      _mini(
                        context,
                        context.tr('launch.card.fee'),
                        '${(coin.creatorFeeBps / 100).toStringAsFixed(2)}%',
                      ),
                    ]
                  : [
                      _mini(context, context.tr('launch.card.raised'), '${formatSuiAmount(coin.raisedMist)} SUI'),
                      _mini(
                        context,
                        context.tr('launch.card.remaining'),
                        coin.isMigrated ? '—' : '${formatSuiAmount(coin.remainingMist)} SUI',
                      ),
                      _mini(context, context.tr('launch.card.holders'), '${coin.holderCount}'),
                      SocialRow(coin.socials, size: 13),
                    ],
            ),
            if (_tags(context).isNotEmpty || hasPosition) ...[
              const SizedBox(height: 9),
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  if (hasPosition)
                    LaunchTag(
                      context.tr('launch.detail.position'),
                      color: tone.accent,
                      icon: Icons.account_balance_wallet_outlined,
                    ),
                  for (final t in _tags(context)) t,
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _mini(BuildContext context, String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppType.micro.copyWith(color: context.tone.textFaint)),
          const SizedBox(height: 2),
          Text(
            value,
            style: context.figure(11.5, weight: FontWeight.w700, color: context.tone.textSoft),
          ),
        ],
      );

  List<Widget> _tags(BuildContext context) {
    final tone = context.tone;
    return [
      if (coin.mayhem)
        LaunchTag(context.tr('launch.mayhem'), color: tone.danger, icon: Icons.local_fire_department_rounded),
      if (coin.cashback)
        LaunchTag(context.tr('launch.cashback'), color: AppColors.violet, icon: Icons.redeem_rounded),
      if (coin.holderRewards)
        LaunchTag(context.tr('launch.holderRewards'), color: tone.success, icon: Icons.payments_outlined),
      if (coin.dev.hasSold)
        LaunchTag(context.tr('launch.devSold'), color: tone.danger, icon: Icons.warning_amber_rounded),
    ];
  }
}

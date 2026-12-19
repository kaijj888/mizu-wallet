/// 币详情页：行情 / 成交 / 持有者 / 信息 四个 Tab。
///
/// 买入卖出走完整的「输入 → 报价 → 确认 → 二次确认 → 密码 → 签名」流程，
/// 但签名前必须通过 `LaunchpadPolicy.validateSigning` 的全部校验；
/// core 包未部署时 fail-closed，流程可以完整走一遍但不会广播交易。
///
/// §三 结构：行情页 K 线独占一屏 + 吸底买卖同框按钮 + 半屏下单弹层；
/// 签名前校验可折叠但三态信息不丢；统计数字真实、跟随全局涨跌色与计价。
library;

import '../widgets/sheets.dart';
import 'dart:async' show StreamSubscription, unawaited;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/gas_estimate.dart';
import '../core/launchpad_currency.dart';
import '../core/models.dart';
import '../core/launchpad_indicators.dart';
import '../core/launchpad_models.dart';
import '../core/launchpad_policy.dart';
import '../core/launchpad_prefs.dart';
import '../core/launchpad_quote.dart';
import '../core/launchpad_repository.dart';
import '../core/launchpad_simulation.dart';
import '../core/onchain/live_swap_feed.dart';
import '../core/onchain/market_snapshot.dart';
import '../core/sui_address.dart';
import '../core/sui_api.dart';
import '../core/slippage.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/liquid_tabs.dart';
import '../widgets/sign_auth.dart';
import '../widgets/launch_widgets.dart';
import '../widgets/launch_simple_chart.dart';
import '../widgets/slippage_settings.dart';
import 'swap_screen.dart';

/// 详情页主 Tab —— 对齐 OKX：图表 / 基础信息 / 流动性。
///
/// 2026-11-06 用户要求去掉「动态」整页（成交已在图表页二级分区里，
/// 迁移记录在基础信息页，讨论区不再单开一页）。
///
/// 旧版是「行情 / 成交 / 持有者 / 信息」，切到成交就把 K 线整页换掉，
/// 用户原话：「点开直接就把图表关了」。现在成交、持有者、持仓、盈利地址
/// 全部下沉成图表页内部的二级 Tab，主 Tab 切换时图表不再被卸载。
enum _DetailTab { chart, basics, liquidity }

class LaunchDetailScreen extends StatefulWidget {
  const LaunchDetailScreen({
    super.key,
    required this.controller,
    required this.coin,
    this.repository,
    this.position,
    this.watched = false,
    this.onWatchChanged,
  });

  final WalletController controller;
  final LaunchCoin coin;
  final LaunchpadRepository? repository;
  final LaunchPosition? position;
  final bool watched;
  final ValueChanged<bool>? onWatchChanged;

  @override
  State<LaunchDetailScreen> createState() => _LaunchDetailScreenState();
}

class _LaunchDetailScreenState extends State<LaunchDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;
  late final LaunchpadRepository _repo;
  late bool _watched;

  /// 图表页内部的二级分区（OKX：我的持仓 / 持币地址 / 盈利地址 / 交易活动）。
  /// 只切下方内容，图表保持挂载，不重建、不跳页。
  int _subTab = 0;

  /// 基础信息页的「预览 / 数据」分段（OKX 顶部那两个胶囊）。
  bool _basicsPreview = true;

  /// 流动性页的柱状图周期：4H / 24H / 7D。
  int _liqRange = 1;

  // 买卖面板状态
  bool _isBuy = true;
  final _amount = TextEditingController();
  LaunchQuote? _quote;
  String? _quoteError;

  // 快捷金额可自定义（落盘）。
  List<double> _quickAmounts = List.of(LaunchpadPrefs.defaultQuickAmounts);

  /// §八.1 三页共用统一滑点组件：打狗页默认「固定 30%」，
  /// 不再是旧版写死的 5%，也没有快捷预设弹层。
  /// 报价/签名仍需要 bps，用 [_slippageBps] 从配置派生，避免两套口径。
  SlippageConfig _config = const SlippageConfig(scope: SlippageScope.launchpad);

  /// 自动档的建议滑点：由**当前报价**的价格影响推导（见
  /// [SlippageConfig.suggestAutoPercent]）。
  ///
  /// 用户 2026-11-07 两次反馈「切自动，上面的值没按自动变」：
  /// 第一次的根因是 `autoPercent` 传 null（自动档回落到硬编码 30%，
  /// 恰好等于手动默认值）；第二次是它作为**缓存字段**只在几条路径上被写。
  ///
  /// 现在改成 getter：读取即按 `_quote` 重新推导，不存在"忘了刷新"。
  /// 打狗标的是刚发的新币，价格影响天然大，所以地板 3%、上限 50%，
  /// 与兑换页（0.5% ~ 20%）分开定档。
  double get _autoSlippage => _deriveAutoSlippage(_quote);

  int get _slippageBps => (_config.appliedPercent(_autoSlippage) * 100).round();

  /// 从报价推导自动建议值。注意 [LaunchQuote.priceImpact] 存的是小数
  /// （0.02 = 2%），这里要换成百分数再交给统计算法。
  double _deriveAutoSlippage(LaunchQuote? q) => SlippageConfig.suggestAutoPercent(
        impactPercent: q == null ? null : q.priceImpact * 100,
        floor: 3,
        autoCeilingPercent: 50,
      );

  // Gas 走真实估算器，不再写死 0.0050 SUI。
  int _gasBudgetMist = GasEstimator.floorMist;
  String _gasSource = 'fallback';

  // 真实节点干跑结果：只能由 simulateTransaction 回填，绝不客户端伪造。
  LaunchSimulationState _simState = LaunchSimulationState.notRun;
  LaunchSimulation? _simulation;

  /// §三.10 「价格 ⇄」点一下切市值，再点切回。
  bool _headerShowsMarketCap = false;

  /// §三.6 签名前校验折叠（关键安全项仍默认可见，见 _signatureChecklist）。
  bool _checklistExpanded = false;

  /// §三.14 交易活动计价：true=全局法币/SUI 自动，false=强制原生代币 SUI。
  bool _tradeActivityFiat = true;

  /// 半屏下单弹层是独立 route，父页面 setState 不会让它重建。
  /// 这个 notifier 在每次面板状态变化后递增，驱动弹层内容刷新。
  final ValueNotifier<int> _tradeRevision = ValueNotifier<int>(0);
  void _bumpTrade() => _tradeRevision.value++;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    // 面板内的 setState 同时刷新弹层。ValueNotifier 无监听时赋值无害，
    // 不需要判断 hasListeners（那是 ChangeNotifier 的 protected 成员）。
    _bumpTrade();
  }

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: _DetailTab.values.length, vsync: this);
    // 手势侧滑 TabBarView 时不会走 onChanged，必须听 controller：
    // 否则手指已经把内容滑到「基础信息」了，上面的滑块还停在「图表」。
    _tab.addListener(_onTabChanged);
    _repo = widget.repository ?? launchpadRepository();
    _watched = widget.watched;
    _loadPreferences();
    _startLiveFeed();
    // 首屏回填最近成交：不靠轮询的第一帧（那一帧按设计被丢弃）。
    _loadRecentTrades(widget.coin);
  }

  /// 打开页面就把链上最近的成交补进来。
  ///
  /// 之前只有 8 秒轮询：`_poll(prime: true)` 首帧只登记不派发，于是刚打开
  /// 详情页时「成交」是空的、K 线停在快照那一刻 —— 图是死的，列表也是空的。
  Future<void> _loadRecentTrades(LaunchCoin coin) async {
    final poolId = coin.poolId;
    if (!coin.isDexPool || poolId == null || poolId.isEmpty) return;
    LiveSwapHub.instance.registerPool(poolId, coinDecimals: coin.decimals);
    final recent = await LiveSwapHub.instance.fetchRecent(poolId);
    if (!mounted || recent.isEmpty) return;
    var added = 0;
    for (final s in recent) {
      final key = '${s.time.millisecondsSinceEpoch}|${s.sui}|${s.price}';
      if (!_liveSeen.add(key)) continue;
      _liveSwaps.add(s);
      added++;
    }
    if (added == 0) return;
    _liveSwaps.sort((a, b) => a.time.compareTo(b.time));
    setState(() {
      _liveVersion++;
      _liveCandles = null;
    });
  }

  /// 启动实时成交流（仅 DEX 快照模式，且该池子在快照里）。
  void _startLiveFeed() {
    final coin = widget.coin;
    final poolId = coin.poolId;
    if (!coin.isDexPool || poolId == null) return;
    final snap = DexMarkets.snapshot;
    if (snap == null) return;
    DexMarket? market;
    for (final m in snap.markets) {
      if (m.poolId == poolId) {
        market = m;
        break;
      }
    }
    if (market == null) return;
    _snapshotEnd = market.windowEnd;
    _liveSub = LiveSwapHub.instance.streamFor(poolId).listen(_onLiveSwap);
  }

  void _onLiveSwap(LiveSwap s) {
    if (!mounted) return;
    // 多个页面同时订阅同一个 Hub 时会拿到重叠窗口，按「时间 + 额 + 价」
    // 去重；不去重的话成交量会翻倍。
    final end = _snapshotEnd;
    if (end != null && !s.time.isAfter(end)) return;
    final key = '${s.time.millisecondsSinceEpoch}|${s.sui}|${s.price}';
    if (!_liveSeen.add(key)) return;
    _liveSwaps.add(s);
    // 只保留最近 600 条：再往上滑一个 1s 档也就 90 根，留着没用。
    if (_liveSwaps.length > 600) _liveSwaps.removeRange(0, _liveSwaps.length - 600);
    setState(() {
      _liveVersion++;
      _liveCandles = null;
      _lastLive = s;
      _lastLiveAt = DateTime.now();
    });
  }

  Future<void> _loadPreferences() async {
    final prefs = LaunchpadPrefs.instance;
    await prefs.load();
    // §八.1 统一滑点：打狗页用 launchpad scope（默认固定 30%），
    // 不再读 LaunchpadPrefs.slippageBps（那是旧版 5% 的独立口径）。
    final slippage = await SlippageConfig.load(SlippageScope.launchpad);
    GasEstimate gas;
    try {
      gas = await GasEstimator.instance.estimate(signature: 'launchpad_buy');
    } catch (_) {
      gas = GasEstimate(
        budgetMist: GasEstimator.floorMist,
        sampleSize: 0,
        source: 'fallback',
      );
    }
    if (!mounted) return;
    setState(() {
      _quickAmounts = prefs.quickAmounts;
      _config = slippage;
      _gasBudgetMist = gas.budgetMist;
      _gasSource = gas.source;
    });
  }

  /// 统一滑点组件回写：立即生效 + 落盘，报价按新滑点重算。
  ///
  /// 旧版直接把 `_quote = null`，用户切完模式后上面那几行（预计获得 /
  /// 最少收到 / 滑点）全部变成空 —— 这就是"切了自动什么也没变"的观感来源。
  /// 现在保留金额、按新滑点重算同一个报价，数值当场跟着变。
  void _applySlippage(SlippageConfig next) {
    final hadQuote = _quote != null;
    setState(() => _config = next);
    // 金额还在就重算，而不是清空让用户再点一次「计算」。
    // 自动值由 getter 实时推导，重算报价后自然跟着变。
    if (hadQuote) {
      final mist = LaunchpadQuoteService.parseAmountMist(_amount.text);
      if (mist != null) _quoteWith(mist);
    }
    unawaited(next.save());
  }

  @override
  void didUpdateWidget(covariant LaunchDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 图表 widget 实例被缓存了（见 _chartBlock）：换了币就必须失效，
    // 否则会把上一个币的 K 线一直画在这个币的页面上。
    if (!identical(oldWidget.coin, widget.coin)) {
      _chartCache = null;
      _chartCacheHeight = null;
      unawaited(_liveSub?.cancel());
      _liveSub = null;
      _liveSwaps.clear();
      _liveSeen.clear();
      _liveCandles = null;
      _liveVersion++;
      _lastLive = null;
      _lastLiveAt = null;
      _startLiveFeed();
    }
  }

  void _onTabChanged() {
    if (!mounted || _tab.indexIsChanging) return;
    setState(() {});
  }

  @override
  void dispose() {
    _tab.removeListener(_onTabChanged);
    _tab.dispose();
    _amount.dispose();
    unawaited(_liveSub?.cancel());
    _liveSub = null;
    super.dispose();
  }

  int get _seed => widget.coin.coinType.hashCode.abs();

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    return Scaffold(
      backgroundColor: tone.bg,
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            LaunchLogo(symbol: c.symbol, seed: _seed, size: 26),
            const SizedBox(width: 8),
            Flexible(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () {
              setState(() => _watched = !_watched);
              widget.onWatchChanged?.call(_watched);
            },
            icon: Icon(_watched ? Icons.star_rounded : Icons.star_border_rounded,
                color: _watched ? tone.warning : null),
            tooltip: context.tr(_watched ? 'launch.detail.watched' : 'launch.detail.watch'),
          ),
        ],
      ),
      // §三.4/.5 买卖同框吸底按钮：驻扎在页面底部，用户仍可继续下滑内容。
      // 点任一边快速切换选中态，并以半屏弹层打开下单面板（签名安全逻辑不变）。
      bottomNavigationBar: _bottomTradeBar(context),
      body: AppBackground(
        child: SafeArea(
          // 结构对齐 OKX：价格 + 六项统计常驻顶部 → 三个主 Tab → 各 Tab 自己滚动。
          // 关键差别是主 Tab 之间用 TabBarView 并列，切 Tab 不销毁图表。
          child: Column(
            children: [
              _priceHeader(context),
              _quickStatsStrip(context),
              _mainTabBar(context),
              Expanded(
                child: TabBarView(
                  controller: _tab,
                  children: [
                    // 三个 Tab 都保活：PageView 默认会把滑出视口的子页
                    // dispose 掉，切到「基础信息」再切回来，K 线会被整棵
                    // 重建 —— 光标、缩放、平移全丢，还要重新排版一次。
                    _KeepAlive(child: _chartTab(context)),
                    _KeepAlive(child: _basicsTab(context)),
                    _KeepAlive(child: _liquidityTab(context)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 主 Tab 条：图表 / 基础信息 / 流动性。
  ///
  /// 用 [LiquidTabs] 而不是 Material `TabBar`：TabBar 的指示器只能在
  /// 「下划线从 A 跨到 B」这一种形态里做，没有实体滑块的重量感；这里的
  /// 滑块有连续位置、跟手拖动、松手弹簧吸附，和钱包首页的分段条是同一套手感。
  Widget _mainTabBar(BuildContext context) {
    final tone = context.tone;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tone.line)),
      ),
      padding: const EdgeInsets.fromLTRB(AppSpace.page - 8, 8, AppSpace.page - 8, 10),
      child: LiquidTabs<int>(
        key: const ValueKey<String>('launch-main-tabs'),
        value: _tab.index,
        onChanged: (i) => _tab.animateTo(i),
        height: 36,
        radius: AppRadius.pill,
        tabs: [
          for (var i = 0; i < _DetailTab.values.length; i++)
            LiquidTab(value: i, label: _tabLabel(context, _DetailTab.values[i])),
        ],
      ),
    );
  }

  /// 价格头下方常驻的六项摘要（OKX 是把市值/流动性/成交额/持有人/Top10
  /// 直接铺在价格右边）。这里做成 3×2 紧凑网格，任何 Tab 都能看到。
  Widget _quickStatsStrip(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final cur = LaunchpadCurrency.instance;
    String sui(BigInt mist) => cur.format(mist.toDouble() / 1e9);
    // DEX 池子没有 bonding curve：「已募集 / Top10 集中度 / 创建时长」
    // 这些字段在链上根本不存在，显示 0 或「1 小时前」都是误导。
    // 换成池子真实能核对的值：双边深度、窗口成交、活跃地址、池费率。
    // 实时增量：只算**快照窗口之后**的成交。
    // 首屏回填的 60 笔里有一部分已经在 24h 窗口内、已计进 c.tradeCount，
    // 全算一遍会把笔数和成交额凭空放大。
    final cutoff = _snapshotEnd ?? _sessionStart;
    final fresh = _liveSwaps.where((s) => s.time.isAfter(cutoff)).toList();
    var liveMist = 0.0;
    for (final s in fresh) {
      liveMist += s.sui * 1e9;
    }
    final items = c.isDexPool
        ? <(String, String)>[
            (context.tr('launch.card.depth'), cur.format(c.marketCapSui)),
            (context.tr('launch.card.windowVol'),
                cur.format(c.volume24hMist.toDouble() / 1e9 + liveMist / 1e9)),
            (context.tr('launch.card.activeAddr'), '${c.activeAddresses}'),
            (context.tr('launch.card.fee'),
                '${(c.creatorFeeBps / 100).toStringAsFixed(2)}%'),
            (context.tr('launch.detail.stat.trades'),
                '${c.tradeCount + fresh.length}'),
            // 末项：没实时流时是快照窗口，有实时流时就是 LIVE。
            _lastLiveAt == null
                ? (context.tr('launch.card.snapshotShort'), c.windowLabel ?? '—')
                : (
                    context.tr('launch.card.live'),
                    context.trArgs(
                        'launch.card.liveTrades', {'n': '${_liveSwaps.length}'})
                  ),
          ]
        : <(String, String)>[
            (context.tr('launch.detail.marketCap'), cur.format(c.marketCapSui)),
            (context.tr('launch.detail.liquidity'), sui(c.raisedMist)),
            (context.tr('launch.detail.stat.volume24h'), sui(c.volume24hMist)),
            (context.tr('launch.detail.stat.addresses'), displayHolderCount(c.holderCount)),
            (context.tr('launch.detail.top10'), '${(c.top10Share * 100).toStringAsFixed(1)}%'),
            (context.tr('launch.detail.createdAgo'), ago(context, c.createdAt)),
          ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 2, AppSpace.page, 10),
      child: Column(
        children: [
          for (var row = 0; row < 2; row++)
            Padding(
              padding: EdgeInsets.only(top: row == 0 ? 0 : 6),
              child: Row(
                children: [
                  for (var col = 0; col < 3; col++)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            items[row * 3 + col].$1,
                            style: AppType.micro.copyWith(color: tone.textFaint),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            items[row * 3 + col].$2,
                            style: context.figure(11.5,
                                weight: FontWeight.w700, color: tone.text),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// §三.4/.5 吸底买卖同框按钮 —— 点哪边选中哪边，并弹半屏下单面板。
  /// 跳到兑换页并预填交易对。
  ///
  /// 买入 = SUI → 该币；卖出 = 该币 → SUI。金额不预填：详情页的输入框
  /// 是「数量」不是「SUI 额度」，两种口径混在一起最容易出错，让用户在
  /// 兑换页自己填一遍更安全。
  Future<void> _openSwap(bool buy) async {
    final coin = widget.coin;
    // 池子币多半不在 `TokenRegistry` 里，兑换页对未知币按 6 位小数换算。
    // FASTMOON / LOFI / HIPPO 都是 9 位 —— 差 1000 倍在这里不是显示问题，
    // 是资金事故（用户输 100，实际扣 0.1）。跳转前先把链上真实 decimals
    // 写进缓存，失败才落到保守默认值。
    if (!CoinMetadataCache.isVerified(coin.coinType)) {
      try {
        final meta = await SuiApi.instance
            .coinMetadata(coin.coinType, network: widget.controller.network);
        final d = int.tryParse(meta['decimals'] ?? '');
        if (d != null) CoinMetadataCache.put(coin.coinType, d);
      } catch (_) {
        // 查不到就让兑换页自己再查一次；不阻断跳转。
      }
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwapScreen(
          controller: widget.controller,
          initialFromType: buy ? suiCoinType : coin.coinType,
          initialToType: buy ? coin.coinType : suiCoinType,
          // 钉死用户在详情页看到的那个池子：同交易对在 Cetus 上有多个
          // 费率档池子，走错池子成交价会和页面上差一截。
          preferredPoolId: coin.poolId,
        ),
      ),
    );
  }

  Widget _bottomTradeBar(BuildContext context) {
    final tone = context.tone;
    // 真实行情（DEX 快照）模式下不能下单：这里**不留**可点的「买入/卖出」，
    // 用户点了没反应、或点到一半报「签名不可用」，比不显示按钮更伤信任。
    // 注意 demo 模式仍保留按钮（点开后在签名环节如实标「未执行」），
    // 那是既有设计，不要一并改掉。
    //
    // 现在改成**真能下单**：点「买入 / 卖出」带着交易对跳到兑换页，走
    // `CetusPoolRegistry` → `CetusSwapBuilder` → 本地签名 → 主网广播
    // 这条已经验证过的链路。不在详情页里重写一遍 PTB，是因为兑换页
    // 那套已经处理了路由、返佣对象、滑点保护、gas 预算和余额校验。
    if (!_repo.canTrade && _repo.kind == LaunchpadSourceKind.dexSnapshot) {
      return SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 8),
          decoration: BoxDecoration(
            color: tone.surface,
            border: Border(top: BorderSide(color: tone.line)),
          ),
          child: Row(
            children: [
              for (final buy in [true, false]) ...[
                if (!buy) const SizedBox(width: 10),
                Expanded(
                  child: _TradeActionButton(
                    label: context.tr(
                        buy ? 'launch.detail.buy' : 'launch.detail.sell'),
                    color: buy ? tone.up : tone.down,
                    selected: true,
                    onTap: () => _openSwap(buy),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 8),
        decoration: BoxDecoration(
          color: tone.surface,
          border: Border(top: BorderSide(color: tone.line)),
        ),
        child: Row(
          children: [
            for (final buy in [true, false]) ...[
              if (!buy) const SizedBox(width: 10),
              Expanded(
                child: _TradeActionButton(
                  label: context.tr(buy ? 'launch.detail.buy' : 'launch.detail.sell'),
                  color: buy ? tone.up : tone.down,
                  selected: _isBuy == buy,
                  onTap: () {
                    setState(() {
                      _isBuy = buy;
                      _quote = null;
                      _quoteError = null;
                    });
                    _openTradeSheet();
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// §三.2 下单面板改半屏弹层：高度约 60% 屏高，买卖切换 180ms。
  /// [_tradePanel] 里的签名前校验、报价、密码流程原样复用，安全逻辑不缩水。
  void _openTradeSheet() {
    final tone = context.tone;
    showLiquidSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: tone.surface,
      builder: (sheet) => SizedBox(
        height: MediaQuery.of(sheet).size.height * 0.6,
        child: ValueListenableBuilder<int>(
          valueListenable: _tradeRevision,
          builder: (sheetContext, _, _) => SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                AppSpace.page, 4, AppSpace.page,
                MediaQuery.of(sheetContext).viewInsets.bottom + 24),
            child: _tradePanel(sheetContext),
          ),
        ),
      ),
    );
  }

  /// 图表卡：简易曲线（与资产详情页同一套交互）。
  ///
  /// 为什么从专业 K 线降级：链上快照每个周期只有几十根蜡烛，1s/30s/4H/1D
  /// 没有数据，切过去一片空白；平移/缩放/指标在 19 根蜡烛上没有意义，
  /// 手势复杂度换不来任何东西。简易图拖动有读数、切周期只重画一条曲线，
  /// 流畅度反而更好。
  ///
  /// 高度按屏高给：取屏高 30%，夹在 260~340。
  Widget _chartBlock(BuildContext context) {
    final height = (MediaQuery.sizeOf(context).height * 0.30).clamp(260.0, 340.0);
    // 复用同一个 widget 实例：Flutter 在 `updateChild` 里发现新旧 widget
    // 完全相同时会直接跳过这棵子树。这个页面每个 setState（输入金额、
    // 切滑点、报价回填、开关法币…）都会重建整页，图表没必要跟着重建；
    // 实时成交（liveVersion 变化）时才换新实例，把最新蜡烛送进去。
    final initialRange = _initialChartRange(widget.coin);
    if (_chartCache == null ||
        _chartCacheHeight != height ||
        _chartCacheRange != initialRange ||
        _chartCacheLiveVersion != _liveVersion) {
      _chartCacheHeight = height;
      _chartCacheRange = initialRange;
      _chartCacheLiveVersion = _liveVersion;
      _chartCache = LaunchSimpleChart(
        candlesByRange: _mergedCandles(widget.coin),
        initialRange: initialRange,
        height: height,
        title: '${widget.coin.name} · \$${widget.coin.symbol}',
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, AppSpace.gap),
      child: _chartCache,
    );
  }

  /// 见 [_chartBlock]：图表 widget 实例缓存（高度 / 初始周期变化才重建）。
  Widget? _chartCache;
  double? _chartCacheHeight;
  LaunchChartRange? _chartCacheRange;
  int _chartCacheLiveVersion = 0;

  // ── 实时成交 ────────────────────────────────────────────────────────
  //
  // 快照是「截止到抓取那一刻」的历史。用户停在详情页看盘时链上还在成交，
  // 图却不动 —— 观感和假数据一样。这里挂一条 8 秒轮询的增量流，
  // 把新成交并进 K 线，最后一根会跟着长、会有新的分钟冒出来。
  StreamSubscription<LiveSwap>? _liveSub;
  final List<LiveSwap> _liveSwaps = <LiveSwap>[];
  /// 去重键：同一个 Hub 的多个订阅者可能拿到重叠窗口。
  final Set<String> _liveSeen = <String>{};

  /// 快照覆盖到的最后一个成交时刻。早于（或等于）它的成交已经画在 K 线里，
  /// Hub 首次拉取的 50 条会带回这些，必须挡掉 —— 否则同一笔成交量算两遍。
  DateTime? _snapshotEnd;

  /// 页面打开时刻。快照没有窗口信息（demo / 非 DEX 源）时，统计条用它当
  /// 「只算本次会话新增」的兜底口径。
  final DateTime _sessionStart = DateTime.now();

  /// 合并后的 K 线（按周期缓存）。实时数据变化时整表失效。
  Map<LaunchChartRange, List<LaunchCandle>>? _liveCandles;
  int _liveVersion = 0;
  LiveSwap? _lastLive;
  DateTime? _lastLiveAt;

  /// 把实时成交并进快照 K 线（按周期）。
  ///
  /// 返回的 Map 会被缓存：只要 [_liveSwaps] 没变就复用同一实例，
  /// 避免每次 setState（输入金额、切滑点…）都重算一遍四档 K 线。
  Map<LaunchChartRange, List<LaunchCandle>> _mergedCandles(LaunchCoin coin) {
    if (_liveSwaps.isEmpty) return coin.candles;
    final cached = _liveCandles;
    if (cached != null) return cached;
    final out = <LaunchChartRange, List<LaunchCandle>>{};
    for (final entry in coin.candles.entries) {
      out[entry.key] = _mergeInto(entry.value, entry.key.stepSeconds);
    }
    _liveCandles = out;
    return out;
  }

  /// 逐笔并入。实时成交按时间升序到达，所以只需要和「最后一根」比较。
  List<LaunchCandle> _mergeInto(List<LaunchCandle> base, int stepSeconds) {
    final out = List<LaunchCandle>.of(base);
    for (final s in _liveSwaps) {
      final sec = s.time.millisecondsSinceEpoch ~/ 1000;
      final bucket = sec - sec % stepSeconds;
      if (out.isEmpty) {
        out.add(LaunchCandle(
          time: DateTime.fromMillisecondsSinceEpoch(bucket * 1000),
          open: s.price,
          high: s.price,
          low: s.price,
          close: s.price,
          volume: s.sui,
        ));
        continue;
      }
      final lastSec = out.last.time.millisecondsSinceEpoch ~/ 1000;
      final lastBucket = lastSec - lastSec % stepSeconds;
      // 早于最后一根的成交（快照尾部与轮询窗口重叠）直接丢掉，
      // 否则会把已经收好的蜡烛又改一遍，成交量重复累加。
      if (bucket < lastBucket) continue;
      if (bucket == lastBucket) {
        final l = out.last;
        out[out.length - 1] = LaunchCandle(
          time: l.time,
          open: l.open,
          high: math.max(l.high, s.price),
          low: math.min(l.low, s.price),
          close: s.price,
          volume: l.volume + s.sui,
        );
        continue;
      }
      // 中间的空档补平线：不补的话时间轴会被压缩，20 分钟没成交
      // 的两根会挨在一起，看起来像「连续成交」。
      //
      // 但空档有上限：快照可能是几天前的，实时的第一笔离它隔了 3000 分钟，
      // 补 3000 根平线既没意义又让往左拖时全是直线。超过 600 根就只保留
      // 最近 600 根，把更早的空档丢掉（历史窗口自然收窄，不算撒谎）。
      final prevClose = out.last.close;
      final maxPad = 600 * stepSeconds;
      var cursor = math.max(lastBucket + stepSeconds, bucket - maxPad);
      if (cursor > lastBucket + stepSeconds) {
        // 截断点之前的历史直接丢弃，从截断处开始补。
        out.removeRange(0, out.length - 1);
      }
      var guard = 0;
      while (cursor < bucket && guard < 700) {
        out.add(LaunchCandle(
          time: DateTime.fromMillisecondsSinceEpoch(cursor * 1000),
          open: prevClose,
          high: prevClose,
          low: prevClose,
          close: prevClose,
          volume: 0,
        ));
        cursor += stepSeconds;
        guard++;
      }
      out.add(LaunchCandle(
        time: DateTime.fromMillisecondsSinceEpoch(bucket * 1000),
        open: s.price,
        high: s.price,
        low: s.price,
        close: s.price,
        volume: s.sui,
      ));
    }
    return out;
  }

  /// 选一个有足够**真实成交**的默认周期。
  ///
  /// 不能只看根数：池子冷清时 1m 档有 243 根，但其中 227 根是「补出来的
  /// 平线」（该分钟没有 Swap），画出来就是一条直线加几个尖刺 —— 用户看到
  /// 的第一眼就是「这图是假的」。改按 `volume > 0` 的根数选档：
  /// 哪一档有 20 根以上真实成交，就从哪一档开始看。
  LaunchChartRange _initialChartRange(LaunchCoin coin) {
    if (!coin.isDexPool) return LaunchChartRange.m15;
    for (final r in const [
      LaunchChartRange.m1,
      LaunchChartRange.m5,
      LaunchChartRange.m15,
      LaunchChartRange.h1,
      LaunchChartRange.h4,
    ]) {
      var traded = 0;
      for (final c in coin.candlesFor(r)) {
        if (c.volume > 0) traded++;
      }
      if (traded >= 20) return r;
    }
    // 全都很稀：退到「根数最多」的那一档，至少时间轴是连续的。
    var best = LaunchChartRange.m15;
    var bestLen = -1;
    for (final r in const [
      LaunchChartRange.m1,
      LaunchChartRange.m5,
      LaunchChartRange.m15,
      LaunchChartRange.h1,
    ]) {
      final len = coin.candlesFor(r).length;
      if (len > bestLen) {
        bestLen = len;
        best = r;
      }
    }
    return best;
  }

  String _tabLabel(BuildContext context, _DetailTab t) => switch (t) {
        _DetailTab.chart => context.tr('launch.detail.tab.chart'),
        _DetailTab.basics => context.tr('launch.detail.tab.basics'),
        _DetailTab.liquidity => context.tr('launch.detail.tab.liquidity'),
      };

  Widget _priceHeader(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final cur = LaunchpadCurrency.instance;
    // §三.10 「价格 ⇄」点一下切成市值，再点切回；§三.11 计价统一跟随全局
    // 法币/SUI 自动（断网回退 SUI，不造假汇率），页面级 SUI 开关已删除。
    final label = _headerShowsMarketCap
        ? context.tr('launch.detail.marketCap')
        : context.tr('launch.detail.price');
    // 市值是上万量级的整数，价格是 1e-5 量级的小数 —— 后者走小数角标
    // （`0.0₅8086 SUI`），前者直接按法币/SUI 常规格式。
    final Widget valueWidget = _headerShowsMarketCap
        ? Text(cur.format(c.marketCapSui),
            style: context.money(24, color: tone.text))
        : LaunchPriceText(
            // 有实时成交就用最新一笔的成交价：价格数字会跟着链上跳，
            // 这是「数据活着」最直接的证据。没有就退回快照价。
            _lastLive?.price ?? c.priceSui,
            style: context.money(24, color: tone.text),
            digits: 5,
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 8),
      child: Row(
        children: [
          Expanded(
            child: Pressable(
              onTap: () => setState(
                  () => _headerShowsMarketCap = !_headerShowsMarketCap),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(label,
                          style: AppType.micro.copyWith(color: tone.textFaint)),
                      const SizedBox(width: 4),
                      Icon(Icons.swap_horiz_rounded, size: 13, color: tone.accent),
                      if (_lastLiveAt != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                              color: tone.up, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          context.tr('launch.card.live'),
                          style: AppType.micro.copyWith(
                            color: tone.up,
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: valueWidget,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              LaunchChange(c.change24h, fontSize: 16),
              const SizedBox(height: 4),
              LaunchStagePill(c.stage, compact: true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _progressBlock(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    // DEX 池子没有 bonding curve：进度条恒为 100%、「已募集 0 SUI」
    // 这些数字看着像 bug。换成能链上核对的池子信息。
    if (c.isDexPool) return _poolInfoBlock(context, c);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, 12),
      child: GlassCard(
        padding: const EdgeInsets.all(13),
        child: Column(
          children: [
            CurveProgress(progress: c.progress),
            const SizedBox(height: 11),
            Row(
              children: [
                _kv(context, context.tr('launch.detail.liquidity'),
                    '${formatSuiAmount(c.raisedMist)} SUI'),
                _kv(context, context.tr('launch.detail.remaining'),
                    c.isMigrated ? '—' : '${formatSuiAmount(c.remainingMist)} SUI'),
                _kv(context, context.tr('launch.detail.volume24h'),
                    '${formatSuiAmount(c.volume24hMist)} SUI'),
                // §三.13 持币地址只展示前 100，超过显示 100+。
                _kv(context, context.tr('launch.card.holders'),
                    displayHolderCount(c.holderCount)),
              ],
            ),
            if (!c.isMigrated) ...[
              const SizedBox(height: 9),
              Text(context.tr('launch.detail.progressHint'),
                  style: AppType.micro.copyWith(color: tone.textFaint)),
            ],
          ],
        ),
      ),
    );
  }

  /// DEX 池子的信息卡：地址、费率、窗口、成交笔数。
  ///
  /// 每个值都能在链上直接核对（池子对象 + SwapEvent），
  /// 比「曲线已募集 0 SUI」这种不存在的字段有用得多。
  Widget _poolInfoBlock(BuildContext context, LaunchCoin c) {
    final tone = context.tone;
    final cur = LaunchpadCurrency.instance;
    final pool = c.poolId ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, 12),
      child: GlassCard(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.water_drop_outlined, size: 14, color: tone.accent),
                const SizedBox(width: 6),
                Text(
                  context.tr('launch.detail.poolCard'),
                  style: AppType.micro.copyWith(
                      fontWeight: FontWeight.w700, color: tone.text),
                ),
                const Spacer(),
                // 这里原来写「只读行情 · 不可下单」，但底部已经能买能卖了，
                // 两句话摆在同一张卡上自相矛盾。改成交易状态。
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                      color: tone.up, shape: BoxShape.circle),
                ),
                const SizedBox(width: 4),
                Text(
                  context.tr('launch.detail.tradable'),
                  style: AppType.micro.copyWith(
                      color: tone.up, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _kv(context, context.tr('launch.card.depth'),
                    cur.format(c.marketCapSui)),
                _kv(context, context.tr('launch.card.windowVol'),
                    cur.format(c.volume24hMist.toDouble() / 1e9)),
                _kv(context, context.tr('launch.card.fee'),
                    '${(c.creatorFeeBps / 100).toStringAsFixed(2)}%'),
                _kv(context, context.tr('launch.detail.stat.trades'),
                    '${c.tradeCount}'),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  context.tr('launch.detail.poolAddr'),
                  style: AppType.micro.copyWith(color: tone.textFaint),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    shortAddress(pool),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                    ).copyWith(color: tone.textSoft),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(BuildContext context, String label, String value) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: AppType.micro.copyWith(color: context.tone.textFaint),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3),
            Text(value,
                style: context.figure(11.5, weight: FontWeight.w700, color: context.tone.text),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
      );

  // ------------------------------------------------------------ §主 Tab 内容

  /// ① 图表：进度 + K 线 + 二级分区（持仓 / 持币 / 盈利 / 成交）。
  /// 二级分区只替换下方内容，K 线始终挂载 —— 这是用户对照 OKX 提的核心点。
  Widget _chartTab(BuildContext context) {
    final tone = context.tone;
    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        // 图表排在进度卡前面：进页面第一眼要看到完整的 K 线（含副图与
        // 时间轴），而不是「一张被屏幕切掉一半的图 + 先读一堆数字」。
        // 进度卡下移到图表之后，滑半屏就能看到，信息一条没少。
        SliverToBoxAdapter(child: _chartBlock(context)),
        SliverToBoxAdapter(child: _progressBlock(context)),
        SliverPersistentHeader(
          pinned: true,
          delegate: _PinnedHeader(
            color: tone.bg,
            height: 44,
            child: _subTabsBar(context),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.page, 12, AppSpace.page, 40),
            child: _subTabBody(context),
          ),
        ),
      ],
    );
  }

  static const _subTabKeys = [
    'launch.detail.sub.position',
    'launch.detail.sub.holders',
    'launch.detail.sub.profitable',
    'launch.detail.sub.trades',
  ];

  Widget _subTabsBar(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final labels = [
      context.tr(_subTabKeys[0]),
      '${context.tr(_subTabKeys[1])} (${displayHolderCount(c.holderCount)})',
      context.tr(_subTabKeys[2]),
      context.tr(_subTabKeys[3]),
    ];
    return Container(
      color: tone.bg,
      height: 44,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.page - 4),
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Pressable(
                key: ValueKey('launch-subtab-$i'),
                onTap: () => setState(() => _subTab = i),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: Container(
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        width: 2,
                        color: _subTab == i ? tone.accent : Colors.transparent,
                      ),
                    ),
                  ),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight:
                          _subTab == i ? FontWeight.w800 : FontWeight.w600,
                      color: _subTab == i ? tone.text : tone.textFaint,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _subTabBody(BuildContext context) {
    switch (_subTab) {
      case 0:
        return _myPositionCard(context);
      case 1:
        return _holdersCard(context);
      case 2:
        return _profitableAddressesCard(context);
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _tradeActivityToggle(context),
            const SizedBox(height: AppSpace.gap),
            _tradesCard(context),
          ],
        );
    }
  }

  /// ② 基础信息：预览 / 数据 两态，字段口径对齐 OKX。
  Widget _basicsTab(BuildContext context) {
    final c = widget.coin;
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 12, AppSpace.page, 40),
      children: [
        _basicsSegmented(context),
        const SizedBox(height: 14),
        if (_basicsPreview) ...[
          _aboutCard(context),
          const SizedBox(height: AppSpace.section),
          _socialCard(context),
        ] else ...[
          _tradeInfoCard(context),
          const SizedBox(height: AppSpace.section),
          _tokenInfoCard(context),
          if (c.isMigrated) ...[
            const SizedBox(height: AppSpace.section),
            _migrationCard(context),
          ],
          const SizedBox(height: AppSpace.section),
          _devCard(context),
          const SizedBox(height: AppSpace.section),
          _safetyCard(context),
        ],
      ],
    );
  }

  Widget _basicsSegmented(BuildContext context) {
    // 两段都是短词（预览 / 数据），固定宽 176 就够 —— 用等分而不是自适应内容宽，
    // 滑块才有「从这一格滑到那一格」的位移，而不是原地换底色。
    return Align(
      alignment: Alignment.centerLeft,
      child: LiquidTabs<int>(
        value: _basicsPreview ? 0 : 1,
        width: 180,
        height: 34,
        radius: AppRadius.pill,
        onChanged: (next) {
          final preview = next == 0;
          if (preview == _basicsPreview) return;
          setState(() => _basicsPreview = preview);
        },
        tabs: [
          LiquidTab(value: 0, label: context.tr('launch.detail.basics.preview')),
          LiquidTab(value: 1, label: context.tr('launch.detail.basics.data')),
        ],
      ),
    );
  }

  Widget _aboutCard(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${context.tr('launch.detail.about')} ${c.name}',
                style: AppType.sectionTitle.copyWith(color: tone.text),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (c.socials.x != null)
              Text(
                '𝕏 ${context.tr('launch.detail.searchOnX')}',
                style: AppType.micro.copyWith(color: tone.accent),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          c.description.isEmpty ? context.tr('launch.detail.noDescription') : c.description,
          style: AppType.body.copyWith(color: tone.textSoft, height: 1.5),
        ),
      ],
    );
  }

  /// 交易信息：5m / 1h / 4h / 24h 涨跌 + 总成交额 + 买卖占比。
  ///
  /// 涨跌全部来自已加载 K 线的真实收盘价（24h 用模型里的 change24h），
  /// 没有 K 线的档位显示「—」，绝不用随机数填空。
  Widget _tradeInfoCard(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final cur = LaunchpadCurrency.instance;

    double? rangeChange(LaunchChartRange r, int bars) {
      final list = c.candles[r];
      if (list == null || list.length <= bars) return null;
      final last = list.last.close;
      final ref = list[list.length - 1 - bars].close;
      if (ref <= 0) return null;
      return (last - ref) / ref * 100;
    }

    final cells = <(String, double?)>[
      ('5m', rangeChange(LaunchChartRange.m5, 1)),
      ('1H', rangeChange(LaunchChartRange.h1, 1)),
      ('4H', rangeChange(LaunchChartRange.h4, 1)),
      ('24H', c.change24h),
    ];

    final buyMist = c.trades
        .where((t) => t.isBuy)
        .fold<BigInt>(BigInt.zero, (s, t) => s + t.amountMist);
    final sellMist = c.trades
        .where((t) => !t.isBuy)
        .fold<BigInt>(BigInt.zero, (s, t) => s + t.amountMist);
    final total = buyMist + sellMist;
    final buyRatio = total <= BigInt.zero
        ? null
        : buyMist.toDouble() / total.toDouble();

    return GlassCard(
      padding: const EdgeInsets.all(AppSpace.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(context.tr('launch.detail.tradeInfo')),
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < cells.length; i++)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(cells[i].$1,
                          style: AppType.micro.copyWith(color: tone.textFaint)),
                      const SizedBox(height: 4),
                      Text(
                        cells[i].$2 == null
                            ? '—'
                            : '${cells[i].$2! >= 0 ? '+' : ''}${cells[i].$2!.toStringAsFixed(2)}%',
                        style: context.figure(12,
                            weight: FontWeight.w700,
                            color: cells[i].$2 == null
                                ? tone.textFaint
                                : (cells[i].$2! >= 0 ? tone.up : tone.down)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Text(context.tr('launch.detail.totalVolume'),
                  style: AppType.micro.copyWith(color: tone.textFaint)),
              const Spacer(),
              Text(cur.format(c.volume24hMist.toDouble() / 1e9),
                  style: context.figure(12, weight: FontWeight.w700, color: tone.text)),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 6,
              child: Row(
                children: [
                  Expanded(
                    flex: buyRatio == null ? 1 : (buyRatio * 1000).round().clamp(1, 999),
                    child: ColoredBox(color: buyRatio == null ? tone.line : tone.up),
                  ),
                  Expanded(
                    flex: buyRatio == null ? 1 : ((1 - buyRatio) * 1000).round().clamp(1, 999),
                    child: ColoredBox(color: buyRatio == null ? tone.line : tone.down),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '${context.tr('launch.detail.buy')} ${formatSuiAmount(buyMist)} SUI',
                style: AppType.micro.copyWith(color: tone.up),
              ),
              const Spacer(),
              Text(
                '${formatSuiAmount(sellMist)} SUI ${context.tr('launch.detail.sell')}',
                style: AppType.micro.copyWith(color: tone.down),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 代币信息网格：两列，键值口径与 OKX「代币信息」一致。
  Widget _tokenInfoCard(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final cur = LaunchpadCurrency.instance;
    final supplyUnit = c.totalSupply.toDouble() / _pow10(c.decimals);
    final fdv = c.priceSui * supplyUnit;

    final rows = <(String, String)>[
      (context.tr('launch.detail.totalLiquidity'),
          cur.format(c.raisedMist.toDouble() / 1e9)),
      (context.tr('launch.detail.stat.addresses'), displayHolderCount(c.holderCount)),
      (context.tr('launch.detail.top10Share'),
          '${(c.top10Share * 100).toStringAsFixed(2)}%'),
      (context.tr('launch.detail.devShare'),
          '${(c.dev.holdingShare * 100).toStringAsFixed(2)}%'),
      ('FDV', cur.format(fdv)),
      (context.tr('launch.detail.marketCap'), cur.format(c.marketCapSui)),
      (context.tr('launch.detail.tradeFee'),
          '${(c.creatorFeeBps / 100).toStringAsFixed(2)}% / ${(c.creatorFeeBps / 100).toStringAsFixed(2)}%'),
      (context.tr('launch.detail.circulating'),
          formatCompactSui(c.curveSellable.toDouble() / _pow10(c.decimals))),
      (context.tr('launch.detail.maxSupply'), formatCompactSui(supplyUnit)),
      (context.tr('launch.detail.createdAgo'), ago(context, c.createdAt)),
      (context.tr('launch.detail.network'), 'Sui'),
      (context.tr('launch.detail.pair'), c.pairAsset),
    ];

    return GlassCard(
      padding: const EdgeInsets.all(AppSpace.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(context.tr('launch.detail.tokenInfo')),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) {
              final w = (box.maxWidth - 12) / 2;
              return Wrap(
                spacing: 12,
                runSpacing: 14,
                children: [
                  for (final r in rows)
                    SizedBox(
                      width: w,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(r.$1,
                              style: AppType.micro.copyWith(color: tone.textFaint),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                          const SizedBox(height: 3),
                          Text(r.$2,
                              style: context.figure(12,
                                  weight: FontWeight.w700, color: tone.text),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  /// ③ 流动性：总量 + 周期切换 + 分布柱状图 + 池列表。
  ///
  /// 柱状图画的是**每小时成交额**（来自真实 K 线 volume），不是流动性快照：
  /// 链上没有「历史流动性」可直接读，做成假的柱状图就是骗人，故如实标注。
  Widget _liquidityTab(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final cur = LaunchpadCurrency.instance;
    final ranges = ['4H', '24H', '7D'];
    final range = switch (_liqRange) {
      0 => LaunchChartRange.m15,
      1 => LaunchChartRange.h1,
      _ => LaunchChartRange.h4,
    };
    final all = c.candles[range] ?? const <LaunchCandle>[];
    final bars = all.length <= 12 ? all : all.sublist(all.length - 12);
    final maxVol = bars.fold<double>(0, (m, k) => k.volume > m ? k.volume : m);

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 14, AppSpace.page, 40),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.tr('launch.detail.totalLiquidity'),
                      style: AppType.micro.copyWith(color: tone.textFaint)),
                  const SizedBox(height: 4),
                  Text(cur.format(c.raisedMist.toDouble() / 1e9),
                      style: context.money(24, color: tone.text)),
                ],
              ),
            ),
            // 4H / 24H / 7D 也走液态滑块：同一个页面里两种分段控件长得不一样
            // （一个会滑、一个只会换底色）最容易被看出「拼接感」。
            SizedBox(
              width: 148,
              child: LiquidTabs<int>(
                value: _liqRange,
                onChanged: (i) => setState(() => _liqRange = i),
                height: 30,
                radius: AppRadius.pill,
                tabs: [
                  for (var i = 0; i < ranges.length; i++)
                    LiquidTab(value: i, label: ranges[i]),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 140,
          child: bars.isEmpty
              ? Center(
                  child: Text(context.tr('launch.detail.liqNoHistory'),
                      style: AppType.micro.copyWith(color: tone.textFaint)),
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final k in bars)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Container(
                                height: maxVol <= 0
                                    ? 2
                                    : (k.volume / maxVol * 118).clamp(2.0, 118.0),
                                decoration: BoxDecoration(
                                  color: tone.accent.withValues(alpha: 0.85),
                                  borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(2)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 6),
        Text(
          context.tr('launch.detail.liqChartNote'),
          style: AppType.micro.copyWith(color: tone.textFaint, height: 1.3),
        ),
        const SizedBox(height: AppSpace.section),
        SectionTitle(context.tr('launch.detail.pools')),
        const SizedBox(height: 8),
        if (c.poolId == null)
          GlassCard(
            padding: const EdgeInsets.all(AppSpace.inset),
            child: Row(
              children: [
                Icon(Icons.water_drop_outlined, size: 16, color: tone.textFaint),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(context.tr('launch.detail.noPool'),
                      style: AppType.micro.copyWith(color: tone.textFaint)),
                ),
              ],
            ),
          )
        else
          GlassCard(
            padding: const EdgeInsets.all(AppSpace.inset),
            child: Row(
              children: [
                Icon(Icons.water_drop_rounded, size: 18, color: tone.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.tr('launch.detail.mainPool'),
                          style: AppType.body.copyWith(
                              color: tone.text, fontWeight: FontWeight.w700),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 3),
                      Text(
                        '${c.pairAsset} / ${c.symbol} · ${_shortId(c.poolId!)}',
                        style: AppType.micro.copyWith(color: tone.textFaint),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Text(cur.format(c.raisedMist.toDouble() / 1e9),
                    style: context.figure(12, weight: FontWeight.w700, color: tone.text)),
              ],
            ),
          ),
        const SizedBox(height: AppSpace.section),
        SectionTitle(context.tr('launch.detail.liqActivity')),
        const SizedBox(height: 8),
        GlassCard(
          padding: const EdgeInsets.all(AppSpace.inset),
          child: Text(context.tr('launch.detail.liqActivityEmpty'),
              style: AppType.micro.copyWith(color: tone.textFaint)),
        ),
      ],
    );
  }

  static double _pow10(int decimals) {
    var v = 1.0;
    for (var i = 0; i < decimals; i++) {
      v *= 10;
    }
    return v;
  }

  static String _shortId(String id) {
    if (id.length <= 12) return id;
    return '${id.substring(0, 6)}…${id.substring(id.length - 4)}';
  }

  /// §三.12 图表下方「我的持仓」：当前币 + 其它币种仓位。
  Widget _myPositionCard(BuildContext context) {
    final tone = context.tone;
    final p = widget.position;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(context.tr('launch.detail.myPositions')),
        const SizedBox(height: 10),
        // 当前币持仓明细复用既有 _positionCard（真实成本/盈亏口径）。
        _positionCard(context),
        const SizedBox(height: AppSpace.gap),
        GlassCard(
          padding: const EdgeInsets.all(AppSpace.inset),
          child: Row(
            children: [
              Icon(Icons.account_balance_wallet_outlined, size: 16, color: tone.textFaint),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr('launch.detail.otherPositions'),
                  style: AppType.micro.copyWith(color: tone.textSoft),
                ),
              ),
              Text(
                p == null || p.isEmpty
                    ? context.tr('launch.detail.noOtherPosition')
                    : '${formatCompactSui(p.tokenAmount.toDouble() / 1e6)} ${widget.coin.symbol}',
                style: AppType.micro.copyWith(color: tone.textFaint),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// §三.11 交易活动计价：OKX 式分段控件 —— **一个框里两段** `$` / `SUI`。
  ///
  /// 旧版是两个各自带边框的胶囊（`全局计价` / `SUI`）并排，看着像两个独立
  /// 按钮，看不出"二选一"，还白占一行宽度（用户拿 OKX 截图对比后要求改）。
  /// 现在是一个 3dp 内衬的圆角容器：选中段填充主题蓝 + 反白字，未选段纯透明
  /// + 灰字，切换只影响成交金额的计价口径，不影响报价与下单参数。
  Widget _tradeActivityToggle(BuildContext context) {
    final tone = context.tone;
    return Row(
      children: [
        Text(context.tr('launch.detail.tradeActivity.unit'),
            style: AppType.micro.copyWith(color: tone.textFaint)),
        const Spacer(),
        Container(
          key: const ValueKey('trade-unit-segmented'),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: tone.surfaceAlt,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(color: tone.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _unitSegment(
                context,
                key: const ValueKey('trade-unit-fiat'),
                label: r'$',
                selected: _tradeActivityFiat,
                onTap: () => setState(() => _tradeActivityFiat = true),
              ),
              const SizedBox(width: 2),
              _unitSegment(
                context,
                key: const ValueKey('trade-unit-sui'),
                label: 'SUI',
                selected: !_tradeActivityFiat,
                onTap: () => setState(() => _tradeActivityFiat = false),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _unitSegment(
    BuildContext context, {
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final tone = context.tone;
    return Pressable(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 26,
        // 两段等宽（不是 minWidth）：`$` 和 `SUI` 字数不同，
        // 用最小宽度会一段 50 一段 59，看着像没对齐。
        width: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? tone.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            height: 1.0,
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            color: selected ? tone.onAccent : tone.textFaint,
          ),
        ),
      ),
    );
  }

  /// §三.14 盈利地址：真实链上买入均价口径（见 profitableAddresses）。
  Widget _profitableAddressesCard(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final result = profitableAddresses(c.trades, c.priceSui);
    final label = result.total == 0
        ? '—'
        : '${result.profitable} / ${result.total}';
    return GlassCard(
      padding: const EdgeInsets.all(AppSpace.inset),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.tr('launch.detail.profitable'),
                    style: AppType.micro.copyWith(color: tone.textFaint)),
                const SizedBox(height: 4),
                Text(label, style: context.money(20, color: tone.up)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              context.tr('launch.detail.profitableHint'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: AppType.micro.copyWith(color: tone.textFaint, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }

  Widget _socialCard(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    if (c.socials.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(context.tr('launch.create.section.social')),
        const SizedBox(height: 10),
        GlassCard(
          padding: const EdgeInsets.all(AppSpace.inset),
          child: Column(
            children: [
              for (final s in [
                ('X', c.socials.x),
                ('Telegram', c.socials.telegram),
                (context.langCode == 'zh' ? '官网' : 'Website', c.socials.website),
                ('Discord', c.socials.discord),
              ])
                if (s.$2 != null && s.$2!.isNotEmpty)
                  DetailRow(label: s.$1, value: s.$2!, valueColor: tone.accent),
            ],
          ),
        ),
      ],
    );
  }

  Widget _migrationCard(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(context.tr('launch.detail.migratedTitle'),
            subtitle: context.tr('launch.detail.migrationPriceNote')),
        const SizedBox(height: 10),
        GlassCard(
          padding: const EdgeInsets.all(AppSpace.inset),
          child: Column(
            children: [
              if (c.poolId != null)
                CopyableText(
                  label: context.tr('launch.detail.poolId'),
                  value: c.poolId!,
                  display: shortSuiAddress(c.poolId!, head: 8, tail: 6),
                ),
              if (c.migratedAt != null)
                DetailRow(label: context.tr('launch.detail.migratedAt'),
                    value: ago(context, c.migratedAt!)),
              if (c.migrationDigest != null)
                DetailRow(label: context.tr('launch.detail.migrationDigest'),
                    value: c.migrationDigest!),
              DetailRow(
                label: context.tr('launch.detail.lpBurned'),
                value: c.liquidityBurned
                    ? context.tr('launch.detail.safety.on')
                    : context.tr('launch.detail.safety.off'),
                valueColor: c.liquidityBurned ? tone.success : tone.danger,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------- 买卖 ----------------

  Widget _tradePanel(BuildContext context) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 买/卖切换
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: tone.surfaceHigh,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Row(
            children: [
              for (final buy in [true, false])
                Expanded(
                  child: Pressable(
                    onTap: () => setState(() {
                      _isBuy = buy;
                      _quote = null;
                      _quoteError = null;
                    }),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      decoration: BoxDecoration(
                        color: _isBuy == buy
                            ? (buy ? tone.up : tone.down).withValues(alpha: 0.14)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Center(
                        child: Text(
                          context.tr(buy ? 'launch.detail.buy' : 'launch.detail.sell'),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: _isBuy == buy
                                ? (buy ? tone.up : tone.down)
                                : tone.textFaint,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.section),
        GlassCard(
          padding: const EdgeInsets.all(AppSpace.inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('launch.detail.amount'),
                  style: AppType.micro.copyWith(color: tone.textSoft)),
              const SizedBox(height: 7),
              TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                onChanged: (_) => setState(() {
                  _quote = null;
                  _quoteError = null;
                }),
                decoration: InputDecoration(
                  hintText: context.tr('launch.detail.amountHint'),
                  suffixText: 'SUI',
                ),
                style: context.money(18, color: tone.text),
              ),
              const SizedBox(height: 11),
              Row(
                children: [
                  Text(context.tr('launch.detail.quick'),
                      style: AppType.micro.copyWith(color: tone.textFaint)),
                  const Spacer(),
                  // 自定义入口：用户点名「快捷金额不能自定义」。
                  Pressable(
                    onTap: _editQuickAmounts,
                    borderRadius: BorderRadius.circular(AppRadius.chip),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.tune_rounded, size: 13, color: tone.accent),
                          const SizedBox(width: 4),
                          Text(context.tr('launch.detail.quickCustomize'),
                              style: AppType.micro.copyWith(color: tone.accent)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              // Wrap 而不是 Row：窄屏 + 用户加了 8 个金额也不会溢出。
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  for (final v in _quickAmounts)
                    ActionChip(
                      label: Text(LaunchpadPrefs.label(v)),
                      onPressed: () => setState(() {
                        _amount.text = LaunchpadPrefs.label(v);
                        _quote = null;
                        _quoteError = null;
                      }),
                      backgroundColor: tone.surfaceHigh,
                      labelStyle: AppType.micro.copyWith(color: tone.text),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.chip)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              // §八.1 统一组件：打狗页默认手动 30% + tip 0，手动档内含
              // 滑点/优先费双滑条，无快捷预设；与兑换页同一套、同一口径。
              SlippageSettings(
                config: _config,
                onChanged: _applySlippage,
                autoPercent: _autoSlippage,
                autoFloorPercent: 3,
                autoCeilingPercent: 50,
                accentLabel: context.tr('launch.detail.slippageRisk'),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _makeQuote,
                  icon: const Icon(Icons.calculate_outlined, size: 17),
                  label: Text(context.tr('launch.detail.quote')),
                ),
              ),
              if (_quoteError != null) ...[
                const SizedBox(height: 10),
                Text(_quoteError!, style: AppType.micro.copyWith(color: tone.danger)),
              ],
              if (_quote != null) ...[
                const SizedBox(height: 14),
                _quoteDetails(context),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _demoNote(context),
        const SizedBox(height: AppSpace.section),
        _securityChecks(context),
      ],
    );
  }

  /// 快捷金额自定义弹层：可增删、去重、排序，状态落盘。
  Future<void> _editQuickAmounts() async {
    final tone = context.tone;
    final controller = TextEditingController();
    String? error;
    await showLiquidSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheetContext, setSheet) {
          final items = List.of(_quickAmounts);
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                  AppSpace.page, 12, AppSpace.page, MediaQuery.of(sheetContext).viewInsets.bottom + 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.tr('launch.detail.quickTitle'),
                      style: AppType.sectionTitle.copyWith(color: tone.text)),
                  const SizedBox(height: 4),
                  Text(context.tr('launch.detail.quickHintCustomize'),
                      style: AppType.micro.copyWith(color: tone.textFaint)),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 7,
                    runSpacing: 6,
                    children: [
                      for (final v in items)
                        InputChip(
                          label: Text(LaunchpadPrefs.label(v)),
                          onDeleted: () async {
                            await LaunchpadPrefs.instance.removeQuickAmount(v);
                            if (!mounted) return;
                            setState(() => _quickAmounts = LaunchpadPrefs.instance.quickAmounts);
                            setSheet(() => items.remove(v));
                          },
                          backgroundColor: tone.surfaceHigh,
                          labelStyle: AppType.micro.copyWith(color: tone.text),
                          deleteIconColor: tone.textFaint,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(AppRadius.chip)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: controller,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                          decoration: InputDecoration(
                            hintText: context.tr('launch.detail.quickAddHint'),
                            suffixText: 'SUI',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final v = double.tryParse(controller.text.trim());
                          if (v == null) {
                            setSheet(() => error = context.tr('launch.detail.quickInvalid'));
                            return;
                          }
                          final ok = await LaunchpadPrefs.instance.addQuickAmount(v);
                          if (!mounted) return;
                          setSheet(() {
                            error = ok ? null : context.tr('launch.detail.quickInvalid');
                            if (ok) {
                              items
                                ..add(v)
                                ..sort();
                            }
                          });
                          controller.clear();
                          setState(() => _quickAmounts = LaunchpadPrefs.instance.quickAmounts);
                        },
                        child: Text(context.langCode == 'zh' ? '添加' : 'Add'),
                      ),
                    ],
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!, style: AppType.micro.copyWith(color: tone.danger)),
                  ],
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () async {
                        await LaunchpadPrefs.instance.resetQuickAmounts();
                        if (!mounted) return;
                        setState(() => _quickAmounts = LaunchpadPrefs.instance.quickAmounts);
                        setSheet(() => items
                          ..clear()
                          ..addAll(LaunchpadPrefs.instance.quickAmounts));
                      },
                      child: Text(context.tr('launch.detail.quickReset')),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    controller.dispose();
  }

  void _makeQuote() {
    final mist = LaunchpadQuoteService.parseAmountMist(_amount.text);
    if (mist == null) {
      setState(() {
        _quote = null;
        _quoteError = context.tr('launch.detail.invalidAmount');
      });
      return;
    }
    _quoteWith(mist);
  }

  /// 单个报价（不改状态），[bps] 是写进 `min_amount_out` 的真实容差。
  LaunchQuote _quoteOnce(BigInt mist, int bps) => LaunchpadQuoteService.quote(
        coin: widget.coin,
        isBuy: _isBuy,
        amountInMist: mist,
        slippageBps: bps,
        gasBudgetMist: _gasBudgetMist,
        gasSource: _gasSource,
        // 储备输入量（raised / progress / 可售量）是否来自链上。
        // 离线预览数据算出来的报价必须让用户知道它不是链上状态。
        reserves: CurveReserves.fromCoin(widget.coin, onChain: _repo.isLive),
      );

  /// 按给定金额 + 当前滑点重算报价（`_makeQuote` 与滑点回写共用）。
  void _quoteWith(BigInt mist) {
    try {
      var q = _quoteOnce(mist, _slippageBps);
      // 自动档：容差本身由报价的价格影响推导（[SlippageConfig.suggestAutoPercent]），
      // 而第一遍用的是**旧报价**的 impact。用新报价再算一遍，让
      // 「界面显示的百分比」与「写进 min_amount_out 的 bps」出自同一次推导，
      // 否则会出现显示 3.2%、链上按 3.0% 保护的错位。
      if (_config.mode == SlippageMode.auto) {
        q = _quoteOnce(
          mist,
          (_config.appliedPercent(_deriveAutoSlippage(q)) * 100).round(),
        );
      }
      setState(() {
        _quote = q;
        _quoteError = null;
        // 自动值不在这里写：[_autoSlippage] 是 getter，
        // 基于这份 q 的价格影响实时推导。
      });
    } catch (e) {
      setState(() {
        _quote = null;
        _quoteError = context.tr('launch.detail.quoteFailed');
      });
    }
  }

  Widget _quoteDetails(BuildContext context) {
    final tone = context.tone;
    final q = _quote!;
    final gasLabel = LaunchpadPolicy.formatGasBudgetLabel(q.gasBudgetMist);
    final rows = [
      (context.tr('launch.detail.receive'),
          q.isBuy
              ? '${formatCompactSui(q.amountOut.toDouble() / 1e6)} ${widget.coin.symbol}'
              : '${formatSui(q.amountOut.toDouble() / 1e9)} SUI'),
      (context.tr('launch.detail.minReceive'),
          q.isBuy
              ? '${formatCompactSui(q.minAmountOut.toDouble() / 1e6)} ${widget.coin.symbol}'
              : '${formatSui(q.minAmountOut.toDouble() / 1e9)} SUI'),
      (context.tr('launch.detail.priceImpact'),
          '${(q.priceImpact * 100).toStringAsFixed(2)}%'),
      (context.tr('launch.detail.fee'), '${formatSui(q.feeMist.toDouble() / 1e9)} SUI'),
      // Gas 来自真实估算器，不是写死的 0.0050 SUI；滑点来自用户配置。
      (context.tr('launch.detail.gas'), gasLabel),
      (context.tr('launch.detail.slippage'), '${(q.slippageBps / 100).toStringAsFixed(1)}%'),
      // 链上干跑如实展示：没跑就是「未执行」，不许画成通过。
      (context.tr('launch.detail.simulate'), _simulationLabel(context)),
    ];
    // 来源标注：报价基于什么算出来的、Gas 是实测还是兜底 —— 必须让用户看见，
    // 否则「本地预览数据算出的价格」和「链上真实报价」长得一模一样。
    final sourceRows = <(String, String)>[
      (
        context.tr('launch.detail.quoteSource'),
        context.tr(q.reserves.onChain
            ? 'launch.detail.quoteSource.onchain'
            : 'launch.detail.quoteSource.local'),
      ),
      (
        context.tr('launch.detail.gasSource'),
        context.tr(_gasSource.startsWith('chain')
            ? 'launch.detail.gasSource.chain'
            : 'launch.detail.gasSource.fallback'),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tone.surfaceHigh,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Column(
            children: [
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Text(r.$1, style: AppType.micro.copyWith(color: tone.textFaint)),
                      const Spacer(),
                      Text(r.$2,
                          style: context.figure(12.5, weight: FontWeight.w700, color: tone.text)),
                    ],
                  ),
                ),
              Divider(color: tone.line),
              const SizedBox(height: 6),
              for (final r in sourceRows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Text(r.$1,
                          style: AppType.micro.copyWith(color: tone.textFaint, fontSize: 10)),
                      const Spacer(),
                      Flexible(
                        child: Text(
                          r.$2,
                          textAlign: TextAlign.right,
                          style: AppType.micro.copyWith(color: tone.textSoft, fontSize: 10),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _startConfirmFlow,
            icon: const Icon(Icons.arrow_forward_rounded, size: 17),
            label: Text(context.tr('launch.detail.continue')),
          ),
        ),
      ],
    );
  }

  Widget _demoNote(BuildContext context) {
    final tone = context.tone;
    final live = _repo.isLive;
    final color = live ? tone.success : tone.warning;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(live ? Icons.cloud_done_outlined : Icons.info_outline_rounded,
              size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr(live ? 'launch.source.live' : 'launch.source.offline'),
                  style: AppType.micro.copyWith(
                      fontWeight: FontWeight.w700, color: tone.text),
                ),
                const SizedBox(height: 4),
                Text(
                  context.tr(live
                      ? 'launch.source.liveNote'
                      : 'launch.source.offlineNote'),
                  style: AppType.micro.copyWith(color: tone.textSoft),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// §三.6 签名前校验（折叠形式）。
  ///
  /// 折叠态也**默认可见**关键安全信息（需求 §八.11）：
  /// - 三态计数（通过/失败/跳过，未执行绝不显示绿勾）；
  /// - 总判定 StatusPill；
  /// - coinType 短显、官方 core 包配置状态、真实干跑状态。
  /// 展开态再展示完整的逐项校验清单。[LaunchpadPolicy.validateSigning]
  /// 的判定逻辑完全不变，UI 折叠不影响任何签名安全结论。
  Widget _securityChecks(BuildContext context) {
    final tone = context.tone;
    final req = _buildSigningRequest();
    final verdict = LaunchpadPolicy.validateSigning(req);
    final failed = verdict.failedCount;
    final skipped = verdict.skippedCount;
    final c = widget.coin;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 可折叠标题行。
        InkWell(
          onTap: () => setState(() => _checklistExpanded = !_checklistExpanded),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppControl.tapTarget),
            child: Row(
              children: [
                Icon(Icons.shield_rounded, size: 16, color: tone.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    context.tr('launch.detail.checklist.title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.sectionTitle.copyWith(color: tone.text),
                  ),
                ),
                Text(
                  context.tr(_checklistExpanded
                      ? 'launch.detail.checklist.collapse'
                      : 'launch.detail.checklist.expand'),
                  style: AppType.micro.copyWith(color: tone.accent),
                ),
                AnimatedRotation(
                  turns: _checklistExpanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Icon(Icons.expand_more_rounded, size: 18, color: tone.accent),
                ),
              ],
            ),
          ),
        ),
        // 三态计数独占一行（窄屏防溢出）。
        Text(
          context.trArgs('launch.detail.check.summary', {
            'pass': '${verdict.passed}',
            'fail': '$failed',
            'skip': '$skipped',
          }),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.figure(
            11,
            color: failed > 0
                ? tone.danger
                : (skipped > 0 ? tone.warning : tone.success),
          ),
        ),
        const SizedBox(height: 8),
        // 折叠态默认可见的关键安全信息（不随折叠消失）。
        GlassCard(
          padding: const EdgeInsets.all(AppSpace.inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      shortSuiAddress(c.coinType, head: 12, tail: 8),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.mono(11, color: tone.textSoft),
                    ),
                  ),
                  StatusPill(
                    label: verdict.allowed
                        ? context.tr('launch.detail.safety.pass')
                        : (failed > 0
                            ? context.tr('launch.detail.safety.fail')
                            : context.tr('launch.detail.notConfigured')),
                    success: verdict.allowed,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                context.trArgs('launch.detail.check.keyInfo', {
                  'package': LaunchpadPolicy.isConfigured
                      ? shortSuiAddress(LaunchpadPolicy.officialPackageId, head: 8, tail: 4)
                      : context.tr('launch.detail.notConfigured'),
                  'admitted': c.registryAdmitted && LaunchpadPolicy.isConfigured
                      ? context.tr('launch.detail.check.passed')
                      : context.tr('launch.detail.check.skipped'),
                  'sim': _simulationLabel(context),
                }),
                style: AppType.micro.copyWith(color: tone.textFaint, height: 1.4),
              ),
            ],
          ),
        ),
        // 展开态：完整逐项清单。
        if (_checklistExpanded) ...[
          const SizedBox(height: 10),
          GlassCard(
            padding: const EdgeInsets.all(AppSpace.inset),
            child: Column(
              children: [
                for (var i = 0; i < verdict.checks.length; i++)
                  _checkRow(context, verdict, i),
              ],
            ),
          ),
          if (skipped > 0) ...[
            const SizedBox(height: 8),
            Text(context.tr('launch.detail.check.skippedNote'),
                style: AppType.micro.copyWith(color: tone.textFaint)),
          ],
          const SizedBox(height: 10),
          Text(LaunchpadPolicy.scopeNote,
              style: AppType.micro.copyWith(color: tone.textFaint)),
        ],
      ],
    );
  }

  Widget _checkRow(BuildContext context, SecurityVerdict v, int i) {
    final tone = context.tone;
    final c = v.checks[i];
    final state = v.stateAt(i);
    final (IconData icon, Color color) = switch (state) {
      CheckState.passed => (Icons.check_circle_rounded, tone.success),
      CheckState.failed => (Icons.cancel_rounded, tone.danger),
      CheckState.skipped => (Icons.remove_circle_outline_rounded, tone.textFaint),
    };
    final tag = switch (state) {
      CheckState.passed => context.tr('launch.detail.check.passed'),
      CheckState.failed => context.tr('launch.detail.check.failed'),
      CheckState.skipped => context.tr('launch.detail.check.skipped'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(c.$1,
                          style: AppType.micro.copyWith(
                              color: state == CheckState.skipped
                                  ? tone.textFaint
                                  : tone.text)),
                    ),
                    const SizedBox(width: 6),
                    Text(tag,
                        style: AppType.micro.copyWith(color: color, fontSize: 10)),
                  ],
                ),
                Text(c.$3,
                    style: AppType.micro.copyWith(color: tone.textFaint, fontSize: 10)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  SigningRequest _buildSigningRequest() {
    // 与报价用同一个解析器，避免「报价按 9 位小数、签名按 double」两套口径。
    final mist = LaunchpadQuoteService.parseAmountMist(_amount.text) ?? BigInt.zero;
    final c = widget.coin;
    // target 由模板生成（不接受外部 package ID）；未配置时为空，
    // validateTargets 直接判不通过 —— 这正是 fail-closed 的体现。
    // 买卖只有一条 curve::buy/sell：不夹带 claim_creator_reward 等无关指令，
    // 否则「意图比对」与「无额外隐藏指令」都会被自己塞的指令污染。
    final targets = LaunchpadPolicy.isConfigured
        ? <String>[
            LaunchpadPolicy.target(LaunchpadPolicy.curveModule, _isBuy ? 'buy' : 'sell'),
          ]
        : <String>[];
    // ⚠️ 旧版这里写 `simulatedNetMist: -mist` / `simulatedTargets: targets`，
    // 等于客户端自己证明自己「已经干跑过」—— 一堆绿勾就是这么来的。
    // 现在只认 [_simulation]（真实 simulateTransaction 的结果），没跑就是 null。
    final sim = _simulation;
    return SigningRequest(
      coinType: c.coinType,
      targets: targets,
      declaredAmountMist: mist,
      declaredMinReceive: _quote?.minAmountOut ?? BigInt.zero,
      gasBudgetMist: _gasBudgetMist,
      slippageBps: _slippageBps,
      isBuy: _isBuy,
      simulatedNetMist: sim?.netMist,
      simulatedTargets: sim?.targets,
      simulatedExtraCommands: sim?.extraCommands ?? const <String>[],
      coinAdmitted: c.registryAdmitted && LaunchpadPolicy.isConfigured,
    );
  }

  /// 「报价 → 真实节点干跑（可用时）→ 确认 → 二次确认 → 密码」完整流程。
  ///
  /// fail-closed：未配置官方 core 包时干跑**不执行**、校验不通过，绝不广播。
  /// 旧版最后弹「演示流程完成」，现在如实说明当前处于哪种状态。
  Future<void> _startConfirmFlow() async {
    final c = widget.coin;
    final q = _quote;
    if (q == null) return;

    // ① 真实节点干跑：只有配置了官方 core 包、且币带链上 Curve 对象 ID
    //    才会真正构造 PTB 并 simulateTransaction；失败/不可用一律如实标注，
    //    绝不拿客户端估算值冒充节点结果（见 _buildSigningRequest）。
    if (LaunchpadPolicy.isConfigured && _repo.canTrade) {
      setState(() {
        _simState = LaunchSimulationState.running;
        _simulation = null;
      });
      final sim = await widget.controller.simulateLaunchpadTrade(
        coin: c,
        isBuy: _isBuy,
        amountInMist: q.amountInMist,
        minAmountOut: q.minAmountOut,
        gasBudgetMist: q.gasBudgetMist,
      );
      if (!mounted) return;
      if (sim == null) {
        setState(() => _simState = LaunchSimulationState.failed);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('launch.detail.simFailed'))),
        );
        return;
      }
      setState(() {
        _simulation = sim;
        _simState = LaunchSimulationState.succeeded;
      });
    } else {
      setState(() {
        _simState = LaunchSimulationState.unavailable;
        _simulation = null;
      });
    }

    final verdict = LaunchpadPolicy.validateSigning(_buildSigningRequest());

    // ② 确认单
    final step1 = await showLiquidSheet<bool>(
      context: context,
      builder: (sheet) => _ConfirmSheet(
        coin: c,
        isBuy: _isBuy,
        amountSui: double.tryParse(_amount.text.trim()) ?? 0,
        quote: q,
        verdict: verdict,
      ),
    );
    if (step1 != true || !mounted) return;

    // ③ 二次确认
    final step2 = await showDialog<bool>(
      context: context,
      builder: (dlg) => AlertDialog(
        title: Text(context.tr('launch.detail.confirmTitle')),
        content: Text(context.tr('launch.detail.confirmHint')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dlg, false),
            child: Text(context.langCode == 'zh' ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dlg, true),
            child: Text(context.tr('launch.detail.secondConfirm')),
          ),
        ],
      ),
    );
    if (step2 != true || !mounted) return;

    // ④ 密码（复用钱包的安全键盘）
    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: context.tr('send.passwordHint'),
      subtitle: context.tr('kb.subtitle'),
      confirmLabel: context.tr('send.confirmSign'),
    );
    if (password == null || password.isEmpty || !mounted) return;

    // ⑤ 不广播：真实上链需要已部署的官方 core 包 + 签名执行链路。
    //    这里如实告知，不假装「已签名」也不假装「演示完成」。
    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(verdict.allowed
            ? context.tr('launch.detail.txNotBroadcast')
            : context.tr('launch.detail.signed')),
      ),
    );
  }

  /// 报价面板里如实展示链上干跑状态（不是隐藏的绿勾）。
  String _simulationLabel(BuildContext context) {
    return switch (_simState) {
      LaunchSimulationState.notRun => context.tr('launch.detail.check.skipped'),
      LaunchSimulationState.running => context.tr('launch.detail.simulating'),
      LaunchSimulationState.succeeded =>
        '${context.tr('launch.detail.check.passed')} · ${LaunchpadPolicy.formatGasBudgetLabel(_simulation?.gasUsedMist.toInt() ?? 0)}',
      LaunchSimulationState.failed => context.tr('launch.detail.simFailed'),
      LaunchSimulationState.unavailable => context.tr('launch.detail.simSkipped'),
    };
  }

  // ---------------- 持有者 / 成交 / 持仓 / Dev / 讨论 / 安全 ----------------

  Widget _holdersCard(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final high = c.top10Share > 0.55;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GlassCard(
          padding: const EdgeInsets.all(AppSpace.inset),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.tr('launch.detail.top10'),
                        style: AppType.micro.copyWith(color: tone.textFaint)),
                    const SizedBox(height: 4),
                    Text('${(c.top10Share * 100).toStringAsFixed(1)}%',
                        style: context.money(20, color: high ? tone.danger : tone.success)),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Icon(high ? Icons.warning_amber_rounded : Icons.check_circle_outline_rounded,
                      size: 20, color: high ? tone.danger : tone.success),
                  const SizedBox(height: 4),
                  Text(
                    context.tr(high
                        ? 'launch.detail.concentrationHigh'
                        : 'launch.detail.concentrationOk'),
                    style: AppType.micro.copyWith(color: tone.textSoft),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassCard(
          padding: const EdgeInsets.all(AppSpace.inset),
          child: Column(
            children: [
              // §三.13 只展示前 100 个持币地址。
              for (final h in c.holders.take(kMaxDisplayedHolders))
                Padding(
                  padding: const EdgeInsets.only(bottom: 11),
                  child: Row(
                    children: [
                      // 持有者行右侧还有 Dev / 合约徽标与占比，空间很紧。
                      // 去掉固定「地址」标签与 Spacer：短地址本身就是标识，
                      // 用 Expanded 给足宽度，复制按钮仍复制完整地址。
                      Expanded(
                        child: CopyableText(
                          value: h.address,
                          display: shortSuiAddress(h.address, head: 8, tail: 6),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (h.isDev)
                        LaunchTag(context.tr('launch.detail.holderDev'),
                            color: tone.warning, icon: Icons.person_rounded),
                      if (h.isContract)
                        Padding(
                          padding: const EdgeInsets.only(left: 5),
                          child: LaunchTag(context.tr('launch.detail.holderContract'),
                              color: AppColors.violet, icon: Icons.account_tree_rounded),
                        ),
                      const SizedBox(width: 8),
                      Text('${(h.share * 100).toStringAsFixed(2)}%',
                          style: context.figure(12, weight: FontWeight.w700, color: tone.text)),
                    ],
                  ),
                ),
              // §三.13 超过 100 时明确标注「只展示前 100」。
              if (c.holderCount > kMaxDisplayedHolders) ...[
                const SizedBox(height: 4),
                Text(context.tr('launch.detail.holders.more'),
                    style: AppType.micro.copyWith(color: tone.textFaint)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _tradesCard(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final cur = LaunchpadCurrency.instance;

    // 实时成交优先：快照里那几笔是打包时抓的，时间戳停在那一刻不动，
    // 列表看着像死的。链上回填 + 轮询到的新成交才是这页该显示的内容。
    // 实时列表为空（非 DEX 源 / 节点失败）才退回快照成交，并如实标注。
    final rows = <({bool isBuy, double sui, DateTime time, String who, bool live})>[
      for (final s in _liveSwaps.reversed.take(40))
        (isBuy: s.isBuy, sui: s.sui, time: s.time, who: s.sender ?? '', live: true),
    ];
    final bool usingLive = rows.isNotEmpty;
    if (!usingLive && c.trades.isEmpty) {
      return StateView(icon: Icons.receipt_long_outlined,
          message: context.tr('launch.detail.noTrades'));
    }
    if (!usingLive) {
      // 实时不可用才退回快照成交：同样塞进 rows，别只挂标注不带行。
      for (final t in c.trades) {
        rows.add((
          isBuy: t.isBuy,
          sui: t.amountMist.toDouble() / 1e9,
          time: t.time,
          who: t.trader,
          live: false,
        ));
      }
    }

    return GlassCard(
      padding: const EdgeInsets.all(AppSpace.inset),
      child: Column(
        children: [
          // 数据来源必须写清楚：哪个是链上实时，哪个是打包快照。
          Row(
            children: [
              if (usingLive) ...[
                Container(
                  width: 7, height: 7,
                  decoration: BoxDecoration(color: tone.up, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    context.trArgs('launch.detail.liveTradesNote', {'n': '${rows.length}'}),
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: tone.textSoft),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ] else
                Flexible(
                  child: Text(
                    context.tr('launch.detail.snapshotTradesNote'),
                    style: TextStyle(fontSize: 11, color: tone.textFaint),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 11),
              child: Row(
                children: [
                  Container(
                    width: 6, height: 26,
                    decoration: BoxDecoration(
                      color: r.isBuy ? tone.up : tone.down,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          // §三.14 交易活动金额跟随顶部开关：
                          // 全局计价（断网回退 SUI，不造假汇率）或强制原生代币 SUI。
                          () {
                            final amount = (_tradeActivityFiat && cur.hasSuiUsd)
                                ? cur.format(r.sui)
                                : '${formatSui(r.sui)} SUI';
                            return '${context.tr(r.isBuy ? "launch.detail.tradeBuy" : "launch.detail.tradeSell")} · $amount';
                          }(),
                          style: AppType.micro.copyWith(color: tone.text),
                        ),
                        Text(
                          r.who.isEmpty ? '—' : _shortAddr(r.who),
                          style: context.mono(10, color: tone.textFaint),
                        ),
                      ],
                    ),
                  ),
                  Text(ago(context, r.time),
                      style: AppType.micro.copyWith(color: tone.textFaint)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _positionCard(BuildContext context) {
    final tone = context.tone;
    final p = widget.position;
    final c = widget.coin;
    if (p == null || p.isEmpty) {
      return StateView(icon: Icons.account_balance_wallet_outlined,
          message: context.tr('launch.detail.noPosition'));
    }
    final value = p.valueMist(c.priceSui);
    final pnl = p.pnlMist(c.priceSui);
    final up = pnl >= BigInt.zero;
    return GlassCard(
      padding: const EdgeInsets.all(AppSpace.inset),
      child: Column(
        children: [
          DetailRow(label: context.tr('launch.detail.posAmount'),
              value: '${formatCompactSui(p.tokenAmount.toDouble() / 1e6)} ${c.symbol}'),
          DetailRow(label: context.tr('launch.detail.posAvg'),
              value: '${formatSui(p.avgPriceSui)} SUI'),
          DetailRow(label: context.tr('launch.detail.posValue'),
              value: '${formatSui(value.toDouble() / 1e9)} SUI'),
          DetailRow(
            label: context.tr('launch.detail.posPnl'),
            value: '${up ? '+' : ''}${formatSui(pnl.toDouble() / 1e9)} SUI  (${up ? '+' : ''}${p.pnlPercent(c.priceSui).toStringAsFixed(1)}%)',
            valueColor: up ? tone.up : tone.down,
          ),
        ],
      ),
    );
  }

  Widget _devCard(BuildContext context) {
    final tone = context.tone;
    final d = widget.coin.dev;
    return GlassCard(
      padding: const EdgeInsets.all(AppSpace.inset),
      child: Column(
        children: [
          CopyableText(
            label: context.tr('launch.detail.devAddress'),
            value: d.address,
            display: shortSuiAddress(d.address, head: 8, tail: 6),
          ),
          const SizedBox(height: 6),
          DetailRow(label: context.tr('launch.detail.devFirstBuy'),
              value: '${formatSui(d.firstBuyMist.toDouble() / 1e9)} SUI'),
          DetailRow(label: context.tr('launch.detail.devHolding'),
              value: '${(d.holdingShare * 100).toStringAsFixed(2)}%'),
          DetailRow(label: context.tr('launch.detail.devSold'),
              value: d.hasSold
                  ? (context.langCode == 'zh' ? '有卖出记录' : 'Has sold')
                  : (context.langCode == 'zh' ? '无' : 'None'),
              valueColor: d.hasSold ? tone.danger : tone.success),
          DetailRow(
            label: context.tr('launch.detail.devStatus'),
            value: context.tr(d.hasSold
                ? 'launch.detail.devHasSold'
                : 'launch.detail.devHolds'),
            valueColor: d.hasSold ? tone.danger : tone.success,
          ),
          DetailRow(label: context.tr('launch.detail.devCreated'),
              value: ago(context, d.createdAt)),
          if (d.lastActiveAt != null)
            DetailRow(label: context.tr('launch.detail.devLastActive'),
                value: ago(context, d.lastActiveAt!)),
          const SizedBox(height: 8),
          Row(
            children: [
              StatusPill(
                label: context.tr(d.verified
                    ? 'launch.verified'
                    : 'launch.detail.safety.off'),
                success: d.verified,
              ),
              const SizedBox(width: 8),
              Text(
                context.tr(d.verified
                    ? 'launch.safety.title'
                    : 'launch.field.socialHint'),
                style: AppType.micro.copyWith(color: tone.textFaint),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _safetyCard(BuildContext context) {
    final tone = context.tone;
    final c = widget.coin;
    final items = [
      (context.tr('launch.detail.safety.immutable'), c.immutableCore, Icons.lock_rounded),
      (context.tr('launch.detail.safety.frozen'), c.metadataFrozen, Icons.no_photography_outlined),
      (context.tr('launch.detail.safety.burned'), c.liquidityBurned, Icons.local_fire_department_outlined),
      (context.tr('launch.detail.safety.independent'), true, Icons.account_tree_outlined),
      (context.tr('launch.detail.safety.verified'), c.dev.verified, Icons.verified_outlined),
      (context.tr('launch.detail.top10'), c.top10Share <= 0.55, Icons.groups_outlined),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(context.tr('launch.detail.safetyTitle')),
        const SizedBox(height: 10),
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 2,
          childAspectRatio: 3.1,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: [
            for (final it in items)
              SafetyGridItem(label: it.$1, on: it.$2, icon: it.$3),
          ],
        ),
        const SizedBox(height: AppSpace.section),
        SectionTitle(context.tr('launch.detail.safety.scope')),
        const SizedBox(height: 8),
        Text(LaunchpadPolicy.scopeNote,
            style: AppType.body.copyWith(color: tone.textSoft)),
      ],
    );
  }

  /// 统一走 Sui 官方地址规范的短显示（32 字节地址截头去尾），
  /// 不再自己 substring —— 旧写法对 `0x2` 这类短写会切出乱码。
  static String _shortAddr(String v) => shortSuiAddress(v, head: 8, tail: 6);
}

/// 交易确认单：把合约类型、方向、金额、最小到手、校验结果一次性摊开。
class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({
    required this.coin,
    required this.isBuy,
    required this.amountSui,
    required this.quote,
    required this.verdict,
  });

  final LaunchCoin coin;
  final bool isBuy;
  final double amountSui;
  final LaunchQuote quote;
  final SecurityVerdict verdict;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36, height: 4,
                decoration: BoxDecoration(color: tone.line, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Text(context.tr('launch.detail.confirmTitle'),
                style: AppType.sectionTitle.copyWith(color: tone.text, fontSize: 18)),
            const SizedBox(height: 4),
            Text(context.tr('launch.detail.confirmHint'),
                style: AppType.caption.copyWith(color: tone.textFaint)),
            const SizedBox(height: 16),
            GlassCard(
              padding: const EdgeInsets.all(AppSpace.inset),
              child: Column(
                children: [
                  DetailRow(label: context.tr('launch.detail.coinType'),
                      value: coin.shortCoinType, monospace: true),
                  DetailRow(
                    label: context.langCode == 'zh' ? '方向' : 'Side',
                    value: context.tr(isBuy ? 'launch.detail.buy' : 'launch.detail.sell'),
                    valueColor: isBuy ? tone.up : tone.down,
                  ),
                  DetailRow(label: context.tr('launch.detail.amount'),
                      value: '${formatSui(amountSui)} SUI'),
                  DetailRow(
                    label: context.tr('launch.detail.minReceive'),
                    value: isBuy
                        ? '${formatCompactSui(quote.minAmountOut.toDouble() / 1e6)} ${coin.symbol}'
                        : '${formatSui(quote.minAmountOut.toDouble() / 1e9)} SUI',
                  ),
                  DetailRow(
                    label: context.tr('launch.detail.slippage'),
                    value: '${(quote.slippageBps / 100).toStringAsFixed(1)}%',
                  ),
                  DetailRow(
                    label: context.tr('launch.detail.gas'),
                    value: LaunchpadPolicy.formatGasBudgetLabel(quote.gasBudgetMist),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(verdict.allowed ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                    size: 16, color: verdict.allowed ? tone.success : tone.danger),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '${context.tr(verdict.allowed ? "launch.detail.safety.pass" : (verdict.failedCount > 0 ? "launch.detail.safety.fail" : "launch.detail.notConfigured"))} · ${verdict.passed}/${verdict.applicable}',
                    style: AppType.body.copyWith(color: tone.text),
                  ),
                ),
              ],
            ),
            if (!verdict.allowed) ...[
              const SizedBox(height: 8),
              Text(context.tr('launch.detail.blocked'),
                  style: AppType.micro.copyWith(color: tone.textFaint)),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(context.tr('launch.detail.continue')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 图表页内部二级分区的吸顶容器。
///
/// 用 SliverPersistentHeader 而不是塞进 Column：K 线占掉大半屏，
/// 用户往下滚看持仓/持币/成交时，二级 Tab 必须一直在顶部可点。
class _PinnedHeader extends SliverPersistentHeaderDelegate {
  const _PinnedHeader({
    required this.child,
    required this.color,
    required this.height,
  });

  final Widget child;
  final Color color;
  final double height;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) =>
      ColoredBox(color: color, child: child);

  @override
  bool shouldRebuild(covariant _PinnedHeader old) =>
      old.child != child || old.color != color || old.height != height;
}

/// §三.5 吸底买卖同框按钮的单侧。
///
/// 选中态用 180ms 动画快速切换（需求 §八.10）；颜色跟随全局涨跌色
/// （红涨绿跌开关生效）——买用涨色、卖用跌色。
class _TradeActionButton extends StatelessWidget {
  const _TradeActionButton({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Pressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? color : color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: selected ? tone.bg : color,
          ),
        ),
      ),
    );
  }
}

/// 让 [TabBarView] 的子页在滑出视口后**不被销毁**。
///
/// `PageView` 默认只保留当前页（以及切换过程中的相邻页），切到「基础信息」
/// 再切回来时，K 线会被整棵重建：光标、缩放、平移全部丢失，还要重新做
/// 一次布局 + 首帧绘制。打狗详情页的图表是重组件，这个代价肉眼可见。
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});

  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

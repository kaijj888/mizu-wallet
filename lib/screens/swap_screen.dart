import '../widgets/sheets.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../core/cetus_swap.dart';
import '../core/gas_estimate.dart';
import '../core/currency.dart';
import '../core/models.dart';
import '../core/price_service.dart';
import '../core/priority_fee.dart';
import '../core/sui_api.dart';
import '../core/swap_quotes.dart';
import '../core/slippage.dart';
import '../widgets/slippage_settings.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/activity_tile.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import '../widgets/sign_auth.dart';
import '../widgets/subscript_price.dart';
import '../widgets/token_picker.dart';
import 'dapp_screen.dart';
import 'detail_screen.dart';

/// 兑换页：报价 + 提供方选择 + 交易预设 + 页面内嵌最近交易。
///
/// 版式约束：
/// - 每行金额「左选币、右输数」，两行结构完全一致，所以左右边界天然对齐；
/// - 金额输入没有边框/填充，就是一段大号数字（与买入行同字号、右对齐）；
/// - 报价区所有行共用「定宽标签列 + 右对齐数值列」，数值右边界逐行对齐；
/// - 换向时把卖出数量带到买入框（用上一笔预估输出回填卖出），
///   只有新的卖出币确实没余额才清空。
class SwapScreen extends StatefulWidget {
  const SwapScreen({
    super.key,
    required this.controller,
    this.initialFromType,
    this.initialToType,
    this.initialAmount,
    this.preferredPoolId,
  });

  final WalletController controller;

  /// 从别的页面进来时预填的交易对（例如打狗详情页的「买入 / 卖出」）。
  /// 为 null 时保持原有默认（SUI → USDC）。
  final String? initialFromType;
  final String? initialToType;

  /// 预填数量（人类可读单位，不是 raw）。
  final String? initialAmount;

  /// 指定走哪个池子。
  ///
  /// 同一个交易对在 Cetus 上常有多个费率档的池子（0.05% / 0.25% / 1%）。
  /// 打狗详情页展示的是**某一个具体池子**的价格、深度和成交，如果下单时
  /// 走了另一个池子，用户会发现成交价比页面上的差一截 —— 那不是滑点，
  /// 是换了个市场。所以从详情页进来时把 poolId 钉死。
  final String? preferredPoolId;

  @override
  State<SwapScreen> createState() => _SwapScreenState();
}

class _SwapScreenState extends State<SwapScreen> {
  String fromType = suiCoinType;
  late String toType;
  Map<String, PriceQuote> prices = {};
  bool pricesLoading = true;
  bool pricesFailed = false;

  final fromController = TextEditingController();

  List<ActivityItem> recent = [];
  bool historyLoading = true;
  String? historyError;
  Timer? _priceRetryTimer;
  int _priceRetries = 0;

  /// 两行金额共用同一条高度，输入框与只读文本的基线才不会差一截。
  static const _amountRowHeight = 58.0;

  /// 报价区：标签列定宽 + 数值列右对齐，所有行共用同一套网格。
  static const _quoteLabelWidth = 78.0;
  static const _quoteTrailing = 18.0;

  /// SUI 做卖出币时要给 gas 留一点，否则「全部兑换」必定失败。
  ///
  /// ⚠️ 这个数值的正确值是**实测**出来的，中间走过两次弯路：
  ///
  /// | 版本 | 预留值 | 后果 |
  /// |---|---|---|
  /// | 最初 | 3,000,000 MIST（3 SUI） | 余额 0.0019 SUI 的用户可用额度被扣成 0，连输入都填不了 |
  /// | 上一版 | 200,000 MIST（0.0002 SUI） | 比真实成本低 19 倍，链上 `InsufficientGas`，用户「兑换不了」 |
  /// | 现在 | 按**干跑实测**的净消耗 | 够用，且不挡小额用户 |
  ///
  /// 真网络实测（`test/gas_budget_rule_test.dart`）：
  /// Cetus swap 的净消耗 = computation + storage − rebate
  ///                   = 100,000 + 13,474,800 − 9,841,016
  ///                   = **3,733,784 MIST**（0.0037 SUI）
  /// 预算给到 3,733,783 都会报 `InsufficientGas` —— 差 1 MIST 就失败。
  ///
  /// 所以优先用**干跑模拟返回的真实净 gas**（最准，就是这笔交易本身），
  /// 干跑失败才退回链上统计，链上统计也失败才用已实测的安全兜底值。
  GasEstimate? _gasEstimate;

  /// 干跑模拟拿到的真实净 gas（MIST）。这是最准的预算来源。
  BigInt _onChainGasMist = BigInt.zero;

  /// gas 预留（MIST）。
  ///
  /// 优先级：**干跑实测 > 链上统计 > 实测安全兜底**。
  int get _gasReserveMist {
    // 1. 干跑实测：节点返回的就是这笔交易真实的净消耗。
    if (_onChainGasMist > BigInt.zero) {
      // 留 30% 余量应对链上状态波动（存储费/返还随对象数量变化）。
      final padded = (_onChainGasMist * BigInt.from(13)) ~/ BigInt.from(10);
      final floor = BigInt.from(GasEstimator.floorMist);
      return (padded < floor ? floor : padded).toInt();
    }
    // 2. 链上统计（p90 × 安全系数，且已按实测下限兜底）。
    if (_gasEstimate != null) return _gasEstimate!.budgetMist;
    // 3. 实测安全兜底值。
    return GasEstimator.floorMist;
  }

  /// Gas 预算的来源说明（显示在报价区）。
  ///
  /// 用户要能看懂这个数从哪来、准不准 —— 不能只丢一个数字。
  String? get _gasBudgetNote {
    // 1. 干跑实测：节点算出来的这笔交易真实净消耗，最准。
    if (_onChainGasMist > BigInt.zero) {
      return context.trArgs('swap.gasBudgetFromSimulation', {
        'amount': formatGasBudget(_gasReserveMist),
      });
    }
    // 2. 链上统计。
    final estimate = _gasEstimate;
    if (estimate != null) {
      // 扫链失败时（样本数 0）不写「基于 0 笔真实交易」——
      // 那句话会让用户以为功能坏了。改说「链上统计暂不可用」。
      return estimate.sampleSize > 0
          ? context.trArgs('swap.gasBudgetFromChain', {
              'amount': formatGasBudget(estimate.budgetMist),
              'samples': '${estimate.sampleSize}',
            })
          : context.trArgs('swap.gasBudgetFallback', {
              'amount': formatGasBudget(estimate.budgetMist),
            });
    }
    // 3. 兜底值。
    return context.trArgs('swap.gasBudgetFallback', {
      'amount': formatGasBudget(GasEstimator.floorMist),
    });
  }

  /// 聚合器真实报价（考虑池子深度与手续费），拿不到时回退到现货价换算。
  /// 各提供方的真实报价（Cetus 聚合 / Aftermath / FlowX / DeepBook）。
  List<VenueQuote> _venueQuotes = const [];
  Timer? _routeDebounce;

  /// 报价请求序号：只接受最后一次请求的回包，避免慢请求覆盖新数量。
  int _quoteSeq = 0;
  bool _quotePending = false;
  String? _routeError;

  /// 报价推出的**自动建议滑点**（百分比）。
  ///
  /// ⚠️ 这里**故意不是字段，而是 getter**。
  ///
  /// 用户两次反馈「手动改到 50.8%，切到自动，上面的值没变」（2026-11-07）。
  /// 前一次我把刷新点补在「切模式 / 报价回包 / 金额变化」三处，仍然不够：
  /// 只要它是一个缓存字段，就存在"某条路径忘了写"的可能 —— 而用户不会
  /// 去分辨是缓存没刷新还是功能没做，他只会看到数字没动。
  ///
  /// 改成 getter 后，读取的那一刻永远是**当前报价**推导出来的值：
  /// 报价变了、金额变了、切到自动，都不需要谁去"记得赋值"。
  /// 物理上不存在"缓存未刷新"这条路径。
  double get _autoSlippage => _deriveAutoSlippage(_venueQuotes);

  /// 统一滑点 + 优先费配置（兑换页 scope）：自动/手动 + 保护上限 + tip + 落盘。
  /// 旧版 SwapSettings 的「自动/手动」两层结构已删除；优先费按 Sui 官方
  /// `ReferencePrice + Tip` 口径回归（默认 0，需抢跑才手动加价）。
  SlippageConfig _config = const SlippageConfig(scope: SlippageScope.swap);

  /// 「预计到账」明细默认折叠：只显示 `1 A ≈ x B` + 更多，点开才看明细。
  bool _receiveExpanded = false;

  /// 用户在报价区手动选过的提供方；null 表示跟随「输出量最大」。
  String? _selectedProviderId;

  /// 链上直兑（Cetus）模拟结果：数字来自节点 dry-run，与真正上链一致。
  SwapSimulation? _onChain;

  /// 链上直兑的路由（池子 + 返佣对象 + 方向）。
  List<CetusRouteHop>? _onChainHops;

  /// 链上直兑的**兜底预期到手量**（最小单位）。
  ///
  /// ⚠️ dry-run 不是链上直兑的前提条件 ——
  /// 节点模拟偶尔会因为余额检查、对象版本、节点负载等原因失败，
  /// 但**路由本身是好的**（池子存在、返佣对象存在）。
  /// 之前这里把两者耦合在一起：模拟一失败，整个链上直兑路径就消失，
  /// 用户被迫走「跳网页」那条路，于是点完「确认并继续」又被要求
  /// 「选提供方」——完全不是用户期待的「输入密码 → 签名 → 执行」。
  ///
  /// 现在：**路由与预期量分开存**。
  /// 模拟成功 → 用模拟的精确值；模拟失败 → 用路由报价的估算值 +
  /// 链上 `coin::split` 滑点保护兜底（切不动就 abort，不会亏钱）。
  BigInt? _onChainFallbackOut;

  /// 链上模拟进行中。
  bool _onChainPending = false;

  /// 链上兑换进行中（签名 + 上链）。
  bool _submitting = false;

  /// 链上兑换失败原因。
  String? _submitError;


  @override
  void initState() {
    super.initState();
    final swappable = TokenRegistry.swappable;
    toType = swappable.length > 1
        ? swappable.firstWhere((e) => e.$2.symbol == 'USDC', orElse: () => swappable[1]).$1
        : fromType;
    // 外部带进来的交易对优先：用户是从某个币的详情页点「买入」过来的，
    // 落地却看到 SUI→USDC，等于让他重新选一遍。
    final from = widget.initialFromType;
    final to = widget.initialToType;
    if (from != null && to != null && from != to) {
      fromType = from;
      toType = to;
    }
    final amount = widget.initialAmount;
    if (amount != null && amount.isNotEmpty) {
      fromController.text = amount;
    }
    _loadSettings();
    _loadPrices();
    _loadHistory();
    _loadGasEstimate();
  }

  /// 按链上真实交易估算 gas 预算（替代原来硬编码的 3 SUI 预留）。
  ///
  /// 用户诉求：「合约工坊那个 gas 预算怎么算的，不能给个估值，根据链上来？
  /// 兑换页面也是一样」。这里扫链上最近区块的真实 gas 分布，按交易类型取 p90。
  Future<void> _loadGasEstimate() async {
    final estimate = await GasEstimator.instance.estimate(signature: 'swap');
    if (!mounted) return;
    setState(() => _gasEstimate = estimate);
  }

  @override
  void dispose() {
    fromController.dispose();
    _priceRetryTimer?.cancel();
    _routeDebounce?.cancel();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final loaded = await SlippageConfig.load(SlippageScope.swap);
    if (!mounted) return;
    setState(() => _config = loaded);
  }

  /// 滑点变更：立即生效 + 落盘，下次进页面继续用同一套。
  ///
  /// 自动值由 [_autoSlippage] getter 实时推导，这里**不需要**再赋值。
  ///
  /// 切到自动时额外做一件事：按最新行情**重新询价**。
  /// 不走 450ms 去抖 —— 用户刚点了"自动"，此时屏幕上多停一秒旧值，
  /// 他就有理由认为功能坏了。
  void _applyConfig(SlippageConfig next) {
    final enteringAuto =
        next.mode == SlippageMode.auto && _config.mode != SlippageMode.auto;
    setState(() => _config = next);
    if (enteringAuto && (_amountInput?.isNotEmpty ?? false)) {
      unawaited(_fetchRouteQuote());
    }
    unawaited(next.save());
  }

  Future<void> _loadPrices({bool auto = false}) async {
    if (auto) _priceRetries++;
    setState(() {
      pricesLoading = true;
      pricesFailed = false;
    });
    try {
      final result = await PriceService.fetchAll().timeout(const Duration(seconds: 12));
      if (mounted) {
        setState(() {
          prices = result;
          pricesLoading = false;
          _priceRetries = 0;
        });
      }
    } catch (_) {
      if (!mounted) return;
      if (_priceRetries < 2) {
        _priceRetryTimer?.cancel();
        _priceRetryTimer = Timer(const Duration(seconds: 3), () {
          if (mounted) _loadPrices(auto: true);
        });
        if (mounted) setState(() => pricesLoading = true);
      } else if (mounted) {
        setState(() {
          pricesFailed = true;
          pricesLoading = false;
        });
      }
    }
  }

  Future<void> _loadHistory({bool silent = false}) async {
    final address = widget.controller.address;
    if (address == null) {
      if (mounted) setState(() => historyLoading = false);
      return;
    }
    if (!silent) setState(() => historyLoading = true);
    try {
      final page = await SuiApi.instance.transactions(address: address, count: 8, network: widget.controller.network);
      if (mounted) {
        setState(() {
          recent = page.items;
          historyLoading = false;
          historyError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          historyLoading = false;
          historyError = e.toString();
        });
      }
    }
  }

  /// 未登记币（例如从链上余额里直接选中的野币）绝不能拿 SUI 的元数据顶替。
  /// 旧实现是 `?? TokenRegistry.swappable.first.$2`，一旦选了没进注册表的币，
  /// 界面会把「卖出 XXX」显示成「卖出 SUI」，精度也会按 9 位算 —— 属于
  /// 资金展示事故。现在按 coinType 末段 + 链上/缓存精度就地兜底。
  TokenMeta _metaOf(String coinType) => TokenRegistry.metaOf(coinType) ??
      TokenMeta(symbol: coinSymbol(coinType), decimals: coinDecimals(coinType));

  TokenMeta get _fromMeta => _metaOf(fromType);
  TokenMeta get _toMeta => _metaOf(toType);

  double? get _fromUsd => prices[normalizeCoinType(fromType)]?.usd;
  double? get _toUsd => prices[normalizeCoinType(toType)]?.usd;
  double? get _suiUsd => prices[suiCoinType]?.usd;

  /// 用户输入的裸数字（不带千分位）；非法返回 null。
  String? get _amountInput {
    final input = fromController.text.trim();
    if (input.isEmpty || !RegExp(r'^\d+(\.\d+)?$').hasMatch(input)) return null;
    return input;
  }

  /// 优先用真实路由报价，其次现货价；都没有时返回 null（UI 显示 —）。
  double? get _rate {
    final out = _currentVenue()?.amountOut;
    final amountIn = double.tryParse(_amountInput ?? '');
    if (out != null && out > 0 && amountIn != null && amountIn > 0) return out / amountIn;
    return (_fromUsd != null && _toUsd != null && _toUsd! > 0) ? _fromUsd! / _toUsd! : null;
  }

  /// **真正写进交易 `amountOutMin` / `minRaw` 的容差**（签名参数）。
  ///
  /// 必须用 [SlippageConfig.appliedPercent]：它把保护上限 clamp 进来，
  /// 与链上 `min_amount_out` 完全一致。签名前展示的「最少得到」和
  /// 实际上传的参数都取自这里，不能各自取 `effectivePercent`，否则
  /// 会出现「界面显示 0.85、链上只按 0.004 保护」这种虚假安全感。
  ///
  /// 官方依据：docs.sui.io/develop/transaction-payment/ ——
  /// `min_amount_out` 由链下算好传入，Move 合约 assert! 不满足则整笔
  /// PTB abort；传 0 等于放弃滑点保护。
  double get _slippagePercent => _config.appliedPercent(_autoSlippage);

  /// 当前最优报价给出的自动建议滑点（偏离 + 价格影响取大者）。
  ///
  /// 没有报价时保留上一次成功报价的结果 —— 直接跳回 0.5% 会让用户以为
  /// 「切自动没反应」，而且会把正在显示的保护值无声地改小。
  double _deriveAutoSlippage(List<VenueQuote> venues) {
    VenueQuote? best;
    for (final venue in venues) {
      if (!venue.available) continue;
      if (best == null || (venue.amountOut ?? 0) > (best.amountOut ?? 0)) {
        best = venue;
      }
    }
    // 没有可用报价时给页面默认值，而不是"上一次的值" ——
    // 后者正是"数字停在旧值"的来源。
    if (best == null) return SlippageConfig.defaultFixed(SlippageScope.swap);
    return SlippageConfig.suggestAutoPercent(
      deviationPercent: best.slippagePercent,
      impactPercent: best.priceImpact,
    );
  }

  /// 输入停止 450ms 后再请求，避免每敲一位数字就打一次聚合器。
  void _scheduleRouteQuote() {
    _routeDebounce?.cancel();
    if (mounted) setState(() => _quotePending = true);
    _routeDebounce = Timer(const Duration(milliseconds: 450), _fetchRouteQuote);
  }

  Future<void> _fetchRouteQuote() async {
    final seq = ++_quoteSeq;
    final raw = _parsedAmountRaw();
    if (raw == null) {
      if (!mounted) return;
      setState(() {
        _venueQuotes = const [];
        _routeError = null;
        _quotePending = false;
        // 金额清空 → 报价清空 → getter 自然退回默认值，无需手动重置。
      });
      return;
    }
    if (mounted) {
      setState(() {
        _quotePending = true;
        _routeError = null;
      });
    }

    // 链上直兑模拟与网页报价并发跑：谁先回来谁先用，互不阻塞。
    final onChainFuture = _simulateOnChain(raw);

    // 每个提供方都是一次真实请求并发发出；任何一个失败都不影响其它。
    final venues = await SwapQuoteService.instance.fetch(
      fromType: normalizeCoinType(fromType),
      toType: normalizeCoinType(toType),
      amountRaw: raw.toString(),
      toDecimals: coinDecimals(toType),
      fromDecimals: coinDecimals(fromType),
      spotRate: (_fromUsd != null && _toUsd != null && _toUsd! > 0) ? _fromUsd! / _toUsd! : null,
    );
    final onChain = await onChainFuture;
    if (!mounted || seq != _quoteSeq) return;

    final usable = venues.where((venue) => venue.available && (venue.amountOut ?? 0) > 0).toList();
    // 链上直兑也算一个可用报价：它才是真正能在 App 里成交的那条路。
    //
    // ⚠️ 判据用 `onChain?.hops != null`（路由存在）而不是 `onChain != null`：
    // dry-run 失败时我们也会返回一个带占位 simulation 的结果，
    // 路由本身是好的，不能因此判定整条路不通。
    final hops = onChain?.hops;
    final hasRoute = hops != null && hops.isNotEmpty;
    if (usable.isEmpty && !hasRoute) {
      _markRouteFailed();
      return;
    }
    setState(() {
      _venueQuotes = venues;
      _onChain = onChain?.simulation;
      _onChainHops = onChain?.hops;
      // 模拟失败但路由还在时，用路由报价的输出量兜底，
      // 保证「确认兑换 → 输入密码 → 签名 → 上链」这条路不会被节点抖动堵死。
      _onChainFallbackOut = hasRoute ? _estimateOnChainOut(venues) : null;
      _onChainGasMist = onChain?.simulation.gasMist ?? BigInt.zero;
      // 自动建议值不再在这里写入：[_autoSlippage] 是 getter，
      // 每次读取都按这份 venues 重新推导。
      _routeError = null;
      _quotePending = false;
    });
  }

  /// 用网页提供方的报价估算链上直兑的预期到手量（最小单位）。
  ///
  /// 取「链上直兑」优先（Cetus 聚合报价与链上 PTB 走的是同一个池子），
  /// 没有就用输出量最大的那家。
  BigInt? _estimateOnChainOut(List<VenueQuote> venues) {
    for (final venue in venues) {
      if (venue.id != 'cetus' || !venue.available) continue;
      final out = venue.amountOut;
      if (out == null || out <= 0) continue;
      return BigInt.from((out * _pow10(coinDecimals(toType))).round());
    }
    VenueQuote? best;
    for (final venue in venues) {
      if (!venue.available) continue;
      if (best == null || (venue.amountOut ?? 0) > (best.amountOut ?? 0)) best = venue;
    }
    final out = best?.amountOut;
    if (out == null || out <= 0) return null;
    return BigInt.from((out * _pow10(coinDecimals(toType))).round());
  }

  static double _pow10(int decimals) {
    var value = 1.0;
    for (var i = 0; i < decimals; i++) {
      value *= 10;
    }
    return value;
  }

  /// 链上直兑的模拟报价（节点 dry-run，不花钱不上链）。
  ///
  /// 这里走的是和真正上链**完全相同**的 PTB 构造路径，所以页面显示的
  /// 到手数量就是真正成交的数量，不会出现「显示一个价、点进去另一个价」。
  ///
  /// ⚠️ **路由发现与 dry-run 必须解耦**：
  /// 节点模拟会因为余额检查、对象版本、节点负载等原因偶发失败，
  /// 但只要**池子存在 + 返佣对象存在**，链上直兑这条路就是通的。
  /// 之前这里 `if (simulation == null) return null` 把整条路掐断了，
  /// 于是用户点完「确认并继续」被弹去「选提供方」——完全跑偏。
  ///
  /// 现在：先独立解析路由，再尽力拿模拟值；模拟失败也照样返回路由，
  /// 由调用方用路由报价兜底（链上有 `coin::split` 滑点保护兜底）。
  Future<({SwapSimulation simulation, List<CetusRouteHop> hops})?> _simulateOnChain(BigInt raw) async {
    if (mounted) setState(() => _onChainPending = true);
    try {
      // ── 1. 路由（池子 + 返佣对象）—— 独立于模拟 ──
      final hops = await CetusPoolRegistry.poolsFor(
        fromType,
        toType,
        network: widget.controller.network,
      ).then((pools) async {
        if (pools.isEmpty) return null;
        // 优先用调用方指定的池子（详情页展示的那个），找不到再退到最优池。
        final preferred = widget.preferredPoolId;
        CetusPool pool = pools.first;
        if (preferred != null) {
          for (final p in pools) {
            if (p.id == preferred) {
              pool = p;
              break;
            }
          }
        }
        final partner = await CetusPoolRegistry.bestPartner(network: widget.controller.network);
        if (partner == null) return null;
        return [
          CetusRouteHop(
            pool: pool,
            partner: partner,
            a2b: _isA2B(pool, fromType),
          ),
        ];
      });
      if (hops == null) return null;

      // ── 2. dry-run 模拟（拿精确到手量与 gas）—— 失败不阻断 ──
      final simulation = await widget.controller.simulateSwap(
        fromCoinType: fromType,
        toCoinType: toType,
        amountIn: raw,
      );
      if (simulation == null) {
        // 模拟失败但路由是好的 → 用一个占位 simulation 把路由带出去，
        // 调用方会用路由报价补上到手量。
        return (
          simulation: SwapSimulation(
            amountOut: BigInt.zero,
            gasMist: BigInt.zero,
            poolId: hops.first.pool.id,
            poolLiquidity: hops.first.pool.liquidity,
          ),
          hops: hops,
        );
      }
      return (simulation: simulation, hops: hops);
    } catch (_) {
      return null;
    } finally {
      if (mounted) setState(() => _onChainPending = false);
    }
  }

  /// 池子的 A 币是不是卖出币（决定 a2b 方向）。
  static bool _isA2B(CetusPool pool, String fromCoinType) {
    String strip(String type) => type
        .toLowerCase()
        .replaceFirst(RegExp(r'^0x'), '')
        .replaceFirst(RegExp(r'^0+'), '');
    return strip(pool.coinA) == strip(fromCoinType);
  }

  void _markRouteFailed() {
    if (!mounted) return;
    setState(() {
      _venueQuotes = const [];
      _routeError = context.tr('swap.venueQuoteUnavailable');
      _quotePending = false;
      // 路由失败 → venues 清空 → getter 自动退回默认值，
      // 不会残留上一笔的旧建议值。
    });
  }

  void _retryQuote() {
    setState(() {
      _routeError = null;
      _quotePending = true;
    });
    if (pricesFailed || prices.isEmpty) _loadPrices();
    unawaited(_fetchRouteQuote());
  }

  Future<void> _pickToken({required bool isFrom}) async {
    // 旧版这里只遍历 TokenRegistry.swappable（7 个带行情 ID 的内置币），
    // 用户自定义代币根本进不来，也没有搜索 / 按合约类型添加。
    // 现在统一走 token_picker：持有币 + 内置 + 自定义 + 链上按类型添加。
    final selected = await showTokenPicker(
      context: context,
      controller: widget.controller,
      currentType: isFrom ? fromType : toType,
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (isFrom) {
        if (selected == toType) toType = fromType;
        fromType = selected;
      } else {
        if (selected == fromType) fromType = toType;
        toType = selected;
      }
      fromController.clear();
      _routeError = null;
      _quotePending = false;
    });
  }

  /// 换向：把原来「买入框」里的数字带回新的卖出框，等价于把卖出数量
  /// 原样放到买入框；只有新的卖出币确实没余额才清空。
  ///
  /// 余额读不到（overview 还没加载）时不清空——宁可让用户自己删，
  /// 也不要因为一次缓存未命中就把他刚输入的数量抹掉。
  void _swapDirection() {
    final typed = fromController.text.trim();
    final outText = _estimatedOut();
    setState(() {
      final previousFrom = fromType;
      fromType = toType;
      toType = previousFrom;
      _routeError = null;
      final available = _availableRawFor(fromType);
      final carried = (outText ?? typed).replaceAll(',', '');
      if (available != null && available == BigInt.zero) {
        fromController.clear();
      } else if (carried.isEmpty) {
        fromController.clear();
      } else {
        final fitted = _fitDecimals(carried, coinDecimals(fromType));
        fromController.text = fitted;
        fromController.selection = TextSelection.collapsed(offset: fitted.length);
      }
    });
    _scheduleRouteQuote();
    HapticFeedback.selectionClick();
  }

  /// 换币后小数位可能变少（SUI 9 位 → USDC 6 位），超出部分直接截断。
  static String _fitDecimals(String text, int decimals) {
    if (text.isEmpty) return text;
    final parts = text.split('.');
    if (parts.length < 2 || parts[1].length <= decimals) return text;
    final fraction = parts[1].substring(0, decimals);
    return fraction.isEmpty ? parts[0] : '${parts[0]}.$fraction';
  }

  /// 把用户输入解析成最小单位（Mist）整数。
  ///
  /// ⚠️ 这里原来有个真 bug：`coinDecimals('SUI')` 返回 **6**，
  /// 于是用户输入 `0.001986682`（9 位小数）会被判成「格式无效」，
  /// 按钮直接禁用 —— 用户反馈「最小额都不能输入」。
  ///
  /// 但 **SUI 本身就是 9 位小数（MIST）**！链上余额 `1986682` 就是
  /// 0.001986682 SUI。6 位精度是把 SUI 金额截断成了 0.001986，
  /// 数字对不上账。
  ///
  /// 现在：
  /// 1. SUI 用真实的 9 位精度；
  /// 2. 小数位**超过**精度时不再拒绝，而是**按精度截断**
  ///    （多输的位是用户手滑，不该让整个功能瘫痪）。
  BigInt? _parsedAmountRaw() {
    final input = _amountInput;
    if (input == null) return null;
    final decimals = _inputDecimals;
    final parts = input.split('.');
    final whole = parts[0].isEmpty ? '0' : parts[0];
    var fraction = parts.length > 1 ? parts[1] : '';
    // 超过精度：截断而不是拒绝。
    if (fraction.length > decimals) fraction = fraction.substring(0, decimals);
    fraction = fraction.padRight(decimals, '0');
    final combined = '$whole$fraction';
    final value = BigInt.tryParse(combined);
    if (value == null || value <= BigInt.zero) return null;
    return value;
  }

  /// 输入与解析使用的精度。
  ///
  /// SUI 是 9 位（MIST），不是 6 位 —— 这是链上的真实精度。
  /// 其它代币用注册表里的 decimals。
  int get _inputDecimals {
    if (normalizeCoinType(fromType) == suiCoinType) return 9;
    final declared = coinDecimals(fromType);
    return declared > 9 ? 9 : declared;
  }

  String? _parsedAmountText() {
    final raw = _parsedAmountRaw();
    if (raw == null) return null;
    return formatMist(raw.toString(), coinType: fromType, maxDecimals: _inputDecimals);
  }

  // ---------------------------------------------------------------- 交易入口

  /// 不能下单的原因（null = 可以下单）。这段文案同时用于按钮禁用与提示，
  /// 保证「按钮灰着但没人告诉用户为什么」的情况不会再出现。
  String? get _blockedReason {
    final raw = _parsedAmountRaw();
    if (raw == null) {
      if (fromController.text.trim().isEmpty) {
        return context.tr('swap.needAmount');
      }
      return context.tr('swap.amountFormatInvalid');
    }
    if (_quotePending) return context.tr('swap.fetchingBestQuote');
    // 超过可用额度（SUI 卖出时可用 = 余额 − 链上 gas 预算）时，
    // 明确告诉用户最多能换多少，而不是只把按钮灰掉。
    final usable = _usableRaw();
    if (usable != null && raw > usable) {
      return context.trArgs('swap.maxSwappable', {
        'amount': _trimAmount(usable.toDouble() / math.pow(10, _inputDecimals)),
        'symbol': _fromMeta.symbol,
      });
    }
    if (_routeError != null) return context.tr('swap.quoteFailedRetry');
    // 链上直兑有真实链上报价时，**不要求法币行情**：
    // 成交价由链上决定，美元换算只是显示层的修饰。
    // 之前这里强制要求 `_rate != null`，行情一挂整页就动不了。
    final out = _currentVenue()?.amountOut;
    if (out == null || out <= 0) return context.tr('swap.noRouteForAmount');
    if (_rate == null && !_hasOnChainRoute) {
      return pricesFailed
          ? context.tr('swap.priceUnavailableRetry')
          : context.tr('swap.noPrice');
    }
    return null;
  }

  bool get _canRetry => _routeError != null || pricesFailed;

  BigInt? _availableRawFor(String coinType) {
    final overview = widget.controller.cachedOverviewFor(
      widget.controller.address ?? '',
      widget.controller.network,
    );
    if (overview == null) return null;
    for (final balance in overview.balances) {
      if (normalizeCoinType(balance.coinType) == normalizeCoinType(coinType)) {
        return BigInt.tryParse(balance.rawBalance) ?? BigInt.zero;
      }
    }
    return BigInt.zero;
  }

  BigInt? _availableRaw() => _availableRawFor(fromType);

  /// 可用额度：SUI 卖出时预留 gas，其余币种直接取余额。
  ///
  /// 预留额来自链上真实 gas 统计（`_gasReserveMist`），
  /// 不再是那个高估 20 倍的 3 SUI 常量。
  ///
  /// 注意：这里返回的是「能拿去兑换的额度」，
  /// **不是**「能不能兑换」的开关 —— 余额不够时界面要给提示，
  /// 而不是把输入框锁死让用户什么都干不了。
  BigInt? _usableRaw() {
    final available = _availableRaw();
    if (available == null) return null;
    if (normalizeCoinType(fromType) == suiCoinType) {
      final left = available - BigInt.from(_gasReserveMist);
      return left.isNegative ? BigInt.zero : left;
    }
    return available;
  }

  /// 链上直兑的路由是否存在（池子 + 返佣对象）。
  ///
  /// 这是「能不能在 App 内签名成交」的**唯一**判据。
  /// 不用 `_onChain != null`（dry-run 结果）做判据 ——
  /// 节点模拟会偶发失败，但那不代表链上没有池子。
  bool get _hasOnChainRoute {
    final hops = _onChainHops;
    return hops != null && hops.isNotEmpty;
  }

  /// 当前余额是否**不足以支付 gas**。
  ///
  /// 用户反馈「就算 gas 不够又能怎样，提示就好了」——
  /// 所以这里只用于**提示**，绝不用于禁用输入。
  bool get _gasShortfall {
    if (normalizeCoinType(fromType) != suiCoinType) return false;
    final available = _availableRaw();
    if (available == null) return false;
    return available < BigInt.from(_gasReserveMist);
  }

  /// **真实余额**（不扣 gas）。界面要照实显示这个值。
  double get _availableAmount =>
      (_availableRaw() ?? BigInt.zero).toDouble() / math.pow(10, _inputDecimals);

  Future<void> _goSwap() async {
    final reason = _blockedReason;
    if (reason != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reason)));
      return;
    }

    // ── 链上直兑：App 内签名成交（首选）──
    //
    // 只要链上有池子 + 返佣对象，这条路就是通的：
    // 确认 → **输入密码 → 签名 → 上链**，全程不离开 App。
    //
    // ⚠️ 判断条件必须用 `_onChainHops`（路由是否存在），
    // 不能用 `_onChain != null`（dry-run 是否成功）——
    // 后者会因为节点抖动把整条路掐断，用户就被迫去跳网页了。
    if (_hasOnChainRoute) {
      await _confirmAndExecuteOnChain();
      return;
    }

    // ── 网页提供方：先选提供方，再确认 ──
    //
    // 顺序很重要：**提供方必须在确认之前定下来**。
    // 之前是「确认 → 再问一次选哪个提供方」，用户反馈
    // 「点击后让我选提供方？」——完全莫名其妙。
    // 现在改成：报价区点「提供方」行直接选，
    // 或者在这里首次进入时先弹选择，选完再走确认。
    var venue = _currentVenue();
    if (venue == null) return;
    if (venue.id == 'onchain') {
      // 理论上到不了这里（上面已处理），保险起见仍走链上路径。
      await _confirmAndExecuteOnChain();
      return;
    }

    // 用户还没手动选过提供方 → 先让他选，选完自动进入确认。
    if (_selectedProviderId == null) {
      final picked = await _pickProvider();
      if (picked == null || !mounted) return;
      venue = picked;
    }

    final confirmed = await _confirmSwap(venue);
    if (confirmed != true || !mounted) return;

    // 探活放在**确认之后、跳转之前**：网页提供方的落地页打不开时，
    // 明确告诉用户并让他换一个，而不是把人丢到一个白屏页面。
    var targetUrl = venue.url;
    final online = await _reachable(venue.probeUrl);
    if (!mounted) return;
    if (!online) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.trArgs('swap.venueOffline', {'venue': venue.name})),
        ),
      );
      final picked = await _pickProvider();
      if (picked == null || !mounted) return;
      targetUrl = picked.url;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DappWebView(controller: widget.controller, initialUrl: targetUrl)),
    );
    if (!mounted) return;
    _loadHistory(silent: true);
    _loadPrices();
  }

  /// 链上直兑：二次确认 → 输入密码 → 签名 → 上链。
  ///
  /// 这一条路不跳网页：PTB 由 App 自己构造（Cetus `cetus::swap_a2b/swap_b2a`），
  /// 滑点保护写在链上（`coin::split` 按最少到手数切，切不动就 abort）。
  ///
  /// ⚠️ 用户诉求原文：
  /// 「点击确认兑换 → 弹窗确认并继续 → 然后让我选提供方？
  ///   难道不是输入密码签名并执行交易吗？」
  ///
  /// 所以这条路的**终点必须是指纹/密码 → 签名 → 上链**，
  /// 中间不能插入任何「选提供方」的环节。
  Future<void> _confirmAndExecuteOnChain() async {
    final hops = _onChainHops;
    final raw = _parsedAmountRaw();
    if (hops == null || hops.isEmpty || raw == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('swap.noOnchainRoute'))),
        );
      }
      return;
    }

    final tone = context.tone;
    // 到手量：优先用 dry-run 的精确值；模拟失败时用路由报价的估算值。
    final outRaw = (_onChain?.amountOut != null && _onChain!.amountOut > BigInt.zero)
        ? _onChain!.amountOut
        : (_onChainFallbackOut ?? BigInt.zero);
    if (outRaw <= BigInt.zero) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('swap.noOnchainQuote'))),
        );
      }
      return;
    }
    final outText = _trimAmount(outRaw.toDouble() / math.pow(10, coinDecimals(toType)));
    // 滑点保护：min_amount_out 由链下算好传入 PTB，Move 合约 assert! 校验，
    // 不满足则整笔 abort（官方文档 docs.sui.io/develop/transaction-payment/）。
    // 统一走 SlippageConfig.minAmountOut 的 bps 整数运算：旧实现写成
    // (100 - p*100)/10000，0.5% 时算出的是报价的 0.005（≈ 零保护），
    // 而界面显示的是 0.995 —— 显示与链上参数不一致，是真实安全缺陷。
    final minRaw = SlippageConfig.minAmountOut(outRaw, _slippagePercent);
    final minText = _trimAmount(minRaw.toDouble() / math.pow(10, coinDecimals(toType)));
    final amountIn = _parsedAmountText() ?? '0';

    // gas 预估：dry-run 有值就用模拟值，否则用链上统计的估算值。
    final gasSui = _onChainGasMist > BigInt.zero
        ? _onChainGasMist.toDouble() / 1e9
        : _gasReserveMist / 1e9;

    final confirmed = await showLiquidSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: tone.surface,
      builder: (sheetContext) {
        final sheetTone = sheetContext.tone;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(sheetContext.tr('swap.confirmTitle'), style: sheetContext.text.titleLarge),
                const SizedBox(height: 4),
                Text(
                  sheetContext.tr('swap.onchainReady'),
                  style: TextStyle(fontSize: 11.5, color: sheetTone.textFaint),
                ),
                // 明确告诉用户下一步会发生什么：
                // 「输入密码 → 签名 → 链上成交」，不会跳到网页。
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.lock_outline_rounded, size: 13, color: sheetTone.accent),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        sheetContext.tr('swap.signInAppHint'),
                        style: TextStyle(
                          fontSize: 11,
                          color: sheetTone.accent,
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                  decoration: BoxDecoration(
                    color: sheetTone.surfaceAlt,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Column(
                    children: [
                      _kv(
                        sheetContext.tr('swap.payAmount'),
                        '$amountIn ${_fromMeta.symbol}',
                      ),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(
                        sheetContext.tr('swap.receiveAmount'),
                        '$outText ${_toMeta.symbol}',
                        strong: true,
                      ),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(sheetContext.tr('swap.minReceive'), '$minText ${_toMeta.symbol}'),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(
                        sheetContext.tr('swap.slippage'),
                        '${_slippagePercent.toStringAsFixed(2)}%',
                      ),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(
                        sheetContext.tr('swap.gas'),
                        // gas 显示：dry-run 成功时用模拟值，失败时用链上统计估值。
                        '≈ ${(gasSui).toStringAsFixed(4)} SUI',
                      ),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(
                        sheetContext.tr('swap.onchainPool'),
                        shortAddress(hops.first.pool.id, head: 8, tail: 6),
                        mono: true,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => Navigator.pop(sheetContext, true),
                  style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 54)),
                  child: Text(sheetContext.tr('swap.confirmContinue')),
                ),
                const SizedBox(height: 4),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetContext, false),
                    child: Text(sheetContext.tr('common.cancel')),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (confirmed != true || !mounted) return;

    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: context.tr('send.passwordHint'),
      subtitle: context.tr('kb.subtitle'),
      confirmLabel: context.tr('send.confirmSign'),
    );
    if (password == null || password.isEmpty || !mounted) return;

    setState(() {
      _submitting = true;
      _submitError = null;
    });
    try {
      final digest = await widget.controller.executeSwap(
        fromCoinType: fromType,
        toCoinType: toType,
        amountIn: raw,
        minAmountOut: minRaw,
        hops: hops,
        password: password,
        // 按链上真实同类型交易估算的 gas 预算（见 GasEstimator）。
        gasBudget: BigInt.from(_gasReserveMist),
        // 手动档优先费 tip（SUI）：默认 0，>0 时由 controller 换算成
        // gas_price 真实写进 tx.setGasPrice（见 core/priority_fee.dart）。
        tipSui: _config.effectiveTipSui,
      );
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      _refreshBalances();
      _loadHistory(silent: true);
      _scheduleRouteQuote();
      _showOnChainSuccess(digest);
    } catch (error) {
      if (!mounted) return;
      setState(() => _submitError = error.toString());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('swap.onchainFailed'))),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// 链上兑换成功：给出交易摘要，可直接跳到交易详情。
  void _showOnChainSuccess(String digest) {
    final tone = context.tone;
    showLiquidSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: tone.surface,
      builder: (sheetContext) {
        final sheetTone = sheetContext.tone;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: sheetTone.success, size: AppControl.iconMd),
                    const SizedBox(width: AppSpace.tight),
                    Text(sheetContext.tr('swap.onchainSuccess'), style: sheetContext.text.titleLarge),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: sheetTone.surfaceAlt,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text(digest, style: sheetContext.mono(11.5, color: sheetTone.textSoft)),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => DetailScreen(
                          controller: widget.controller,
                          kind: DetailKind.transaction,
                          value: digest,
                        ),
                      ),
                    );
                  },
                  style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 54)),
                  child: Text(sheetContext.tr('swap.viewTx')),
                ),
                const SizedBox(height: 4),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: Text(sheetContext.tr('common.close')),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 兑换成功后刷新余额缓存（钱包页与兑换页共用同一份 overview 缓存）。
  Future<void> _refreshBalances() async {
    final address = widget.controller.address;
    if (address == null) return;
    try {
      final overview = await SuiApi.instance.walletOverview(address, network: widget.controller.network);
      await widget.controller.cacheOverview(address, overview, net: widget.controller.network);
    } catch (_) {
      // 余额刷新失败不打断流程，用户下拉刷新即可。
    }
  }

  /// 二次确认：付出 / 得到（含最少得到）/ 滑点 / 网络费 / 路由。
  Future<bool?> _confirmSwap(_ProviderQuote venue) {
    final tone = context.tone;
    final amountIn = _parsedAmountText() ?? '0';
    final out = venue.amountOut ?? 0;
    final outText = _formatOut(out);
    final minText = _trimAmount(out * (1 - _slippagePercent / 100));
    final fiatIn = (double.tryParse(_amountInput ?? '') ?? 0) * (_fromUsd ?? 0);
    final fiatOut = out * (_toUsd ?? 0);
    final path = venue.pathOf(_fromMeta.symbol, _toMeta.symbol);

    return showLiquidSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: tone.surface,
      builder: (sheetContext) {
        final sheetTone = sheetContext.tone;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(sheetContext.tr('swap.confirmTitle'), style: sheetContext.text.titleLarge),
                const SizedBox(height: 4),
                Text(
                  sheetContext.tr('swap.confirmHint'),
                  style: TextStyle(fontSize: 11.5, color: sheetTone.textFaint),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
                  decoration: BoxDecoration(
                    color: sheetTone.surfaceAlt,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Column(
                    children: [
                      _kv(
                        sheetContext.tr('swap.payAmount'),
                        '$amountIn ${_fromMeta.symbol}',
                        sub: '≈ ${Money.format(fiatIn)}',
                      ),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(
                        sheetContext.tr('swap.receiveAmount'),
                        '$outText ${_toMeta.symbol}',
                        sub: '≈ ${Money.format(fiatOut)}',
                        strong: true,
                      ),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(sheetContext.tr('swap.minReceive'), '$minText ${_toMeta.symbol}'),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(
                        sheetContext.tr('swap.slippage'),
                        '${_slippagePercent.toStringAsFixed(2)}%',
                      ),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(
                        sheetContext.tr('swap.gas'),
                        venue.feeText,
                        sub: venue.feeUsdText(_suiUsd),
                      ),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(sheetContext.tr('swap.routeLabel'), path, mono: true),
                      Divider(height: 1, color: sheetTone.line),
                      _kv(sheetContext.tr('swap.providerLabel'), venue.name),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  sheetContext.tr('swap.disclaimer'),
                  style: TextStyle(fontSize: 11, height: 1.5, color: sheetTone.textFaint),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => Navigator.pop(sheetContext, true),
                  style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 54)),
                  child: Text(sheetContext.tr('swap.confirmContinue')),
                ),
                const SizedBox(height: 4),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetContext, false),
                    child: Text(sheetContext.tr('common.cancel')),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 打开前仍然先探活——7K 在部分网络下直接 503，不探活的话点「确认」
  /// 只会得到一张白屏。
  ///
  /// 返回**选中的提供方**（不是 URL）：调用方可能需要它的名字 / 报价，
  /// 而且选完之后要接着走确认流程。
  Future<_ProviderQuote?> _pickProvider() async {
    final quotes = _providerQuotes();
    if (quotes.isEmpty) return null;
    final current = _currentVenue();
    final picked = await showLiquidSheet<_ProviderQuote>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: context.tone.surface,
      builder: (sheetContext) {
        final tone = sheetContext.tone;
        return SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    sheetContext.tr('swap.selectProvider'),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    sheetContext.tr('swap.providerSortHint'),
                    style: TextStyle(fontSize: 11.5, color: tone.textFaint),
                  ),
                  const SizedBox(height: 14),
                  for (var i = 0; i < quotes.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _providerTile(
                        sheetContext,
                        quotes[i],
                        quotes[i].id == current?.id,
                        best: quotes[i].available && i == 0,
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    sheetContext.tr('swap.disclaimerCheck'),
                    style: TextStyle(fontSize: 11, height: 1.5, color: tone.textFaint),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (picked == null || !mounted) return null;
    setState(() => _selectedProviderId = picked.id);
    return picked;
  }

  /// [online] 为 null 表示探活还没回来，先按可用展示、右侧标「检测中」。
  Widget _providerTile(
    BuildContext context,
    _ProviderQuote quote,
    bool selected, {
    bool best = false,
  }) {
    final tone = context.tone;
    final offline = !quote.available;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: offline ? null : () => Navigator.pop(context, quote),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        decoration: BoxDecoration(
          color: tone.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: selected ? tone.accent.withValues(alpha: 0.55) : tone.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          quote.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: offline ? tone.textFaint : tone.text,
                          ),
                        ),
                      ),
                      if (quote.kind.isNotEmpty) ...[
                        const SizedBox(width: AppSpace.micro),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: tone.surfaceAlt,
                            borderRadius: BorderRadius.circular(AppRadius.chip),
                          ),
                          child: Text(
                            quote.kind,
                            style: AppType.badge.copyWith(fontSize: 9, color: tone.textFaint),
                          ),
                        ),
                      ],
                      if (best && !offline) ...[
                        const SizedBox(width: AppSpace.micro),
                        _tag(context, context.tr('swap.bestTag')),
                      ],
                      if (selected && !offline) ...[
                        const SizedBox(width: AppSpace.hair),
                        Icon(Icons.check_circle_rounded, size: AppControl.iconSm, color: tone.accent),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpace.hair),
                  Text(
                    quote.pathOf(_fromMeta.symbol, _toMeta.symbol),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.mono(10.5, color: tone.textFaint),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    offline
                        ? (quote.note.isEmpty
                            ? context.tr('swap.noQuoteThisTime')
                            : quote.note)
                        : context.trArgs('swap.impactFeeEta', {
                            'impact': _impactText(quote.priceImpact),
                            'fee': quote.feeText,
                            'eta': quote.eta,
                          }),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.micro.copyWith(color: offline ? tone.warning : tone.textFaint),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FlowingText(
                  _formatOut(quote.amountOut),
                  alignment: Alignment.centerRight,
                  style: context.money(13.5, color: offline ? tone.textFaint : tone.text),
                ),
                const SizedBox(height: 2),
                Text(_toMeta.symbol, style: AppType.micro.copyWith(color: tone.textFaint)),
                if (offline) ...[
                  const SizedBox(height: AppSpace.hair),
                  Text(
                    context.tr('swap.unavailable'),
                    style: AppType.badge.copyWith(color: tone.warning),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 3.5 秒内能拿到 <500 的响应就算可达；超时/连接失败视为不可用。
  Future<bool> _reachable(String url) async {
    final client = http.Client();
    try {
      final response = await client.get(Uri.parse(url)).timeout(const Duration(milliseconds: 3500));
      return response.statusCode < 500;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  /// 提供方列表：直接来自真实报价结果，不再造数。
  ///
  /// 之前这里把 Cetus 的输出量乘 1.0015 / 0.9985 当成三家不同提供方，
  /// 数字是假的，用户点进去才发现跳的是别人的网页、而且多半打不开。
  List<_ProviderQuote> _providerQuotes() {
    final fromSymbol = _fromMeta.symbol;
    final toSymbol = _toMeta.symbol;
    final amountIn = double.tryParse(_amountInput ?? '') ?? 0;
    final spotRate = (_fromUsd != null && _toUsd != null && _toUsd! > 0) ? _fromUsd! / _toUsd! : null;
    final spotOut = spotRate == null ? null : amountIn * spotRate;
    // Sui 官方 gas = computation×reference price + storage×storage price，
    // 没有 priority fee。§一.10 / §一.11：删除优先费设置与固定 0.001 SUI 叠加，
    // 网络费只取链上干跑实测 / 提供方真实返回 / gas 估算器，不编造加成。
    final slippage = _slippagePercent.toStringAsFixed(2);
    final rawAmount = _amountInput ?? '0';

    double? impactOf(double? out) {
      if (out == null || spotOut == null || spotOut <= 0) return null;
      final impact = (1 - out / spotOut) * 100;
      return impact.isFinite ? impact.clamp(0.0, 100.0).toDouble() : null;
    }

    final quotes = <_ProviderQuote>[];

    // 链上直兑排第一：它是唯一能在 App 里真正成交的路径，不用跳网页。
    //
    // ⚠️ 判据用 `_hasOnChainRoute`（路由存在）而不是 `_onChain != null`：
    // dry-run 失败时链上照样能成交（滑点保护兜底），
    // 不能因为模拟失败就把这条最靠谱的路径从列表里抹掉。
    final onChain = _onChain;
    if (_hasOnChainRoute) {
      final outRaw = (onChain != null && onChain.amountOut > BigInt.zero)
          ? onChain.amountOut
          : (_onChainFallbackOut ?? BigInt.zero);
      final out = outRaw.toDouble() / math.pow(10, coinDecimals(toType));
      final gasSui = _onChainGasMist > BigInt.zero
          ? _onChainGasMist.toDouble() / 1e9
          : _gasReserveMist / 1e9;
      quotes.add(_ProviderQuote(
        id: 'onchain',
        name: context.tr('swap.onchainVenue'),
        kind: context.tr('swap.onchain'),
        url: '',
        probeUrl: '',
        amountOut: out,
        priceImpact: impactOf(out),
        feeSui: gasSui,
        hops: const ['CETUS'],
        available: true,
        note: context.tr('swap.onchainReady'),
      ));
    }

    quotes.addAll(_venueQuotes.map((venue) {
      return _ProviderQuote(
        id: venue.id,
        name: venue.name,
        kind: venue.kind,
        url: _venueUrl(venue, fromSymbol, toSymbol, rawAmount, slippage),
        // ⚠️ probeUrl 之前是空字符串 —— `_reachable('')` 必然抛异常返回 false，
        // 于是「确认兑换」后**永远**会二次弹出「选择提供方」。
        // 用户反馈「点击后让我选提供方？」就是这个 bug。
        // 现在给每家真实落地页，探活才有意义。
        probeUrl: _venueProbeUrl(venue.id),
        amountOut: venue.amountOut,
        priceImpact: venue.priceImpact ?? impactOf(venue.amountOut),
        // 提供方没给网络费时，用链上 gas 估算器（干跑实测 > 链上统计 > 安全下限），
        // 不再叠加固定 0.001/0.002 SUI，也不加优先费。
        feeSui: venue.feeSui ?? _gasReserveMist / 1e9,
        hops: venue.hops,
        available: venue.available,
        note: venue.note,
      );
    }));
    return quotes;
  }

  /// 网页提供方的探活地址（落地页首页，不带参数）。
  static String _venueProbeUrl(String id) {
    switch (id) {
      case 'aftermath':
        return 'https://app.aftermath.finance';
      case 'flowx':
        return 'https://flowx.finance';
      case 'deepbook':
        return 'https://deepbook.tech';
      case 'cetus':
      default:
        return 'https://app.cetus.zone';
    }
  }

  /// 提供方的落地页。带上币对与金额，省得用户再点一次选币。
  String _venueUrl(VenueQuote venue, String from, String to, String amount, String slippage) {
    final query = 'from=${Uri.encodeComponent(from)}'
        '&to=${Uri.encodeComponent(to)}'
        '&amount=${Uri.encodeComponent(amount)}'
        '&slippage=${Uri.encodeComponent(slippage)}';
    switch (venue.id) {
      case 'cetus':
        return 'https://app.cetus.zone/swap?$query';
      case 'aftermath':
        return 'https://app.aftermath.finance/Trade?$query';
      case 'flowx':
        return 'https://flowx.finance/swap?$query';
      case 'deepbook':
        return 'https://deepbook.tech/?$query';
      default:
        return 'https://app.cetus.zone/swap?$query';
    }
  }

  /// 用户手动选过就用手动那条，否则取输出量最大的一条（报价会随数量变化）。
  _ProviderQuote? _currentVenue() {
    final quotes = _providerQuotes();
    if (quotes.isEmpty) return null;
    final id = _selectedProviderId;
    if (id != null) {
      for (final quote in quotes) {
        if (quote.id == id) return quote;
      }
    }
    return quotes.first;
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      resizeToAvoidBottomInset: true,
      body: AppBackground(
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () async {
              await Future.wait([_loadPrices(), _loadHistory(silent: true)]);
            },
            color: context.tone.accent,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(AppSpace.page, 14, AppSpace.page, 150),
              children: [
                // 这个页面既是底部 tab（不显示返回），也会被「代币详情 / 打狗详情」
                // push 出来。被 push 时如果没有返回键，用户只能靠系统手势 ——
                // 手指够不到左上角的机型上就是**进得去出不来**。
                if (Navigator.of(context).canPop())
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Pressable(
                        onTap: () => Navigator.of(context).maybePop(),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        child: Container(
                          width: 38,
                          height: 38,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: context.tone.surfaceAlt,
                            shape: BoxShape.circle,
                            border: Border.all(color: context.tone.border),
                          ),
                          child: Icon(Icons.arrow_back_rounded, size: 19, color: context.tone.text),
                        ),
                      ),
                    ),
                  ),
                stagger(
                  0,
                  PageIntro(
                    title: context.tr('swap.title'),
                    subtitle: context.tr('swap.subtitle'),
                  ),
                ),
                const SizedBox(height: 16),
                // 每块错开 ~34ms 上浮淡入：首屏读起来是「一叠卡片依次落下」，
                // 而不是整页一起「啪」地出现。只播一次，滚动不重播。
                stagger(1, _swapCard(), offset: 18),
                const SizedBox(height: 12),
                // §一.9 滑点/网络费摘要移到报价上方；两行都是无卡片纯行，
                // 像 OKX 一样紧挨着、共用页面级左右留白。
                stagger(2, _slippagePanel(), offset: 10),
                const SizedBox(height: 4),
                stagger(3, _quotePanel(), offset: 10),
                const SizedBox(height: 14),
                // §一.7 兑换按钮在滑点设置下方，不遮挡任何设置项。
                stagger(4, _actionButton(), offset: 8),
                _blockHint(),
                const SizedBox(height: 24),
                ..._historySection(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _swapCard() => GlassCard(
        elevated: true,
        radius: AppRadius.md,
        padding: const EdgeInsets.fromLTRB(AppSpace.inset, 14, AppSpace.inset, 14),
        child: Column(
          children: [
            _amountRow(isFrom: true),
            // ── gas 余额提示 ──
            //
            // 用户反馈「就算 gas 不够又能怎样，提示就好了，
            // 无法兑换 gas 不够，请确保钱包留有多少多少」。
            //
            // 所以这里**只是提示**，不禁用输入框、不清空用户已填的金额。
            if (_gasShortfall) ...[
              const SizedBox(height: 6),
              _gasShortfallHint(),
            ],
            _flipButton(),
            _amountRow(isFrom: false),
          ],
        ),
      );

  /// 中间的换向按钮：两侧细线 + 正中圆形按钮，垂直居中对齐。
  Widget _flipButton() => SizedBox(
        height: 44,
        child: Row(
          children: [
            Expanded(child: Container(height: 1, color: context.tone.border)),
            const SizedBox(width: 10),
            Pressable(
              onTap: _swapDirection,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: context.tone.surfaceAlt,
                  shape: BoxShape.circle,
                  border: Border.all(color: context.tone.border),
                ),
                child: Icon(Icons.swap_vert_rounded, color: context.tone.text, size: AppControl.iconMd),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: Container(height: 1, color: context.tone.border)),
          ],
        ),
      );

  /// 单行金额：左侧代币选择器 + 右侧大号数字。两行结构完全一致。
  Widget _amountRow({required bool isFrom}) {
    final tone = context.tone;
    final meta = isFrom ? _fromMeta : _toMeta;
    final amountText = isFrom ? fromController.text.trim() : (_estimatedOut() ?? '');
    final unitUsd = isFrom ? _fromUsd : _toUsd;
    final parsed = double.tryParse(amountText.replaceAll(',', '')) ?? 0;
    final muted = parsed <= 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              isFrom ? context.tr('swap.sellSide') : context.tr('swap.buySide'),
              style: AppType.micro.copyWith(color: tone.textFaint, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            Text(
              isFrom
                  ? context.tr('swap.availableBalance')
                  : context.tr('swap.estimatedFromBest'),
              style: AppType.micro.copyWith(color: tone.textFaint),
            ),
          ],
        ),
        SizedBox(
          height: _amountRowHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _tokenSelector(
                meta,
                coinType: isFrom ? fromType : toType,
                onTap: () => _pickToken(isFrom: isFrom),
              ),
              const SizedBox(width: AppSpace.tight),
              Expanded(
                child: isFrom
                    ? TextField(
                        controller: fromController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textAlign: TextAlign.right,
                        textAlignVertical: TextAlignVertical.center,
                        style: context.money(42),
                        cursorColor: tone.accent,
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                        decoration: InputDecoration(
                          isCollapsed: true,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          hintText: '0.0',
                          hintStyle: context.money(42, color: tone.textFaint),
                          contentPadding: EdgeInsets.zero,
                        ),
                        onChanged: (_) {
                          setState(() {});
                          _scheduleRouteQuote();
                        },
                      )
                    : Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            muted ? '0.0' : amountText,
                            maxLines: 1,
                            softWrap: false,
                            style: context.money(42, color: muted ? tone.textFaint : tone.text),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 34,
          child: Row(
            children: [
              Text(
                '≈ ${Money.format(muted ? 0 : parsed * (unitUsd ?? 0))}',
                style: context.figure(11, weight: FontWeight.w600, color: tone.textFaint),
              ),
              const Spacer(),
              if (isFrom) ...[
                // 显示**真实余额**，不是扣掉 gas 之后的可用额度。
                //
                // 用户反馈「我的余额明明有 0.001986682，结果兑换页面只显示 0.00」——
                // 之前这里显示的是 `_usableAmount`（余额 − 固定 3 SUI gas 预留），
                // 小额用户直接看到 0.00，以为自己没余额。
                //
                // 现在：余额照实显示；能不能兑换交给下面的提示条说清楚。
                Flexible(
                  child: Text(
                    '${_trimAmount(_availableAmount)} ${meta.symbol}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: context.figure(
                      11,
                      color: _gasShortfall ? tone.warning : tone.textFaint,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpace.tight),
                Pressable(
                  onTap: () {
                    final usable = _usableRaw();
                    if (usable == null || usable == BigInt.zero) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(context.tr('swap.noBalanceToSwap'))),
                      );
                      return;
                    }
                    setState(() {
                      fromController.text = _trimAmount(usable.toDouble() / math.pow(10, _inputDecimals));
                      fromController.selection = TextSelection.collapsed(offset: fromController.text.length);
                    });
                    _scheduleRouteQuote();
                  },
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 30),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.tight),
                    decoration: BoxDecoration(
                      color: tone.accent.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AppRadius.xs),
                    ),
                    child: Text('MAX', style: AppType.badge.copyWith(color: tone.accent)),
                  ),
                ),
              ] else
                Flexible(
                  child: Text(
                    '1 ${_fromMeta.symbol} ≈ ${_rate == null ? '—' : _trimAmount(_rate!)} ${_toMeta.symbol}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: context.figure(11, color: tone.textFaint),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 代币选择器：图标 + 符号 + 下拉箭头，纯文字排版，没有描边/胶囊底。
  ///
  /// ⚠️ `coinType` 必须由调用方按方向传入（买/卖各一个），**不能**在这里
  /// 读 `fromType`：`TokenAvatar` 会拿 coinType 回查注册表覆盖 symbol 与图标，
  /// 传错就等于把买入币画成卖出币。之前正是写死成 `fromType`，
  /// 结果两行永远同一个 logo（用户："卡 bug 了"）。
  Widget _tokenSelector(TokenMeta meta, {required String coinType, required VoidCallback onTap}) => Pressable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TokenAvatar(symbol: meta.symbol, iconUrl: meta.iconUrl, coinType: coinType, size: 30),
              const SizedBox(width: AppSpace.tight),
              Text(meta.symbol, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(width: 2),
              Icon(Icons.keyboard_arrow_down_rounded, color: context.tone.textSoft, size: AppControl.iconMd),
            ],
          ),
        ),
      );

  String? _estimatedOut() {
    final out = _currentVenue()?.amountOut;
    if (out == null || out <= 0) return null;
    final decimals = coinDecimals(toType);
    return _trimAmount(out, precision: decimals > 9 ? 9 : decimals);
  }

  static String _formatOut(double? value) {
    if (value == null || value <= 0) return '—';
    return _trimAmount(value, precision: 6);
  }

  static String _impactText(double? impact) => impact == null ? '—' : '${impact.toStringAsFixed(2)}%';

  static String _trimAmount(double value, {int precision = 6}) {
    if (value <= 0) return '0.0';
    if (value < 0.000001) return value.toStringAsExponential(2);
    final text = value.toStringAsFixed(precision);
    return text.contains('.') ? text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '') : text;
  }

  // ---------------------------------------------------------------- 报价区

  /// 报价卡：金额用「小标题 + 大数字」，明细行共用一套对齐网格。
  Widget _quotePanel() {
    final tone = context.tone;
    final venue = _currentVenue();
    final out = venue?.amountOut;
    final outText = _formatOut(out);
    final outFiat = (out ?? 0) * (_toUsd ?? 0);
    final minOut = out == null ? null : out * (1 - _slippagePercent / 100);
    final rate = _rate;

    if (pricesLoading && prices.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: tone.accent)),
            const SizedBox(width: 10),
            Text(context.tr('swap.fetchingQuote'), style: AppType.body.copyWith(color: tone.textSoft)),
          ],
        ),
      );
    }

    // OKX 式：滑点行与汇率行都是无卡片纯行，与兑换卡外边缘、下方按钮、
    // 历史区块共用同一个页面级左右留白（AppSpace.page），不再各自内缩 16dp。
    // 这就是「折叠的那个没和下面对齐」的根因：旧版两行各包一张 GlassCard。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
          // §一.8 折叠态摘要：只显示 `1 A ≈ x B` + 更多，点整行展开明细。
          InkWell(
            onTap: () => setState(() => _receiveExpanded = !_receiveExpanded),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppControl.tapTarget),
              child: Row(
                children: [
                  Expanded(
                    // 报价刷新时汇率是「同一个位置换个数」，直接替换读起来像
                    // 界面在抽搐；推一下才有「数值在动」的感觉。
                    child: rate == null
                        ? FlowingText(
                            context.tr('swap.enterAmountToSee'),
                            style: context.figure(13,
                                weight: FontWeight.w700, color: tone.text),
                          )
                        : FlowingText(
                            // key 用线性值：同一个数不会因为记法不同而重播动画。
                            rate.toStringAsExponential(6),
                            style: context.figure(13,
                                weight: FontWeight.w700, color: tone.text),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('1 ${_fromMeta.symbol} ≈ ',
                                    style: context.figure(13,
                                        weight: FontWeight.w700,
                                        color: tone.text)),
                                Flexible(
                                  child: PriceText(
                                    rate,
                                    style: context.figure(13,
                                        weight: FontWeight.w700,
                                        color: tone.text),
                                    digits: 4,
                                    suffix: ' ${_toMeta.symbol}',
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                  if (_quotePending || _onChainPending)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: tone.textFaint)),
                    ),
                  Text(
                    _receiveExpanded
                        ? context.tr('swap.expectedLess')
                        : context.tr('swap.expectedMore'),
                    style: AppType.micro.copyWith(color: tone.accent, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 2),
                  AnimatedRotation(
                    turns: _receiveExpanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(Icons.expand_more_rounded, size: 18, color: tone.accent),
                  ),
                ],
              ),
            ),
          ),
          if (_receiveExpanded) ...[
          const Divider(height: 1),
          Row(
            children: [
              Text(
                context.tr('swap.expectedReceive'),
                style: AppType.micro.copyWith(color: tone.textFaint, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              if (out != null && out > 0 && _selectedProviderId == null)
                _tag(context, context.tr('swap.bestPrice')),
            ],
          ),
          const SizedBox(height: AppSpace.micro),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: outText, style: context.money(34, color: out == null ? tone.textFaint : tone.text)),
                TextSpan(
                  text: '  ${_toMeta.symbol}',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: tone.textSoft),
                ),
              ]),
              maxLines: 1,
            ),
          ),
          const SizedBox(height: AppSpace.hair),
          Text(
            out == null
                ? context.tr('swap.enterAmountToSee')
                : '≈ ${Money.format(outFiat)}',
            style: AppType.body.copyWith(color: tone.textFaint),
          ),
          const SizedBox(height: 10),
          const Divider(height: 1),
          if (_routeError != null)
            _quoteRow(
              context.tr('swap.quoteStatus'),
              Text(
                context.tr('swap.quoteFailed'),
                style: AppType.body.copyWith(color: tone.danger, fontWeight: FontWeight.w700),
              ),
              trailing: null,
            ),
          _quoteRow(
            context.tr('swap.minReceive'),
            _moneyValue(minOut == null ? '—' : '${_trimAmount(minOut)} ${_toMeta.symbol}'),
          ),
          _quoteRow(
            context.tr('swap.rate'),
            Text(
              rate == null ? '—' : '1 ${_fromMeta.symbol} ≈ ${_trimAmount(rate)} ${_toMeta.symbol}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.figure(12, weight: FontWeight.w600, color: tone.textSoft),
            ),
          ),
          _quoteRow(
            context.tr('swap.priceImpact'),
            Text(
              _impactText(venue?.priceImpact),
              style: context.figure(12, color: tone.textSoft),
            ),
          ),
          _quoteRow(
            context.tr('swap.slippage'),
            Text(
              '${_config.modeLabel()} ${_slippagePercent.toStringAsFixed(2)}%',
              style: context.figure(12, color: tone.textSoft),
            ),
          ),
          // Gas：**这笔交易真实需要的 gas 预算**（按参考价提交，不额外加 tip）。
          //
          // 用户诉求「gas 预算怎么算的，不能给个估值，根据链上来？」
          //
          // 三个来源，按准确度排序：
          // 1. **干跑实测**：节点模拟出来的就是这笔交易真实的净消耗 —— 最准；
          // 2. **链上统计**：扫同类型交易的 net p90；
          // 3. **实测兜底**：扫链失败时的安全下限。
          _quoteRow(
            context.tr('swap.gas'),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  venue == null ? '—' : venue.feeText,
                  style: context.figure(12, color: tone.textSoft),
                ),
                if (_gasBudgetNote != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    _gasBudgetNote!,
                    maxLines: 2,
                    textAlign: TextAlign.right,
                    style: context.figure(10.5, color: tone.textFaint, height: 1.3),
                  ),
                ],
              ],
            ),
          ),
          _quoteRow(
            context.tr('swap.tradePath'),
            Text(
              venue == null ? '—' : venue.pathOf(_fromMeta.symbol, _toMeta.symbol),
              maxLines: 2,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: context.mono(11.5, color: tone.textSoft, height: 1.35),
            ),
          ),
          _quoteRow(
            context.tr('swap.providerLabel'),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    venue?.name ?? '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: tone.text),
                  ),
                ),
              ],
            ),
            trailing: Icon(Icons.chevron_right_rounded, size: AppControl.iconSm, color: tone.textFaint),
            onTap: () => _pickProvider(),
          ),
        ], // if (_receiveExpanded)
      ],
    );
  }

  Widget _moneyValue(String text) => Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.money(13.5),
      );

  Widget _tag(BuildContext context, String label) {
    final tone = context.tone;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.micro, vertical: 2),
      decoration: BoxDecoration(
        color: tone.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      child: Text(label, style: AppType.badge.copyWith(color: tone.accent)),
    );
  }

  /// 统一明细行：标签列定宽、数值列右对齐、右侧固定留出 chevron 槽位，
  /// 所以每一行的数值右边界完全重合，不会出现「东一个西一个」。
  Widget _quoteRow(String label, Widget value, {Widget? trailing, VoidCallback? onTap}) {
    final tone = context.tone;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          SizedBox(
            width: _quoteLabelWidth,
            child: Text(label, style: AppType.caption.copyWith(color: tone.textFaint)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Align(alignment: Alignment.centerRight, child: value)),
          SizedBox(
            width: _quoteTrailing,
            child: Align(alignment: Alignment.centerRight, child: trailing),
          ),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: ConstrainedBox(constraints: const BoxConstraints(minHeight: AppControl.tapTarget), child: row),
    );
  }

  // ---------------------------------------------------------------- 滑点设置

  /// 统一滑点设置（兑换页 / 打狗页 / 发射配置页共用 [SlippageSettings]）。
  ///
  /// 兑换页用 `flat: true`：OKX 式一行摘要
  /// `手动  ⚙0.5%      ⚡0 SUI  ⌄`，无卡片、与下方汇率行左右对齐，
  /// 点整行**在本页内**展开（不跳第二页）。
  /// 收起态最右侧是**优先费**（用户指定），网络费只在展开态显示。
  Widget _slippagePanel() {
    final venue = _currentVenue();
    final baseFeeSui = venue?.feeSui ?? _gasReserveMist / 1e9;
    final tipSui = _config.effectiveTipSui;
    return SlippageSettings(
      config: _config,
      onChanged: _applyConfig,
      autoPercent: _autoSlippage,
      autoFloorPercent: 0.5,
      autoCeilingPercent: 20,
      flat: true,
      // tip=0 时传 null，让组件显示 `0 SUI` 而不是 `<$0.01`（0 不是"小费"）。
      feeFiatText:
          tipSui <= 0 ? null : PriorityFee.fiatText(tipSui, _suiUsd),
      // 网络费不含 tip，展开态单独给出，避免和优先费混为一谈。
      networkFeeText: '${baseFeeSui.toStringAsFixed(4)} SUI',
    );
  }

  /// gas 余额不足的提示条。
  ///
  /// 明确告诉用户：差多少、需要留多少 SUI 付 gas。
  /// **不禁用任何东西** —— 用户可以继续改数字、换币种、看报价。
  Widget _gasShortfallHint() {
    final tone = context.tone;
    final available = _availableRaw() ?? BigInt.zero;
    final need = BigInt.from(_gasReserveMist);
    final missing = need - available;
    final decimals = _inputDecimals;
    final missingText = _trimAmount(missing.toDouble() / math.pow(10, decimals));
    final needText = _trimAmount(need.toDouble() / math.pow(10, decimals));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: tone.warning.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: tone.warning.withValues(alpha: 0.30)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 15, color: tone.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.trArgs('swap.gasShortfallHint', {
                'missing': '$missingText ${_fromMeta.symbol}',
                'need': '$needText ${_fromMeta.symbol}',
              }),
              style: AppType.micro.copyWith(color: tone.textSoft, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 主按钮

  Widget _actionButton() {
    final reason = _blockedReason;
    final busy = _submitting || _quotePending;
    return FilledButton.icon(
      onPressed: reason == null && !_submitting ? _goSwap : null,
      icon: busy
          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.swap_horiz_rounded, size: AppControl.iconMd),
      label: Text(
        _submitting
            ? context.tr('swap.onchainSubmitting')
            : _quotePending
                ? context.tr('swap.fetchingQuote')
                // 有链上路由 → 「链上直接成交」；只有网页报价 → 「确认兑换」。
                //
                // ⚠️ 判据用 `_hasOnChainRoute`（路由是否存在）而不是
                // `_onChain != null`（dry-run 是否成功）：
                // 后者会因为节点抖动把「链上直兑」按钮变成「确认兑换」，
                // 用户点进去才发现要跳网页。
                : _hasOnChainRoute
                    ? context.tr('swap.onchainConfirm')
                    : context.tr('swap.confirm'),
      ),
      style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, AppControl.button)),
    );
  }

  /// 按钮禁用时一定要说清楚原因，否则用户只会觉得「点了没反应」。
  Widget _blockHint() {
    if (_submitError != null) {
      final tone = context.tone;
      return Padding(
        padding: const EdgeInsets.only(top: AppSpace.tight),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, size: AppControl.iconSm, color: tone.danger),
            const SizedBox(width: AppSpace.micro),
            Expanded(
              child: Text(_submitError!, style: AppType.body.copyWith(color: tone.danger)),
            ),
          ],
        ),
      );
    }
    final reason = _blockedReason;
    if (reason == null) return const SizedBox.shrink();
    final tone = context.tone;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.tight),
      child: Row(
        children: [
          Icon(_canRetry ? Icons.cloud_off_rounded : Icons.info_outline_rounded, size: AppControl.iconSm, color: tone.textFaint),
          const SizedBox(width: AppSpace.micro),
          Expanded(
            child: Text(reason, style: AppType.body.copyWith(color: tone.textSoft)),
          ),
          if (_canRetry)
            TextButton(
              onPressed: _retryQuote,
              style: TextButton.styleFrom(
                minimumSize: const Size(52, AppControl.tapTarget),
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.tight),
              ),
              child: Text(context.tr('common.retry')),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 交易记录

  List<Widget> _historySection() {
    if (historyLoading && recent.isEmpty) {
      return [const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Center(child: CircularProgressIndicator()))];
    }
    return [
      Row(
        children: [
          SectionTitle(context.tr('swap.recent')),
          const Spacer(),
          Pressable(
            onTap: () => _loadHistory(silent: true),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: const SizedBox(
              width: AppControl.tapTarget,
              height: AppControl.tapTarget,
              child: Icon(Icons.refresh_rounded, size: AppControl.iconMd),
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpace.micro),
      if (historyError != null && recent.isEmpty)
        GlassCard(
          radius: AppRadius.md,
          child: Row(
            children: [
              Icon(Icons.cloud_off_rounded, size: AppControl.iconSm, color: context.tone.danger),
              const SizedBox(width: AppSpace.tight),
              Expanded(
                child: Text(
                  context.tr('activity.loadFailed'),
                  style: AppType.body.copyWith(color: context.tone.textSoft),
                ),
              ),
            ],
          ),
        )
      else if (recent.isEmpty)
        GlassCard(
          radius: AppRadius.md,
          child: Row(
            children: [
              Icon(Icons.receipt_long_outlined, size: AppControl.iconSm, color: context.tone.textFaint),
              const SizedBox(width: AppSpace.tight),
              Expanded(
                child: Text(
                  context.tr('activity.noTx'),
                  style: AppType.body.copyWith(color: context.tone.textSoft),
                ),
              ),
            ],
          ),
        )
      else
        ...recent.take(8).map((item) => ActivityTile(
              item: item,
              selfAddress: widget.controller.address,
              controller: widget.controller,
              showMethod: true,
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.transaction, value: item.digest)),
                );
                if (mounted) _loadHistory(silent: true);
              },
            )),
    ];
  }

  /// 确认弹窗里的「标签 - 值」行，同样定宽标签 + 右对齐数值。
  Widget _kv(String label, String value, {String? sub, bool strong = false, bool mono = false}) {
    final tone = context.tone;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(label, style: AppType.caption.copyWith(color: tone.textFaint)),
          ),
          const SizedBox(width: AppSpace.tight),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  value,
                  textAlign: TextAlign.right,
                  style: mono
                      ? context.mono(11.5, weight: FontWeight.w700, color: strong ? tone.text : tone.textSoft)
                      : context.figure(
                          13,
                          weight: strong ? FontWeight.w800 : FontWeight.w700,
                          color: strong ? tone.text : tone.textSoft,
                        ),
                ),
                if (sub != null) ...[
                  const SizedBox(height: 2),
                  Text(sub, textAlign: TextAlign.right, style: AppType.micro.copyWith(color: tone.textFaint)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 一个可选的成交提供方（聚合器 / 单池路由）。
class _ProviderQuote {
  const _ProviderQuote({
    required this.id,
    required this.name,
    required this.url,
    required this.probeUrl,
    required this.amountOut,
    required this.priceImpact,
    required this.feeSui,
    required this.hops,
    this.kind = '',
    this.available = true,
    this.note = '',
  });

  final String id;
  final String name;
  final String url;
  final String probeUrl;

  /// 聚合器 / DEX / 订单簿。
  final String kind;

  /// 该提供方这次是否真的拿到了报价。
  final bool available;

  /// 报价特性或不可用原因。
  final String note;

  /// 预估输出量（人类单位，已按 toType 小数位换算）。
  final double? amountOut;

  /// 价格影响（百分比）。
  final double? priceImpact;

  /// 预估网络费（SUI）：来自链路真实返回或 gas 估算器，不含优先费。
  final double feeSui;

  /// 交易路径上的中间池 / 聚合器，如 `[CETUS]`。
  final List<String> hops;

  /// Sui 终局性约 2–3 秒。
  String get eta => AppLocalizations.tOf('swap.eta');

  String get feeText => '≈ ${feeSui.toStringAsFixed(4)} SUI';

  String? feeUsdText(double? suiUsd) {
    if (suiUsd == null || suiUsd <= 0) return null;
    return '≈ ${Money.format(feeSui * suiUsd)}';
  }

  /// 交易路径，如 `SUI → AFTERMATH → CETUS → USDC`。
  String pathOf(String from, String to) {
    final parts = <String>[from, ...hops.where((hop) => hop != from && hop != to), to];
    return parts.join(' → ');
  }
}

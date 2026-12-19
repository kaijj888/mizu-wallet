import '../widgets/sheets.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/currency.dart';
import '../core/models.dart';
import '../core/portfolio_history.dart';
import '../core/price_service.dart';
import '../core/sui_api.dart';
import '../core/suins.dart';
import '../core/suins_domain.dart';
import '../core/token_meta_service.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../theme/page_transitions.dart';
import '../widgets/activity_tile.dart';
import '../widgets/common.dart';
import '../widgets/wallet_avatar.dart';
import 'swap_screen.dart';
import '../widgets/liquid_tabs.dart';
import '../widgets/motion.dart';
import '../widgets/price_chart.dart';
import 'asset_detail_screen.dart';
import 'contract_screen.dart';
import 'detail_screen.dart';
import 'dapp_screen.dart';
import 'domain_detail_screen.dart';
import 'domains_screen.dart';
import 'hidden_tokens_screen.dart';
import 'receive_screen.dart';
import 'scan_screen.dart';
import 'send_screen.dart';
import 'wallets_sheet.dart';

class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key, required this.controller, required this.onOpenActivity, this.isActive = true});
  final WalletController controller;
  final VoidCallback onOpenActivity;
  final bool isActive;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

/// 首页代币行：既有余额来自链上，也可能是「已认证但余额为 0」的默认币种。
class _TokenRow {
  const _TokenRow({required this.coinType, required this.rawBalance, required this.isDefault});
  final String coinType;
  final String rawBalance;
  final bool isDefault;

  TokenBalance get token => TokenBalance(coinType: coinType, rawBalance: rawBalance);
  bool get isEmpty => (BigInt.tryParse(rawBalance) ?? BigInt.zero) == BigInt.zero;
}

/// 代币展示名：元数据里只有 symbol，这里补常用名；没有就只显示 symbol。
const _tokenNames = <String, String>{
  'SUI': 'Sui',
  'USDC': 'USD Coin',
  'USDT': 'Tether',
  'WAL': 'Walrus',
  'DEEP': 'DeepBook',
  'CETUS': 'Cetus',
  'NAVX': 'NAVI',
};

class _WalletScreenState extends State<WalletScreen> with WidgetsBindingObserver {
  WalletOverview? overview;
  Map<String, PriceQuote> prices = {};

  /// 代币列表的搜索词（空 = 不过滤）。
  String _tokenQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  bool loading = true;
  bool updating = false;

  /// 用户主动下拉刷新中：此时只让 RefreshIndicator 转圈，
  /// Hero 里的静默刷新小圈必须让位，否则会出现两个转圈。
  bool _pulling = false;
  String? error;
  String? refreshError;
  int section = 0;

  /// 我持有的 SuiNS 域名（= SuinsRegistration NFT）。
  List<SuiNsDomain> _domains = const [];

  /// 主域名（反向解析结果）。有值就顶掉顶栏的 0x 地址。
  String? _primaryName;

  /// 分段切换方向：1 = 往右切，-1 = 往左切。
  /// 内容区的滑入方向靠它决定，否则永远从右边进来。
  int _sectionDir = 1;
  Timer? timer;
  Timer? _priceRetry;
  String? loadedAddress;
  String? loadedNetwork;

  /// 上次看到的「代币可见性版本号」，用来判断可见性有没有变。
  int _tokenVisibilityRevision = 0;

  /// 上次看到的「代币集合版本号」，用来判断有没有添加 / 删除自定义代币。
  int _tokenRegistryRevision = 0;
  List<ActivityItem> recent = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
    _startTimer();
    _restorePortfolioRange();
    Money.revision.addListener(_onMoneyChanged);
    widget.controller.addListener(_onControllerChange);
    // ⚠️ 同步代币集合版本的初值。
    //
    // controller 在 initialize() 时已经从持久化恢复了自定义代币
    // （并把 tokenRegistryRevision 加了 1）。如果这里不同步，
    // 首页记录的初值是 0 而 controller 是 1，
    // 下一次任意 notifyListeners 都会触发一次「假变化」——
    // 列表白重建一次，总资产曲线也白重算一次。
    _tokenRegistryRevision = widget.controller.tokenRegistryRevision;
    _tokenVisibilityRevision = widget.controller.tokenVisibilityRevision;
  }

  void _onMoneyChanged() {
    if (mounted) setState(() {});
  }

  void _startTimer() {
    timer?.cancel();
    timer = null;
    if (!widget.isActive) return;
    timer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (mounted && !loading) load(silent: true);
    });
  }

  @override
  void didUpdateWidget(covariant WalletScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive) _startTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      _startTimer();
      if (!loading) load(silent: true);
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      timer?.cancel();
      timer = null;
    }
  }

  void _onControllerChange() {
    final address = widget.controller.address;
    if (address != loadedAddress || widget.controller.network != loadedNetwork) {
      load();
      return;
    }
    // 代币可见性变了（用户隐藏 / 显示了某个代币）：
    // 列表要重建，总资产与 K 线也要按新口径重算。
    if (_tokenVisibilityRevision != widget.controller.tokenVisibilityRevision) {
      _tokenVisibilityRevision = widget.controller.tokenVisibilityRevision;
      if (mounted) setState(() {});
      _loadPortfolioHistory();
      return;
    }
    // **代币集合**变了（用户添加 / 删除自定义代币）：
    // 列表要重建才能看到刚添加的币 ——
    // 用户反馈「添加代币添加后没有显示」。
    if (_tokenRegistryRevision != widget.controller.tokenRegistryRevision) {
      _tokenRegistryRevision = widget.controller.tokenRegistryRevision;
      if (mounted) setState(() {});
      // 新加的代币会改变总资产口径（如果它有余额），
      // 曲线也要按新口径重算。
      _loadPortfolioHistory();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    WidgetsBinding.instance.removeObserver(this);
    Money.revision.removeListener(_onMoneyChanged);
    widget.controller.removeListener(_onControllerChange);
    timer?.cancel();
    _priceRetry?.cancel();
    super.dispose();
  }

  /// 下拉刷新：全程由 RefreshIndicator 负责转圈，Hero 不再叠加小圈。
  Future<void> _pullRefresh() async {
    if (_pulling) return;
    setState(() => _pulling = true);
    try {
      await load();
    } finally {
      if (mounted) setState(() => _pulling = false);
    }
  }

  Future<void> load({bool silent = false}) async {
    final address = widget.controller.address;
    if (address == null) return;
    final net = widget.controller.network;
    loadedAddress = address;
    loadedNetwork = net;
    final cached = widget.controller.cachedOverviewFor(address, net);
    if (cached != null) {
      setState(() {
        overview = cached;
        loading = false;
        updating = true;
      });
    } else if (!silent) {
      setState(() {
        loading = true;
        error = null;
        refreshError = null;
      });
    }
    try {
      final fresh = await SuiApi.instance.walletOverview(address, network: net);
      if (!mounted || widget.controller.address != address || widget.controller.network != net) {
        return;
      }
      await widget.controller.cacheOverview(address, fresh, net: net);
      if (!mounted || widget.controller.address != address || widget.controller.network != net) {
        return;
      }
      setState(() {
        overview = fresh;
        loading = false;
        updating = false;
        error = null;
        refreshError = null;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        updating = false;
        if (overview == null) {
          error = exception.toString();
        } else {
          refreshError = exception.toString();
        }
      });
    }
    // 行情与最近交易互不阻塞：任一失败都不影响余额展示。
    // 总资产历史依赖价格，所以等价格加载完再算（不重复请求价格）。
    unawaited(
      _loadPrices().then((_) async {
        if (!mounted) return;
        await _loadPortfolioHistory();
      }),
    );
    unawaited(_loadRecent(address, net));
    unawaited(_loadDomains(address, net));
  }

  /// 域名与主域名：失败静默，不影响余额与行情。
  Future<void> _loadDomains(String address, String net) async {
    try {
      final list = await SuiNsRegistry.ownedBy(address, network: net);
      final primary = await SuiNs.reverse(address, network: net);
      if (!mounted || widget.controller.address != address) return;
      setState(() {
        _domains = list;
        _primaryName = primary;
      });
    } catch (_) {}
  }

  Future<void> _loadRecent(String address, String net) async {
    try {
      final page = await SuiApi.instance.transactions(address: address, count: 3, network: net);
      if (!mounted || widget.controller.address != address) return;
      setState(() => recent = page.items);
    } catch (_) {}
  }

  Future<void> _loadPrices() async {
    try {
      // 把「当前持仓里所有代币」都带上：链上收到的小币种不在注册表里，
      // 不传 extra 就永远显示「暂无报价」。
      final held = <(String, String)>[
        for (final row in _rows)
          if (row.coinType.isNotEmpty && row.token.symbol.isNotEmpty) (row.coinType, row.token.symbol),
        for (final token in overview?.balances ?? const <TokenBalance>[])
          if (token.symbol.isNotEmpty) (token.coinType, token.symbol),
      ];
      final quotes = await PriceService.fetchAll(extra: held).timeout(const Duration(seconds: 12));
      if (!mounted) return;
      setState(() => prices = quotes);
    } catch (_) {
      _priceRetry?.cancel();
      _priceRetry = Timer(const Duration(seconds: 8), () {
        if (mounted && prices.isEmpty) _loadPrices();
      });
    }
    // 行情拿到后，顺手把链上 metadata（图标 / 精度 / 简介）也补齐。
    //
    // 用户反馈「关于代币的那些 logo，我发现很多获取不了」。
    // 根因是链上 iconUrl 覆盖率极低（7 个注册币里只有 USDC / DEEP 有），
    // 所以除了链上 metadata，还必须有 jsdelivr 开源图标库兜底 ——
    // 那是 `TokenAvatar` 内部的多源降级逻辑，这里只负责把 metadata 拉回来。
    unawaited(_prefetchChainMeta());
  }

  /// 拉取当前持仓代币的链上 metadata（并发 6）。
  ///
  /// 拿到之后要 `setState`，否则界面不会用上新拿到的 iconUrl / decimals。
  Future<void> _prefetchChainMeta() async {
    final types = <String>{
      for (final row in _rows)
        if (row.coinType.isNotEmpty) row.coinType,
    };
    if (types.isEmpty) return;
    try {
      await TokenIconService.prefetch(types, network: widget.controller.network);
      if (!mounted) return;
      setState(() {});
    } catch (_) {
      // 拉不到就算了，图标会退到字母兜底。
    }
  }

  static String _formatCacheTime(DateTime time) {
    final now = DateTime.now();
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    if (time.year == now.year && time.month == now.month && time.day == now.day) {
      return '$hh:$mm';
    }
    final month = time.month.toString().padLeft(2, '0');
    final day = time.day.toString().padLeft(2, '0');
    if (time.year == now.year) return '$month-$day $hh:$mm';
    return '${time.year}-$month-$day $hh:$mm';
  }

  bool get _hasQuote => prices.isNotEmpty && _rows.any((row) => prices[row.coinType] != null);

  /// 总资产（USD）。
  ///
  /// 计价口径（用户明确要求）：
  /// 「根据当前获取的代币余额价格来记的，代币没有价格就不计入，
  /// 隐藏的那些不计入，只计入我们当前下面能获得的，以及他有价格」。
  ///
  /// - `_rows` 已经过滤掉**隐藏**的代币（见 `_rows` 里的 `isTokenHidden` 判断）；
  /// - 没有报价（`quote == null`）或报价为 0（`usd <= 0`）的代币**不计入**；
  /// - 余额为 0 的默认币种自然贡献 0，不影响结果。
  ///
  /// 这里用 Kahan 补偿求和：代币多的时候逐个相加会累积舍入误差，
  /// 表现为「加了几笔小钱，总资产却没变」。
  double get _totalUsd {
    if (prices.isEmpty) return 0;
    var total = 0.0;
    var compensation = 0.0;
    for (final row in _rows) {
      final quote = prices[row.coinType];
      if (quote == null) continue;
      // 没有有效价格的代币不计入计价口径。
      if (quote.usd <= 0) continue;
      final value = row.token.amount * quote.usd;
      if (value == 0) continue;
      final adjusted = value - compensation;
      final next = total + adjusted;
      compensation = (next - total) - adjusted;
      total = next;
    }
    return total;
  }

  /// 24h 组合涨跌：按当前市值加权，缺行情的币种不计入。
  // ── 用户总资产历史（首页 K 线） ──
  //
  // 之前画的是 SUI 代币价格曲线 —— 反映的是「SUI 涨没涨」，
  // 不是「我的钱涨没涨」。现在改成用户自己的总资产历史价值。
  PortfolioSeries? _portfolioSeries;
  PortfolioRange _portfolioRange = PortfolioRange.d1;
  bool _portfolioLoading = false;

  /// 总资产 K 线是否展开。
  ///
  /// 用户诉求：「应该是默认在右边显示小的，像 okx 那样，然后可以展开，
  /// 展开给个适量的高度，差不多和代币里面的 k线差不多一样高，
  /// 展开后可以选择周期」。
  ///
  /// 所以默认是**收起**状态：只在总资产数字右边挂一个迷你曲线（OKX 布局）；
  /// 点一下展开成一张完整的大图（高度对齐代币详情页的 168px）+ 周期切换。
  bool _portfolioExpanded = false;

  /// 周期选择持久化的 key。
  ///
  /// 用户诉求：「当用户展开选择其他周期后，不管是关闭了钱包，还是收回，
  /// 那么，被缩小的那个 k线同用户选的周期，这个应该存储」。
  ///
  /// 所以周期必须落盘，收起后的迷你图也要用**同一个周期**，
  /// 否则用户选了「1周」却看到迷你图还是「1天」的数据，会以为是两个指标。
  static const _portfolioRangeKey = 'portfolio_range';

  /// 从本地存储恢复上次选的周期。
  Future<void> _restorePortfolioRange() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString(_portfolioRangeKey);
      if (saved == null || saved.isEmpty) return;
      for (final range in PortfolioRange.values) {
        if (range.name == saved) {
          if (!mounted) return;
          setState(() => _portfolioRange = range);
          return;
        }
      }
    } catch (_) {
      // 读不到就用默认值（近 1 天），不影响使用。
    }
  }

  /// 拉取用户总资产历史。
  ///
  /// 切换周期 / 余额变化 / 网络变化时都要重算。
  Future<void> _loadPortfolioHistory() async {
    final address = widget.controller.address;
    if (address == null) return;

    // 先画缓存，避免切周期时闪白。
    final cached = PortfolioHistory.cached(address, _portfolioRange);
    if (cached != null && _portfolioSeries == null) {
      setState(() => _portfolioSeries = cached);
    }

    // ⚠️ **已经有数据时不要把 loading 置 true**。
    //
    // 用户反馈「我下拉刷新的时候，k线跳了3次」。
    // 根因之一：每次刷新都把图表区换成「正在获取数据中」的占位（高度 34），
    // 拿到数据后再换成真图（高度 26+），于是图表**塌陷又弹起**，
    // 一次刷新跳 3 次（刷新 + 定时器 + 生命周期恢复各触发一次）。
    //
    // 正确做法：有旧数据就继续画旧数据，等新数据到了直接替换，
    // 期间不改变布局高度。
    if (_portfolioSeries == null) {
      setState(() => _portfolioLoading = true);
    }
    final series = await PortfolioHistory.instance.fetch(
      address: address,
      currentBalances: _currentBalances,
      currentUsdPrices: _currentUsdPrices,
      range: _portfolioRange,
      excludedCoinTypes: _hiddenCoinTypes,
      network: widget.controller.network,
    );
    if (!mounted) return;
    setState(() {
      _portfolioLoading = false;
      // ⚠️ **数据没变就保留旧实例**。
      //
      // 用户反馈：「我下拉刷新的时候，k线跳了3次」。
      // 根因：`PriceChart` 在序列对象变化时会**重播入场动画**
      // （`didUpdateWidget` → `identical` 判定失败 → `_reveal.forward(from: 0)`），
      // 曲线于是从零重新画一遍，看起来就是「跳」。
      //
      // 刷新后拿到的数据往往和原来一模一样（余额没变、行情没变），
      // 这时保留旧对象即可，动画不重播，曲线纹丝不动。
      if (series != null) {
        final previous = _portfolioSeries;
        if (previous == null || !previous.isEquivalentTo(series)) {
          _portfolioSeries = series;
        }
      }
    });
  }

  /// 当前各币种余额（原始最小单位），用于倒推历史余额的基准。
  ///
  /// ⚠️ **口径必须和总资产一致**：
  /// 只包含「当前可见（未被隐藏）且余额非零」的代币。
  ///
  /// 用户诉求：「这个计价，是根据当前获取的代币余额价格来记的，
  /// 代币没有价格就不计入，隐藏的那些不计入，
  /// 只计入我们当前下面能获得的，以及他有价格」。
  ///
  /// 如果这里把隐藏代币也算进去，就会出现「总资产数字」和
  /// 「K 线最后一个点」对不上的诡异现象 —— 用户看到的是两个不同的数。
  Map<String, BigInt> get _currentBalances {
    final map = <String, BigInt>{};
    for (final token in overview?.balances ?? const <TokenBalance>[]) {
      // 隐藏的代币不计入计价口径。
      if (widget.controller.isTokenHidden(token.coinType)) continue;
      final value = BigInt.tryParse(token.rawBalance);
      if (value != null && value != BigInt.zero) map[token.coinType] = value;
    }
    return map;
  }

  /// 当前各币种 USD 单价。
  ///
  /// 拿不到历史价格的币种用它平铺，保证它不会从总资产里凭空消失。
  ///
  /// ⚠️ 只保留**有价**的（`usd > 0`）：没有价格的代币不参与计价，
  /// 它的余额既不进总值，也不进曲线。
  Map<String, double> get _currentUsdPrices {
    final map = <String, double>{};
    for (final entry in prices.entries) {
      if (entry.value.usd > 0) map[entry.key] = entry.value.usd;
    }
    return map;
  }

  /// 当前**被隐藏**的代币集合。
  ///
  /// 隐藏的代币不参与计价口径（用户明确要求），
  /// 所以计算总资产历史时要把它们整体排除。
  Set<String> get _hiddenCoinTypes {
    final set = <String>{};
    for (final token in overview?.balances ?? const <TokenBalance>[]) {
      if (widget.controller.isTokenHidden(token.coinType)) {
        set.add(token.coinType);
      }
    }
    return set;
  }

  /// 切换总资产历史的周期。
  ///
  /// 周期必须**落盘**：用户选了「1周」之后，不管收起 K 线还是关掉钱包，
  /// 再回来时迷你图和大图都必须是「1周」。
  void _switchPortfolioRange(PortfolioRange range) {
    if (_portfolioRange == range) return;
    setState(() => _portfolioRange = range);
    _persistPortfolioRange(range);
    _loadPortfolioHistory();
  }

  /// 持久化当前周期。
  Future<void> _persistPortfolioRange(PortfolioRange range) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_portfolioRangeKey, range.name);
    } catch (_) {
      // 存不进去不影响本次使用。
    }
  }

  /// 展开 / 收起总资产 K 线。
  void _togglePortfolioExpanded() {
    setState(() => _portfolioExpanded = !_portfolioExpanded);
    // 展开时如果还没算过这个周期，补算一次。
    if (_portfolioExpanded && _portfolioSeries == null) {
      _loadPortfolioHistory();
    }
  }

  /// Hero 上的涨跌百分比。
  ///
  /// 之前这里是「24h 组合涨跌」——按市值加权各代币的 24h 价格变化。
  /// 但下面已经画了**我的总资产**曲线，屏幕上出现两个含义不同的涨跌幅
  /// 会让人以为哪个是真的。
  ///
  /// 现在统一走总资产序列：徽标 = 当前所选周期内我的资产涨跌幅，
  /// 与下方曲线、区间读数完全一致；序列还没算出来时退回 24h 加权值。
  double? get _heroChange {
    final series = _portfolioSeries;
    if (series != null && !series.isEmpty) return series.changePercent;
    return _weighted24hChange;
  }

  /// 24h 组合涨跌（按当前市值加权，缺行情的币种不计入）。
  ///
  /// 只作为总资产序列尚未就绪时的占位。
  double? get _weighted24hChange {
    if (prices.isEmpty) return null;
    var weighted = 0.0;
    var weight = 0.0;
    for (final row in _rows) {
      final quote = prices[row.coinType];
      if (quote == null) continue;
      final value = row.token.amount * quote.usd;
      if (value <= 0) continue;
      weighted += quote.change24h * value;
      weight += value;
    }
    if (weight <= 0) return null;
    return weighted / weight;
  }

  /// 首页代币列表：链上余额 + 已认证的默认币种 + **用户手动添加的自定义代币**。
  ///
  /// 空钱包只显示「暂无资产」是产品缺陷：用户看不出这个钱包支持什么，
  /// 也就没有理由用它。这里始终把已认证币种摆在台面上，并标注「未持有」。
  ///
  /// ⚠️ **自定义代币必须显式加进来**。
  /// 用户反馈「添加代币添加后没有显示」—— 根因是这里只遍历了
  /// `overview.balances`（链上余额）与 `TokenRegistry.verifiedTokens`（内置已认证），
  /// **用户注册的自定义代币（`TokenRegistry.custom`）从来没被加进列表**。
  /// 它只有在链上恰好有余额时才会因为「在 balances 里」而偶然出现；
  /// 一旦余额是 0（用户添加的是自己还没拿到的币），就彻底看不到，
  /// 用户会以为「添加」这个按钮坏了。
  List<_TokenRow> get _rows {
    final balances = overview?.balances ?? const <TokenBalance>[];
    final map = <String, _TokenRow>{};
    for (final token in balances) {
      if (widget.controller.isTokenHidden(token.coinType)) continue;
      map[token.coinType] = _TokenRow(coinType: token.coinType, rawBalance: token.rawBalance, isDefault: false);
    }
    for (final entry in TokenRegistry.verifiedTokens) {
      if (map.containsKey(entry.$1)) continue;
      if (widget.controller.isTokenHidden(entry.$1)) continue;
      map[entry.$1] = _TokenRow(coinType: entry.$1, rawBalance: '0', isDefault: true);
    }
    // 用户手动添加的自定义代币：即使余额为 0 也要出现在列表里，
    // 否则「添加」看起来毫无反应。
    for (final entry in TokenRegistry.custom.entries) {
      if (map.containsKey(entry.key)) continue;
      if (widget.controller.isTokenHidden(entry.key)) continue;
      map[entry.key] = _TokenRow(coinType: entry.key, rawBalance: '0', isDefault: true);
    }
    final rows = map.values.toList();
    rows.sort((a, b) {
      if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1;
      if (a.isEmpty && b.isEmpty) {
        final ia = TokenRegistry.verifiedTokens.indexWhere((e) => e.$1 == a.coinType);
        final ib = TokenRegistry.verifiedTokens.indexWhere((e) => e.$1 == b.coinType);
        // 内置币按注册顺序，自定义代币排在它们后面。
        if (ia < 0 && ib < 0) return 0;
        if (ia < 0) return 1;
        if (ib < 0) return -1;
        return ia.compareTo(ib);
      }
      final qa = prices[a.coinType];
      final qb = prices[b.coinType];
      final va = qa == null ? 0.0 : a.token.amount * qa.usd;
      final vb = qb == null ? 0.0 : b.token.amount * qb.usd;
      if (va != vb) return vb.compareTo(va);
      return b.token.amount.compareTo(a.token.amount);
    });
    return rows;
  }

  int get _hiddenCount {
    // ⚠️ 口径必须是**隐藏集合本身**，不是 balances 里筛。
    //
    // 旧实现从 `overview.balances` 里筛，余额为 0 的隐藏代币
    // （自定义添加的、余额已清零的）不计数 —— 于是首页那个
    // 「查看已隐藏代币」入口直接不渲染，用户隐藏完就再也找不回来。
    return widget.controller.visibleHiddenTypes(overview?.balances ?? const <TokenBalance>[]).length;
  }

  TokenBalance get _sui => overview?.sui ?? const TokenBalance(coinType: suiCoinType, rawBalance: '0');

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _pullRefresh,
          color: context.tone.accent,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(AppSpace.page, 12, AppSpace.page, 0),
                sliver: SliverToBoxAdapter(child: _header()),
              ),
              if (loading && overview == null)
                const SliverFillRemaining(child: LoadingView())
              else if (error != null && overview == null)
                SliverFillRemaining(
                  child: MessageView(
                    icon: Icons.cloud_off_rounded,
                    title: context.tr('wallet.syncFailed'),
                    message: error!,
                    actionLabel: context.tr('common.reload'),
                    onAction: load,
                    tone: context.tone.danger,
                  ),
                )
              else ...[
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.page, AppSpace.inset, AppSpace.page, 0),
                  sliver: SliverToBoxAdapter(
                    child: Entrance(
                      enabled: widget.isActive,
                      delay: const Duration(milliseconds: 30),
                      // hero 卡片几乎满屏宽，不再给缩放：整块东西长大 1.5%
                      // 在满宽尺度上会被看成「页面对了一下焦」。只上浮。
                      offset: 20,
                      child: _hero(),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.page, AppSpace.gap, AppSpace.page, 0),
                  sliver: SliverToBoxAdapter(
                    child: Entrance(
                      enabled: widget.isActive,
                      delay: const Duration(milliseconds: 80),
                      offset: 16,
                      child: _allocation(),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.page, AppSpace.section, AppSpace.page, 0),
                  sliver: SliverToBoxAdapter(
                    child: Entrance(
                      enabled: widget.isActive,
                      delay: const Duration(milliseconds: 130),
                      offset: 16,
                      child: _activityPeek(),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.page, AppSpace.section, AppSpace.page, AppSpace.gap),
                  sliver: SliverToBoxAdapter(
                    child: Entrance(
                      enabled: widget.isActive,
                      delay: const Duration(milliseconds: 170),
                      offset: 12,
                      child: _sectionSwitch(),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, 130),
                  sliver: SliverToBoxAdapter(child: _sectionBody()),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() => Row(
    children: [
      // 账号区吃掉所有剩余空间，右侧的「网络标识 + 扫一扫」才被推到屏幕右边缘。
      //
      // 之前这里是 Flexible + mainAxisSize.min 的组合：
      // Flexible 会**先**把剩余空间按 flex 比例分给它，
      // 于是 Row 里后面的子组件全被挤到中间，右边留一大片空白
      // （用户反馈「二维码和选择网络的跑到中间了」）。
      // 改成 Expanded + 内部左对齐，语义才是「左边的自适应，右边的贴边」。
      Expanded(
        child: Pressable(
          onTap: () => WalletsSheet.show(
            context,
            widget.controller,
            onChanged: () {
              if (!mounted) return;
              setState(() {});
              load();
            },
          ),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              WalletAvatar(seed: widget.controller.address ?? 'mizu', size: 40, ring: true),
              const SizedBox(width: 11),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            widget.controller.accountName,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, letterSpacing: -0.3),
                          ),
                        ),
                        Icon(Icons.keyboard_arrow_down_rounded, size: AppControl.iconMd, color: context.tone.textSoft),
                        if (widget.controller.isMultisigActive) ...[
                          const SizedBox(width: 4),
                          Tag(context.tr('wallets.multisigTag'), color: AppColors.violet),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    // 有主域名就显示域名：用户设了 `alice.sui` 就是想让这里出现它。
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_primaryName != null) ...[
                          Text(
                            _primaryName!,
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            ' · ',
                            style: TextStyle(fontSize: 11, color: context.tone.textFaint),
                          ),
                        ],
                        Flexible(
                          child: Text(
                            shortAddress(widget.controller.address, head: 8, tail: 6),
                            overflow: TextOverflow.ellipsis,
                            style: context.mono(11, color: context.tone.textFaint),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(width: AppSpace.tight),
      if (widget.controller.watchOnly) ...[
        Tag(context.tr('wallet.watchMode'), color: context.tone.warning),
        const SizedBox(width: AppSpace.micro),
      ],
      _networkChip(),
      // 顶栏不再放扫码按钮 —— 主页下方已经有独立的「扫一扫」大按钮，
      // 同一个功能在两个地方出现是纯重复（用户反馈）。
      // 顶栏只保留低频的网络标识，靠右留白。
    ],
  );

  Future<void> _openScan() async {
    final result = await ScanScreen.scan(context);
    if (result == null || !mounted) return;
    switch (result) {
      case ScanAddress(:final address):
        await _openSend(recipient: address);
      case ScanUrl(:final url):
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => DappWebView(controller: widget.controller, initialUrl: url),
          ),
        );
      case ScanOther(:final text):
        await Clipboard.setData(ClipboardData(text: text));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('scan.copied'))));
    }
  }

  Widget _networkChip() => Pressable(
    onTap: _showNetworkSheet,
    borderRadius: BorderRadius.circular(AppRadius.xs),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: context.tone.surface,
        borderRadius: BorderRadius.circular(AppRadius.xs),
        border: Border.all(color: context.tone.border),
      ),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: widget.controller.network == 'mainnet' ? context.tone.success : context.tone.warning,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            widget.controller.network == 'mainnet' ? 'Mainnet' : widget.controller.network,
            style: AppType.badge.copyWith(color: context.tone.text),
          ),
        ],
      ),
    ),
  );

  Future<void> _showNetworkSheet() async {
    final selected = await showLiquidSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in const [
              ('mainnet', 'wallet.netMainnet', 'settings.mainnetSub'),
              ('testnet', 'wallet.netTestnet', 'settings.testnetSub'),
              ('devnet', 'wallet.netDevnet', 'settings.devnetSub'),
            ])
              ListTile(
                leading: Icon(
                  widget.controller.network == entry.$1
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: widget.controller.network == entry.$1 ? context.tone.accent : context.tone.textFaint,
                ),
                title: Text(context.tr(entry.$2), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(context.tr(entry.$3), style: TextStyle(fontSize: 11, color: context.tone.textFaint)),
                onTap: () => Navigator.pop(sheetContext, entry.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    await widget.controller.setNetwork(selected);
    if (mounted) load();
  }

  Widget _hero() {
    final suiQuote = prices[suiCoinType] ?? PriceQuote.zero;
    final change = _heroChange;
    final hasQuote = _hasQuote;
    final totalUsd = _totalUsd;
    final cacheTime = widget.controller.cachedTimeFor(widget.controller.address ?? '');
    final tone = context.tone;
    return RepaintBoundary(
      key: const ValueKey('walletHero'),
      child: Container(
        // 必须裁到圆角：Stack 里的右上光晕是 `right: -60 / top: -80` 的
        // 230×230 方块，Stack 默认只按**矩形**硬裁，圆角之外会露出一块
        // 直角光斑（右上角那个「角」就是这么来的）。
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: tone.heroGradient,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: tone.border),
          boxShadow: [
            BoxShadow(
              color: AppColors.suiBlueDeep.withValues(alpha: 0.14),
              blurRadius: 26,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Stack(
          children: [
            // 右上一团品牌光，加两圈极淡的同心波纹（Mizu = 水）。
            Positioned(
              right: -60,
              top: -80,
              child: Container(
                width: 230,
                height: 230,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [AppColors.suiBlue.withValues(alpha: 0.20), Colors.transparent]),
                ),
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _RippleBackdrop(color: Colors.white.withValues(alpha: 0.055))),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.insetLoose, AppSpace.insetLoose, AppSpace.insetLoose, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(context.tr('wallet.totalAssets'), style: AppType.caption.copyWith(color: tone.heroTextSoft)),
                      const SizedBox(width: 6),
                      // 下拉刷新时由 RefreshIndicator 独占转圈，这里不叠加。
                      if (updating && !_pulling)
                        SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(strokeWidth: 1.6, color: tone.heroTextFaint),
                        ),
                      const Spacer(),
                      if (cacheTime != null)
                        Text(
                          context.trArgs('wallet.updatedAt', {'time': _formatCacheTime(cacheTime)}),
                          style: AppType.micro.copyWith(color: tone.heroTextFaint),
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
                          child: AnimatedMoney(totalUsd, size: 38, color: tone.heroText),
                        ),
                      ),
                      if (change != null) ...[
                        const SizedBox(width: 10),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: AppSpace.micro, vertical: 3),
                            decoration: BoxDecoration(
                              color: (change >= 0 ? tone.heroUp : tone.heroDown).withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(AppRadius.chip),
                            ),
                            child: Text(
                              '${change >= 0 ? '▲' : '▼'} ${change.abs().toStringAsFixed(2)}%',
                              style: context.figure(
                                11,
                                weight: FontWeight.w800,
                                color: change >= 0 ? tone.heroUp : tone.heroDown,
                              ),
                            ),
                          ),
                        ),
                      ],
                      const Spacer(),
                      // ── OKX 布局：迷你曲线挂在总资产数字右边 ──
                      //
                      // 用户诉求：「应该是默认在右边显示小的，像 okx 那样」。
                      // 点一下整块区域就展开成大图（见下方展开面板）。
                      const SizedBox(width: 8),
                      _portfolioMiniButton(tone),
                    ],
                  ),
                  if (!hasQuote) ...[
                    const SizedBox(height: 5),
                    Text(context.tr('wallet.marketSyncing'), style: AppType.micro.copyWith(color: tone.heroTextFaint)),
                  ],
                  const SizedBox(height: AppSpace.tight),
                  // SUI 单价是钱包最常被看的数字之一，必须常驻首页。
                  Row(
                    children: [
                      const TokenAvatar(symbol: 'SUI', size: 16),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'SUI ${suiQuote.usd > 0 ? Money.price(suiQuote.usd) : context.tr('common.noQuote')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.figure(12.5, weight: FontWeight.w700, color: tone.heroText),
                        ),
                      ),
                      if (suiQuote.usd > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          '${suiQuote.change24h >= 0 ? '+' : ''}${suiQuote.change24h.toStringAsFixed(2)}%',
                          style: context.figure(
                            11.5,
                            weight: FontWeight.w700,
                            color: suiQuote.change24h >= 0 ? tone.heroUp : tone.heroDown,
                          ),
                        ),
                      ],
                      const Spacer(),
                      Flexible(
                        child: Text(
                          '${_sui.formatted} SUI',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.micro.copyWith(color: tone.heroTextSoft),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.tight),
                  // ── 我的总资产走势 ──
                  //
                  // 之前这里画的是 **SUI 代币价格**曲线 ——
                  // 你没做任何交易曲线也在动，你把 SUI 换成别的币曲线也不变。
                  // 它反映的是「SUI 涨没涨」，不是「我的钱涨没涨」。
                  //
                  // 现在画的是**用户自己的总资产历史价值**：
                  // 拉交易历史（按 owner 过滤，只算本人的余额变化），
                  // 倒推出每个时刻各币种的余额，乘以该时刻价格得到总资产。
                  //
                  // 布局（OKX 两态）：
                  // - 收起：标题行 + 总资产数字右边的迷你曲线；
                  // - 展开：标题行 + 170dp 大图 + 周期切换条。
                  _portfolioHeader(tone),
                  if (_portfolioExpanded) ...[const SizedBox(height: 6), _portfolioExpandedPanel(tone)],
                  const SizedBox(height: AppSpace.gap),
                  Row(
                    children: [
                      _heroAction(
                        icon: Icons.south_west_rounded,
                        label: context.tr('wallet.receive'),
                        onTap: _openReceive,
                      ),
                      const SizedBox(width: AppSpace.tight),
                      _heroAction(
                        icon: Icons.north_east_rounded,
                        label: context.tr('wallet.send'),
                        primary: true,
                        onTap: _openSend,
                      ),
                      const SizedBox(width: AppSpace.tight),
                      // 第三格：扫一扫。
                      //
                      // 原来是「收款码」，和左边「收款」调的是同一个 _openReceive ——
                      // 同一个功能占了两格，用户反馈「收款码是不是多余了」。确实多余。
                      //
                      // 换成「扫一扫」：右上角那个扫码是全局入口（在 App 任意页都能扫），
                      // 这里放到钱包页主操作区，是钱包的三大高频动作之一：
                      // 收款 / 转账 / 扫一扫。三格不重不漏。
                      _heroAction(
                        icon: Icons.qr_code_scanner_rounded,
                        label: context.tr('wallet.scan'),
                        onTap: _openScan,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  // 合约工坊单独提一张卡：它是这个 App 最重的差异化能力，
                  // 之前只是 hero 里一个不起眼的小按钮，等于把主打功能藏起来了。
                  _workshopCard(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 合约工坊入口卡。
  ///
  /// 展示三个关键能力（写 / 编译 / 发布），让用户一眼知道「手机里真能编译 Move」，
  /// 而不是以为要点一下跳到电脑教程。
  Widget _workshopCard() {
    return Pressable(
      onTap: _openContract,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
        decoration: BoxDecoration(
          // Hero 内部用半透明白，而不是卡片 surface：
          // 浅色主题下 surface 是纯白，压在深蓝 Hero 上会突兀地「白一块」。
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [AppColors.suiBlue, AppColors.suiBlueDeep]),
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: const Icon(Icons.construction_rounded, color: Colors.white, size: AppControl.iconLg),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          context.tr('wallet.workshopTitle'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.2,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Tag(context.tr('wallet.workshopBadge'), color: AppColors.violet),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    context.tr('wallet.workshopSubtitle'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.micro.copyWith(color: Colors.white.withValues(alpha: 0.55), height: 1.45),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded, color: Colors.white54, size: AppControl.iconLg),
          ],
        ),
      ),
    );
  }

  void _openContract() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => ContractScreen(controller: widget.controller)));
  }

  void _openReceive() {
    final address = widget.controller.address;
    if (address == null) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => ReceiveScreen(address: address, network: widget.controller.network)));
  }

  Future<void> _openSend({String? recipient}) async {
    if (widget.controller.watchOnly) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('wallet.watchNoSend'))));
      return;
    }
    final sent = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SendScreen(
          controller: widget.controller,
          balances: overview?.balances ?? [_sui],
          initialRecipient: recipient,
        ),
      ),
    );
    if (sent == true) load(silent: true);
  }

  /// 总资产数字右边的**迷你曲线**（OKX 布局）。
  ///
  /// 收起态就靠它给出「我的资产在涨还是在跌」的直观印象；
  /// 点一下展开成大图（`_portfolioExpandedPanel`）。
  ///
  /// 宽度固定 92dp —— 再宽就会把总资产数字挤扁；
  /// 高度 44dp，正好和 38 号字的总资产数字齐平。
  Widget _portfolioMiniButton(Tone tone) {
    final series = _portfolioSeries;
    final hasData = series != null && !series.isEmpty;
    final color = (series?.changePercent ?? 0) >= 0 ? tone.heroUp : tone.heroDown;
    return Pressable(
      onTap: _togglePortfolioExpanded,
      borderRadius: BorderRadius.circular(AppRadius.xs),
      child: SizedBox(
        width: 92,
        height: 44,
        child: hasData
            ? MiniSparkline(
                symbol: 'SUI',
                coingeckoId: 'sui',
                width: 92,
                height: 44,
                color: color,
                seriesOverride: series.toPriceSeries(),
                // hero 是蓝色渐变底：网格线用半透明白，光点描边透明。
                gridColor: Colors.white.withValues(alpha: 0.10),
                surfaceColor: Colors.transparent,
              )
            : Center(
                child: _portfolioLoading
                    ? SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.5, color: tone.heroTextFaint),
                      )
                    : Icon(Icons.show_chart_rounded, size: 18, color: tone.heroTextFaint),
              ),
      ),
    );
  }

  /// 「我的总资产走势」标题行 + 展开 / 收起按钮。
  ///
  /// 这个标题行**收起时也显示**：
  /// 用户必须一眼知道右边那条小曲线画的是「我的总资产」，
  /// 而不是 SUI 的价格。
  Widget _portfolioHeader(Tone tone) {
    return Row(
      children: [
        Text(
          context.tr('wallet.myPortfolioTrend'),
          style: AppType.micro.copyWith(color: tone.heroTextFaint, fontWeight: FontWeight.w700),
        ),
        const SizedBox(width: 5),
        // 标明这个区块对应哪个周期，
        // 免得下面的涨跌幅和它对不上号。
        Text(_portfolioRange.label, style: AppType.micro.copyWith(color: tone.heroTextFaint)),
        const Spacer(),
        // 展开 / 收起按钮。
        //
        // ⚠️ 必须是一个**带文字**的明确入口：
        // 收起时屏幕上只剩一条 44dp 高的迷你曲线，
        // 用户根本不知道「点一下能展开」。
        Pressable(
          onTap: _togglePortfolioExpanded,
          borderRadius: BorderRadius.circular(AppRadius.chip),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _portfolioExpanded ? context.tr('wallet.portfolioCollapse') : context.tr('wallet.portfolioExpand'),
                  style: AppType.micro.copyWith(color: tone.heroTextFaint, fontWeight: FontWeight.w700),
                ),
                Icon(
                  // 箭头指示**点击后的动作方向**：
                  // 收起时点「展开」→ 图表往下展开，箭头朝下；
                  // 展开时点「收起」→ 图表往上收起，箭头朝上。
                  _portfolioExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                  size: 15,
                  color: tone.heroTextFaint,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// 展开态面板：完整大图 + 周期切换。
  ///
  /// 高度 170dp —— 和代币详情页的 `PriceChartCard(height: 168)` 基本一致，
  /// 两个页面的观感统一。
  Widget _portfolioExpandedPanel(Tone tone) {
    final series = _portfolioSeries;
    if (series == null || series.isEmpty) {
      return SizedBox(
        height: 34,
        child: Center(
          child: _portfolioLoading
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 10,
                      height: 10,
                      child: CircularProgressIndicator(strokeWidth: 1.5, color: tone.heroTextFaint),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      context.tr('wallet.portfolioLoading'),
                      style: AppType.micro.copyWith(color: tone.heroTextFaint),
                    ),
                  ],
                )
              : Text(context.tr('wallet.noPortfolioHistory'), style: AppType.micro.copyWith(color: tone.heroTextFaint)),
        ),
      );
    }

    final change = series.changePercent;
    final color = change >= 0 ? tone.heroUp : tone.heroDown;
    final priceSeries = series.toPriceSeries();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 期初 → 期末（单位：用户选的计价货币，余额精确到小数点后两位）。
        Text(
          '${Money.amount(series.first)} → ${Money.amount(series.last)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.figure(10.5, weight: FontWeight.w600, color: tone.heroTextSoft),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 170,
          width: double.infinity,
          child: PriceChart(
            series: priceSeries,
            height: 170,
            color: color,
            lineWidth: 2.0,
            // 蓝色渐变底上，坐标轴文字与网格都要换成半透明白，
            // 否则深色主题的深灰线画上去等于没画。
            gridColor: Colors.white.withValues(alpha: 0.12),
            textColor: Colors.white.withValues(alpha: 0.55),
            surfaceColor: Colors.transparent,
          ),
        ),
        const SizedBox(height: 8),
        _portfolioRangePicker(tone),
      ],
    );
  }

  /// 周期切换：1天 / 1周 / 1月 / 1年 / 全部。
  ///
  /// 做成整行等宽的分段控件：5 个选项挤在曲线旁边会换行，
  /// 放在下方整行排开，点击目标更大，也不会把曲线压得只剩 120dp。
  Widget _portfolioRangePicker(Tone tone) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Row(
        children: [
          for (final range in PortfolioRange.values)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _switchPortfolioRange(range),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _portfolioRange == range ? Colors.white.withValues(alpha: 0.16) : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadius.micro),
                  ),
                  child: Text(
                    range.label,
                    maxLines: 1,
                    overflow: TextOverflow.clip,
                    style: context.figure(
                      10,
                      weight: _portfolioRange == range ? FontWeight.w800 : FontWeight.w600,
                      color: _portfolioRange == range ? tone.heroText : tone.heroTextFaint,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _heroAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool primary = false,
  }) => Expanded(
    child: Pressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        height: 60,
        decoration: BoxDecoration(
          color: primary ? AppColors.suiBlue : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: primary ? null : Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: AppControl.iconLg, color: primary ? context.tone.onPrimary : Colors.white),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: primary ? context.tone.onPrimary : Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// 持仓分布：一条堆叠条 + 图例，比饼图更易读也更省空间。
  Widget _allocation() {
    final rows = _rows.where((r) => !r.isEmpty && prices[r.coinType] != null).toList();
    final total = _totalUsd;
    if (rows.isEmpty || total <= 0) return const SizedBox.shrink();
    final top = rows.take(4).toList();
    final rest = rows.length - top.length;
    // 分配图例用一组固定的品牌/语义色，不随主题变化：
    // 它是「分类色」而不是「状态色」，跟着主题变反而会让图例顺序错乱。
    const colors = [AppColors.suiBlue, AppColors.aqua, AppColors.violet, AppColors.warning];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.micro),
          child: SizedBox(
            height: 6,
            child: Row(
              children: [
                for (var i = 0; i < top.length; i++)
                  Expanded(
                    flex: ((top[i].token.amount * (prices[top[i].coinType]?.usd ?? 0) / total) * 1000).round().clamp(
                      1,
                      1000,
                    ),
                    child: Container(color: colors[i % colors.length]),
                  ),
                if (rest > 0) Expanded(flex: 12, child: Container(color: context.tone.line)),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpace.tight),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            for (var i = 0; i < top.length; i++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: colors[i % colors.length], shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '${top[i].token.symbol} ${((top[i].token.amount * (prices[top[i].coinType]?.usd ?? 0) / total) * 100).toStringAsFixed(1)}%',
                    style: context.figure(11, weight: FontWeight.w600, color: context.tone.textSoft),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget _activityPeek() {
    if (recent.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          context.tr('wallet.recentActivity'),
          action: context.tr('activity.all'),
          onAction: widget.onOpenActivity,
        ),
        const SizedBox(height: 10),
        ...recent
            .take(2)
            .map(
              (item) => ActivityTile(
                item: item,
                selfAddress: widget.controller.address,
                compact: true,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        DetailScreen(controller: widget.controller, kind: DetailKind.transaction, value: item.digest),
                  ),
                ),
              ),
            ),
      ],
    );
  }

  Widget _sectionSwitch() {
    final objects = overview?.objects.length ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiquidTabs<int>(
          value: section,
          height: 42,
          onChanged: (next) {
            if (next == section) return;
            setState(() {
              _sectionDir = next > section ? 1 : -1;
              section = next;
            });
          },
          tabs: [
            LiquidTab(value: 0, label: context.tr('wallet.tokens'), icon: Icons.token_rounded, badge: '${_rows.length}'),
            LiquidTab(value: 1, label: 'NFT', icon: Icons.grid_view_rounded, badge: '$objects'),
            LiquidTab(
              value: 2,
              label: context.tr('wallet.domains'),
              icon: Icons.alternate_email_rounded,
              badge: _domains.isEmpty ? null : '${_domains.length}',
            ),
          ],
        ),
        // 同步失败提示单独一行：塞进滑条右侧会把滑条挤窄，
        // 拖动距离一变，手感就不稳。
        if (refreshError != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Pressable(
              onTap: () => load(silent: true),
              borderRadius: BorderRadius.circular(AppRadius.xs),
              child: Row(
                children: [
                  Icon(Icons.sync_problem_rounded, size: AppControl.iconSm, color: context.tone.warning),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      context.tr('wallet.refreshFailedTap'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.micro.copyWith(color: context.tone.warning, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// 内容区：高度跟随 + 同向滑动淡入。
  ///
  /// 之前这里是 `section == 0 ? _tokenList() : _objectGrid()`，两个 sliver 直接替换，
  /// 切换瞬间内容凭空换掉 —— 用户原话「你给我搞成单页面了」，指的就是这个：
  /// 分段条有状态，但页面没有「切换」这件事发生。
  Widget _sectionBody() {
    return AnimatedSize(
      // 高度动画**必须**用单调曲线。`enter` 带 1.02 过冲，套在 SizeTween 上
      // 就是「列表长过头 2% 再缩回来」—— 卡片底边会明显颤一下。
      duration: const Duration(milliseconds: 280),
      curve: AppMotionCurves.flow,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 320),
        reverseDuration: const Duration(milliseconds: 170),
        switchInCurve: AppMotionCurves.flow,
        // 旧内容在前 60% 就淡完，避免两套列表长时间重叠成重影。
        // 旧内容必须**很快**消失。
        //
        // ⚠️ AnimatedSwitcher 给退场内容的是 `ReverseAnimation`：它的 value
        // 从 1 掉到 0。所以 `Interval(0, 0.2)` 不是「前 20% 淡出」，而是
        // 「value 掉到 0.2 以下才淡」—— 等于最后 20% 才消失，中间全程重叠。
        // 要前 20% 淡完，区间必须写在**高值段**：`Interval(0.78, 1)`。
        // 这一处写反过一次，90ms 那一帧新旧两套列表叠在一起，文字互相压。
        switchOutCurve: const Interval(0.78, 1, curve: Curves.easeOut),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [
            ...previous,
            ?current,
          ],
        ),
        transitionBuilder: (child, anim) {
          // 旧内容反向播放同一个 Tween，所以两者朝同一方向移动 —— 读起来是
          // 「新面板把旧面板推走」，而不是两套内容各自从相反方向钻进来。
          return FadeTransition(
            opacity: anim,
            child: SlideTransition(
              position: Tween<Offset>(begin: Offset(0.08 * _sectionDir, 0), end: Offset.zero).animate(anim),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(
          key: ValueKey(section),
          child: switch (section) {
            0 => _tokenBody(),
            1 => _objectBody(),
            _ => DomainsScreen(controller: widget.controller, embedded: true),
          },
        ),
      ),
    );
  }

  Widget _tokenBody() {
    final all = _rows;
    final query = _tokenQuery.trim().toLowerCase();
    // 搜索匹配三样：符号、元数据里的全名、coin type 原文。
    // 最后一项是为了让「粘贴 0x…::xxx::XXX 进来找」也能命中。
    final rows = query.isEmpty
        ? all
        : all.where((row) {
            final symbol = row.token.symbol.toLowerCase();
            final name = (_tokenNames[row.token.symbol] ?? '').toLowerCase();
            return symbol.contains(query) || name.contains(query) || row.coinType.toLowerCase().contains(query);
          }).toList();

    // 「查看已隐藏代币」放在**列表顶部**，不放底部。
    //
    // 用户原话：「我隐藏了代币，那我如何找到我已隐藏的代币？」
    // 旧实现把它排在代币列表最后一项 —— 代币一多就得翻过好几屏，
    // 隐藏完回头找根本看不见。放顶部才「隐藏完立刻能找到」。
    final showHidden = _hiddenCount > 0;
    final children = <Widget>[];
    // 顺序是刻意的：**隐藏入口永远第一**。
    // 用户原话「我隐藏了代币，如何找到已隐藏的代币」—— 搜索框不能挤到它前面，
    // 否则「隐藏完立刻能找到」这条就不成立了。
    if (showHidden) {
      children
        ..add(_hiddenEntry())
        ..add(const SizedBox(height: AppSpace.tight));
    }
    if (all.length > 6 || query.isNotEmpty) {
      children
        ..add(_tokenSearch())
        ..add(const SizedBox(height: AppSpace.tight));
    }
    if (rows.isEmpty && query.isNotEmpty) {
      children
        ..add(_noMatchCard(query))
        ..add(const SizedBox(height: AppSpace.tight));
    }
    for (final row in rows) {
      children
        ..add(_tokenTile(row))
        ..add(const SizedBox(height: AppSpace.tight));
    }
    children.add(_addTokenCard());
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  /// 代币搜索：默认不占地方，代币超过 6 个才出现。
  ///
  /// 只在钱包里搜（持仓 + 内置 + 自定义），不是全链搜索 —— 后者需要索引服务，
  /// 这里不假装有。
  Widget _tokenSearch() {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 18, color: tone.textFaint),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _searchCtrl,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: context.tr('token.searchHint'),
                hintStyle: TextStyle(fontSize: 13, color: tone.textFaint.withValues(alpha: 0.8)),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onChanged: (value) => setState(() => _tokenQuery = value),
            ),
          ),
          if (_tokenQuery.isNotEmpty)
            GestureDetector(
              onTap: () {
                _searchCtrl.clear();
                setState(() => _tokenQuery = '');
              },
              child: Icon(Icons.close_rounded, size: 17, color: tone.textFaint),
            ),
        ],
      ),
    );
  }

  Widget _hiddenEntry() {
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.symmetric(vertical: 13),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => HiddenTokensScreen(controller: widget.controller, balances: overview?.balances ?? []),
        ),
      ).then((_) {
        if (mounted) setState(() {});
      }),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.visibility_off_outlined, size: AppControl.iconSm, color: context.tone.accent),
          const SizedBox(width: 7),
          Text(
            '${context.tr('token.viewHidden')} ($_hiddenCount)',
            style: AppType.body.copyWith(color: context.tone.accent, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _noMatchCard(String query) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
      child: Column(
        children: [
          Icon(Icons.search_off_rounded, size: 22, color: tone.textFaint),
          const SizedBox(height: 8),
          Text(
            context.trArgs('token.noMatch', {'q': query}),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: tone.textSoft),
          ),
          const SizedBox(height: 4),
          Text(
            context.tr('token.noMatchHint'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11.5, height: 1.5, color: tone.textFaint),
          ),
        ],
      ),
    );
  }

  Widget _addTokenCard() {
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.symmetric(vertical: 13),
      onTap: _addCustomToken,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.add_rounded, size: AppControl.iconMd, color: context.tone.accent),
          const SizedBox(width: 6),
          Text(
            context.tr('token.addCustom'),
            style: AppType.body.copyWith(color: context.tone.accent, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _tokenTile(_TokenRow row) {
    final token = row.token;
    final quote = prices[row.coinType];
    final meta = TokenRegistry.metaOf(row.coinType);
    final verified = meta?.verified == true;
    final name = _tokenNames[token.symbol];
    // 持仓折算法币：没有报价时按 0 处理，绝不能出现 $NaN。
    final holdUsd = quote == null ? 0.0 : token.amount * quote.usd;
    final hasPrice = quote != null && quote.usd > 0;
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.insetTight, vertical: AppSpace.insetTight),
      onTap: () =>
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => AssetDetailScreen(controller: widget.controller, token: token, quote: quote),
            ),
          ).then((_) {
            if (mounted) setState(() {});
          }),
      // 长按 = 代币操作表（隐藏 / 安全评级）。
      //
      // 用户反馈：「那我怎么隐藏代币，长按隐藏吗？没有反应啊」——
      // 之前根本没有隐藏入口。现在长按就能拿到操作表。
      onLongPress: () => _showTokenActions(row, meta),
      child: Row(
        children: [
          TokenAvatar(
            symbol: token.symbol,
            iconUrl: meta?.iconUrl,
            coinType: row.coinType,
            size: 40,
            chainBadge: token.symbol == 'SUI',
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        token.symbol,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: -0.2),
                      ),
                    ),
                    if (name != null) ...[
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.micro.copyWith(color: context.tone.textFaint),
                        ),
                      ),
                    ],
                    if (verified) ...[
                      const SizedBox(width: 4),
                      Icon(Icons.verified_rounded, size: AppControl.iconSm, color: context.tone.accent),
                    ],
                    // 安全评级徽标。
                    //
                    // 用户诉求：「个个代币的安全性，应该有很多 api 对代币的安全性的
                    // 那些评估是吧」。Sui 链上没有现成的评级 API，
                    // 这里展示钱包本地推导的评级（点一下看依据）。
                    //
                    // ⚠️ 官方已认证的币不重复画（上面已经有对勾了）。
                    if (!verified) ...[
                      const SizedBox(width: 4),
                      TokenRiskBadge(coinType: row.coinType, onTap: () => showTokenRiskSheet(context, row.coinType)),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpace.hair),
                _priceLine(quote),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.tight),
          // 右侧金额列限宽：长余额（尤其是 9 位小数）在大字号下会把整行撑爆。
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 132),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  row.isEmpty ? '0' : token.formatted,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: context.money(
                    15,
                    weight: FontWeight.w800,
                    color: row.isEmpty ? context.tone.textFaint : context.tone.text,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  row.isEmpty
                      ? context.tr('wallet.notHeld')
                      : (hasPrice ? '≈ ${Money.format(holdUsd)}' : context.tr('common.noQuote')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: context.figure(11, weight: FontWeight.w600, color: context.tone.textFaint),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 代币长按操作表。
  ///
  /// 用户反馈：「那我怎么隐藏代币，长按隐藏吗？没有反应啊」——
  /// 之前**根本没有隐藏入口**：`token.hide` / `token.hideThis` 这两个文案
  /// 在整个代码库里从未被引用，`setTokenHidden` 只被「已隐藏代币」页调用
  /// （用来取消隐藏），所以用户无论如何都隐藏不了。
  ///
  /// 现在长按代币行 → 底部操作表 → 隐藏，并给一个「撤销」兜底。
  Future<void> _showTokenActions(_TokenRow row, TokenMeta? meta) async {
    final symbol = row.token.symbol;
    final action = await showLiquidSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        Widget item(String value, IconData icon, String label, {bool danger = false}) => ListTile(
          leading: Icon(icon, size: 20, color: danger ? sheetContext.tone.danger : sheetContext.tone.textSoft),
          title: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: danger ? sheetContext.tone.danger : null,
            ),
          ),
          onTap: () => Navigator.pop(sheetContext, value),
        );

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: TokenAvatar(symbol: symbol, iconUrl: meta?.iconUrl, coinType: row.coinType, size: 40),
                title: Text(symbol, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                subtitle: Text(
                  context.tr('token.hideHint'),
                  style: AppType.micro.copyWith(color: sheetContext.tone.textFaint),
                ),
              ),
              const Divider(height: 8),
              // 兑换放在长按菜单第一项：用户原话「代币页面为什么没有去兑换？
              // 点击直接跳转到兑换页面，刚好是这个代币」。详情页里也有，
              // 但列表里长按就能换是最短路径。
              item('swap', Icons.swap_horiz_rounded, context.tr('asset.swap')),
              const Divider(height: 8),
              item('hide', Icons.visibility_off_outlined, context.tr('token.hideThis'), danger: true),
              item('risk', Icons.shield_outlined, context.tr('token.risk.title')),
              const Divider(height: 8),
              item('cancel', Icons.close_rounded, context.tr('common.cancel')),
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
    if (!mounted || action == null) return;

    switch (action) {
      case 'hide':
        await _hideToken(row);
        break;
      case 'risk':
        showTokenRiskSheet(context, row.coinType);
        break;
      case 'swap':
        _openSwap(row.coinType);
        break;
      default:
        break;
    }
  }

  /// 打开兑换页，预设交易对：本币 → SUI（SUI 自己则 → USDC）。
  ///
  /// 不钉池子：列表页没查过池子，硬塞一个 id 反而可能指错。
  /// 详情页那条路径查过池子，才钉。
  void _openSwap(String coinType) {
    final isSui = coinType == suiCoinType;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwapScreen(
          controller: widget.controller,
          initialFromType: coinType,
          initialToType: isSui ? defaultSwapTarget : suiCoinType,
        ),
      ),
    );
  }

  /// 隐藏代币，并给一个「撤销」的兜底。
  ///
  /// 隐藏会立刻改变总资产与 K 线口径（见 `_currentBalances` / `_totalUsd`），
  /// 万一手滑就是「我的钱不见了」——所以必须给一条退路。
  Future<void> _hideToken(_TokenRow row) async {
    final symbol = row.token.symbol;
    await widget.controller.setTokenHidden(row.coinType, true);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(context.tr('token.hiddenToast').replaceAll('{symbol}', symbol)),
          duration: const Duration(seconds: 4),
          action: SnackBarAction(
            label: context.tr('common.undo'),
            onPressed: () => widget.controller.setTokenHidden(row.coinType, false),
          ),
        ),
      );
  }

  /// 单价行：`$3.42 · +2.1%`，无报价时给出明确文案而不是留白。
  Widget _priceLine(PriceQuote? quote) {
    if (quote == null || quote.usd <= 0) {
      return Text(context.tr('common.noQuote'), style: AppType.micro.copyWith(color: context.tone.textFaint));
    }
    final up = quote.change24h >= 0;
    return Row(
      children: [
        Flexible(
          child: Text(
            Money.price(quote.usd),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.figure(11.5, weight: FontWeight.w700, color: context.tone.textSoft),
          ),
        ),
        Text(' · ', style: AppType.micro.copyWith(color: context.tone.textFaint)),
        Text(
          '${up ? '+' : ''}${quote.change24h.toStringAsFixed(2)}%',
          style: context.figure(11, weight: FontWeight.w800, color: up ? context.tone.up : context.tone.down),
        ),
      ],
    );
  }

  static final _coinTypePattern = RegExp(r'^0x[0-9a-fA-F]{64}::[a-zA-Z_][a-zA-Z0-9_]*::[A-Za-z][A-Za-z0-9_]*$');

  static bool _isValidCoinType(String value) => _coinTypePattern.hasMatch(value);

  Future<void> _addCustomToken() async {
    final input = TextEditingController();
    final ok = await showLiquidSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(sheetContext).viewInsets.bottom + 24),
        child: StatefulBuilder(
          builder: (sheetContext, setSheetState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('token.addCustom'), style: sheetContext.text.titleLarge),
              const SizedBox(height: 6),
              Text(
                context.tr('token.customTypeHint'),
                style: TextStyle(fontSize: 12, color: context.tone.textFaint, height: 1.5),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: input,
                autocorrect: false,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                decoration: InputDecoration(
                  hintText: context.tr('token.customHint'),
                  prefixIcon: const Icon(Icons.token_outlined, size: 18),
                ),
                onChanged: (_) => setSheetState(() {}),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _isValidCoinType(input.text.trim()) ? () => Navigator.pop(sheetContext, true) : null,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(context.tr('token.add')),
                style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
              ),
            ],
          ),
        ),
      ),
    );
    final coinType = input.text.trim();
    input.dispose();
    if (ok != true || !mounted) return;
    if (TokenRegistry.metaOf(coinType) != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('token.alreadyExists'))));
      return;
    }
    Map<String, String?> meta;
    try {
      meta = await SuiApi.instance.coinMetadata(coinType, network: widget.controller.network);
    } catch (exception) {
      // 链上元数据读不到（代币类型写错 / 节点异常 / 该币没有 CoinMetadata）：
      // **不要阻断添加** —— 用户可能就是要加一个还没有 CoinMetadata 的币。
      // 用 Coin Type 的末段当符号、6 位小数当精度，先把它加进来，
      // 之后余额上链会自动纠正精度。
      if (!mounted) return;
      final fallbackSymbol = coinType.split('::').last.toUpperCase();
      final cached = CoinMetadataCache.decimalsOf(coinType);
      try {
        await widget.controller.addCustomToken(coinType, TokenMeta(symbol: fallbackSymbol, decimals: cached ?? 6));
      } catch (failure) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${context.tr('common.failed')}: $failure')));
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('token.added'))));
      await load(silent: true);
      if (mounted) setState(() {});
      return;
    }
    if (!mounted) return;
    final symbol = (meta['symbol'] ?? coinType.split('::').last).toUpperCase();
    final decimals = int.tryParse(meta['decimals'] ?? '');
    if (decimals == null) {
      // ⚠️ 链上 `coinMetadata` 对部分代币**不返回 decimals**。
      // 之前这里直接报错「元数据获取失败」，于是「添加代币」按钮
      // 看起来毫无反应 —— 用户反馈「添加代币添加后没有显示」。
      //
      // 正确做法：decimals 拿不到时**不要阻断添加**。
      // 1) 先看缓存里有没有链上读过的真值；
      // 2) 再按 Sui 生态惯例用 6 位（Sui 上绝大多数非 SUI 代币是 6 位）；
      // 3) 之后余额一上链，`_enrichDecimals` 会用真实值纠正。
      final cached = CoinMetadataCache.decimalsOf(coinType);
      final fallback = cached ?? 6;
      try {
        await widget.controller.addCustomToken(
          coinType,
          TokenMeta(symbol: symbol, decimals: fallback, iconUrl: meta['iconUrl']),
        );
      } catch (exception) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${context.tr('common.failed')}: $exception')));
        return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('token.added'))));
      await load(silent: true);
      if (mounted) setState(() {});
      return;
    }
    try {
      await widget.controller.addCustomToken(
        coinType,
        TokenMeta(symbol: symbol, decimals: decimals, iconUrl: meta['iconUrl']),
      );
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${context.tr('common.failed')}: $exception')));
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('token.added'))));
    await load(silent: true);
    if (mounted) setState(() {});
  }

  /// 打开一个持有对象。SuiNS 的 `SuinsRegistration` 先去域名页，
  /// 反查不到（节点异常 / 已销毁）再退回普通对象详情。
  Future<void> _openObject(ChainObject object) async {
    if (object.type == SuiNsRegistry.registrationType) {
      final domain = await SuiNsRegistry.byNftId(object.id, network: widget.controller.network);
      if (!mounted) return;
      if (domain != null) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => DomainDetailScreen(controller: widget.controller, domain: domain),
          ),
        );
        if (mounted) await _loadDomains(widget.controller.address ?? '', widget.controller.network);
        return;
      }
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.object, value: object.id),
      ),
    );
  }

  Widget _objectBody() {
    final objects = overview?.objects ?? [];
    if (objects.isEmpty) {
      return MessageView(
          icon: Icons.auto_awesome_outlined,
          title: context.tr('wallet.noNft'),
          message: context.tr('wallet.noNftHint'),
          tone: context.tone.textFaint,
        );
    }
    return GridView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.78,
      ),
      itemCount: objects.length,
      itemBuilder: (context, index) {
        final object = objects[index];
        final isDomain = object.type == SuiNsRegistry.registrationType;
        return GlassCard(
          padding: EdgeInsets.zero,
          radius: AppRadius.md,
          onTap: () => _openObject(object),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.md)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (object.imageUrl == null)
                        Container(
                          color: context.tone.surfaceAlt,
                          child: Icon(
                            isDomain ? Icons.alternate_email_rounded : Icons.auto_awesome_rounded,
                            color: context.tone.textFaint,
                            size: 32,
                          ),
                        )
                      else
                        Image.network(
                          object.imageUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            color: context.tone.surfaceAlt,
                            child: Icon(Icons.broken_image_outlined, color: context.tone.textFaint),
                          ),
                        ),
                      // SuiNS 的对象是域名而不是图片 NFT：必须一眼看出来，
                      // 否则用户会当成一张图，找不到「改解析地址」在哪。
                      if (isDomain)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Tag(context.tr('wallet.domains'), color: context.tone.accent),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      object.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      objectTypeName(object),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.micro.copyWith(color: context.tone.textFaint),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Hero 背景的同心水波纹：三圈极淡的白色弧线，负责「材质感」而不是装饰。
class _RippleBackdrop extends CustomPainter {
  const _RippleBackdrop({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.92, size.height * 0.06);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final radius in [size.width * 0.42, size.width * 0.62, size.width * 0.84]) {
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RippleBackdrop old) => old.color != color;
}

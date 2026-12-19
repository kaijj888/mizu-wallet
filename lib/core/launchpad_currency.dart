/// 打狗模块计价单位（`$ / SUI` 开关）与「不造假汇率」规则。
///
/// 需求 §二.4 / §六.3：
/// - 首页右上角保留 `$ / SUI` 开关，切换后列表市值、成交流金额、详情价格一起变；
/// - **断网时自动显示 SUI，不造假汇率**：没有可信的 SUI/USD 报价时，
///   即使开关在 `$` 也强制回退到 SUI 单位，绝不用写死的汇率换算出一个假 `$`；
/// - 顶部成交卡片「有 SUI 报价显示 `$`，没报价退回 SUI 单位」同规则。
///
/// 计价单位只影响打狗模块，不改全局 [Money]（全局 11 种法币），互不打架。
library;

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart' show suiCoinType;
import 'price_service.dart' show PriceService;
import 'currency.dart' show Money;
import 'price_notation.dart' show PriceNotation;

/// 打狗模块计价单位。
enum LaunchPriceUnit { fiat, sui }

class LaunchpadCurrency {
  LaunchpadCurrency._();
  static final LaunchpadCurrency instance = LaunchpadCurrency._();

  static const _keyUnit = 'launchpad.priceUnit.v1';
  static const Duration maxQuoteAge = Duration(minutes: 10);

  LaunchPriceUnit _unit = LaunchPriceUnit.fiat;

  /// 用户选择的单位（可能存在，但不一定生效 —— 见 [effectiveUnit]）。
  LaunchPriceUnit get selectedUnit => _unit;

  /// 当前 SUI/USD 报价（来自真实行情源）。为 null 表示没有可信报价。
  double? _suiUsd;
  DateTime? _suiUsdAt;

  /// 通知 UI 单位/汇率变化。
  final List<void Function()> _listeners = [];
  void addListener(void Function() fn) => _listeners.add(fn);
  void removeListener(void Function() fn) => _listeners.remove(fn);
  void _notify() {
    for (final fn in List.of(_listeners)) {
      fn();
    }
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _unit = prefs.getString(_keyUnit) == 'sui'
          ? LaunchPriceUnit.sui
          : LaunchPriceUnit.fiat;
    } catch (_) {
      _unit = LaunchPriceUnit.fiat;
    }
    refreshSuiUsd();
  }

  Future<void> setUnit(LaunchPriceUnit unit) async {
    _unit = unit;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyUnit, unit.name);
    } catch (_) {}
    _notify();
  }

  Future<void> toggle() => setUnit(
        _unit == LaunchPriceUnit.fiat
            ? LaunchPriceUnit.sui
            : LaunchPriceUnit.fiat,
      );

  /// 从真实行情源刷新 SUI/USD。拿不到就置空（下次回退 SUI），绝不保留旧值充数。
  void refreshSuiUsd() {
    final quote = PriceService.cachedQuote(suiCoinType);
    final usd = quote?.usd;
    // 可信判据：正数报价即可。source 允许为空（部分回退路径不填），
    // 但不接受 0 / 负数 —— 那正是「造假汇率」最常见的形态。
    if (usd != null && usd > 0) {
      _suiUsd = usd;
      _suiUsdAt = DateTime.now();
    } else {
      _suiUsd = null;
      _suiUsdAt = null;
    }
    _notify();
  }

  /// 是否有可信、未过期的 SUI/USD 报价。
  bool get hasSuiUsd {
    if (_suiUsd == null || _suiUsdAt == null) return false;
    if (DateTime.now().difference(_suiUsdAt!) > maxQuoteAge) return false;
    return _suiUsd! > 0;
  }

  double? get suiUsd => hasSuiUsd ? _suiUsd : null;

  /// 真正生效的单位：断网/无报价时强制 SUI，不造假汇率。
  LaunchPriceUnit get effectiveUnit =>
      (_unit == LaunchPriceUnit.fiat && hasSuiUsd)
          ? LaunchPriceUnit.fiat
          : LaunchPriceUnit.sui;

  /// 开关显示的是「用户所选」，但带一个回退提示由 UI 决定是否展示。
  bool get isFallback => _unit == LaunchPriceUnit.fiat && !hasSuiUsd;

  /// 把 SUI 金额换算成当前生效单位的**展示字符串**。
  ///
  /// - 生效 `$`：用全局法币 [Money] 按真实 SUI/USD 换算；
  /// - 生效 SUI：直接显示 SUI 数值 + 单位，不做任何汇率换算。
  String format(double suiAmount, {bool compact = true, bool withSymbol = true}) {
    if (effectiveUnit == LaunchPriceUnit.fiat && _suiUsd != null) {
      final fiat = Money.format(suiAmount * _suiUsd!, withSymbol: withSymbol);
      return fiat;
    }
    final value = compact
        ? _compactSui(suiAmount)
        : _plainSui(suiAmount);
    return withSymbol ? '$value SUI' : value;
  }

  /// 顶部成交卡片用：有 `$` 报价显示法币，否则退回 SUI 单位。
  /// 不写死汇率：拿不到 suiUsd 就一定走 SUI 分支。
  String formatTrade(double suiAmount) => format(suiAmount, compact: true);

  static String _compactSui(double v) {
    if (v.abs() >= 1e9) return '${(v / 1e9).toStringAsFixed(2)}B';
    if (v.abs() >= 1e6) return '${(v / 1e6).toStringAsFixed(2)}M';
    if (v.abs() >= 1e3) return '${(v / 1e3).toStringAsFixed(1)}K';
    return _plainSui(v);
  }

  /// 小数价格：< 1e-4 走小数角标（`0.0₅9497`），其余给足有效位再去尾零。
  ///
  /// 旧实现把 < 0.0001 的价格输出成 `1.86e-5`，用户看不懂，也和 OKX 的
  /// `0.000032745` 完全不是一个东西。角标记法和 TradingView / gmgn 一致，
  /// 一个屏宽就能读完 4 位有效数字。
  static String _plainSui(double v) {
    if (v == 0) return '0';
    if (v.abs() >= 1) return v.toStringAsFixed(2);
    if (v.abs() >= 0.0001) return _trimZeros(v.toStringAsFixed(6));
    return PriceNotation.of(v, significantDigits: 5).plain;
  }

  static String _trimZeros(String s) {
    if (!s.contains('.')) return s;
    var out = s.replaceAll(RegExp(r'0+$'), '');
    if (out.endsWith('.')) out = '${out}0';
    return out;
  }

  /// 单位标签（`$` 用当前法币符号 / `SUI`）。
  String get unitLabel => effectiveUnit == LaunchPriceUnit.fiat
      ? Money.currency.symbol
      : 'SUI';

  /// 测试注入点。
  void configureForTest({LaunchPriceUnit? unit, double? suiUsd}) {
    if (unit != null) _unit = unit;
    if (suiUsd != null) {
      _suiUsd = suiUsd;
      _suiUsdAt = DateTime.now();
    } else {
      _suiUsd = null;
      _suiUsdAt = null;
    }
  }
}

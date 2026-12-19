import 'package:shared_preferences/shared_preferences.dart';

/// 兑换页的交易预设（滑点 / 优先费）。
///
/// 存在 `shared_preferences` 里而不是页面 State 里：用户调过一次「最高 2% +
/// 快速」之后，下次再进兑换页还是这套参数，不用每次重设。
enum SwapPreset {
  /// 滑点跟聚合器返回的 deviation_ratio 走，优先费用市场档。
  auto,

  /// 用户自己选滑点策略与优先费档位。
  manual,
}

enum SlippageMode {
  /// 动态：跟随报价里的 deviation_ratio。
  dynamicRate,

  /// 最高：给一个上限，实际滑点不超过它。
  capped,

  /// 固定：一直用这个值。
  fixed,
}

enum PriorityTier {
  market,
  fast,
  turbo,
  custom,
}

class SwapSettings {
  const SwapSettings({
    this.preset = SwapPreset.auto,
    this.slippageMode = SlippageMode.dynamicRate,
    this.slippageMax = 5.0,
    this.slippageFixed = 0.5,
    this.priority = PriorityTier.market,
    this.priorityCustom = marketPriority,
  });

  static const _kPreset = 'swap.preset';
  static const _kSlippageMode = 'swap.slippageMode';
  static const _kSlippageMax = 'swap.slippageMax';
  static const _kSlippageFixed = 'swap.slippageFixed';
  static const _kPriority = 'swap.priority';
  static const _kPriorityCustom = 'swap.priorityCustom';

  /// 拿不到 deviation_ratio 时的兜底滑点（百分比）。
  static const fallbackSlippage = 0.5;

  /// 各优先档的预算（SUI）。
  static const marketPriority = 0.001;
  static const fastPriority = 0.005;
  static const turboPriority = 0.01;

  static const maxSlippageLimit = 50.0;

  final SwapPreset preset;
  final SlippageMode slippageMode;
  final double slippageMax;
  final double slippageFixed;
  final PriorityTier priority;
  final double priorityCustom;

  SwapSettings copyWith({
    SwapPreset? preset,
    SlippageMode? slippageMode,
    double? slippageMax,
    double? slippageFixed,
    PriorityTier? priority,
    double? priorityCustom,
  }) =>
      SwapSettings(
        preset: preset ?? this.preset,
        slippageMode: slippageMode ?? this.slippageMode,
        slippageMax: slippageMax ?? this.slippageMax,
        slippageFixed: slippageFixed ?? this.slippageFixed,
        priority: priority ?? this.priority,
        priorityCustom: priorityCustom ?? this.priorityCustom,
      );

  /// 实际使用的滑点百分比。
  ///
  /// 自动档一律用动态值；手动档按用户选的策略取值。
  double slippagePercent(double dynamicPercent) {
    final dynamic = dynamicPercent > 0 ? dynamicPercent : fallbackSlippage;
    if (preset == SwapPreset.auto) return dynamic;
    return switch (slippageMode) {
      SlippageMode.dynamicRate => dynamic,
      SlippageMode.capped => slippageMax.clamp(0.01, maxSlippageLimit).toDouble(),
      SlippageMode.fixed => slippageFixed.clamp(0.01, maxSlippageLimit).toDouble(),
    };
  }

  /// 优先费预算（SUI）。自动档固定走市场档。
  double priorityBudget() {
    if (preset == SwapPreset.auto) return marketPriority;
    return switch (priority) {
      PriorityTier.market => marketPriority,
      PriorityTier.fast => fastPriority,
      PriorityTier.turbo => turboPriority,
      PriorityTier.custom => priorityCustom < 0 ? 0.0 : priorityCustom,
    };
  }

  static Future<SwapSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return SwapSettings(
        preset: _enumByName(SwapPreset.values, prefs.getString(_kPreset)) ?? SwapPreset.auto,
        slippageMode: _enumByName(SlippageMode.values, prefs.getString(_kSlippageMode)) ?? SlippageMode.dynamicRate,
        slippageMax: _positive(prefs.getDouble(_kSlippageMax), 5.0),
        slippageFixed: _positive(prefs.getDouble(_kSlippageFixed), 0.5),
        priority: _enumByName(PriorityTier.values, prefs.getString(_kPriority)) ?? PriorityTier.market,
        priorityCustom: _nonNegative(prefs.getDouble(_kPriorityCustom), marketPriority),
      );
    } catch (_) {
      // 本地存储不可用（首次启动 / 平台通道异常）时退回默认预设，不影响兑换。
      return const SwapSettings();
    }
  }

  Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPreset, preset.name);
      await prefs.setString(_kSlippageMode, slippageMode.name);
      await prefs.setDouble(_kSlippageMax, slippageMax);
      await prefs.setDouble(_kSlippageFixed, slippageFixed);
      await prefs.setString(_kPriority, priority.name);
      await prefs.setDouble(_kPriorityCustom, priorityCustom);
    } catch (_) {
      // 写失败只影响「下次记住」，当前这套设置本次依然有效。
    }
  }

  static T? _enumByName<T extends Enum>(List<T> values, String? name) {
    if (name == null) return null;
    for (final value in values) {
      if (value.name == name) return value;
    }
    return null;
  }

  static double _positive(double? value, double fallback) =>
      value != null && value > 0 ? value : fallback;

  static double _nonNegative(double? value, double fallback) =>
      value != null && value >= 0 ? value : fallback;
}

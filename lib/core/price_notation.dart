/// 全站统一的小额价格记法（对齐 gmgn.ai 的下标写法）。
///
/// ## 为什么要有这个文件
///
/// 旧实现把 `0.00004` 渲染成 `0.0（4）4` —— 括号里的「4」既不是数字、
/// 也不是科学计数法，用户完全读不懂，而且每个页面各写一套，
/// 位数一变就串味。这里把规则收口成唯一一处：
///
/// - 当「第一个非零数字前的连续 0」≥ 4 个（即 `|v| < 1e-4`）时，
///   用 `0.0` + 下标(连续 0 的个数) + 有效数字表示：
///   `0.00004 → 0.0₄4`，`0.00000123 → 0.0₅123`。
/// - 其余量级按有效数字输出常规小数，绝不出现括号形式。
///
/// [PriceNotation] 是**结构化结果**：UI 若要画真正的下标（而不是依赖
/// Unicode 字形，某些字体缺字会渲染成方块），用 [head]/[zeroCount]/[tail]
/// 自己排版；纯文本场景直接用 [plain]。
library;

import 'dart:math' as math;

/// Unicode 下标数字。纯文本降级、日志、单测使用。
const kSubscriptDigits = <String>[
  '₀', '₁', '₂', '₃', '₄', '₅', '₆', '₇', '₈', '₉',
];

/// 小数角标是否启用的阈值：连续 0 达到这个数就走下标记法。
const kNotationZeroThreshold = 4;

/// 结构化价格记法。
class PriceNotation {
  const PriceNotation._({
    required this.head,
    required this.zeroCount,
    required this.tail,
    required this.sign,
    required this.subscripted,
    required this.linear,
  });

  /// 下标前的固定前缀，恒为 `0.0`。
  final String head;

  /// 需要作为下标显示的「连续 0 的个数」（如 `0.00004` → 4）。
  final int zeroCount;

  /// 下标之后的有效数字串（已去掉尾部无意义的 0）。
  final String tail;

  /// 负号 `''` 或 `'-'`。
  final String sign;

  /// 是否使用下标记法。
  final bool subscripted;

  /// 线性（无下标）完整值，用于复制、无障碍朗读、排序比较。
  final String linear;

  /// 可直接显示的纯文本，如 `0.0₄4`。
  String get plain => subscripted
      ? '$sign$head${_sub(zeroCount)}$tail'
      : '$sign$linear';

  /// 无障碍 / 剪贴板文本（不含下标字形）。
  String get accessible => (linear == '—' || linear == '∞')
      ? linear
      : '$sign$linear';

  static String _sub(int n) => n
      .toString()
      .split('')
      .map((c) => kSubscriptDigits[int.parse(c)])
      .join();

  /// 把一个价格解析成记法。[significantDigits] 只作用于下标记法的
  /// 有效数字位数；常规量级按定点小数展示，不套「N 位有效数字」
  /// （否则 `1.2345` 会被砍成 `1.234`，白白丢精度）。
  static PriceNotation of(double value, {int significantDigits = 4}) {
    final sig = significantDigits.clamp(1, 10);
    if (value.isNaN) return _flat('—');
    if (value.isInfinite) return _flat(value.isNegative ? '-∞' : '∞');
    if (value == 0) return _flat('0');

    final sign = value < 0 ? '-' : '';
    final v = value.abs();

    // 用科学计数法**仅判断量级**：小数点后连续 0 的个数 = -exp - 1。
    // 直接用 toString() 在极小数上会自动切成 `4e-5`，位数随平台漂移。
    final sci = v.toStringAsExponential(sig - 1); // 例 `4.000e-5`
    final eIdx = sci.indexOf('e');
    final exp = eIdx < 0 ? null : int.tryParse(sci.substring(eIdx + 1));
    final zeroCount = exp == null ? 0 : -exp - 1;

    if (exp != null && exp < 0 && zeroCount >= kNotationZeroThreshold) {
      final mantissa = sci.substring(0, eIdx).replaceAll('.', '');
      final digits = _trimTrailingZeros(mantissa);
      final safeDigits = digits.isEmpty ? '0' : digits;
      final linear = '0.${'0' * zeroCount}$safeDigits';
      return PriceNotation._(
        head: '0.0',
        zeroCount: zeroCount,
        tail: safeDigits,
        sign: sign,
        subscripted: true,
        linear: linear,
      );
    }

    // 常规量级：定点小数（10 位足够覆盖 1e-4 以上所有价格），去尾零。
    return _flat(_trimFraction(v), sign: sign);
  }

  /// 定点小数 + 去尾零；`toStringAsFixed` 会把浮点尾噪固定在小数位里，
  /// 去掉多余的 0 后一并消失，不会露出 `0.30000000000000004`。
  static String _trimFraction(double v) {
    final s = v.toStringAsFixed(10);
    if (!s.contains('.')) return s;
    var end = s.length;
    while (end > 0 && s[end - 1] == '0') {
      end--;
    }
    if (end > 0 && s[end - 1] == '.') end--;
    return s.substring(0, end);
  }

  static PriceNotation _flat(String linear, {String sign = ''}) =>
      PriceNotation._(
        head: '0.0',
        zeroCount: 0,
        tail: '',
        sign: sign,
        subscripted: false,
        linear: linear,
      );

  static String _trimTrailingZeros(String s) {
    var end = s.length;
    while (end > 1 && s[end - 1] == '0') {
      end--;
    }
    return s.substring(0, end);
  }
}

/// 便捷函数：直接拿可显示的纯文本。
String formatPriceNotation(double value, {int significantDigits = 4}) =>
    PriceNotation.of(value, significantDigits: significantDigits).plain;

/// 紧凑价格文本：`9.50e-6`、`0.0120`、`12.34`。
///
/// 为什么不直接用 [PriceNotation.plain]：它靠 Unicode 下标字形（`0.0₆95`），
/// 而中文字体（Noto Sans CJK / 多数国产 ROM）根本没有 `₀₋₉` 这些码位，
/// 渲染出来是一排方块 —— 在列表卡片、成交记录这种小字号场景里尤其明显。
/// 工程记法每个字体都有，而且交易软件里通用，读者不会误解。
String formatCompactPrice(double v, {int digits = 3}) {
  if (!v.isFinite || v <= 0) return '—';
  if (v >= 1000) return v.toStringAsFixed(0);
  if (v >= 1) return v.toStringAsFixed(2);
  if (v >= 0.01) return v.toStringAsFixed(4);
  final exp = (math.log(v) / math.ln10).floor();
  final mant = v / math.pow(10, exp);
  return '${mant.toStringAsFixed(digits - 1)}e$exp';
}

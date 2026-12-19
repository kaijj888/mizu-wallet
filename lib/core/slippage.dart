/// 统一滑点 + 优先费逻辑（兑换页 / 打狗页 / 发射配置页共用同一套）。
///
/// ## 链上依据（Sui 官方文档，2026-11-06 复核）
///
/// ### 滑点保护：`min_amount_out`
/// `https://docs.sui.io/develop/transaction-payment/` 原文：
///
/// > "The swap examples in this section pass `0` as the minimum output.
/// >  A minimum output of `0` accepts any swap result, so the transaction
/// >  gives you no slippage protection. Set a real minimum output before you
/// >  run this code."
/// >
/// > "If any step fails (slippage breach, paused pool, invalid address), the
/// >  entire transaction reverts." / "All-or-nothing: If any command fails,
/// >  the entire PTB reverts."
///
/// 链上滑点保护**只有一个参数** `min_amount_out`，由链下算好后传入，
/// Move 合约 `assert!(actual_out >= min_amount_out)`，不满足整笔 PTB abort。
///
/// ### 优先费：Tip（真实存在）
/// `https://docs.sui.io/concepts/tokenomics/gas-in-sui` 原文：
///
/// > "`ComputationPrice[τ] = ReferencePrice + Tip[τ]`"
/// > "when a user submits a gas price **above** the ReferencePrice, think of
/// >  the difference as **a tip paid to the network in order to get higher
/// >  priority**."
/// > "users are **not expected to pay tips** and the vast majority of
/// >  transactions have gas prices equal to ReferencePrice."
///
/// 所以 tip 默认 0（= 参考价），需要抢跑才加价；换算见 `priority_fee.dart`，
/// 由 `tx.setGasPrice(...)` 真实写进交易，不是装饰。
///
/// ## 本模块口径
///
/// - **自动**：跟随报价 `deviation_ratio`，并按 `cap` 做系统兜底。
/// - **手动**：滑条同时设「滑点」与「优先费」两项（用户明确不要第三个 tab）。
/// - **[maxPercent] = 100%**：用户明确要求滑点滑条上限是 100（此前擅自收到 50 是错的）。
///   但 100% 容差等价于 `min_amount_out = 0`（官方明示零保护），
///   因此到达 100 时 UI 必须显示**破盾**警示，不能静默通过（见 [isUnprotected]）。
/// - **手动档不再被 cap 偷偷收紧**：用户自己拖到的值直接决定 `min_amount_out`，
///   否则滑条拉到 100 却被内部 clamp 到 20，会变成"滑条坏了"的假象。
///   `cap` 只用于自动档对异常报价建议值的兜底。
library;

import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import 'priority_fee.dart' show PriorityFee;

/// 使用滑点组件的页面，决定默认值与持久化 key 前缀。
enum SlippageScope { swap, launchpad, launchCreate }

/// 两档互斥：自动（跟随报价） / 手动（滑点 + 优先费双滑条）。
/// 旧名 `fixed` 已改为 `manual`（用户："把固定改成手动"）。
enum SlippageMode { auto, manual }

class SlippageConfig {
  const SlippageConfig({
    required this.scope,
    SlippageMode? mode,
    this.fixedPercent,
    this.capPercent,
    this.priorityFeeSui,
  }) : _mode = mode;

  final SlippageScope scope;
  final SlippageMode? _mode;

  /// 未显式指定时按页面定默认档（兑换=自动，打狗/发射=手动）。
  SlippageMode get mode => _mode ?? defaultMode(scope);

  /// 手动模式的滑点百分比；null 表示用该页面默认值。
  final double? fixedPercent;

  /// 保护上限（百分比）；null 表示用该页面默认值。
  /// 它**真正参与** [appliedPercent]，进而决定链上 `min_amount_out`。
  final double? capPercent;

  /// 优先费 tip（单位 SUI），范围 0~2，默认 0（按参考价提交）。
  /// 真正写进 `tx.setGasPrice`，见 `priority_fee.dart`。
  final double? priorityFeeSui;

  static const double minPercent = 0.1;

  /// 滑条上限：**100%**（用户 2026-11-06 明确：「最高是 100」）。
  /// 100% 容差 == `min_amount_out = 0`，等于放弃滑点保护，因此
  /// [isUnprotected] 为 true 时 UI 必须显示破盾警示，不能当成普通档位。
  static const double maxPercent = 100.0;

  /// 到达该值即视为「无滑点保护」（允许浮点误差）。
  static const double unprotectedPercent = 100.0;

  static bool isUnprotected(double percent) =>
      percent >= unprotectedPercent - 0.05;

  static double defaultFixed(SlippageScope scope) => switch (scope) {
        SlippageScope.swap => 0.5,
        SlippageScope.launchpad => 30.0,
        SlippageScope.launchCreate => 30.0,
      };

  /// 自动档的系统兜底上限。默认 100（不额外收紧，让自动值原样生效），
  /// 手动档根本不看这个值（见 [appliedPercent]）。
  static double defaultCap(SlippageScope scope) => 100.0;

  static SlippageMode defaultMode(SlippageScope scope) => switch (scope) {
        // 兑换页默认 0.5%，打狗/发射默认 30%（用户：同一套页面，只差默认值）。
        SlippageScope.swap => SlippageMode.manual,
        SlippageScope.launchpad => SlippageMode.manual,
        SlippageScope.launchCreate => SlippageMode.manual,
      };

  double get fixed =>
      (fixedPercent ?? defaultFixed(scope)).clamp(minPercent, maxPercent).toDouble();
  double get cap =>
      (capPercent ?? defaultCap(scope)).clamp(minPercent, maxPercent).toDouble();

  /// 优先费（SUI），永远被收敛到 0~2，NaN/越界回落默认 0。
  ///
  /// 这是「用户手动设定的值」，**不是**这一单实际提交的值 ——
  /// 自动档不花这笔钱，见 [effectiveTipSui]。
  double get tipSui =>
      PriorityFee.clampSui(priorityFeeSui ?? PriorityFee.defaultSui);

  /// 这一单**真正会写进交易**的优先费（SUI）。
  ///
  /// 自动档 = 0：自动档的语义是「跟随报价 · 无需设定」，按参考价提交
  /// （`gas price = ReferencePrice + Tip`，Tip=0）。用户 2026-11-08 反馈
  /// 「手动改的优先费，切换到自动没有刷新调整」—— 旧实现切档只改 mode，
  /// `priorityFeeSui` 原样留着，于是摘要行还挂着 `$1.72`、签名也照付 2 SUI，
  /// 与「无需设定」自相矛盾。
  ///
  /// 手动档 = [tipSui]：用户明确加价抢跑时真实写进 `setGasPrice`。
  ///
  /// 之所以做成**派生值**而不是切档时清零字段：手动档设的 2 SUI 必须留住，
  /// 切回手动要能恢复（用户已经在滑点上要求过同样的行为）。
  /// 派生写法让「切档忘了清」在结构上不存在。
  double get effectiveTipSui => mode == SlippageMode.auto ? 0.0 : tipSui;

  /// 自动档的**建议滑点**：不是凭空的 0.5%，而是由当前报价推导出来的。
  ///
  /// 成因（用户 2026-11-07 反馈「手动设置后切自动，上面的值没跟着变」）：
  /// 旧实现里自动档直接取聚合器的 `deviation_ratio`，该字段经常为 null，
  /// 于是回落到 `defaultFixed` —— 恰好等于手动默认值，看起来就像"没切换"。
  /// 打狗页更彻底：`autoPercent` 传的是 null，自动档永远等于硬编码的 30%。
  ///
  /// 现在按三个真实输入取最大值，任何一项缺失都不影响其它项生效：
  ///
  /// | 输入 | 含义 | 为什么需要 |
  /// |------|------|-----------|
  /// | [deviationPercent] | 聚合器建议偏离 | 最贴近真实成交 |
  /// | [impactPercent] | 本单价格影响 | 成交过程中价格还会继续滑，必须覆盖 |
  /// | [liquiditySharePercent] | 本单占池子流动性 | 深度越薄，冲击越大 |
  ///
  /// 结果再 clamp 到 [minPercent] ~ [autoCeilingPercent]：
  /// 自动档是"系统帮你选一个安全值"，不是让你裸奔，所以上限默认 20%，
  /// 而不是手动档的 100%。
  static double suggestAutoPercent({
    double? deviationPercent,
    double? impactPercent,
    double? liquiditySharePercent,
    double floor = 0.5,
    double autoCeilingPercent = 20,
  }) {
    var best = floor;
    void consider(double? value) {
      if (value == null || !value.isFinite || value <= 0) return;
      if (value > best) best = value;
    }

    consider(deviationPercent);
    // 价格影响 ×1.5：成交价会沿着曲线继续走，只按当前影响给容差容易被 revert；
    // 但不额外加常数，否则小额兑换（影响 0.02%）也会被抬高到 1% 以上。
    if (impactPercent != null && impactPercent > 0) {
      consider(impactPercent * 1.5);
    }
    // 吃掉池子 1% 流动性 ≈ 需要 2% 容差（平方根压缩，避免大单直接飞到上限）。
    if (liquiditySharePercent != null && liquiditySharePercent > 0) {
      consider(math.sqrt(liquiditySharePercent) * 2);
    }

    return best
        .clamp(SlippageConfig.minPercent, autoCeilingPercent)
        .toDouble();
  }

  /// 模式给出的「建议容差」：手动档取用户值，自动档取报价建议值。
  double effectivePercent(double? autoPercent) {
    if (mode == SlippageMode.manual) return fixed;
    final suggested = autoPercent;
    if (suggested == null || suggested <= 0 || !suggested.isFinite) {
      return defaultFixed(scope);
    }
    return suggested.clamp(minPercent, maxPercent).toDouble();
  }

  /// **真正写进交易 `min_amount_out` 的容差**。
  ///
  /// - 手动档：用户拖到多少就是多少，上限 [maxPercent]（100），
  ///   不再被 `cap` 偷偷收紧 —— 否则滑条能拉到 100 但链上参数仍是 20，
  ///   就又变成"控件是装饰"。
  /// - 自动档：跟随报价建议值，用 `cap` 兜底异常值（默认 100 = 不干预）。
  double appliedPercent(double? autoPercent) {
    final v = effectivePercent(autoPercent);
    if (mode == SlippageMode.manual) {
      return v.clamp(minPercent, maxPercent).toDouble();
    }
    return v.clamp(minPercent, cap).toDouble();
  }

  /// 链下算 `min_amount_out`（官方：必须传真实值，不能传 0）。
  ///
  /// `percent = 100` 时结果就是 0 —— 这正是「100% 等于放弃保护」的数学表达，
  /// UI 必须同步显示破盾警示（[isUnprotected]）。
  static BigInt minAmountOut(BigInt amountOut, double percent) {
    final bps = (percent * 100).round().clamp(0, 10000);
    return amountOut * BigInt.from(10000 - bps) ~/ BigInt.from(10000);
  }

  /// 百分比文案：去掉无意义的尾零（OKX 风格 `0.5%` / `30%`）。
  static String percentText(double v) {
    var s = v.toStringAsFixed(2);
    if (s.contains('.')) {
      s = s.replaceAll(RegExp(r'0+$'), '');
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    return s;
  }

  String summary(double? autoPercent) =>
      '${modeLabel()} ${percentText(appliedPercent(autoPercent))}%';

  /// 模式名走 i18n：`自动 / Auto`、`手动 / Manual`。
  ///
  /// 旧版这里直接返回中文字面量，英文界面下摘要行会突然蹦出「手动 30%」，
  /// 海外用户看到的是中文 —— 用户明确要求「有中英语言的，还要流向海外」。
  String modeLabel() => switch (mode) {
        SlippageMode.auto => AppLocalizations.tOf('slippage.mode.auto'),
        SlippageMode.manual => AppLocalizations.tOf('slippage.mode.manual'),
      };

  SlippageConfig copyWith({
    SlippageMode? mode,
    double? fixedPercent,
    double? capPercent,
    double? priorityFeeSui,
  }) =>
      SlippageConfig(
        scope: scope,
        mode: mode ?? this.mode,
        fixedPercent: fixedPercent ?? this.fixedPercent,
        capPercent: capPercent ?? this.capPercent,
        priorityFeeSui: priorityFeeSui ?? this.priorityFeeSui,
      );

  static bool isValid(double value) =>
      value.isFinite && value >= minPercent && value <= maxPercent;

  // -------------------------------------------------------------- 持久化

  // v3：本轮口径变更（上限 50→100、兑换页默认改为手动 0.5%、
  // 手动档不再被 cap 收紧）。旧 v2 存档继续读会把用户锁在旧默认值上，
  // 因此换 key 让新默认值生效一次；用户之后的修改照常持久化。
  String get _prefix => 'slippage.${scope.name}.v3';

  static Future<SlippageConfig> load(SlippageScope scope) async {
    final defaults = SlippageConfig(scope: scope, mode: defaultMode(scope));
    try {
      final prefs = await SharedPreferences.getInstance();
      final modeName = prefs.getString('${defaults._prefix}.mode');
      final mode = SlippageMode.values.firstWhere(
        (m) => m.name == modeName,
        orElse: () => defaultMode(scope),
      );
      return SlippageConfig(
        scope: scope,
        mode: mode,
        fixedPercent: prefs.getDouble('${defaults._prefix}.fixed'),
        capPercent: prefs.getDouble('${defaults._prefix}.cap'),
        priorityFeeSui: prefs.getDouble('${defaults._prefix}.tip'),
      );
    } catch (_) {
      return defaults;
    }
  }

  Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_prefix.mode', mode.name);
      if (fixedPercent != null) await prefs.setDouble('$_prefix.fixed', fixed);
      if (capPercent != null) await prefs.setDouble('$_prefix.cap', cap);
      if (priorityFeeSui != null) await prefs.setDouble('$_prefix.tip', tipSui);
    } catch (_) {
      // 写失败只影响「下次记住」，当前这套设置本次依然有效。
    }
  }
}

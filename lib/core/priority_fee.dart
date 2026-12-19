/// Sui 优先费（Tip）—— 真实存在，且真实写进 `tx.setGasPrice`。
///
/// ## 官方依据（docs.sui.io/concepts/tokenomics/gas-in-sui，2026-11-06 复核）
///
/// > "This price is set at the transaction level and **submitted by the user**
/// >  as the transaction's gas price."
/// >
/// > "`ComputationPrice[τ] = ReferencePrice + Tip[τ]`"
/// >
/// > "when a user submits a gas price **above** the ReferencePrice, think of the
/// >  difference as **a tip paid to the network in order to get higher priority**."
/// >
/// > "During moments of regular network operations, users are **not expected to
/// >  pay tips** and the vast majority of transactions have gas prices equal to
/// >  ReferencePrice."
///
/// 结论：**Sui 有优先费**，机制是抬高整笔交易的 `gas_price`（不是 Solana 那种
/// 按 CU 加价的独立字段）。默认 tip = 0（= 参考价 RGP），需要抢跑时才加价。
/// 所以本应用**默认按最小（0）**、允许用户手动加价，而不是替用户写死"无"。
///
/// ## 与 OKX 截图（Solana）的区别，如实说明
///
/// OKX 那张编辑页是 **Solana 链**（弹窗写着"交易 Solana 链上代币…"），优先费
/// 按 `micro-lamports / CU` 计；Sui 没有 CU 竞价，tip 是 `gas_price` 的标量增量。
/// 我们保留 OKX 的**显示**（滑条 + `<$0.01` 法币估值），但换算按 Sui 真实口径。
///
/// ## 本模块口径（用户拍板，2026-11-06）
///
/// - 滑条范围：**0 ~ 2 SUI**（用户："那个优先费最大 2 个 sui 就行啦"），步进 0.01；
/// - 默认 **0 SUI**（= 最小 = 官方"绝大多数交易 tip=0"，不加价、零回归）；
/// - 不再查链上 `protocolConfig.max_gas_price` 做动态 min/max（用户："真费劲"），
///   改为固定产品上限 2 SUI，但仍用实测协议上限做安全 clamp；
/// - **tip 不是装饰**：[gasPriceMist] 把它换算成 `gas_price` 写进
///   `tx.setGasPrice(...)`。`gas_budget` 是 gas **units** 上限，抬高单价不改变
///   用量，因此**不动 budget**（避免多锁余额 / 干扰既有的预算升档重试）。
library;

import 'slippage.dart' show SlippageConfig;

/// 优先费配置与换算（纯函数，可单测，无 IO）。
class PriorityFee {
  const PriorityFee._();

  /// 用户拍板的最小 / 最大 / 默认（单位 SUI）。
  static const double minSui = 0.0;
  static const double maxSui = 2.0;
  static const double defaultSui = 0.0;
  static const double stepSui = 0.01;

  /// 1 SUI = 10^9 MIST（与 gas_estimate.dart 口径一致）。
  static const int mistPerSui = 1000000000;

  /// 主网 `protocolConfig.max_gas_price` 实测值（MIST / gas unit），
  /// 用作换算后的安全天花板，避免异常输入把 gas_price 抬到协议拒绝。
  /// 参考实测：`epoch.referenceGasPrice = 100`，
  /// `max_gas_price = 50000000000`。
  static const int maxGasPriceMist = 50000000000;

  /// 把任意输入收敛到合法范围；NaN / Infinity 一律回落到默认 0。
  static double clampSui(double v) =>
      (v.isFinite ? v : defaultSui).clamp(minSui, maxSui).toDouble();

  /// SUI → MIST（整数，避免浮点误差进交易参数）。
  static int mist(double sui) => (clampSui(sui) * mistPerSui).round();

  /// 把「用户愿意额外支付的 tip 总额」换算成 `gas_price`（MIST / gas unit）。
  ///
  /// 推导（全部整数运算，链上语义自洽）：
  /// - 预算 `budget` 是 MIST 总额，`gasUnits = budget / rgp`；
  /// 用**无量纲比例**建模，避免纠结 `gas_budget` 到底是 units 还是 MIST：
  /// - `ratio = tipMist / budgetMist`：用户愿意在「这笔交易的 gas 预算」之上
  ///   额外多付的比例（tip 总额相对预算）；
  /// - `gasPrice = rgp × (1 + ratio) = rgp × (budget + tipMist) / budget`；
  /// - 这正是官方 `ComputationPrice = ReferencePrice + Tip` 的加价语义：
  ///   tip 以「相对参考价的加价比例」体现，`ratio` 决定加价幅度。
  ///
  /// `tip = 0` 时 `ratio = 0` → 原样返回 `rgp`（按参考价提交、不加价，
  /// 与现状行为完全一致）；`rgp <= 0` 或 `budget <= 0`（链上数据不可用）时
  /// fail-closed 返回 `rgp`，绝不编造一个 gas price。结果 clamp 到协议上限
  /// [maxGasPriceMist]。
  ///
  /// 注：这是**链下估算的加价比例**，实际扣费 = 真实 gas used × gasPrice，
  /// 由节点结算；因此 tip 是「愿意额外付的上限档位」，不是链上固定附加费。
  static BigInt gasPriceMist({
    required int rgpMist,
    required double tipSui,
    required BigInt budgetMist,
  }) {
    if (rgpMist <= 0 || budgetMist <= BigInt.zero) {
      return BigInt.from(rgpMist < 0 ? 0 : rgpMist);
    }
    final tip = BigInt.from(mist(tipSui));
    if (tip <= BigInt.zero) return BigInt.from(rgpMist);
    final price = (BigInt.from(rgpMist) * (budgetMist + tip)) ~/ budgetMist;
    final ceiling = BigInt.from(maxGasPriceMist);
    return price > ceiling ? ceiling : price;
  }

  /// 摘要行右侧的法币估值（OKX 式 `<$0.01`）。
  ///
  /// **不编造汇率**：没有可信 SUI/USD 时 fail-closed 回退显示 SUI 金额，
  /// 绝不显示一个假的 `$`。tip=0 且基础网络费极小 → `<$0.01`。
  static String fiatText(double feeSui, double? suiUsd) {
    final sui = feeSui.isFinite && feeSui > 0 ? feeSui : 0.0;
    if (suiUsd == null || suiUsd <= 0 || !suiUsd.isFinite) {
      return sui <= 0 ? '0 SUI' : '${_suiText(sui)} SUI';
    }
    final usd = sui * suiUsd;
    if (usd < 0.01) return '<\$0.01';
    return '\$${usd.toStringAsFixed(2)}';
  }

  /// 滑条 / 摘要里显示的 SUI 文本，去尾零但保留真实精度。
  static String suiText(double v) => _suiText(clampSui(v));

  static String _suiText(double v) {
    var s = v.toStringAsFixed(4);
    s = s.replaceAll(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    return s;
  }
}

/// 把统一滑点配置里的 tip（SUI）转成 `gas_price`（MIST/unit）。
///
/// 单独抽出，方便调用方一行接线，也方便测试断言「config 里的 tip 真的进了交易」。
BigInt gasPriceForConfig({
  required SlippageConfig config,
  required int rgpMist,
  required BigInt budgetMist,
}) =>
    PriorityFee.gasPriceMist(
      rgpMist: rgpMist,
      tipSui: config.effectiveTipSui,
      budgetMist: budgetMist,
    );

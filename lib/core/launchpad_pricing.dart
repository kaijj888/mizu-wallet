/// 联合曲线定价 + 毕业迁移换算。
///
/// ## 为什么全用 BigInt
///
/// BlueMove 2026-07 被抽干 710,670 SUI 的根因是 LP 份额铸造的 **u64 整数溢出**。
/// Move 里必须把所有中间乘法先抬到 u128 再截断回 u64；Dart 的 `BigInt`
/// 是任意精度，天然不会溢出。这里刻意全程用 BigInt 做乘除，
/// **只有最后展示给用户时才转 double** —— 定价和展示彻底分离。
///
/// ## 曲线模型（对齐 pump.fun 常量乘积）
///
/// `x * y = k`，x = 虚拟 SUI 储备（MIST），y = 虚拟代币储备（最小单位）。
/// 买入：x 增加，y 按 `k/x_new` 减少，差额就是买到的币。
/// 卖出：反向。手续费先从输入里扣，再进公式。
///
/// ## 进度分母的坑
///
/// 很多进度条用「总供应 10 亿」做分母，但曲线只卖其中 ~793.1M，
/// 于是进度永远卡在 ~79% 到不了 100%。这里一律用 **曲线可售量** 做分母。
library;

import 'dart:math' as math;

/// 恒定乘积联合曲线的一次报价结果。
class CurveQuote {
  const CurveQuote({
    required this.amountOut,
    required this.feeMist,
    required this.priceImpact,
    required this.priceBefore,
    required this.priceAfter,
    required this.minAmountOut,
  });

  /// 到手的币（买入，代币最小单位）或 SUI（卖出，MIST）。
  final BigInt amountOut;
  final BigInt feeMist;

  /// 价格冲击 0..1。
  final double priceImpact;
  final double priceBefore;
  final double priceAfter;

  /// 按滑点算出的最小到手（写进 PTB 做保护）。
  final BigInt minAmountOut;
}

abstract final class BondingCurve {
  /// 1 SUI = 1e9 MIST。
  static final BigInt mistPerSui = BigInt.from(1000000000);

  /// 代币最小单位倍数（decimals）。
  static BigInt tokenUnit(int decimals) => BigInt.from(math.pow(10, decimals));

  /// 买入报价。
  ///
  /// [virtualSuiMist] / [virtualTokenRaw] 是虚拟储备；
  /// [amountInMist] 是投入 SUI；[feeBps] 是曲线手续费基点（125 = 1.25%）。
  /// 返回按 [slippageBps] 保护后的最小到手。
  static CurveQuote quoteBuy({
    required BigInt virtualSuiMist,
    required BigInt virtualTokenRaw,
    required BigInt amountInMist,
    required int decimals,
    int feeBps = 125,
    int slippageBps = 500,
  }) {
    if (amountInMist <= BigInt.zero) {
      throw ArgumentError.value(amountInMist, 'amountInMist', '买入金额必须为正');
    }
    final fee = amountInMist * BigInt.from(feeBps) ~/ BigInt.from(10000);
    final netIn = amountInMist - fee;

    final priceBefore = spotPrice(
      virtualSuiMist: virtualSuiMist,
      virtualTokenRaw: virtualTokenRaw,
      decimals: decimals,
    );

    // k = x*y（BigInt 无溢出）；y_new = k / (x + netIn)
    final k = virtualSuiMist * virtualTokenRaw;
    final xNew = virtualSuiMist + netIn;
    final yNew = k ~/ xNew;
    final out = virtualTokenRaw - yNew;

    final priceAfter = spotPrice(
      virtualSuiMist: xNew,
      virtualTokenRaw: yNew,
      decimals: decimals,
    );

    final minOut = out * BigInt.from(10000 - slippageBps) ~/ BigInt.from(10000);
    return CurveQuote(
      amountOut: out > BigInt.zero ? out : BigInt.zero,
      feeMist: fee,
      priceImpact: priceBefore <= 0
          ? 0
          : ((priceAfter - priceBefore) / priceBefore).clamp(0.0, 10.0),
      priceBefore: priceBefore,
      priceAfter: priceAfter,
      minAmountOut: minOut,
    );
  }

  /// 卖出报价。[tokenInRaw] 为卖出的代币最小单位数量。
  static CurveQuote quoteSell({
    required BigInt virtualSuiMist,
    required BigInt virtualTokenRaw,
    required BigInt tokenInRaw,
    required int decimals,
    int feeBps = 125,
    int slippageBps = 500,
  }) {
    if (tokenInRaw <= BigInt.zero) {
      throw ArgumentError.value(tokenInRaw, 'tokenInRaw', '卖出数量必须为正');
    }
    final priceBefore = spotPrice(
      virtualSuiMist: virtualSuiMist,
      virtualTokenRaw: virtualTokenRaw,
      decimals: decimals,
    );

    final k = virtualSuiMist * virtualTokenRaw;
    final yNew = virtualTokenRaw + tokenInRaw;
    final xNew = k ~/ yNew;
    final grossOut = virtualSuiMist - xNew;
    final fee = grossOut * BigInt.from(feeBps) ~/ BigInt.from(10000);
    final out = grossOut - fee;

    final priceAfter = spotPrice(
      virtualSuiMist: xNew,
      virtualTokenRaw: yNew,
      decimals: decimals,
    );

    final minOut = out * BigInt.from(10000 - slippageBps) ~/ BigInt.from(10000);
    return CurveQuote(
      amountOut: out > BigInt.zero ? out : BigInt.zero,
      feeMist: fee,
      priceImpact: priceBefore <= 0
          ? 0
          : ((priceBefore - priceAfter) / priceBefore).clamp(0.0, 1.0),
      priceBefore: priceBefore,
      priceAfter: priceAfter,
      minAmountOut: minOut,
    );
  }

  /// 现价：1 个代币值多少 SUI。
  ///
  /// 储备是最小单位，要按两种币的 decimals 归一：
  /// `price = (x / 1e9) / (y / 1eD)`。
  static double spotPrice({
    required BigInt virtualSuiMist,
    required BigInt virtualTokenRaw,
    required int decimals,
  }) {
    if (virtualTokenRaw <= BigInt.zero) return 0;
    final unit = tokenUnit(decimals);
    // 整数比：`(x * 1eD) / (y * 1e9)`。
    // ⚠️ 不能用 `numerator ~/ denominator` —— 价格通常远小于 1，
    // BigInt 整除会直接截断成 0，导致所有新币现价显示 0。
    // 这里把分子分母分别转成 double 再相除（储备量级 ~1e24，远在 double 范围内）。
    final numerator = virtualSuiMist * unit;
    final denominator = virtualTokenRaw * mistPerSui;
    final da = double.tryParse(numerator.toString());
    final db = double.tryParse(denominator.toString());
    if (da == null || db == null || db == 0) return 0;
    final ratio = da / db;
    return ratio.isFinite ? ratio : 0;
  }

  /// 曲线进度：**分母是曲线可售量，不是总供应**。
  static double progress({
    required BigInt soldRaw,
    required BigInt curveSellableRaw,
  }) {
    if (curveSellableRaw <= BigInt.zero) return 0;
    final p = soldRaw.toDouble() / curveSellableRaw.toDouble();
    return p.clamp(0.0, 1.0);
  }

  /// 按总供应与毕业预留比例，算出曲线可售量。
  /// pump.fun：10 亿供应中 793,100,000 走曲线，剩下留给毕业池。
  static BigInt curveSellable({
    required int totalSupply,
    required int decimals,
    double curveShare = 0.7931,
  }) {
    final total = BigInt.from(totalSupply) * tokenUnit(decimals);
    return BigInt.from((total.toDouble() * curveShare).round());
  }

  /// 毕业迁移后的 LP 数量校验：迁走的必须是「募集的 SUI + 曲线剩余代币」，
  /// 且两者都不能为 0（否则建池会失败 / 开盘价被套利打穿）。
  static bool graduationBalanced({
    required BigInt raisedSuiMist,
    required BigInt remainingTokenRaw,
  }) =>
      raisedSuiMist > BigInt.zero && remainingTokenRaw > BigInt.zero;

  /// Cetus CLMM 的 `initialize_sqrt_price`（Q64.64 定点）。
  ///
  /// 前几轮定死：迁移时这个值**必须精确等于曲线打满价**，算错就被套利打穿。
  /// 公式：`sqrtPriceX64 = isqrt(price * 2^128)`，price 是两种币按
  /// decimals 归一后的比值。用整数平方根，不用 double sqrt（精度不够）。
  static BigInt sqrtPriceX64({
    required BigInt priceNumerator,
    required BigInt priceDenominator,
  }) {
    if (priceDenominator <= BigInt.zero || priceNumerator <= BigInt.zero) {
      return BigInt.zero;
    }
    final shifted = (priceNumerator << 128) ~/ priceDenominator;
    return _isqrt(shifted);
  }

  /// 由曲线状态直接算毕业时的 sqrtPriceX64。
  static BigInt graduationSqrtPriceX64({
    required BigInt virtualSuiMist,
    required BigInt virtualTokenRaw,
    required int tokenDecimals,
  }) {
    // price = (x / 1e9) / (y / 1eD) = (x * 1eD) / (y * 1e9)
    return sqrtPriceX64(
      priceNumerator: virtualSuiMist * tokenUnit(tokenDecimals),
      priceDenominator: virtualTokenRaw * mistPerSui,
    );
  }

  /// 整数平方根（牛顿法），全程 BigInt。
  static BigInt _isqrt(BigInt n) {
    if (n < BigInt.zero) throw ArgumentError('负数无实平方根');
    if (n < BigInt.two) return n;
    // 初始猜测取 2^((bitLength+1)/2)，保证 >= 真实根。
    var x = BigInt.one << ((n.bitLength + 1) >> 1);
    while (true) {
      final y = (x + n ~/ x) >> 1;
      if (y >= x) return x;
      x = y;
    }
  }

  /// Cetus tick 合法区间。建池时 tick_lower/upper 必须落在里面，
  /// 且必须是 tickSpacing 的整数倍。
  static const int minTick = -443636;
  static const int maxTick = 443636;

  static bool tickInRange(int tick) => tick > minTick && tick < maxTick;
  static bool tickAligned(int tick, int tickSpacing) =>
      tickSpacing > 0 && tick % tickSpacing == 0;

  /// tickSpacing → 费率档位（Cetus）。
  static double feeForTickSpacing(int spacing) => switch (spacing) {
        2 => 0.0001,
        10 => 0.0005,
        60 => 0.0025,
        200 => 0.01,
        _ => 0.0025,
      };

  /// 市值 = 现价 × **总供应**（不是流通量）。
  /// 链上口径：pump.fun 的市值用全供应算，不要用 circulating supply。
  static double marketCapSui(double priceSui, int totalSupply) =>
      priceSui * totalSupply;
}

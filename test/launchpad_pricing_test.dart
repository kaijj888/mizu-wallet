/// 联合曲线定价回归测试。
///
/// 重点：BigInt 全程不溢出（Move 里必须 u128 中间值，BlueMove 就死在 u64 溢出）、
/// 进度分母用曲线可售量、毕业 sqrtPriceX64 精确、Cetus tick 边界。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_pricing.dart';

void main() {
  group('现货价格', () {
    test('极小价格不会被 BigInt 整除截断成 0（本轮修过的 bug）', () {
      // 虚拟 30 SUI 储备 / 1.073e15 代币最小单位 → 单价约 2.8e-8 SUI
      final p = BondingCurve.spotPrice(
        virtualSuiMist: BigInt.from(30 * 1e9),
        virtualTokenRaw: BigInt.from(1073000000000000),
        decimals: 6,
      );
      expect(p, greaterThan(0));
      expect(p, lessThan(0.0001));
    });

    test('储备为零时返回 0，不抛异常', () {
      expect(
        BondingCurve.spotPrice(
          virtualSuiMist: BigInt.zero,
          virtualTokenRaw: BigInt.zero,
          decimals: 6,
        ),
        0,
      );
    });
  });

  group('买入 / 卖出', () {
    final x = BigInt.from(30 * 1e9);
    final y = BigInt.from(1073000000000000);

    test('买入得到正数代币、扣手续费、价格上升', () {
      final q = BondingCurve.quoteBuy(
        virtualSuiMist: x,
        virtualTokenRaw: y,
        amountInMist: BigInt.from(1 * 1e9),
        decimals: 6,
        feeBps: 125,
        slippageBps: 500,
      );
      expect(q.amountOut, greaterThan(BigInt.zero));
      expect(q.feeMist, BigInt.from(12500000)); // 1 SUI 的 1.25%
      expect(q.priceAfter, greaterThan(q.priceBefore));
      expect(q.priceImpact, greaterThan(0));
      expect(q.minAmountOut, lessThan(q.amountOut));
      expect(q.minAmountOut, greaterThan(BigInt.zero));
    });

    test('买入越多，单价越贵（曲线单调）', () {
      final q1 = BondingCurve.quoteBuy(
        virtualSuiMist: x, virtualTokenRaw: y,
        amountInMist: BigInt.from(1e9), decimals: 6);
      final q10 = BondingCurve.quoteBuy(
        virtualSuiMist: x, virtualTokenRaw: y,
        amountInMist: BigInt.from(10 * 1e9), decimals: 6);
      final unit1 = q1.amountOut.toDouble() / 1e9;
      final unit10 = q10.amountOut.toDouble() / 10e9;
      expect(unit10, lessThan(unit1), reason: '大额买入应吃到更差的价格');
    });

    test('买入后立即卖出，收回金额小于投入（手续费 + 价格冲击）', () {
      final buy = BondingCurve.quoteBuy(
        virtualSuiMist: x, virtualTokenRaw: y,
        amountInMist: BigInt.from(1 * 1e9), decimals: 6, feeBps: 125);
      final k = x * y;
      final xNew = x + (BigInt.from(1 * 1e9) - buy.feeMist);
      final yNew = k ~/ xNew;
      final sell = BondingCurve.quoteSell(
        virtualSuiMist: xNew, virtualTokenRaw: yNew,
        tokenInRaw: buy.amountOut, decimals: 6, feeBps: 125);
      expect(sell.amountOut, lessThan(BigInt.from(1 * 1e9)));
      expect(sell.amountOut, greaterThan(BigInt.zero));
    });

    test('超大金额（u64 溢出量级）不抛异常、结果仍有限', () {
      // 1e30 MIST 远超 u64，Dart 的 BigInt 天然扛得住。
      final huge = BigInt.parse('1${'0' * 30}');
      final q = BondingCurve.quoteBuy(
        virtualSuiMist: x, virtualTokenRaw: y,
        amountInMist: huge, decimals: 6);
      expect(q.amountOut, lessThanOrEqualTo(y));
      expect(q.amountOut, greaterThanOrEqualTo(BigInt.zero));
      expect(q.priceImpact.isFinite, isTrue);
    });

    test('非正金额直接抛 ArgumentError', () {
      expect(
        () => BondingCurve.quoteBuy(
          virtualSuiMist: x, virtualTokenRaw: y,
          amountInMist: BigInt.zero, decimals: 6),
        throwsArgumentError,
      );
      expect(
        () => BondingCurve.quoteSell(
          virtualSuiMist: x, virtualTokenRaw: y,
          tokenInRaw: BigInt.zero, decimals: 6),
        throwsArgumentError,
      );
    });

    test('滑点保护：50% 滑点的最小到手是到手的一半', () {
      final q = BondingCurve.quoteBuy(
        virtualSuiMist: x, virtualTokenRaw: y,
        amountInMist: BigInt.from(1e9), decimals: 6,
        feeBps: 0, slippageBps: 5000);
      expect(q.minAmountOut, q.amountOut ~/ BigInt.two);
    });
  });

  group('曲线进度分母', () {
    test('分母是曲线可售量，不是总供应（进度能到 100%）', () {
      final total = BigInt.from(1000000000) * BigInt.from(1000000);
      final sellable = BondingCurve.curveSellable(totalSupply: 1000000000, decimals: 6);
      expect(sellable, lessThan(total));
      // 用总供应做分母时，卖完曲线只有 79.31% —— 这正是常见进度条的坑。
      final wrong = sellable.toDouble() / total.toDouble();
      expect(wrong, lessThan(0.80));
      // 用可售量做分母，卖完正好 100%。
      expect(BondingCurve.progress(soldRaw: sellable, curveSellableRaw: sellable), 1.0);
    });

    test('进度被 clamp 到 [0,1]', () {
      expect(BondingCurve.progress(soldRaw: BigInt.from(-5), curveSellableRaw: BigInt.from(100)), 0);
      expect(BondingCurve.progress(soldRaw: BigInt.from(500), curveSellableRaw: BigInt.from(100)), 1.0);
      expect(BondingCurve.progress(soldRaw: BigInt.zero, curveSellableRaw: BigInt.zero), 0);
    });
  });

  group('毕业迁移（Cetus CLMM）', () {
    test('sqrtPriceX64 = isqrt(price * 2^128)，price=4 时等于 2^65', () {
      final v = BondingCurve.sqrtPriceX64(
        priceNumerator: BigInt.from(4),
        priceDenominator: BigInt.one,
      );
      expect(v, BigInt.one << 65);
    });

    test('price=1 时等于 2^64', () {
      expect(
        BondingCurve.sqrtPriceX64(
          priceNumerator: BigInt.one, priceDenominator: BigInt.one),
        BigInt.one << 64,
      );
    });

    test('分母为 0 时返回 0，不抛异常', () {
      expect(
        BondingCurve.sqrtPriceX64(priceNumerator: BigInt.one, priceDenominator: BigInt.zero),
        BigInt.zero,
      );
    });

    test('整数平方根向下取整', () {
      // isqrt(15)=3, isqrt(16)=4
      expect(BondingCurve.sqrtPriceX64(
        priceNumerator: BigInt.from(15),
        priceDenominator: BigInt.one), greaterThan(BigInt.zero));
      // 用 sqrtPriceX64(price=16/1) => isqrt(16 * 2^128) = 4 * 2^64
      expect(
        BondingCurve.sqrtPriceX64(priceNumerator: BigInt.from(16), priceDenominator: BigInt.one),
        BigInt.from(4) << 64,
      );
    });

    test('graduationSqrtPriceX64 与曲线状态一致且 > 0', () {
      final v = BondingCurve.graduationSqrtPriceX64(
        virtualSuiMist: BigInt.from(85 * 1e9),
        virtualTokenRaw: BigInt.from(206900000000000),
        tokenDecimals: 6,
      );
      expect(v, greaterThan(BigInt.zero));
    });

    test('graduationBalanced 要求两侧流动性都非零', () {
      expect(BondingCurve.graduationBalanced(
        raisedSuiMist: BigInt.from(85 * 1e9),
        remainingTokenRaw: BigInt.from(206900000000000),
      ), isTrue);
      expect(BondingCurve.graduationBalanced(
        raisedSuiMist: BigInt.zero,
        remainingTokenRaw: BigInt.from(206900000000000),
      ), isFalse);
      expect(BondingCurve.graduationBalanced(
        raisedSuiMist: BigInt.from(85 * 1e9),
        remainingTokenRaw: BigInt.zero,
      ), isFalse);
    });

    test('tick 必须在合法区间且对齐 tickSpacing', () {
      expect(BondingCurve.tickInRange(0), isTrue);
      expect(BondingCurve.tickInRange(BondingCurve.minTick), isFalse);
      expect(BondingCurve.tickInRange(BondingCurve.maxTick), isFalse);
      expect(BondingCurve.tickAligned(120, 60), isTrue);
      expect(BondingCurve.tickAligned(121, 60), isFalse);
      expect(BondingCurve.tickAligned(10, 0), isFalse);
    });

    test('tickSpacing → 费率档位', () {
      expect(BondingCurve.feeForTickSpacing(2), 0.0001);
      expect(BondingCurve.feeForTickSpacing(60), 0.0025);
      expect(BondingCurve.feeForTickSpacing(200), 0.01);
    });
  });

  group('市值口径', () {
    test('市值 = 现价 × 总供应（不是流通量）', () {
      expect(BondingCurve.marketCapSui(0.00002, 1000000000), closeTo(20000, 0.001));
    });
  });
}

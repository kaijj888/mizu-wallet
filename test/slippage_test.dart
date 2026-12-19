/// 统一滑点 + 优先费逻辑：默认值、范围、100% 破盾、链上 min_amount_out、
/// tip→gas_price 换算（真实写进 setGasPrice）。
///
/// 依据 Sui 官方文档：
/// - docs.sui.io/develop/transaction-payment/：min_amount_out 传 0 等于放弃保护；
/// - docs.sui.io/concepts/tokenomics/gas-in-sui：gas price = ReferencePrice + Tip。
///
/// 用户 2026-11-06 拍板（本轮口径）：
/// - 滑条上限 **100%**（此前的 50% 是我擅自收紧）；
/// - 兑换页与打狗页同一套组件，只有默认值不同（0.5% / 30%）；
/// - 100% 等于没有保护 → 必须破盾警示。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/priority_fee.dart';
import 'package:mizu_wallet/core/slippage.dart';

void main() {
  group('按页面默认值（同一套组件，只差默认值）', () {
    test('兑换页：手动档 0.5% + tip 默认 0 + 上限 100%', () {
      const c = SlippageConfig(scope: SlippageScope.swap);
      expect(c.mode, SlippageMode.manual,
          reason: '用户：兑换页面默认 0.5%，与打狗页同一套交互');
      expect(c.fixed, 0.5);
      expect(c.cap, 100.0, reason: '最高就是 100，不再偷偷收紧');
      expect(c.tipSui, 0.0, reason: '优先费默认按最小 0（官方：绝大多数交易 tip=0）');
    });

    test('打狗页/发射配置页：手动档 30%（原「固定」已改名）', () {
      for (final scope in [SlippageScope.launchpad, SlippageScope.launchCreate]) {
        final c = SlippageConfig(scope: scope);
        expect(c.fixed, 30.0, reason: '$scope 默认 30%');
        expect(c.mode, SlippageMode.manual);
        expect(c.cap, 100.0);
        expect(c.tipSui, 0.0);
      }
    });
  });

  group('范围 0.1% – 100%（用户：最高是 100）', () {
    test('上下界与越界', () {
      expect(SlippageConfig.minPercent, 0.1);
      expect(SlippageConfig.maxPercent, 100.0);
      expect(SlippageConfig.isValid(0.1), isTrue);
      expect(SlippageConfig.isValid(50), isTrue);
      expect(SlippageConfig.isValid(100), isTrue, reason: '100% 允许，但必须破盾警示');
      expect(SlippageConfig.isValid(0.05), isFalse);
      expect(SlippageConfig.isValid(100.1), isFalse);
      expect(SlippageConfig.isValid(double.nan), isFalse);
    });

    test('超出范围的值被 clamp 到 100，不会写进非法交易参数', () {
      const c = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.manual,
        fixedPercent: 500,
        capPercent: -3,
      );
      expect(c.fixed, 100.0);
      expect(c.cap, 0.1);
    });

    test('100% 被识别为「无滑点保护」', () {
      expect(SlippageConfig.isUnprotected(100), isTrue);
      expect(SlippageConfig.isUnprotected(99.95), isTrue, reason: '浮点误差容差');
      expect(SlippageConfig.isUnprotected(99.9), isFalse);
      expect(SlippageConfig.isUnprotected(30), isFalse);
    });
  });

  group('手动档不被 cap 偷偷收紧（否则滑条到 100 但链上仍是 20）', () {
    test('手动档 fixed=100 → applied 就是 100，不会被 cap 压回', () {
      const c = SlippageConfig(
        scope: SlippageScope.launchpad,
        mode: SlippageMode.manual,
        fixedPercent: 100,
      );
      expect(c.appliedPercent(null), 100.0);
      expect(SlippageConfig.isUnprotected(c.appliedPercent(null)), isTrue);
    });

    test('手动档 fixed=45 在旧版本会被 cap=20 压回，现在原样生效', () {
      const c = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.manual,
        fixedPercent: 45,
      );
      expect(c.effectivePercent(null), 45.0);
      expect(c.appliedPercent(null), 45.0);
    });

    test('自动档仍用 cap 兜底异常报价建议值', () {
      const c = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.auto,
        capPercent: 20,
      );
      expect(c.effectivePercent(80), 80.0);
      expect(c.appliedPercent(80), 20.0, reason: '自动档由 cap 兜底');
    });

    test('自动档默认 cap=100 → 不干预建议值', () {
      const c = SlippageConfig(
          scope: SlippageScope.swap, mode: SlippageMode.auto);
      expect(c.appliedPercent(0.8), 0.8);
      expect(c.appliedPercent(80), 80.0);
    });
  });

  group('minAmountOut：链下算好传给 Move 合约 assert!', () {
    test('0.5% 容差 → 最少到手量是报价的 99.5%，不是 0.5%', () {
      final out = BigInt.from(10000);
      expect(SlippageConfig.minAmountOut(out, 0.5), BigInt.from(9950));
    });

    test('30% 容差 → 70%', () {
      expect(SlippageConfig.minAmountOut(BigInt.from(10000), 30), BigInt.from(7000));
    });

    test('100% 容差 → 0（这就是破盾的含义：接受任何成交价）', () {
      expect(SlippageConfig.minAmountOut(BigInt.from(10000), 100), BigInt.zero);
    });

    test('0 容差原样返回；极端值不产生负数', () {
      expect(SlippageConfig.minAmountOut(BigInt.from(10000), 0), BigInt.from(10000));
      expect(SlippageConfig.minAmountOut(BigInt.from(10000), 1000),
          greaterThanOrEqualTo(BigInt.zero));
      expect(SlippageConfig.minAmountOut(BigInt.from(10000), -5),
          greaterThanOrEqualTo(BigInt.zero));
    });
  });

  group('生效滑点与摘要', () {
    test('手动档忽略报价建议值', () {
      const c = SlippageConfig(
        scope: SlippageScope.launchpad,
        mode: SlippageMode.manual,
        fixedPercent: 30,
      );
      expect(c.effectivePercent(0.5), 30.0);
      expect(c.effectivePercent(90), 30.0);
    });

    test('自动档跟随报价，无报价时退回默认而不编造', () {
      const c = SlippageConfig(
          scope: SlippageScope.swap, mode: SlippageMode.auto);
      expect(c.effectivePercent(0.8), 0.8);
      expect(c.effectivePercent(null), 0.5);
      expect(c.effectivePercent(0), 0.5);
      expect(c.effectivePercent(double.nan), 0.5);
    });

    test('百分比文案去尾零（OKX 风格），但保留真实精度', () {
      expect(SlippageConfig.percentText(0.5), '0.5');
      expect(SlippageConfig.percentText(30), '30');
      expect(SlippageConfig.percentText(0.15), '0.15');
      expect(SlippageConfig.percentText(100), '100');
    });

    test('折叠摘要显示真正生效值 `手动 0.5%` / `手动 30%`', () {
      const c = SlippageConfig(scope: SlippageScope.swap);
      expect(c.summary(0.5), '手动 0.5%');
      expect(c.summary(80), '手动 0.5%', reason: '手动档不吃报价建议值');
      const m = SlippageConfig(scope: SlippageScope.launchpad);
      expect(m.summary(null), '手动 30%');
    });

    test('modeLabel：自动 / 手动（原「固定」已改名）', () {
      const c = SlippageConfig(
          scope: SlippageScope.swap, mode: SlippageMode.auto);
      expect(c.modeLabel(), '自动');
      const f = SlippageConfig(
          scope: SlippageScope.launchpad, mode: SlippageMode.manual);
      expect(f.modeLabel(), '手动');
    });
  });

  group('tip 字段：0~2 SUI、默认 0、copyWith 保留', () {
    test('默认 tip = 0，越界/NaN 一律收敛', () {
      expect(const SlippageConfig(scope: SlippageScope.swap).tipSui, 0.0);
      expect(const SlippageConfig(scope: SlippageScope.swap, priorityFeeSui: 9).tipSui,
          2.0, reason: '用户拍板最大 2 SUI');
      expect(const SlippageConfig(scope: SlippageScope.swap, priorityFeeSui: -3).tipSui,
          0.0);
      expect(const SlippageConfig(
          scope: SlippageScope.swap, priorityFeeSui: double.nan).tipSui, 0.0);
    });

    test('copyWith 改 tip 时保留滑点/模式/cap', () {
      const c = SlippageConfig(
          scope: SlippageScope.swap,
          mode: SlippageMode.manual,
          fixedPercent: 1.0,
          capPercent: 15.0);
      final n = c.copyWith(priorityFeeSui: 0.75);
      expect(n.tipSui, 0.75);
      expect(n.mode, SlippageMode.manual);
      expect(n.fixed, 1.0);
      expect(n.cap, 15.0);
    });
  });

  group('PriorityFee：tip 真实换算成 gas_price（不是装饰）', () {
    test('范围：0~2 SUI，默认 0，MIST 换算正确', () {
      expect(PriorityFee.minSui, 0.0);
      expect(PriorityFee.maxSui, 2.0, reason: '用户拍板：优先费最大 2 SUI');
      expect(PriorityFee.defaultSui, 0.0);
      expect(PriorityFee.mist(0), 0);
      expect(PriorityFee.mist(1.5), 1500000000);
      expect(PriorityFee.mist(9), 2000000000, reason: '越界 clamp 到 2 SUI');
    });

    test('tip=0 → gasPrice 原样等于链上参考价（不加价、零回归）', () {
      final p = PriorityFee.gasPriceMist(
        rgpMist: 100,
        tipSui: 0,
        budgetMist: BigInt.from(4000000),
      );
      expect(p, BigInt.from(100));
    });

    test('tip>0 → 按比例加价：rgp × (budget+tip)/budget', () {
      // rgp=100, budget=4,000,000 MIST, tip=2 SUI=2,000,000,000 MIST
      // price = 100 × (4e6 + 2e9) / 4e6 = 100 × 501 = 50100
      final p = PriorityFee.gasPriceMist(
        rgpMist: 100,
        tipSui: 2.0,
        budgetMist: BigInt.from(4000000),
      );
      expect(p, BigInt.from(50100));
      expect(p, greaterThan(BigInt.from(100)), reason: '确实加价了，不是原样返回');
    });

    test('链上参考价不可用 → fail-closed，绝不编造 gas price', () {
      expect(
        PriorityFee.gasPriceMist(
            rgpMist: 0, tipSui: 1.0, budgetMist: BigInt.from(4000000)),
        BigInt.zero,
      );
      expect(
        PriorityFee.gasPriceMist(
            rgpMist: 100, tipSui: 1.0, budgetMist: BigInt.zero),
        BigInt.from(100),
      );
    });

    test('结果 clamp 到协议 max_gas_price', () {
      final p = PriorityFee.gasPriceMist(
        rgpMist: 100000,
        tipSui: 2.0,
        budgetMist: BigInt.from(1), // ratio 巨大
      );
      expect(p, BigInt.from(PriorityFee.maxGasPriceMist));
    });

    test('config 的 tip 能一路传到 gas_price', () {
      const c = SlippageConfig(
          scope: SlippageScope.swap, priorityFeeSui: 1.0);
      final p = gasPriceForConfig(
        config: c,
        rgpMist: 100,
        budgetMist: BigInt.from(4000000),
      );
      // tip=1 SUI=1e9 MIST → 100 × (4e6+1e9)/4e6 = 100 × 251 = 25100
      expect(p, BigInt.from(25100));
      expect(p, greaterThan(BigInt.from(100)));
    });
  });

  group('优先费法币文本（OKX 式 <\$0.01，不编造汇率）', () {
    test('有可信汇率且费用极小 → <\$0.01', () {
      expect(PriorityFee.fiatText(0.0037, 2.0), '<\$0.01');
    });

    test('费用较大 → 具体美元金额', () {
      expect(PriorityFee.fiatText(0.5, 2.0), '\$1.00');
    });

    test('无可信汇率 → fail-closed 回退 SUI，绝不显示假 \$', () {
      expect(PriorityFee.fiatText(0.5, null), contains('SUI'));
      expect(PriorityFee.fiatText(0.5, null), isNot(contains('\$')));
      expect(PriorityFee.fiatText(0.5, 0), contains('SUI'));
    });
  });
}

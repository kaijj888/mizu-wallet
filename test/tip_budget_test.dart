/// 优先费必须"真的付得出去"，不能设了却必然失败。
///
/// 2026-11-08 用主网实测数据推演，发现一个必然失败组合：
///
/// | 输入 | 值 |
/// |---|---|
/// | `epoch.referenceGasPrice`（GraphQL 实测） | 100 MIST/unit |
/// | 兑换基础预算 `GasEstimator.floorMist` | 4,000,000 MIST |
/// | 用户设的 tip | 2 SUI = 2,000,000,000 MIST |
///
/// 旧实现两处相乘出问题：
/// 1. `gas_price = rgp × (budget + tip) / budget = 100 × 501 = 50,100`，
///    实际扣费 ≈ gasUnits × 50,100 = **2.004 SUI**；
/// 2. 但 gas budget 上限写死 0.05 SUI 且**不随 tip 抬高** ——
///    于是升档 4 次（到 0.05 SUI）仍然远小于 2.004 SUI，
///    每一笔都 `InsufficientGas`。滑条能拉到头，但拉到头的交易永远发不出去。
///
/// 现在：预算 = 基础预算 × 档位 + tipMist（tip 不被档位系数放大），
/// 上限 = 0.05 SUI + tipMist。tip=0 时逐字节等于旧行为。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/priority_fee.dart';

void main() {
  group('纯函数：主网真实参数下的换算', () {
    const rgp = 100; // GraphQL 实测 epoch.referenceGasPrice
    const baseBudget = 4000000; // GasEstimator.floorMist

    test('tip=2 SUI 时 gas_price 是参考价的 501 倍', () {
      final price = PriorityFee.gasPriceMist(
        rgpMist: rgp,
        tipSui: 2,
        budgetMist: BigInt.from(baseBudget),
      );
      // (4,000,000 + 2,000,000,000) / 4,000,000 = 501
      expect(price, BigInt.from(50100));
    });

    test('tip=0 时原样返回参考价', () {
      expect(
        PriorityFee.gasPriceMist(
          rgpMist: rgp,
          tipSui: 0,
          budgetMist: BigInt.from(baseBudget),
        ),
        BigInt.from(rgp),
      );
    });

    test('tip 抬价后，基础预算根本不够付（这就是旧版必然失败的原因）', () {
      final price = PriorityFee.gasPriceMist(
        rgpMist: rgp,
        tipSui: 2,
        budgetMist: BigInt.from(baseBudget),
      );
      // gas units 由预算与参考价推得：4,000,000 / 100 = 40,000 units。
      final units = BigInt.from(baseBudget) ~/ BigInt.from(rgp);
      final actualCost = units * price;
      expect(actualCost, greaterThan(BigInt.from(baseBudget)),
          reason: '加价后实际扣费必然超过基础预算');
      expect(actualCost, greaterThan(BigInt.from(50000000)),
          reason: '也必然超过旧的 0.05 SUI 预算上限 —— 所以要抬上限');
    });
  });

  group('结构：预算必须把 tip 算进去', () {
    final source = File('lib/state/wallet_controller.dart').readAsStringSync();

    test('预算 = 基础预算 × 档位 + tipMist', () {
      expect(
        source.contains('baseBudget * BigInt.from(factor) + tipMist'),
        isTrue,
        reason: 'tip 是额外的钱，必须进预算，否则链上 InsufficientGas',
      );
    });

    test('预算上限跟着 tip 抬高，不是写死 0.05 SUI', () {
      expect(source.contains('budgetCeiling'), isTrue,
          reason: '上限必须 = maxBudget + tipMist');
      expect(source.contains('BigInt.from(maxBudget) + tipMist'), isTrue);
    });

    test('tip=0 时不改变任何旧行为（tipMist 为 0）', () {
      // tipMist 由 PriorityFee.mist(tip) 得到，tip=0 → 0，
      // 预算表达式退化成 baseBudget × factor，与旧版逐字节一致。
      expect(PriorityFee.mist(0), 0);
      expect(source.contains('final tipMist = BigInt.from(PriorityFee.mist(tip));'), isTrue);
    });
  });
}

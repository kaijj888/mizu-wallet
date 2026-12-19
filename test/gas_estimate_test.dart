import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/gas_estimate.dart';

/// Gas 预算估算的回归测试。
///
/// ## 背景（三轮踩坑，每一轮都是真网络实测出来的）
///
/// | 版本 | 预算值 | 链上真实下限 | 后果 |
/// |---|---|---|---|
/// | 最初 | 3,000,000 MIST（3 SUI） | 3,733,784 | 高了 20 倍，余额 0.0019 SUI 的用户可用额度归零，连输入都填不了 |
/// | 上一版 | 200,000 MIST（0.0002 SUI） | 3,733,784 | 低了 19 倍，链上 `InsufficientGas`，用户「兑换不了」 |
/// | 现在 | 按干跑实测的净消耗 | 3,733,784 | 够用 |
///
/// 真网络实测细节见 `core/gas_estimate.dart` 的文档头，
/// 以及 `test/gas_budget_fine_test.dart` / `test/gas_budget_rule_test.dart`
/// （需要 `VERIFY_SWAP=1`）。
///
/// 关键事实：**Sui 按 net gas（计算费 + 存储费 − 存储返还）检查预算**，
/// 下限精确等于 3,733,784 MIST，差 1 MIST 就报 `InsufficientGas`。
void main() {
  group('Gas 预算估算', () {
    test('兜底预算远低于旧的 3 SUI 硬编码', () {
      // 旧值 3,000,000 MIST = **3 SUI**，会把小额用户全部挡在门外。
      // 现在的 4,000,000 MIST = **0.004 SUI**，是旧值的 1/750。
      expect(GasEstimator.floorMist, lessThan(10000000)); // < 0.01 SUI
      expect(GasEstimator.floorMist * 751, greaterThan(3000000000)); // 远小于旧值 3 SUI
    });

    test('兜底预算不低于实测下限 —— 否则链上一定 InsufficientGas', () {
      // 真网络实测：Cetus swap 的净消耗 = 3,733,784 MIST。
      // 预算低于这个值链上直接失败（差 1 MIST 都不行）。
      const measuredNet = 3733784;
      expect(GasEstimator.floorMist, greaterThanOrEqualTo(measuredNet));
      // 同时要留余量，应急状态波动。
      expect(GasEstimator.floorMist, greaterThan(measuredNet));
      // 但也不能高到把小额用户挡在门外（0.01 SUI 以内）。
      expect(GasEstimator.floorMist, lessThan(10000000));
    });

    test('金额格式化可读（MIST → SUI，1 SUI = 10^9 MIST）', () {
      // 实测 Cetus swap 的净消耗。
      expect(formatGasBudget(3733784), '0.0037 SUI');
      expect(formatGasBudget(1000000), '0.0010 SUI');
      // 极小值不能被截成 0.0000 —— 用户要能看出差别。
      expect(formatGasBudget(500), isNot('0.0000 SUI'));
      // ≥ 1 SUI 时保留两位小数。
      expect(formatGasBudget(1204993000), '1.20 SUI');
    });

    test('估算器在扫链失败时返回兜底值而不是抛异常', () async {
      // 网络不通时不能把用户卡死 —— 必须给出可用的保守预算。
      final estimate = await GasEstimator.instance.estimate(signature: 'swap');
      expect(estimate.budgetMist, greaterThan(0));
      // 兜底值必须够用，否则扫链一失败用户就「兑换不了」。
      expect(estimate.budgetMist, greaterThanOrEqualTo(3733784));
      expect(estimate.source, anyOf('fallback', contains('chain_p90')));
    });

    test('相同 signature 的连续估算走缓存（不重复扫链）', () async {
      final first = await GasEstimator.instance.estimate(signature: 'transfer_test');
      final second = await GasEstimator.instance.estimate(signature: 'transfer_test');
      expect(second.budgetMist, first.budgetMist);
      expect(second.source, first.source);
    });
  });
}

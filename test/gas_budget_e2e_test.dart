@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart';
import 'package:sui_dart/sui.dart';

import 'package:mizu_wallet/core/cetus_swap.dart';
import 'package:mizu_wallet/core/gas_estimate.dart';

/// **真网络**端到端验证：修复后的 App 预算逻辑能真的跑通链上模拟。
///
/// 这个用例直接用 App 生产代码里的常量（`GasEstimator.floorMist`），
/// 走**和生产完全相同的** PTB 构造路径，验证：
/// 1. `floorMist` 单独用就能通过（这是所有兜底路径的底线）；
/// 2. App 实际的「干跑净 gas × 1.3」预算也能通过；
/// 3. 旧的错误值 200,000 MIST 确实会失败（锁住这次回归的根因）。
///
/// 数据依据：`test/gas_budget_rule_test.dart` 实测的
/// net = 3,733,784 MIST，下限精确到差 1 MIST 就失败。
const _sui = '0x2::sui::SUI';
const _usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';
const _sender = '0x85c2d8988292ae704eaab31cc0e302eda10c31554e1bbd2ab03ea528a4f2d058';

/// 实测的链上净消耗（Cetus swap）。
const _measuredNet = 3733784;

void main() {
  final enabled = Platform.environment['VERIFY_SWAP'] == '1';

  test('端到端：修复后的 App 预算能通过链上模拟', () async {
    if (!enabled) {
      markTestSkipped('需要真网络：VERIFY_SWAP=1 flutter test test/gas_budget_e2e_test.dart');
      return;
    }

    final pool = await CetusPoolRegistry.bestPool(_usdc, _sui);
    final partner = await CetusPoolRegistry.bestPartner();
    expect(pool, isNotNull);
    expect(partner, isNotNull);

    final grpc = SuiGrpcClient(SuiGrpcClientOptions(
      baseUrl: 'fullnode.mainnet.sui.io',
      port: 443,
    ));

    Future<bool> tryBudget(int budget) async {
      final tx = Transaction();
      tx.setSender(_sender);
      tx.setGasBudget(BigInt.from(budget));
      final amount = BigInt.from(1000000000);
      final input = tx.splitCoins(tx.gas, [amount]);
      final hops = [CetusRouteHop(pool: pool!, partner: partner!, a2b: false)];
      final build = CetusSwapBuilder.build(
        tx: tx,
        hops: hops,
        inputCoin: input,
        amountIn: amount,
        minAmountOut: BigInt.from(1),
      );
      tx.transferObjects([build.output, build.guard!], _sender);
      final r = await grpc.simulateTransaction(tx);
      return r.status.success;
    }

    // 1. 旧的错误值确实失败 —— 锁住这次回归的根因。
    expect(await tryBudget(200000), isFalse,
        reason: '200,000 MIST 必须失败（这就是用户「兑换不了」的原因）');

    // 2. 实测下限精确等于 net。
    expect(await tryBudget(_measuredNet - 1), isFalse);
    expect(await tryBudget(_measuredNet), isTrue);

    // 3. App 的兜底下限能通过。
    expect(await tryBudget(GasEstimator.floorMist), isTrue,
        reason: 'GasEstimator.floorMist 必须够用');

    // 4. App 实际用的「干跑净 gas × 1.3」也能通过。
    final padded = (_measuredNet * 13) ~/ 10;
    expect(await tryBudget(padded), isTrue,
        reason: '干跑净 gas × 1.3 的预算必须够用');

    // 5. 升档序列的最高档也能通过（应对链上状态波动）。
    expect(await tryBudget(50000000), isTrue);
  }, timeout: const Timeout(Duration(minutes: 10)));
}

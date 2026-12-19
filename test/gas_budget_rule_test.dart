@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart';
import 'package:sui_dart/sui.dart';

import 'package:mizu_wallet/core/cetus_swap.dart';

/// **真网络**验证：Sui 到底按 gross 还是 net 检查 Gas 预算。
///
/// 上一轮测出预算下限落在 3,700,000 与 3,800,000 MIST 之间，
/// 而该笔交易的：
///   computation = 100,000   storage = 13,474,800   rebate = 9,841,016
///   gross = 13,574,800      net   = 3,733,784
///
/// 下限 ≈ net，说明 Sui 检查的是**净消耗**（存储返还抵扣后的余额要求）。
/// 这个用例换一笔**不同金额**的交易再测一次：
/// 如果下限仍贴着新的 net，说明结论成立 —— 可以放心用 net 做预算基准。
const _sui = '0x2::sui::SUI';
const _usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';
const _sender = '0x85c2d8988292ae704eaab31cc0e302eda10c31554e1bbd2ab03ea528a4f2d058';

/// 不同金额 → 不同的 storage / rebate，用来验证下限是否跟着 net 走。
const _amounts = <int>[
  100000000, // 0.1 SUI
  1000000000, // 1 SUI
  5000000000, // 5 SUI
];

void main() {
  final enabled = Platform.environment['VERIFY_SWAP'] == '1';

  test('验证：Gas 预算下限跟随 net（而非 gross）', () async {
    if (!enabled) {
      markTestSkipped('需要真网络：VERIFY_SWAP=1 flutter test test/gas_budget_rule_test.dart');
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

    for (final amount in _amounts) {
      // 先用一个大预算模拟一次，拿到这笔交易的真实 gross / net。
      final probe = Transaction();
      probe.setSender(_sender);
      probe.setGasBudget(BigInt.from(100000000));
      final probeInput = probe.splitCoins(probe.gas, [BigInt.from(amount)]);
      final probeHops = [CetusRouteHop(pool: pool!, partner: partner!, a2b: false)];
      final probeBuild = CetusSwapBuilder.build(
        tx: probe,
        hops: probeHops,
        inputCoin: probeInput,
        amountIn: BigInt.from(amount),
        minAmountOut: BigInt.from(1),
      );
      probe.transferObjects([probeBuild.output, probeBuild.guard!], _sender);
      final probeResult = await grpc.simulateTransaction(
        probe,
        include: const TransactionIncludeOptions(effects: true),
      );
      if (!probeResult.status.success) {
        // ignore: avoid_print
        print('amount=$amount probe failed: ${probeResult.status.error?.message}');
        continue;
      }
      final pu = probeResult.effects?.gasUsed;
      final comp = int.tryParse(pu?.computationCost ?? '0') ?? 0;
      final sto = int.tryParse(pu?.storageCost ?? '0') ?? 0;
      final reb = int.tryParse(pu?.storageRebate ?? '0') ?? 0;
      final int gross = comp + sto;
      final BigInt net = BigInt.from(gross - reb);
      // ignore: avoid_print
      print('amount=${amount / 1e9} SUI  gross=$gross  net=$net  (rebate=$reb)');

      // 再用「刚好等于 net」的预算试一次 —— 若通过，说明下限贴着 net。
      for (final budget in <BigInt>[net, net - BigInt.from(1), (net * BigInt.from(12)) ~/ BigInt.from(10)]) {
        final tx = Transaction();
        tx.setSender(_sender);
        tx.setGasBudget(budget);
        final input = tx.splitCoins(tx.gas, [BigInt.from(amount)]);
        final hops = [CetusRouteHop(pool: pool, partner: partner, a2b: false)];
        final build = CetusSwapBuilder.build(
          tx: tx,
          hops: hops,
          inputCoin: input,
          amountIn: BigInt.from(amount),
          minAmountOut: BigInt.from(1),
        );
        tx.transferObjects([build.output, build.guard!], _sender);
        final r = await grpc.simulateTransaction(tx);
        // ignore: avoid_print
        print('   budget=${budget.toString().padLeft(10)} -> '
            '${r.status.success ? "OK" : "FAIL ${(r.status.error?.message ?? '').replaceAll('\n', ' ')}"}');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}

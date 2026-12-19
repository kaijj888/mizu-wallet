@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart';
import 'package:sui_dart/sui.dart';

import 'package:mizu_wallet/core/cetus_swap.dart';

/// **真网络**精测：Cetus 链上兑换的 Gas 预算下限到底在哪。
///
/// 上一轮粗测已经证明：200,000 MIST（App 的兜底值）会报
/// `InsufficientGas`，而 5,000,000 MIST 能过。
///
/// 这一轮在 (2,000,000, 5,000,000] 区间里细扫，
/// 用来确定**安全的下限**，并顺带验证 Sui 到底按哪个口径检查预算：
/// - gross（computation + storage，不减退还）
/// - net  （computation + storage − rebate）
///
/// 实测消耗：computation=100,000 storage=13,474,800 rebate=9,841,016
///   gross = 13,574,800      net = 3,733,784
/// 若下限落在 net 附近，说明 Sui 按净消耗检查。
const _sui = '0x2::sui::SUI';
const _usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';
const _sender = '0x85c2d8988292ae704eaab31cc0e302eda10c31554e1bbd2ab03ea528a4f2d058';

const _budgets = <int>[
  2000000,
  2500000,
  3000000,
  3200000,
  3500000,
  3700000,
  3800000,
  3900000,
  4000000,
  4200000,
  4500000,
  5000000,
];

void main() {
  final enabled = Platform.environment['VERIFY_SWAP'] == '1';

  test('精测：Cetus swap 的 Gas 预算下限', () async {
    if (!enabled) {
      markTestSkipped('需要真网络：VERIFY_SWAP=1 flutter test test/gas_budget_fine_test.dart');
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

    for (final budget in _budgets) {
      final tx = Transaction();
      tx.setSender(_sender);
      tx.setGasBudget(BigInt.from(budget));
      final amount = BigInt.from(1000000000);
      final inputCoin = tx.splitCoins(tx.gas, [amount]);
      final hops = [CetusRouteHop(pool: pool!, partner: partner!, a2b: false)];
      final build = CetusSwapBuilder.build(
        tx: tx,
        hops: hops,
        inputCoin: inputCoin,
        amountIn: amount,
        minAmountOut: BigInt.from(1),
      );
      tx.transferObjects([build.output, build.guard!], _sender);

      String verdict;
      String detail = '';
      try {
        final result = await grpc.simulateTransaction(
          tx,
          include: const TransactionIncludeOptions(effects: true),
        );
        if (result.status.success) {
          final used = result.effects?.gasUsed;
          final comp = int.tryParse(used?.computationCost ?? '0') ?? 0;
          final sto = int.tryParse(used?.storageCost ?? '0') ?? 0;
          final reb = int.tryParse(used?.storageRebate ?? '0') ?? 0;
          verdict = 'OK  ';
          detail = 'gross=${comp + sto} net=${comp + sto - reb}';
        } else {
          verdict = 'FAIL';
          detail = (result.status.error?.message ?? 'unknown').replaceAll('\n', ' ');
          if (detail.length > 90) detail = detail.substring(0, 90);
        }
      } catch (e) {
        verdict = 'THROW';
        detail = e.toString().replaceAll('\n', ' ');
        if (detail.length > 90) detail = detail.substring(0, 90);
      }
      // ignore: avoid_print
      print('budget=${budget.toString().padLeft(10)}  $verdict  $detail');
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}

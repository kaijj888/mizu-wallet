@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart';
import 'package:sui_dart/sui.dart';

import 'package:mizu_wallet/core/cetus_swap.dart';

/// **真网络**测量：Cetus 链上兑换到底需要多少 Gas 预算才不报 InsufficientGas。
///
/// 用户反馈「兑换不了」，节点报
/// `SimulationError: Transaction resolution failed: InsufficientGas`。
///
/// 这个用例把 gas 预算按阶梯往下压，找到**刚好还能过**的下限，
/// 以及**从哪个档位开始会失败** —— 用链上真实数据回答
/// 「App 该给多少 gas 预算」，而不是拍脑袋写死一个常数。
const _sui = '0x2::sui::SUI';
const _usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';

/// 用来模拟的地址（只做模拟，不签名不上链）。
const _sender = '0x85c2d8988292ae704eaab31cc0e302eda10c31554e1bbd2ab03ea528a4f2d058';

/// 阶梯：覆盖 App 当前用的 200,000 MIST，以及常见量级。
const _budgets = <int>[
  100000, // 0.0001 SUI —— App 的 floor
  200000, // 0.0002 SUI —— App 的 fallback
  500000, // 0.0005 SUI
  1000000, // 0.001 SUI
  2000000, // 0.002 SUI
  5000000, // 0.005 SUI
  10000000, // 0.01 SUI
  20000000, // 0.02 SUI
  50000000, // 0.05 SUI
  100000000, // 0.1 SUI
];

void main() {
  final enabled = Platform.environment['VERIFY_SWAP'] == '1';

  test('阶梯测量：Cetus swap 在不同 Gas 预算下的模拟结果', () async {
    if (!enabled) {
      markTestSkipped('需要真网络：VERIFY_SWAP=1 flutter test test/gas_budget_ladder_test.dart');
      return;
    }

    final pool = await CetusPoolRegistry.bestPool(_usdc, _sui);
    final partner = await CetusPoolRegistry.bestPartner();
    expect(pool, isNotNull, reason: '必须能找到链上真实池子');
    expect(partner, isNotNull, reason: '必须能找到返佣对象');

    final grpc = SuiGrpcClient(SuiGrpcClientOptions(
      baseUrl: 'fullnode.mainnet.sui.io',
      port: 443,
    ));

    final results = <String>[];
    for (final budget in _budgets) {
      final tx = Transaction();
      tx.setSender(_sender);
      tx.setGasBudget(BigInt.from(budget));
      final amount = BigInt.from(1000000000); // 1 SUI
      final inputCoin = tx.splitCoins(tx.gas, [amount]);
      final hops = [
        CetusRouteHop(pool: pool!, partner: partner!, a2b: false),
      ];
      final build = CetusSwapBuilder.build(
        tx: tx,
        hops: hops,
        inputCoin: inputCoin,
        amountIn: amount,
        minAmountOut: BigInt.from(1),
      );
      tx.transferObjects([build.output, build.guard!], _sender);

      String verdict;
      String detail;
      try {
        final result = await grpc.simulateTransaction(
          tx,
          include: const TransactionIncludeOptions(effects: true, balanceChanges: true),
        );
        if (result.status.success) {
          final used = result.effects?.gasUsed;
          verdict = 'OK';
          detail = 'computation=${used?.computationCost} storage=${used?.storageCost} '
              'rebate=${used?.storageRebate}';
        } else {
          verdict = 'FAIL';
          detail = (result.status.error?.message ?? 'unknown').replaceAll('\n', ' ');
          if (detail.length > 160) detail = detail.substring(0, 160);
        }
      } catch (e) {
        verdict = 'THROW';
        detail = e.toString().replaceAll('\n', ' ');
        if (detail.length > 160) detail = detail.substring(0, 160);
      }
      final line = 'budget=${budget.toString().padLeft(11)} MIST  '
          '${(budget / 1e9).toStringAsFixed(6)} SUI  -> $verdict  $detail';
      // ignore: avoid_print
      print(line);
      results.add(line);
    }

    // ignore: avoid_print
    print('\n===== 汇总 =====');
    for (final r in results) {
      // ignore: avoid_print
      print(r);
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}

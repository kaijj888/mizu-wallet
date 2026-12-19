@Tags(['live'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart';
import 'package:sui_dart/sui.dart';

import 'package:mizu_wallet/core/cetus_swap.dart';

/// Cetus 链上兑换 PTB 的**真网络**验证。
///
/// 用节点的 simulateTransaction（模拟执行，不上链、不花钱）验证构造出来的
/// Cetus swap PTB 能不能跑通 —— 参数顺序、对象版本、滑点保护这些一旦错，
/// 模拟执行会直接报出 abort 原因，比真上链试错安全得多。
///
/// 默认跳过（CI / `flutter test` 全量跑时不影响其它用例）。
/// 手动触发：
/// ```bash
/// cd /workspace/mizu && VERIFY_SWAP=1 flutter test test/cetus_swap_live_test.dart
/// ```
const _sui = '0x2::sui::SUI';
const _usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';

/// 用来模拟的地址。
const _sender = '0x85c2d8988292ae704eaab31cc0e302eda10c31554e1bbd2ab03ea528a4f2d058';

void main() {
  final enabled = Platform.environment['VERIFY_SWAP'] == '1';

  test('链上枚举能找出 SUI/USDC 的 Cetus 池子与返佣对象', () async {
    if (!enabled) {
      markTestSkipped('需要真网络：VERIFY_SWAP=1 flutter test test/cetus_swap_live_test.dart');
      return;
    }
    final pools = await CetusPoolRegistry.poolsFor(_usdc, _sui);
    // ignore: avoid_print
    print('找到 ${pools.length} 个 SUI/USDC 池子');
    for (final pool in pools.take(3)) {
      // ignore: avoid_print
      print('  ${pool.id} A=${pool.coinA} B=${pool.coinB} '
          'ver=${pool.initialSharedVersion} liq=${pool.liquidity} pos=${pool.positions}');
    }
    expect(pools, isNotEmpty, reason: '必须能找到链上真实池子');
    expect(pools.first.initialSharedVersion, greaterThan(0));
    expect(pools.first.liquidity, greaterThan(BigInt.zero));

    final partner = await CetusPoolRegistry.bestPartner();
    // ignore: avoid_print
    print('返佣对象: ${partner?.id} rate=${partner?.refFeeRate} name=${partner?.name}');
    expect(partner, isNotNull, reason: '必须能找到返佣对象');
    expect(partner!.refFeeRate, 0, reason: '应当挑返佣率为 0 的对象，别让用户多付手续费');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('SUI → USDC 的链上兑换 PTB 能在主网模拟执行通过', () async {
    if (!enabled) {
      markTestSkipped('需要真网络：VERIFY_SWAP=1 flutter test test/cetus_swap_live_test.dart');
      return;
    }

    final amount = BigInt.from(1000000000); // 1 SUI
    final pool = await CetusPoolRegistry.bestPool(_usdc, _sui);
    final partner = await CetusPoolRegistry.bestPartner();
    expect(pool, isNotNull, reason: '必须能找到链上真实池子');
    expect(partner, isNotNull, reason: '必须能找到返佣对象');
    // ignore: avoid_print
    print('使用池子 ${pool!.id}（A=${pool.coinA} B=${pool.coinB}）');

    final grpc = SuiGrpcClient(SuiGrpcClientOptions(
      baseUrl: 'fullnode.mainnet.sui.io',
      port: 443,
    ));

    final tx = Transaction();
    tx.setSender(_sender);
    final inputCoin = tx.splitCoins(tx.gas, [amount]);

    // 池子是 Pool<USDC, SUI>，SUI→USDC 属于 b2a 方向。
    final hops = [CetusRouteHop(pool: pool, partner: partner!, a2b: false)];
    final build = CetusSwapBuilder.build(
      tx: tx,
      hops: hops,
      inputCoin: inputCoin,
      amountIn: amount,
      minAmountOut: BigInt.from(1),
    );
    tx.transferObjects([build.output, build.guard!], _sender);

    final result = await grpc.simulateTransaction(
      tx,
      include: const TransactionIncludeOptions(effects: true, balanceChanges: true),
    );
    // ignore: avoid_print
    print('模拟执行: success=${result.status.success}');
    // ignore: avoid_print
    print('error: ${result.status.error?.message}');
    // ignore: avoid_print
    print('gas: ${result.effects?.gasUsed?.computationCost}');
    for (final change in result.balanceChanges ?? const []) {
      // ignore: avoid_print
      print('balance ${change.coinType} ${change.amount}');
    }
    expect(result.status.success, isTrue,
        reason: 'PTB 必须能跑通：${result.status.error?.message}');
    // 输出的 USDC 必须真的到账（不是 0）。
    final usdcDelta = (result.balanceChanges ?? const [])
        .where((c) => c.coinType.contains('usdc'))
        .fold<int>(0, (sum, c) => sum + (int.tryParse(c.amount) ?? 0));
    expect(usdcDelta, greaterThan(0), reason: '必须换到 USDC');
    expect(build.hops.length, 1);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('滑点保护：设一个不可能达到的最少到手数必须被链上拒绝', () async {
    if (!enabled) {
      markTestSkipped('需要真网络：VERIFY_SWAP=1 flutter test test/cetus_swap_live_test.dart');
      return;
    }
    final amount = BigInt.from(1000000000);
    final pool = await CetusPoolRegistry.bestPool(_usdc, _sui);
    final partner = await CetusPoolRegistry.bestPartner();
    final grpc = SuiGrpcClient(SuiGrpcClientOptions(
      baseUrl: 'fullnode.mainnet.sui.io',
      port: 443,
    ));
    final tx = Transaction();
    tx.setSender(_sender);
    final inputCoin = tx.splitCoins(tx.gas, [amount]);
    final hops = [CetusRouteHop(pool: pool!, partner: partner!, a2b: false)];
    final build = CetusSwapBuilder.build(
      tx: tx,
      hops: hops,
      inputCoin: inputCoin,
      amountIn: amount,
      minAmountOut: BigInt.from(999999999),
    );
    tx.transferObjects([build.output, build.guard!], _sender);
    final result = await grpc.simulateTransaction(tx);
    // ignore: avoid_print
    print('滑点保护触发: success=${result.status.success} err=${result.status.error?.message}');
    expect(result.status.success, isFalse, reason: '到手不足时必须失败，不能悄悄成交');
  }, timeout: const Timeout(Duration(minutes: 3)));
}

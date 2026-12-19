/// 真实干跑的纯函数护栏：PTB 命令快照、余额变动汇总、净 gas 口径。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_simulation.dart';
import 'package:sui_dart/grpc/types.dart'
    show
        BalanceChange,
        ExecutionStatus,
        GasUsed,
        TransactionEffects,
        TransactionResponse;
import 'package:sui_dart/sui.dart' show Transaction;

void main() {
  group('moveCallTargetsOf：从将要签名的 PTB 命令快照独立提取', () {
    test('只返回 MoveCall，忽略 splitCoins 等非 moveCall 指令', () {
      final tx = Transaction();
      tx.moveCall('0x2::coin::split', arguments: const []);
      tx.splitCoins(tx.gas, [BigInt.from(100)]);
      tx.moveCall('0xabc::curve::buy', arguments: const []);
      expect(moveCallTargetsOf(tx),
          ['0x2::coin::split', '0xabc::curve::buy']);
    });

    test('空 PTB 返回空列表（干跑会因此拒绝，不伪造结果）', () {
      expect(moveCallTargetsOf(Transaction()), isEmpty);
    });
  });

  group('netBalanceChangeOf：按官方地址口径汇总净变动', () {
    test('短写 0x2 与补零地址被视为同一种币', () {
      const changes = [
        BalanceChange(
            address: '0x1', coinType: '0x2::sui::SUI', amount: '-1000000000'),
        BalanceChange(
            address: '0x1',
            coinType:
                '0x0000000000000000000000000000000000000000000000000000000000000002::sui::SUI',
            amount: '-5000000'),
        BalanceChange(
            address: '0x1', coinType: '0xabc::foo::BAR', amount: '999'),
      ];
      expect(netBalanceChangeOf(changes, '0x2::sui::SUI'),
          BigInt.from(-1005000000));
    });

    test('没有该币种 / 空列表返回 null', () {
      expect(netBalanceChangeOf(null, '0x2::sui::SUI'), isNull);
      expect(netBalanceChangeOf(const [], '0x2::sui::SUI'), isNull);
    });
  });

  group('netGasUsedOf：官方 computation + storage − rebate', () {
    test('净额 = 1e6 + 5e6 − 2e6 = 4e6 MIST', () {
      final r = TransactionResponse(
        digest: 'sim',
        status: const ExecutionStatus(success: true),
        effects: TransactionEffects(
          gasUsed: GasUsed(
            computationCost: '1000000',
            storageCost: '5000000',
            storageRebate: '2000000',
            nonRefundableStorageFee: '0',
          ),
        ),
      );
      expect(netGasUsedOf(r), BigInt.from(4000000));
    });

    test('rebate 大于总费用时退回 computationCost（不返回负数）', () {
      final r = TransactionResponse(
        digest: 'sim',
        effects: TransactionEffects(
          gasUsed: GasUsed(
            computationCost: '1000000',
            storageCost: '1000000',
            storageRebate: '9000000',
            nonRefundableStorageFee: '0',
          ),
        ),
      );
      expect(netGasUsedOf(r), BigInt.from(1000000));
    });

    test('effects 缺失返回 0', () {
      expect(netGasUsedOf(const TransactionResponse(digest: 'sim')),
          BigInt.zero);
    });
  });
}

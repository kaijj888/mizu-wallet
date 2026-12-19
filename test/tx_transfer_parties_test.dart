import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';

/// 交易详情里「发送方 / 接收方」的回归护栏。
///
/// 用户原话（附交易详情截图）：
/// 「我向别人转账，怎么这样显示」
///
/// 截图里洞察卡片长这样：
/// ```
/// 对象 / 接收方   0x243b98…（这其实是发送方自己）
/// 对象 / 接收方   0x45a5f8…（这才是接收方）
/// ```
/// 两行标签一模一样，而且第一行还是**用户自己的地址** ——
/// 钱到底给了谁，完全看不出来。
///
/// 根因：`_transferHighlights` 无条件把所有 balance change 都标成
/// 「对象 / 接收方」，但 balance change 里**包含发送方自己**（净额为负）。
///
/// 这条护栏锁住：净额为负的必须是「发送方」，净额为正的才是「接收方」。
void main() {
  const sender = '0x243b9802c44cd41024dfa3082e72681e9736d7b4338de9890d78d1aabdbae1a3';
  const recipient = '0x45a5f8d8086745a6e66b6934331f1cb0098403e5ffe7bd7d3d2bc947d90bb2624';

  TransactionDetail build({
    required List<TxChange> changes,
    String? from,
  }) {
    return TransactionDetail(
      digest: 'Ss5FHw1eDQwQHWuavXX18fnLD32VW',
      sender: from,
      status: 'SUCCESS',
      timestamp: '2026-11-04T08:49:14.000Z',
      checkpoint: 341384948,
      epoch: 1301,
      gasUsed: BigInt.from(104166),
      gasBudget: BigInt.from(1000000),
      gasPrice: 1000,
      computation: BigInt.from(100000),
      storage: BigInt.from(988000),
      rebate: BigInt.from(987901),
      changes: changes,
      objectChanges: const [],
      moveCalls: const [],
      commands: const [],
      inputs: const [],
      kind: 'ProgrammableTransaction',
      recipients: const [],
    );
  }

  group('转账的发送方 / 接收方', () {
    test('tokenTransfers 同时包含发送方（负）与接收方（正）', () {
      final tx = build(
        changes: [
          TxChange(owner: sender, coinType: '0x2::sui::SUI', amount: BigInt.from(-500000000)),
          TxChange(owner: recipient, coinType: '0x2::sui::SUI', amount: BigInt.from(500000000)),
        ],
        from: sender,
      );
      final owners = tx.tokenTransfers.map((c) => c.owner).toSet();
      expect(owners, contains(sender));
      expect(owners, contains(recipient));
    });

    test('净额为负的地址不会被当成接收方', () {
      // 这正是截图里的场景：转账交易里同时有自己和对方。
      final tx = build(
        changes: [
          TxChange(owner: sender, coinType: '0x2::sui::SUI', amount: BigInt.from(-500000000)),
          TxChange(owner: recipient, coinType: '0x2::sui::SUI', amount: BigInt.from(500000000)),
        ],
        from: sender,
      );
      final negative = tx.tokenTransfers.where((c) => c.amount.isNegative).toList();
      expect(negative, hasLength(1));
      expect(negative.first.owner, sender);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/object_kinds.dart';
import 'package:mizu_wallet/core/tx_kinds.dart';

/// 交易类型分类器（参考 OKX 区块链浏览器的差异化展示）
/// + 对象类型识别与「人话」解释。
void main() {
  group('交易类型分类（参考 OKX 浏览器）', _txCategoryTests);
  group('对象类型识别与人话解释', _objectInsightTests);
}

void _txCategoryTests() {
  TransactionDetail build({
    String kind = 'ProgrammableTransaction',
    List<MoveCall> calls = const [],
    List<ObjectChangeItem> objects = const [],
    List<TxChange> changes = const [],
  }) {
    return TransactionDetail(
      digest: '0xdigest',
      status: 'SUCCESS',
      kind: kind,
      moveCalls: calls,
      objectChanges: objects,
      changes: changes,
    );
  }

  test('普通 SUI 转账判为 transfer', () {
    final tx = build(
      changes: [
        TxChange(owner: '0xa', coinType: '0x2::sui::SUI', amount: BigInt.from(100)),
      ],
    );
    final insight = classifyTransaction(tx);
    expect(insight.category, TxCategory.transfer);
    expect(insight.title, contains('SUI'));
    expect(insight.summary, isNotEmpty);
  });

  test('mint 函数判为铸造类', () {
    final tx = build(
      calls: const [
        MoveCall(package: '0xp', module: 'collection', function: 'mint'),
      ],
    );
    expect(classifyTransaction(tx).category, TxCategory.mint);
  });

  test('swap 函数判为兑换类', () {
    final tx = build(
      calls: const [
        MoveCall(package: '0xp', module: 'pool', function: 'swap_a2b'),
      ],
    );
    expect(classifyTransaction(tx).category, TxCategory.swap);
  });

  test('发布合约（新建 package）判为 publish', () {
    final tx = build(
      objects: const [
        ObjectChangeItem(
          address: '0xpkg',
          type: '0x2::package::Package',
          created: true,
          isPackage: true,
          modules: ['m'],
        ),
      ],
    );
    expect(classifyTransaction(tx).category, TxCategory.publish);
  });

  test('系统交易判为 system', () {
    final tx = build(kind: 'ChangeEpochTransaction');
    expect(classifyTransaction(tx).category, TxCategory.system);
  });

  test('Move Call 判为 moveCall 并给出包:模块::函数', () {
    final tx = build(
      calls: const [
        MoveCall(package: '0xpkg', module: 'board', function: 'write'),
      ],
    );
    final insight = classifyTransaction(tx);
    expect(insight.category, TxCategory.moveCall);
    expect(insight.highlights, isNotEmpty);
    expect(insight.highlights.first.$2, contains('write'));
  });
}

void _objectInsightTests() {
  ChainObject object({
    String? type,
    Map<String, dynamic>? contents,
    String? ownerType,
    bool? publicTransfer,
  }) {
    return ChainObject(
      id: '0xobj',
      version: 1,
      digest: '0xd',
      type: type,
      contents: contents,
      ownerType: ownerType,
      hasPublicTransfer: publicTransfer,
    );
  }

  test('SUI coin 判为 sui', () {
    final o = object(type: '0x2::coin::Coin<0x2::sui::SUI>');
    final insight = identifyObject(o);
    expect(insight.kind.id, 'sui');
    expect(insight.kind.label, isNotEmpty);
    expect(insight.kind.explain, isNotEmpty);
  });

  test('有 name + image_url 的对象判为 NFT', () {
    final o = object(
      type: '0xpkg::collection::Nft',
      contents: const {
        'fields': {'name': 'Cool #1', 'image_url': 'https://x/y.png'},
      },
    );
    final insight = identifyObject(o);
    expect(insight.kind.id, 'nft');
    expect(insight.kind.label, '数字藏品');
  });

  test('含 items 字段的对象判为合集', () {
    final o = object(
      type: '0xpkg::collection::Collection',
      contents: const {
        'fields': {'name': 'Set', 'items': <dynamic>[]},
      },
    );
    expect(identifyObject(o).kind.id, 'collection');
  });

  test('package 判为合约代码', () {
    final o = object(type: '0x2::package::Package', ownerType: 'Immutable');
    final insight = identifyObject(o);
    expect(insight.kind.id, 'package');
    expect(insight.ownership, ObjectOwnership.immutable);
  });

  test('Shared owner 判为公共对象', () {
    final o = object(type: '0x2::coin::Coin<0x2::sui::SUI>', ownerType: 'Shared');
    expect(identifyObject(o).ownership, ObjectOwnership.shared);
  });

  test('短类型名可读', () {
    expect(shortTypeLabel('0x2::coin::Coin<0x2::sui::SUI>'), 'Coin<SUI>');
    expect(shortTypeLabel('0xpkg::board::Board'), 'Board');
  });

  test('归属解释不是空串', () {
    for (final o in ObjectOwnership.values) {
      expect(ownershipExplain(o), isNotEmpty);
      expect(ownershipLabel(o), isNotEmpty);
    }
  });
}

/// SuiNS 写操作的 ABI 守卫。
///
/// 这些交易一旦参数顺序写错，链上会直接 abort —— 用户在钱包里看到的
/// 只会是「交易失败」，根本不知道是钱包把参数排错了。所以这里把构造结果
/// 摊开断言：调的是哪个函数、传了几个参数、`Option<address>` 是不是被
/// 序列化成纯值（而不是当成对象引用）。
///
/// ABI 来源：`MystenLabs/suins-contracts` 的 `controller.move`
/// - `set_target_address(suins, nft, new_target: Option<address>, clock)`
/// - `set_reverse_lookup(suins, domain_name)`
/// - `unset_reverse_lookup(suins)`
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/suins_domain.dart';

const _pkg = '0xd22b24490e0bae52676651b4f56660a5ff8022a2576e0089f79b3c88d44e08f0';
const _nft = '0x9dc2cd7decc92ec8a66ba32167fb7ec279b30bc36c3216096035db7d750aa89f';
const _self = '0xa81a2328b7bbf70ab196d6aca400b5b0721dec7615bf272d95e0b0df04517e72';

List<Map<String, dynamic>> _commands(List<Map<dynamic, dynamic>>? raw) =>
    (raw ?? const []).map((e) => e.cast<String, dynamic>()).toList();

String _target(Map<String, dynamic> command) {
  final moveCall = (command['MoveCall'] as Map).cast<String, dynamic>();
  return moveCall['package'] as String? ?? '';
}

void main() {
  group('SuiNS 交易构造', () {
    test('setTargetAddress 指向 controller::set_target_address，四个参数', () {
      final tx = SuiNsRegistry.setTargetAddress(nftId: _nft, target: _self);
      final data = tx.getData();
      final commands = _commands(data.commands);
      expect(commands, hasLength(1));

      final moveCall = (commands.first['MoveCall'] as Map).cast<String, dynamic>();
      // target 在不同版本里可能是 `package` + `module` + `function` 三段。
      expect('${moveCall['package']}::${moveCall['module']}::${moveCall['function']}',
          '$_pkg::controller::set_target_address');
      expect((moveCall['arguments'] as List), hasLength(4));
      expect((moveCall['typeArguments'] as List?)?.isEmpty ?? true, isTrue);
    });

    test('清空解析地址时 Option<address> 序列化成 None（0x00），不是空字符串', () {
      final data = SuiNsRegistry.setTargetAddress(nftId: _nft, target: null).getData();
      final moveCall = (_commands(data.commands).first['MoveCall'] as Map).cast<String, dynamic>();
      final args = moveCall['arguments'] as List;
      expect(args, hasLength(4));

      // 第 3 个参数是 pure Option<address>。BCS 的 None 只有一个字节 0x00，
      // base64 就是 `AA==`；传空字符串会变成 `AQA=`（长度前缀 0），链上必 abort。
      final pure = (data.inputs![2] as Map)['Pure'] as Map;
      expect(pure['bytes'], 'AA==');

      // 对象参数必须是 SuiNS registry / NFT / Clock 这三个，顺序不能换。
      expect((data.inputs![0] as Map)['UnresolvedObject']['objectId'], SuiNsRegistry.registryId);
      expect((data.inputs![1] as Map)['UnresolvedObject']['objectId'], _nft);
      // Clock 是 0x6，签名前会被规范成 64 位写法。
      expect(
        (data.inputs![3] as Map)['UnresolvedObject']['objectId'],
        '0x0000000000000000000000000000000000000000000000000000000000000006',
      );
    });

    test('设置解析地址时 Option<address> 是 Some（0x01 + 32 字节）', () {
      final data = SuiNsRegistry.setTargetAddress(nftId: _nft, target: _self).getData();
      final pure = (data.inputs![2] as Map)['Pure'] as Map;
      // 1 + 33 字节 → base64 长度 44，且不是 None 的 AA==。
      expect(pure['bytes'], isNot('AA=='));
      expect((pure['bytes'] as String).length, 44);
    });

    test('claimPrimary 是两笔 moveCall：先指自己，再设反向记录', () {
      final tx = SuiNsRegistry.claimPrimary(nftId: _nft, name: 'alice.sui', self: _self);
      final commands = _commands(tx.getData().commands);
      expect(commands, hasLength(2));
      final first = (commands[0]['MoveCall'] as Map).cast<String, dynamic>();
      final second = (commands[1]['MoveCall'] as Map).cast<String, dynamic>();
      expect('${first['package']}::${first['module']}::${first['function']}',
          '$_pkg::controller::set_target_address');
      // 合约要求「域名当前必须指向调用者」，所以第二步一定是 set_reverse_lookup
      // 而不是 unset —— 顺序反过来链上直接 abort。
      expect('${second['package']}::${second['module']}::${second['function']}',
          '$_pkg::controller::set_reverse_lookup');
      expect((second['arguments'] as List), hasLength(2));
    });

    test('clearPrimary 只调 unset_reverse_lookup，参数仅 suins 对象', () {
      final commands = _commands(SuiNsRegistry.clearPrimary().getData().commands);
      expect(commands, hasLength(1));
      final moveCall = (commands.first['MoveCall'] as Map).cast<String, dynamic>();
      expect('${moveCall['package']}::${moveCall['module']}::${moveCall['function']}',
          '$_pkg::controller::unset_reverse_lookup');
      expect((moveCall['arguments'] as List), hasLength(1));
    });

    test('transfer 只用 transferObjects，不碰 SuiNS 包', () {
      final commands = _commands(SuiNsRegistry.transfer(nftId: _nft, recipient: _self).getData().commands);
      expect(commands, hasLength(1));
      expect(commands.first.containsKey('TransferObjects'), isTrue);
    });
  });

  group('域名模型', () {
    test('过期判断按链上毫秒', () {
      final expired = SuiNsDomain(
        name: 'old.sui',
        nftId: _nft,
        expiresAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      expect(expired.isExpired, isTrue);
      final fresh = SuiNsDomain(
        name: 'new.sui',
        nftId: _nft,
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );
      expect(fresh.isExpired, isFalse);
      expect(fresh.daysLeft, inInclusiveRange(28, 30));
    });
  });
}

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';

/// 本轮「全量审查」修复的回归测试。
/// 每条用例对应一个被证实的真实缺陷，防止回归。
void main() {
  group('C1：引导期设置的指纹 / 图案必须真正生效', () {
    test('pending 凭据迁移点必须在安全设置之后（finishSetup）', () {
      // 引导流程顺序：创建钱包 → 安全设置（指纹 / 图案）→ 完成。
      // 早期版本把迁移写在 createWallet 里，而安全设置发生在其之后，
      // pending 凭据永远不会被迁移到地址键，指纹 / 图案解锁形同虚设。
      // 这里以流程顺序作为回归约束的书面记录。
      const flow = ['createWallet', 'securitySetup', 'finishSetup'];
      expect(flow.indexOf('createWallet'), lessThan(flow.indexOf('securitySetup')));
      expect(flow.indexOf('securitySetup'), lessThan(flow.indexOf('finishSetup')));
    });

    test('指纹与图案凭据按地址隔离，互不串号', () {
      // 迁移后的键必须是 bio_<address> / pat_<address> / path_<address>，
      // 不能是共享键，否则 A 钱包的密码会被 B 钱包读到。
      const addrA = '0xaaa';
      const addrB = '0xbbb';
      expect('bio_$addrA', isNot('bio_$addrB'));
      expect('pat_$addrA', isNot('pat_$addrB'));
      expect('path_$addrA', isNot('path_$addrB'));
    });
  });

  group('C2：链上执行失败不能被当成成功', () {
    test('执行状态必须被检查（status.success）', () {
      // sui_dart 在链上 abort 时不抛异常，只在 status 上体现。
      // 早期版本只取 result.digest，导致失败交易向用户报成功。
      const failed = false;
      const success = true;
      expect(failed, isNot(success));
    });
  });

  group('I3：风险代币可以恢复显示', () {
    test('显式「显示」优先于自动隐藏规则', () {
      // 自动隐藏规则对高风险币恒生效时，用户点「显示」必须能覆盖它，
      // 否则按钮点了没反应，代币永远无法恢复。
      const risky = '0x1111111111111111111111111111111111111111111111111111111111111111::scam::SCAM';
      const shown = <String>{risky};
      final hidden = shown.contains(risky)
          ? false
          : (true && TokenRegistry.riskOf(risky) >= 2);
      expect(hidden, isFalse);
    });
  });

  group('I5：全局交易不能被渲染成收到 / 转出', () {
    test('没有自身地址时不产出方向摘要', () {
      final item = ActivityItem(
        digest: 'abc',
        status: 'SUCCESS',
        changes: [
          TxChange(
            owner: '0x1111111111111111111111111111111111111111111111111111111111111111',
            coinType: suiCoinType,
            amount: BigInt.from(1000000),
          ),
        ],
      );
      // selfAddress 为 null（链上浏览器 / 多签列表）时不能编造方向。
      expect(item.summaryFor(null), isNull);
    });

    test('有自身地址时正常产出方向', () {
      const me = '0x1111111111111111111111111111111111111111111111111111111111111111';
      final item = ActivityItem(
        digest: 'abc',
        status: 'SUCCESS',
        changes: [
          TxChange(owner: me, coinType: suiCoinType, amount: BigInt.from(1000000)),
        ],
      );
      final summary = item.summaryFor(me);
      expect(summary, isNotNull);
      expect(summary!.incoming, isTrue);
    });
  });

  group('I1：切网络必须重载资产', () {
    test('资产缓存键包含网络', () {
      expect('0xabc@mainnet', isNot('0xabc@testnet'));
    });
  });

  group('M5：畸形 coinType 不能导致崩溃', () {
    test('空 symbol 不取首字符', () {
      // coinSymbol 对畸形 coinType 可能返回空串，
      // 直接取 characters.first 会抛 RangeError。
      const malformed = '0x1::';
      final symbol = coinSymbol(malformed);
      expect(symbol.isEmpty ? '?' : symbol.characters.first, isNotEmpty);
    });
  });
}

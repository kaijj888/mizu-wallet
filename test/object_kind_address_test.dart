import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/object_kinds.dart';

/// 回归测试：链上 type / coinType 是**完整 64 位零填充地址**。
///
/// 用户截图实证：`0x0000...0002::coin::Coin<0x0000...0002::sui::SUI>`
/// 被显示成「数字藏品」。根因是拿 `0x2::` 短地址去 startsWith 比对，
/// 一条都匹配不上，全部掉进兜底分支，再被 hasPublicTransfer 判成 NFT。
void main() {
  group('类型地址归一化', () {
    test('完整零填充地址 → 短地址', () {
      expect(
        normalizeType(
          '0x0000000000000000000000000000000000000000000000000000000000000002::coin::Coin',
        ),
        '0x2::coin::Coin',
      );
      expect(normalizeType('0x0000000000000000000000000000000000000000000000000000000000000001::dynamic_field'),
          '0x1::dynamic_field');
    });

    test('已经是短地址时保持不变', () {
      expect(normalizeType('0x2::coin::Coin'), '0x2::coin::Coin');
      expect(normalizeType('0xabc123::foo::Bar'), '0xabc123::foo::Bar');
    });

    test('全零地址保留一位 0', () {
      expect(normalizeType('0x0::foo::Bar'), '0x0::foo::Bar');
      expect(
        normalizeType(
          '0x0000000000000000000000000000000000000000000000000000000000000000::foo::Bar',
        ),
        '0x0::foo::Bar',
      );
    });

    test('泛型参数里的地址也归一化', () {
      expect(
        normalizeType(
          '0x0000000000000000000000000000000000000000000000000000000000000002::coin::'
          'Coin<0x0000000000000000000000000000000000000000000000000000000000000002::sui::SUI>',
        ),
        '0x2::coin::Coin<0x2::sui::SUI>',
      );
    });
  });

  group('对象类型识别（用真实链上格式）', () {
    ChainObject obj(String type, {Map<String, dynamic>? fields, bool? publicTransfer}) {
      return ChainObject(
        id: '0x1',
        version: 1,
        digest: 'd',
        type: type,
        contents: fields == null ? null : {'fields': fields},
        hasPublicTransfer: publicTransfer,
      );
    }

    test('SUI 余额不能被判成数字藏品（截图实证的 bug）', () {
      final o = obj(
        '0x0000000000000000000000000000000000000000000000000000000000000002::coin::'
        'Coin<0x0000000000000000000000000000000000000000000000000000000000000002::sui::SUI>',
        fields: {'balance': '1986682'},
        // 关键：SUI 余额的 hasPublicTransfer 就是 true
        publicTransfer: true,
      );
      final insight = identifyObject(o);
      expect(insight.kind.id, isNot('nft'),
          reason: 'SUI 余额被误判成 NFT —— 根因是地址没归一化 + hasPublicTransfer 判据太宽');
      expect(insight.kind.id, 'sui');
      expect(insight.kind.label, 'SUI 余额');
    });

    test('普通代币余额 → 代币余额', () {
      final o = obj(
        '0x0000000000000000000000000000000000000000000000000000000000000002::coin::'
        'Coin<0x00000000000000000000000000000000000000000000000000000000000000aa::usdc::USDC>',
        publicTransfer: true,
      );
      expect(identifyObject(o).kind.id, 'coin');
    });

    test('闭环代币 → 闭环代币', () {
      final o = obj(
        '0x0000000000000000000000000000000000000000000000000000000000000002::token::Token',
      );
      expect(identifyObject(o).kind.id, 'token');
    });

    test('合约包 → 合约代码', () {
      final o = obj(
        '0x0000000000000000000000000000000000000000000000000000000000000002::package::Package',
      );
      expect(identifyObject(o).kind.id, 'package');
    });

    test('系统对象 → 系统对象', () {
      final o = obj(
        '0x0000000000000000000000000000000000000000000000000000000000000002::dynamic_field::Field',
      );
      expect(identifyObject(o).kind.id, 'system');
    });

    test('有名字+图片的才是数字藏品', () {
      final o = obj(
        '0x00000000000000000000000000000000000000000000000000000000000000bb::nfts::item::Item',
        fields: {'name': 'Mizu Cat', 'image_url': 'https://example.com/a.png'},
      );
      expect(identifyObject(o).kind.id, 'nft');
    });

    test('只有名字没有图片 → 不算 NFT', () {
      final o = obj(
        '0x00000000000000000000000000000000000000000000000000000000000000bb::thing::Thing',
        fields: {'name': 'Just A Thing'},
      );
      expect(identifyObject(o).kind.id, isNot('nft'));
    });

    test('含 items 字段且有元数据 → 藏品合集', () {
      final o = obj(
        '0x00000000000000000000000000000000000000000000000000000000000000bb::nfts::collection::Collection',
        fields: {'name': 'Cool Cats', 'image_url': 'https://example.com/c.png', 'items': []},
      );
      expect(identifyObject(o).kind.id, 'collection');
    });
  });

  group('shortTypeLabel 归一化', () {
    test('完整地址也只显示结构名', () {
      expect(
        shortTypeLabel(
          '0x0000000000000000000000000000000000000000000000000000000000000002::coin::'
          'Coin<0x0000000000000000000000000000000000000000000000000000000000000002::sui::SUI>',
        ),
        'Coin<SUI>',
      );
    });
  });
}

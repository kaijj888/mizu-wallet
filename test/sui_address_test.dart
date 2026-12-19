/// Sui 地址规范化回归测试。
///
/// 官方依据：
/// - https://docs.sui.io/guides/developer/getting-started/get-address
///   「Every Sui address is a unique **32-byte** identifier and appears in
///    hexadecimal encoding with a **0x prefix**」
/// - https://docs.sui.io/references/sui-api/sui-graphql/reference/types/objects/address
///   「64-character hex string, with a lead 0x」
/// - 生产节点实测：`object(address: "0x2")` 返回左补零到 64 位的全地址。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/sui_address.dart';

void main() {
  const full2 =
      '0x0000000000000000000000000000000000000000000000000000000000000002';

  group('Sui 地址规范：32 字节 / 64 hex / 0x 前缀', () {
    test('短写 0x2 补零成 64 位', () {
      expect(normalizeSuiAddress('0x2'), full2);
      expect(normalizeSuiAddress('0x2')!.length, 2 + kSuiAddressHexLength);
      expect(normalizeSuiAddress(' 0x2 '), full2);
    });

    test('大小写 / 0X 前缀 / 已补零输入都归一到同一值', () {
      expect(normalizeSuiAddress('0X2'), full2);
      expect(normalizeSuiAddress('0x0002'), full2);
      expect(normalizeSuiAddress(full2), full2);
      expect(normalizeSuiAddress('0xAB'), '0x${'0' * 62}ab');
    });

    test('非法输入一律返回 null', () {
      for (final bad in <String?>[
        null,
        '',
        '2',
        '0x',
        '0xZZ',
        '0x12 34',
        '0x${'a' * 65}',
        'DEMO_NOT_DEPLOYED',
      ]) {
        expect(normalizeSuiAddress(bad), isNull, reason: '$bad 不该被当成地址');
      }
      expect(isValidSuiAddress('0x2'), isTrue);
      expect(isValidSuiAddress('walrus_demo_1'), isFalse);
    });

    test('sameSuiAddress 忽略补零 / 大小写 / 短写差异', () {
      expect(sameSuiAddress('0x2', full2), isTrue);
      expect(sameSuiAddress('0X2', full2), isTrue);
      expect(sameSuiAddress('0x2', '0x3'), isFalse);
      expect(sameSuiAddress(null, full2), isFalse);
      expect(sameSuiAddress('garbage', full2), isFalse);
    });

    test('normalizeMoveType 规范化所有地址段（含泛型参数）', () {
      expect(
        normalizeMoveType('0x2::coin::Coin<0x2::sui::SUI>'),
        '$full2::coin::Coin<$full2::sui::SUI>',
      );
      // 这是旧版双源核对失效的根因：本地短写与链上补零地址字符串不相等。
      expect(normalizeMoveType('0x2::launchpad::NewCoin'),
          '$full2::launchpad::NewCoin');
    });

    test('shortSuiAddress 用于列表显示，避免 64 字符串撑破布局', () {
      expect(shortSuiAddress(full2), '0x0000…0002');
      expect(shortSuiAddress(null), '—');
      expect(shortSuiAddress('0x2'), '0x2');
      expect(shortSuiAddress(full2, head: 8, tail: 6), '0x000000…000002');
    });
  });
}

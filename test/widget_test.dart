import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';

void main() {
  test('formatMist formats SUI balances with full 9 decimals', () {
    expect(formatMist('1000000000'), '1');
    expect(formatMist('1500000000'), '1.5');
    // 对齐官方钱包：MIST 全精度展示（去尾零）。
    expect(formatMist('1234567890'), '1.23456789');
    expect(formatMist('0'), '0');
  });

  test('shortAddress truncates long addresses', () {
    final address = '0x${'a' * 64}';
    expect(shortAddress(address), '0xaaaa…aaaa');
  });

  test('isSuiAddress validates hex addresses', () {
    expect(isSuiAddress('0x${'a' * 64}'), true);
    expect(isSuiAddress('bad'), false);
    expect(isSuiAddress('0x1234'), false);
  });

  test('coinSymbol maps Sui and stablecoins', () {
    expect(coinSymbol('0x2::sui::SUI'), 'SUI');
    expect(
      coinSymbol('0x5d4b302506645c37ff133b98c4b50a5ae14841659738d6d733d59d0d217a93bf::coin::COIN'),
      'COIN',
    );
  });
}

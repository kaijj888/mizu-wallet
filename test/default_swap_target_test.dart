// 「从 SUI 出发」默认换哪个币。
//
// `verifiedTokens` 按生态体量排序，第一位是 SUI —— 直接取 first 会得到
// 「SUI → SUI」，用户点进兑换页看到两边同一个币。

import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/core/models.dart';

void main() {
  test('默认对手币不能是 SUI 自己', () {
    expect(defaultSwapTarget, isNot(suiCoinType));
    expect(defaultSwapTarget.endsWith('::sui::SUI'), isFalse);
  });

  test('默认对手币必须是已认证列表里的币', () {
    final types = TokenRegistry.verifiedTokens.map((e) => e.$1).toList();
    expect(types, contains(defaultSwapTarget));
  });
}

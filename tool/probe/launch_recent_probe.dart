// 真机探针：验证「按池子反查最近成交」能拿到链上真实数据。
//
//   flutter test tool/probe/launch_recent_probe.dart
//
// 期望：返回最近 N 笔（按时间升序），价格为 SUI per token，
// 与 SuiScan 上该池子的成交一致（可抽查一两笔金额）。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/core/onchain/live_swap_feed.dart';

void main() {
  setUpAll(() {
    // testWidgets 默认把所有 HTTP 打回 400；探针要真网，必须解绑。
    HttpOverrides.global = null;
  });

  testWidgets('fetchRecent：链上最近成交', (tester) async {
    const pool =
        '0x52291350afb5c6b4e3a66129e454793b23eb1aad02fa8be665a8669648a1c627';
    final hub = LiveSwapHub.instance;
    hub.registerPool(pool, coinDecimals: 9, suiDecimals: 9);

    List<LiveSwap> out = <LiveSwap>[];
    await tester.runAsync(() async {
      out = await hub.fetchRecent(pool, limit: 60);
    });

    print('=== ${out.length} 笔 ===');
    for (final s in out.take(3)) {
      print('较早  ${s.time}  ${s.isBuy ? "买" : "卖"}  ${s.sui.toStringAsFixed(2)} SUI  price=${s.price}');
    }
    for (final s in out.reversed.take(3)) {
      print('最新  ${s.time}  ${s.isBuy ? "买" : "卖"}  ${s.sui.toStringAsFixed(2)} SUI  price=${s.price}');
    }
    expect(out, isNotEmpty, reason: '该池子链上确实有成交，拉不到就是代码错了');
  });
}

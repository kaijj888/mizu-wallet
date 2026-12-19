// 真机链路自检：直接打主网，验证「域名解析」和「多池子」这两条链路真的通。
//
//   flutter test tool/live_probe.dart
//
// 不写进 test/ 目录：它依赖公网，不适合放进回归套件。这里是给「你确定能用吗」
// 这类质疑的一次性证据，必要时手动跑。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/cetus_pools.dart';
import 'package:mizu_wallet/core/coin_inspect.dart';
import 'package:mizu_wallet/core/suins.dart';

/// CETUS 自己在 Cetus 上的 SUI 池：费率档多，正好用来验「多池」。
const _probeCoin = '0x06864a6f921804860930db6ddbe2e16acdf8504495ea7481637a1c8b9a8fe54b::cetus::CETUS';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // flutter_test 默认把 HttpClient 换成「一律 400」的假实现，必须显式关掉，
    // 否则这里测的永远是 FakeHttpClient，而不是主网。
    HttpOverrides.global = null;
  });

  test('live: 域名解析（target 已设置 / 未设置回落持有者）', () async {
    SuiNs.clearCache();
    for (final name in ['navi.sui', 'mysten.sui']) {
      final result = await SuiNs.resolve(name, forceRefresh: true);
      // ignore: avoid_print
      print('${result.status.name.padRight(10)} $name -> ${result.address ?? result.detail ?? '-'}');
      expect(result.status, isNot(SuiNameStatus.network));
    }
    final navi = await SuiNs.resolve('navi.sui', forceRefresh: true);
    expect(navi.isOk, isTrue, reason: 'navi.sui 必须解析出地址');
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('live: 反向解析（地址 → 主域名）', () async {
    final name = await SuiNs.reverse('0x5e813e4c2504b76bfbef802411c11d1688b5d35f7a5c209e9eb4eb78780b322a');
    // ignore: avoid_print
    print('reverse -> $name');
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('live: Cetus 池子（含多池情况）', () async {
    CetusPools.clearCache();
    for (final coin in [_probeCoin]) {
      final pools = await CetusPools.allFor(coin, forceRefresh: true);
      // ignore: avoid_print
      print('$coin -> ${pools.length} pools');
      for (final p in pools) {
        // ignore: avoid_print
        print('  ${p.poolId}  ${p.reserveSui.toStringAsFixed(1)} SUI  ${(p.feeRate * 100).toStringAsFixed(2)}%');
      }
    }
    final inspection = await CoinInspect.fetch(_probeCoin, forceRefresh: true);
    // ignore: avoid_print
    print('inspect -> supply=${inspection?.supplyLabel} state=${inspection?.supplyState}');
  }, timeout: const Timeout(Duration(seconds: 40)));
}

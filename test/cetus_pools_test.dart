import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/cetus_pools.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cetus = '0x06864a6f921804860930db6ddbe2e16acdf8504495ea7481637a1c8b9a8fe54b::cetus::CETUS';
const _pkg = '0x1eabed72c53feb3805120a081dc15963c204dc8d091542592abaf7a35689b2fb';
const _sui = '0x0000000000000000000000000000000000000000000000000000000000000002::sui::SUI';

Map<String, dynamic> _pool({
  required String id,
  required String repr,
  required String coinA,
  required String coinB,
  required String feeRate,
  required String liquidity,
}) =>
    {
      'address': id,
      'asMoveObject': {
        'contents': {
          'type': {'repr': repr},
          'json': {
            'id': id,
            'coin_a': coinA,
            'coin_b': coinB,
            'fee_rate': feeRate,
            'liquidity': liquidity,
            'tick_spacing': 60,
          },
        },
      },
    };

http.Client _chain(List<Map<String, dynamic>> poolA, List<Map<String, dynamic>> poolB) =>
    MockClient((request) async {
      if (!request.body.contains('CetusPools')) {
        return http.Response(jsonEncode({'data': {}}), 200);
      }
      return http.Response(
        jsonEncode({
          'data': {
            'a': {'nodes': poolA},
            'b': {'nodes': poolB},
          },
        }),
        200,
      );
    });

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CetusPools.clearCache();
  });

  tearDown(() => SuiApi.instance.clientForTest = null);

  test('Pool<CETUS, SUI>：SUI 在 B 侧，储备按 B 算', () async {
    SuiApi.instance.clientForTest = _chain([
      _pool(
        id: '0xpool1',
        repr: '$_pkg::pool::Pool<$_cetus, $_sui>',
        coinA: '20000000000', // 20 CETUS
        coinB: '500000000', // 0.5 SUI
        feeRate: '2500',
        liquidity: '1000',
      ),
    ], []);
    final pool = await CetusPools.bestFor(_cetus);
    expect(pool, isNotNull);
    expect(pool!.poolId, '0xpool1');
    expect(pool.reserveSui, closeTo(0.5, 1e-9));
    expect(pool.reserveToken, closeTo(20, 1e-9));
    expect(pool.feeBps, 25);
  });

  test('Pool<SUI, CETUS>：SUI 在 A 侧，不能写死按 B 取', () async {
    SuiApi.instance.clientForTest = _chain([], [
      _pool(
        id: '0xpool2',
        repr: '$_pkg::pool::Pool<$_sui, $_cetus>',
        coinA: '800000000', // 0.8 SUI
        coinB: '40000000000', // 40 CETUS
        feeRate: '5000',
        liquidity: '2000',
      ),
    ]);
    final pool = await CetusPools.bestFor(_cetus);
    expect(pool!.reserveSui, closeTo(0.8, 1e-9));
    expect(pool.reserveToken, closeTo(40, 1e-9));
    expect(pool.feeBps, 50);
  });

  test('多个池子取流动性最大的那个', () async {
    SuiApi.instance.clientForTest = _chain([
      _pool(
        id: '0xsmall',
        repr: '$_pkg::pool::Pool<$_cetus, $_sui>',
        coinA: '1000000000',
        coinB: '100000000',
        feeRate: '2500',
        liquidity: '10',
      ),
      _pool(
        id: '0xbig',
        repr: '$_pkg::pool::Pool<$_cetus, $_sui>',
        coinA: '2000000000000',
        coinB: '300000000000',
        feeRate: '2500',
        liquidity: '999999',
      ),
    ], []);
    final pool = await CetusPools.bestFor(_cetus);
    expect(pool!.poolId, '0xbig');
  });

  test('两个池子一空一有：空池不能当结果返回', () async {
    SuiApi.instance.clientForTest = _chain([
      _pool(
        id: '0xempty',
        repr: '$_pkg::pool::Pool<$_cetus, $_sui>',
        coinA: '0',
        coinB: '0',
        feeRate: '10000',
        liquidity: '0',
      ),
    ], []);
    expect(await CetusPools.bestFor(_cetus), isNull);
  });

  test('SUI 自己不去找池子', () async {
    SuiApi.instance.clientForTest = MockClient((request) async {
      fail('不应该发请求');
    });
    expect(await CetusPools.bestFor(_sui), isNull);
  });

  test('泛型参数解析能处理嵌套尖括号', () {
    final args = CetusPools.testGenericArgs(
      '0xpkg::pool::Pool<0x2::balance::Balance<0x2::sui::SUI>, 0xa::b::C>',
    );
    expect(args, hasLength(2));
    expect(args[0], '0x2::balance::Balance<0x2::sui::SUI>');
    expect(args[1], '0xa::b::C');
  });

  test('allFor：返回全部池子，按储备降序，干涸的排最后', () async {
    SuiApi.instance.clientForTest = _chain([
      _pool(
        id: '0xsmall',
        repr: '$_pkg::pool::Pool<$_cetus, $_sui>',
        coinA: '1000000000',
        coinB: '100000000', // 0.1 SUI
        feeRate: '10000', // 1%
        liquidity: '500',
      ),
      _pool(
        id: '0xdead',
        repr: '$_pkg::pool::Pool<$_cetus, $_sui>',
        coinA: '0',
        coinB: '0',
        feeRate: '2500',
        liquidity: '0',
      ),
    ], [
      _pool(
        id: '0xbig',
        repr: '$_pkg::pool::Pool<$_sui, $_cetus>',
        coinA: '5763000000000', // 5763 SUI
        coinB: '999000000000000',
        feeRate: '2500',
        liquidity: '99999',
      ),
    ]);

    final pools = await CetusPools.allFor(_cetus);
    expect(pools.map((p) => p.poolId).toList(), ['0xbig', '0xsmall', '0xdead']);
    expect(pools.first.reserveSui, closeTo(5763, 1e-6));
    // 干涸池子留着但不参与「能成交」的判断。
    expect(pools.last.isEmpty, isTrue);
    expect(pools.where((p) => !p.isEmpty).length, 2);

    // bestFor 仍然只取第一个，别把调用方的语义改坏。
    final best = await CetusPools.bestFor(_cetus);
    expect(best!.poolId, '0xbig');
  });

  test('列表按储备排，下单按活跃流动性挑 —— 两个口径不能混用', () async {
    SuiApi.instance.clientForTest = _chain([
      // 储备大但 tick 附近几乎没流动性：挂单看着深，其实一换就滑。
      _pool(
        id: '0xdeepButThin',
        repr: '$_pkg::pool::Pool<$_cetus, $_sui>',
        coinA: '1000000000000',
        coinB: '100000000000', // 100 SUI
        feeRate: '2500',
        liquidity: '10',
      ),
      // 储备小但流动性集中，实际成交更好。
      _pool(
        id: '0xshallowButLive',
        repr: '$_pkg::pool::Pool<$_cetus, $_sui>',
        coinA: '100000000000',
        coinB: '10000000000', // 10 SUI
        feeRate: '2500',
        liquidity: '9999999',
      ),
    ], []);

    final pools = await CetusPools.allFor(_cetus);
    expect(pools.first.poolId, '0xdeepButThin', reason: '给人看的列表按储备排');

    final best = await CetusPools.bestFor(_cetus);
    expect(best!.poolId, '0xshallowButLive', reason: '下单按活跃流动性排');
  });
}

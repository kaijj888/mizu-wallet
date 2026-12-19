import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/onchain/live_swap_feed.dart';
import 'package:mizu_wallet/core/onchain/market_snapshot.dart';

const _pool = '0xpool_a';
const _other = '0xpool_b';
const _coin = '0xabc::meme::MEME';

DexMarket _market(String poolId, {int decimals = 9}) => DexMarket(
      poolId: poolId,
      coinType: '$_coin$poolId',
      symbol: 'MEME',
      name: 'MEME',
      decimals: decimals,
      suiDecimals: 9,
      supply: '1000000000000000000',
      feeBps: 25,
      reserveSui: 1000,
      priceSui: 0.01,
      priceChange: 0,
      volumeSui: 10,
      tradeCount: 1,
      activeAddresses: 1,
      windowStart: DateTime(2026, 1, 1, 10),
      windowEnd: DateTime(2026, 1, 1, 11),
      candles: const {},
      trades: const [],
    );

/// `sqrt_price` 是 Q64.64：想让 A/B 原始价比是 `ratio`，就传 `ratio * 2^64`。
String _sqrtFor(double ratio) {
  final q64 = BigInt.one << 64;
  return (q64.toDouble() * ratio).round().toString();
}

String _event({
  required String pool,
  required String ts,
  required bool atob,
  required String amountIn,
  required String amountOut,
  required String sqrt,
  String sender = '0xsender',
}) =>
    jsonEncode({
      'timestamp': ts,
      'sender': {'address': sender},
      'contents': {
        'json': {
          'pool': pool,
          'atob': atob,
          'amount_in': amountIn,
          'amount_out': amountOut,
          'after_sqrt_price': sqrt,
        },
      },
    });

http.Client _clientReturning(List<String> eventsJson) => MockClient((req) async {
      final body = jsonEncode({
        'data': {
          'events': {
            'nodes': eventsJson.map((e) => jsonDecode(e)).toList(),
          },
        },
      });
      return http.Response(body, 200, headers: {'content-type': 'application/json'});
    });

/// fetchRecent 用的响应：按池子反查交易 → 事件列表。
http.Client _txClient({required List<Map<String, dynamic>> txs}) =>
    MockClient((req) async {
      return http.Response(
        jsonEncode({
          'data': {'transactions': {'nodes': txs}},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

Map<String, dynamic> _recentTx({required List<Map<String, dynamic>> events}) => {
      'digest': 'tx_${events.first['timestamp']}',
      'effects': {'events': {'nodes': events}},
    };

Map<String, dynamic> _recentEvent({
  required String ts,
  required String sender,
  required bool atob,
  required String amountIn,
  required String amountOut,
  String repr = '0xcetuspkg::pool::SwapEvent',
}) =>
    {
      'timestamp': ts,
      'sender': {'address': sender},
      'contents': {
        'type': {'repr': repr},
        'json': {
          'pool': _pool,
          'atob': atob,
          'amount_in': amountIn,
          'amount_out': amountOut,
          'after_sqrt_price': _sqrtFor(0.1),
        },
      },
    };

void main() {
  setUp(() {
    DexMarkets.snapshot = DexMarketSnapshot(
      source: 'test',
      fetchedAt: DateTime(2026, 1, 1),
      markets: [_market(_pool), _market(_other)],
    );
  });

  tearDown(() {
    DexMarkets.snapshot = null;
  });

  test('只派发订阅的池子，价格按 Q64.64 还原', () async {
    // ratio = 0.1 → price_raw = 0.01，两边都 9 位小数 → price = 0.01
    final hub = LiveSwapHub.instance..dispose();
    hub.clientForTest = _clientReturning([
      _event(
        pool: _pool,
        ts: '2026-01-01T11:00:05Z',
        atob: false,
        amountIn: '1000000000', // 1 SUI
        amountOut: '100000000000', // 100 个币
        sqrt: _sqrtFor(0.1),
      ),
      _event(
        pool: _other,
        ts: '2026-01-01T11:00:06Z',
        atob: true,
        amountIn: '100',
        amountOut: '1',
        sqrt: _sqrtFor(0.1),
      ),
    ]);

    final got = <LiveSwap>[];
    final sub = hub.streamFor(_pool).listen(got.add);
    await hub.pollForTest();
    await Future<void>.delayed(Duration.zero);

    expect(got, hasLength(1), reason: '另一个池子的事件不该串进来');
    expect(got.single.isBuy, isTrue, reason: 'atob=false 是买');
    expect(got.single.price, closeTo(0.01, 1e-9));
    expect(got.single.sui, closeTo(1, 1e-9));

    await sub.cancel();
    hub.dispose();
  });

  test('同一事件轮询两次只派发一次', () async {
    final hub = LiveSwapHub.instance..dispose();
    final payload = _event(
      pool: _pool,
      ts: '2026-01-01T11:00:05Z',
      atob: true,
      amountIn: '500000000',
      amountOut: '50',
      sqrt: _sqrtFor(0.1),
    );
    hub.clientForTest = _clientReturning([payload]);

    final got = <LiveSwap>[];
    final sub = hub.streamFor(_pool).listen(got.add);
    await hub.pollForTest();
    await hub.pollForTest();
    await Future<void>.delayed(Duration.zero);

    expect(got, hasLength(1));

    await sub.cancel();
    hub.dispose();
  });

  test('prime 只登记不派发：快照里已经画过的成交不会重放', () async {
    final hub = LiveSwapHub.instance..dispose();
    hub.clientForTest = _clientReturning([
      _event(
        pool: _pool,
        ts: '2026-01-01T11:00:05Z',
        atob: false,
        amountIn: '1000000000',
        amountOut: '100000000000',
        sqrt: _sqrtFor(0.1),
      ),
    ]);

    final got = <LiveSwap>[];
    final sub = hub.streamFor(_pool).listen(got.add);
    await hub.pollForTest(prime: true);
    await Future<void>.delayed(Duration.zero);
    expect(got, isEmpty);

    // prime 之后同一条再来一次也不该派发（已经登记进 seen）。
    await hub.pollForTest();
    await Future<void>.delayed(Duration.zero);
    expect(got, isEmpty);

    await sub.cancel();
    hub.dispose();
  });

  test('精度不同的池子价格量纲要对（decimals 6 vs 9）', () async {
    DexMarkets.snapshot = DexMarketSnapshot(
      source: 'test',
      fetchedAt: DateTime(2026, 1, 1),
      markets: [_market(_pool, decimals: 6)],
    );
    final hub = LiveSwapHub.instance..dispose();
    hub.clientForTest = _clientReturning([
      _event(
        pool: _pool,
        ts: '2026-01-01T11:00:05Z',
        atob: false,
        amountIn: '1000000000',
        amountOut: '100000000',
        sqrt: _sqrtFor(0.1),
      ),
    ]);

    final got = <LiveSwap>[];
    final sub = hub.streamFor(_pool).listen(got.add);
    await hub.pollForTest();
    await Future<void>.delayed(Duration.zero);

    // raw 价比 0.01：1 个原始 A 换 0.01 个原始 B。
    // 币 6 位、SUI 9 位 → 1 枚币 = 1e6 raw A = 1e4 raw B = 1e-5 SUI。
    // 换算就是 `raw * 10^(decA - decB)`，这里差 1000 倍正是量纲差。
    expect(got.single.price, closeTo(1e-5, 1e-12));

    await sub.cancel();
    hub.dispose();
  });

  test('registerPool：快照之外的池子，注册精度后也能收到实时成交', () async {
    const pool = '0xunknown_pool';
    final hub = LiveSwapHub.instance..dispose();
    hub.clientForTest = _clientReturning([
      _event(
        pool: pool,
        ts: '2026-01-01T11:00:05Z',
        atob: false,
        amountIn: '1000000000',
        amountOut: '100000000000',
        sqrt: _sqrtFor(0.1),
      ),
    ]);

    final got = <LiveSwap>[];
    final sub = hub.streamFor(pool).listen(got.add);

    // 没登记精度时，Hub 不敢换算（量纲可能是 6 位也可能是 9 位），直接丢。
    await hub.pollForTest();
    await Future<void>.delayed(Duration.zero);
    expect(got, isEmpty, reason: '未知精度的池子必须丢弃，不能猜一个量纲');

    // 详情页从 Cetus 池子对象查到精度后补登记，事件就通了。
    hub.registerPool(pool, coinDecimals: 6);
    await hub.pollForTest();
    await Future<void>.delayed(Duration.zero);
    expect(got, hasLength(1));
    // 1 SUI 换 100000 个 6 位代币 → 0.00001 SUI/token
    expect(got.single.price, closeTo(0.00001, 1e-12));
    expect(got.single.sui, closeTo(1, 1e-9));

    await sub.cancel();
    hub.dispose();
  });

  test('fetchRecent：按池子反查真实成交，按时间升序、带上发起人', () async {
    final hub = LiveSwapHub.instance..dispose();
    hub.registerPool(_pool, coinDecimals: 9);
    hub.clientForTest = _txClient(txs: [
      
      _recentTx(events: [
        _recentEvent(ts: '2026-01-01T11:00:10Z', sender: '0xs1',
            atob: false, amountIn: '1000000000', amountOut: '100000000000'),
      ]),
      
      _recentTx(events: [
        _recentEvent(ts: '2026-01-01T11:00:02Z', sender: '0xs2',
            atob: true, amountIn: '50000000000', amountOut: '500000000'),
      ]),
    ]);

    final out = await hub.fetchRecent(_pool);
    expect(out, hasLength(2));
    // 升序：11:00:02 在前。
    expect(out.first.sender, '0xs2');
    expect(out.last.sender, '0xs1');
    // atob=true：币进 SUI 出（A=token, B=SUI）→ 卖。
    expect(out.first.isBuy, isFalse);
    expect(out.last.isBuy, isTrue);
    expect(out.first.price, closeTo(0.01, 1e-12));
    hub.dispose();
  });

  test('fetchRecent：一个事务只取一条该池子事件，别把 Cetus 的 partner 事件也当成交', () async {
    final hub = LiveSwapHub.instance..dispose();
    hub.registerPool(_pool, coinDecimals: 9);
    hub.clientForTest = _txClient(txs: [
      
      _recentTx(events: [
        _recentEvent(ts: '2026-01-01T11:00:10Z', sender: '0xs1',
            atob: false, amountIn: '1000000000', amountOut: '100000000000'),
        _recentEvent(ts: '2026-01-01T11:00:10Z', sender: '0xs1',
            atob: false, amountIn: '1000000000', amountOut: '100000000000'),
        _recentEvent(ts: '2026-01-01T11:00:10Z', sender: '0xs1',
            atob: false, amountIn: '999', amountOut: '999',
            repr: '0xcetuspkg::pool::PartnerEvent'),
      ]),
    ]);

    final out = await hub.fetchRecent(_pool);
    expect(out, hasLength(1), reason: '同一笔交易同一池子只算一笔成交');
    hub.dispose();
  });

  test('fetchRecent：limit 超过 50 必须钳制，主网分页上限就是 50', () async {
    final hub = LiveSwapHub.instance..dispose();
    hub.registerPool(_pool, coinDecimals: 9);
    final captured = <Object?>[];
    hub.clientForTest = MockClient((req) async {
      captured.add(jsonDecode(req.body)['variables']['n']);
      return http.Response(
        jsonEncode({'data': {'transactions': {'nodes': []}}}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await hub.fetchRecent(_pool, limit: 60);
    expect(captured.single, 50, reason: '主网实测 60 直接报 Page size is too large');
    hub.dispose();
  });

  test('fetchRecent：没登记精度的池子直接空手而归', () async {
    final hub = LiveSwapHub.instance..dispose();
    hub.clientForTest = _txClient(txs: []);
    final out = await hub.fetchRecent('0xunknown_pool');
    expect(out, isEmpty);
    hub.dispose();
  });
}

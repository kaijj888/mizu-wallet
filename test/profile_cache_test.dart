// 代币资料落盘缓存的回归。
//
// 用户问「没有缓存之类的？」—— 之前只有内存 Map，进程被杀就全丢，
// 于是每次点开代币都是「空白 → 转圈 → 慢慢长出来」。
// 这里锁住：写进去能原样读回来、过期不外露、允许显式取陈旧值。

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/cetus_pools.dart';
import 'package:mizu_wallet/core/coin_inspect.dart';
import 'package:mizu_wallet/core/profile_cache.dart';
import 'package:mizu_wallet/core/token_meta_service.dart';

const _coin = '0xabc::typus::TYPUS';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ProfileCache.clear();
  });

  test('写进去能原样读回来', () async {
    final snapshot = ProfileSnapshot(
      savedAt: DateTime(2026, 11, 14, 20, 8),
      meta: const TokenChainMeta(
        symbol: 'TYPUS',
        decimals: 9,
        iconUrl: 'https://example.com/t.png',
        name: 'Typus',
        description: 'Sui 上的期权协议',
      ),
      inspection: const CoinInspection(
        coinType: _coin,
        name: 'Typus',
        symbol: 'TYPUS',
        decimals: 9,
        supplyRaw: '1000000000000000',
        supplyState: CoinSupplyState.unknown,
        regulated: true,
        allowGlobalPause: false,
        metaObjectId: '0x70a51a7c2b6fae666fc',
      ),
      pools: [
        CetusPoolInfo(
          poolId: '0xa467d2dee561bca8e7b',
          coinType: _coin,
          reserveSui: 5763.12,
          reserveToken: 120000000,
          feeRate: 0.0025,
          liquidity: BigInt.from(99999),
          tickSpacing: 60,
        ),
      ],
    );

    await ProfileCache.write(_coin, snapshot);
    final back = await ProfileCache.read(_coin);

    expect(back, isNotNull);
    expect(back!.meta!.symbol, 'TYPUS');
    expect(back.meta!.description, 'Sui 上的期权协议');
    expect(back.inspection!.regulated, isTrue);
    expect(back.inspection!.supplyState, CoinSupplyState.unknown);
    expect(back.inspection!.metaObjectId, '0x70a51a7c2b6fae666fc');
    expect(back.pools.single.reserveSui, closeTo(5763.12, 1e-6));
    expect(back.pools.single.feeRate, closeTo(0.0025, 1e-9));
    expect(back.pools.single.liquidity, BigInt.from(99999));
  });

  test('超过 TTL 不再垫首屏，但显式要陈旧值仍能拿到', () async {
    final old = DateTime.now().subtract(ProfileCache.ttl + const Duration(hours: 1));
    await ProfileCache.write(
      _coin,
      ProfileSnapshot(savedAt: old, meta: const TokenChainMeta(symbol: 'TYPUS', decimals: 9, iconUrl: null, name: 'Typus', description: null)),
    );

    expect(await ProfileCache.read(_coin), isNull);
    expect(await ProfileCache.read(_coin, allowStale: true), isNotNull);
  });

  test('没缓存过的币返回 null，不抛异常', () async {
    expect(await ProfileCache.read('0xdead::beef::BEEF'), isNull);
  });
}

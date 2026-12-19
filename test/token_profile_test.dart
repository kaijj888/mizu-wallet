/// 代币资料的可信度规则。
///
/// 用户诉求是「币种要有官网、介绍、流动性」。链上只有
/// `CoinMetadata.description`，所以「官网」必须守两条：
/// 1. 只有**已核验**代币才用内置白名单 —— 否则假币冒用 `USDC` 会把用户
///    导去 Circle 官网，反而像真的；
/// 2. 项目方自己写在简介里的链接优先，但社交链接不算「官网」。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/onchain/market_snapshot.dart';
import 'package:mizu_wallet/core/token_meta_service.dart';
import 'package:mizu_wallet/core/token_profile.dart';

TokenChainMeta _meta({String symbol = 'SUI', String? description, int decimals = 9}) => TokenChainMeta(
      symbol: symbol,
      decimals: decimals,
      iconUrl: null,
      name: symbol,
      description: description,
    );

void main() {
  tearDown(() => DexMarkets.snapshot = null);

  group('官网来源', () {
    test('已核验代币走白名单', () {
      final profile = TokenProfiles.of('0x2::sui::SUI', meta: _meta(), verified: true);
      expect(profile.website, 'https://sui.io');
    });

    test('未核验代币不给白名单，避免假币借 symbol 冒充', () {
      final profile = TokenProfiles.of('0xfake::usdc::USDC', meta: _meta(symbol: 'USDC'), verified: false);
      expect(profile.website, isNull);
    });

    test('简介里的官网优先于白名单', () {
      final profile = TokenProfiles.of(
        '0x2::sui::SUI',
        meta: _meta(description: 'Official site: https://custom.example.org — built on Sui.'),
        verified: true,
      );
      expect(profile.website, 'https://custom.example.org');
    });

    test('社交链接不算官网', () {
      final profile = TokenProfiles.of(
        '0xfake::meme::MEME',
        meta: _meta(symbol: 'MEME', description: 'join us https://x.com/memecoin'),
        verified: false,
      );
      expect(profile.website, isNull);
    });

    test('没有任何来源时不编造', () {
      final profile = TokenProfiles.of('0xfake::meme::MEME', meta: _meta(symbol: 'MEME'), verified: false);
      expect(profile.website, isNull);
      expect(profile.description, isNull);
    });
  });

  group('供应量与流动性', () {
    test('supplyLabel 按精度折算并缩写成中文单位', () {
      final profile = TokenProfiles.of(
        '0x2::sui::SUI',
        meta: _meta(decimals: 9),
      );
      // 没有 DEX 快照时供应量为空（不猜）。
      expect(profile.supplyLabel, isNull);

      DexMarkets.snapshot = DexMarketSnapshot(
        source: 'test',
        fetchedAt: DateTime(2026, 11, 14),
        markets: [
          DexMarket(
            poolId: '0xpool',
            coinType: '0x2::sui::SUI',
            symbol: 'SUI',
            name: 'Sui',
            decimals: 9,
            suiDecimals: 9,
            supply: '10000000000000000000', // 10,000,000,000 * 10^9
            feeBps: 25,
            reserveSui: 1234567.8,
            priceSui: 1,
            priceChange: 0,
            volumeSui: 1,
            tradeCount: 1,
            activeAddresses: 1,
            windowStart: DateTime(2026, 11, 14, 10),
            windowEnd: DateTime(2026, 11, 14, 15),
            candles: const {},
            trades: const [],
          ),
        ],
      );
      final withMarket = TokenProfiles.of('0x2::sui::SUI', meta: _meta(decimals: 9));
      expect(withMarket.supplyLabel, '100.00 亿');
      expect(withMarket.liquiditySui, 1234567.8);
      expect(withMarket.feeBps, 25);
      expect(withMarket.poolId, '0xpool');

      // 类型比较忽略大小写：链上大小写写法不一致时不能漏。
      expect(TokenProfiles.marketOf('0x2::SUI::sui'), isNotNull);
    });

    test('compact 的中文单位分档', () {
      expect(TokenProfile.compact(123456789), '1.23 亿');
      expect(TokenProfile.compact(45678), '4.57 万');
      expect(TokenProfile.compact(1234), '1234');
      expect(TokenProfile.compact(12.345), '12.35');
      expect(TokenProfile.compact(0.0012), '0.0012');
    });
  });
}

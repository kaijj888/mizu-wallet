/// 详情页「买入 / 卖出」必须真的把人送到兑换页，并且带上正确的交易对。
///
/// 这条链路之前是断的：DEX 快照模式下底部只有一行「只读行情」，用户点了
/// 什么也不会发生。现在改成跳兑换页（真实 Cetus PTB），这里守住三件事：
/// 1. 两个按钮都在（不是只读条）；
/// 2. 点「买入」进来是 SUI → 该币，点「卖出」是反过来的；
/// 3. 交易对与池子 id 都传过去了。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_models.dart';
import 'package:mizu_wallet/core/models.dart'
    show CoinMetadataCache, suiCoinType;
import 'package:mizu_wallet/core/onchain/dex_market_repository.dart';
import 'package:mizu_wallet/core/onchain/market_snapshot.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pool = '0xpool_lofi';
const _coinType = '0xf22d::LOFI::LOFI';

DexMarketSnapshot _snapshot() => DexMarketSnapshot(
      source: 'test',
      fetchedAt: DateTime(2026, 11, 14, 3),
      markets: [
        DexMarket(
          poolId: _pool,
          coinType: _coinType,
          symbol: 'LOFI',
          name: 'LOFI',
          decimals: 9,
          suiDecimals: 9,
          supply: '1000000000000000000',
          feeBps: 25,
          reserveSui: 22000,
          priceSui: 0.0096,
          priceChange: 12.5,
          volumeSui: 6000,
          tradeCount: 234,
          activeAddresses: 49,
          windowStart: DateTime(2026, 11, 13, 14),
          windowEnd: DateTime(2026, 11, 13, 19),
          candles: const {},
          trades: const [],
        ),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DexMarkets.snapshot = _snapshot();
    // 详情页跳转前会补链上 decimals；测试里先写进缓存，避免真发请求。
    CoinMetadataCache.put(_coinType, 9);
  });

  tearDown(() {
    DexMarkets.snapshot = null;
  });

  Future<LaunchCoin> pumpDetail(WidgetTester tester) async {
    final repo = DexMarketRepository(_snapshot());
    final coins = await repo.fetchCoins(network: 'mainnet');
    expect(coins, hasLength(1));

    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: LaunchDetailScreen(
        controller: WalletController(),
        coin: coins.first,
        repository: repo,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    return coins.first;
  }

  testWidgets('DEX 详情页底部是真按钮，不是只读条', (tester) async {
    await pumpDetail(tester);
    expect(find.text('买入'), findsWidgets);
    expect(find.text('卖出'), findsWidgets);
    // 旧文案「只读行情 · 不可下单」不该再出现。
    expect(find.textContaining('不可下单'), findsNothing);
  });

  testWidgets('点「买入」进兑换页，交易对是 SUI → 该币', (tester) async {
    await pumpDetail(tester);
    await tester.tap(find.text('买入').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(SwapScreen), findsOneWidget);
    final screen = tester.widget<SwapScreen>(find.byType(SwapScreen));
    expect(screen.initialFromType, suiCoinType);
    expect(screen.initialToType, _coinType);
    // 池子要钉死：同一交易对在 Cetus 上有多个费率档，走错池子价格对不上。
    expect(screen.preferredPoolId, _pool);
  });

  testWidgets('点「卖出」进兑换页，交易对反过来', (tester) async {
    await pumpDetail(tester);
    await tester.tap(find.text('卖出').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(SwapScreen), findsOneWidget);
    final screen = tester.widget<SwapScreen>(find.byType(SwapScreen));
    expect(screen.initialFromType, _coinType);
    expect(screen.initialToType, suiCoinType);
  });
}

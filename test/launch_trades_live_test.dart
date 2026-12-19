/// 「成交」分区的数据来源回归：
///
/// - 实时/回填成交优先显示，标注「链上实时 · 最近 N 笔」；
/// - 实时拿不到时退回打包快照，并如实标注「打包快照」，不许装成实时。
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_prefs.dart';
import 'package:mizu_wallet/core/onchain/dex_market_repository.dart';
import 'package:mizu_wallet/core/onchain/live_swap_feed.dart';
import 'package:mizu_wallet/core/onchain/market_snapshot.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pool = '0xtest_pool_000000000000000000000000000000000000000000000000000000000001';

DexMarket _market() => DexMarket(
      poolId: _pool,
      coinType: '0xabc::meme::MEME',
      symbol: 'MEME',
      name: 'MEME',
      decimals: 9,
      suiDecimals: 9,
      supply: '1000000000000000000',
      feeBps: 25,
      reserveSui: 1000,
      priceSui: 0.01,
      priceChange: 0,
      volumeSui: 10,
      tradeCount: 7,
      activeAddresses: 3,
      windowStart: DateTime(2026, 1, 1, 10),
      windowEnd: DateTime(2026, 1, 1, 11),
      candles: const {},
      trades: const [],
    );

Map<String, dynamic> _tx(String ts, String sender, {bool atob = false}) => {
      'digest': 'tx_$ts',
      'effects': {
        'events': {
          'nodes': [
            {
              'timestamp': ts,
              'sender': {'address': sender},
              'contents': {
                'type': {'repr': '0xcetus::pool::SwapEvent'},
                'json': {
                  'pool': _pool,
                  'atob': atob,
                  'amount_in': atob ? '2000000000' : '1000000000',
                  'amount_out': atob ? '20000000' : '100000000000',
                  // sqrt=2^64 → price_raw = 1；两边 9 位 → price = 1 SUI/token
                  'after_sqrt_price': (BigInt.one << 64).toString(),
                },
              },
            },
          ],
        },
      },
    };

Future<void> pumpTrades(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: page,
  ));
  await tester.pump();
  // 切到「成交」二级分区（默认在图表页，子栏可能滑出视口）。
  final tab = find.text('交易活动', skipOffstage: false).first;
  await tester.ensureVisible(tab);
  await tester.tap(tab);
  await tester.pump(const Duration(milliseconds: 300));
  // 回填是异步的：留几帧让 fetchRecent 的 Future 落地并触发重建。
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LaunchpadConfig.instance.configureForTest();
    LaunchpadPrefs.instance.configureForTest(
      quickAmounts: LaunchpadPrefs.defaultQuickAmounts,
      slippageBps: 500,
    );
    LiveSwapHub.instance.dispose();
  });

  tearDown(() {
    LiveSwapHub.instance.dispose();
  });

  testWidgets('链上回填成功：成交列表显示实时标注，不再只有快照那几条',
      (tester) async {
    DexMarkets.snapshot = DexMarketSnapshot(
      source: 'test',
      fetchedAt: DateTime(2026, 1, 1, 11),
      markets: [_market()],
    );
    addTearDown(() => DexMarkets.snapshot = null);

    LiveSwapHub.instance.registerPool(_pool, coinDecimals: 9);
    LiveSwapHub.instance.clientForTest = MockClient((req) async {
      final vars = jsonDecode(req.body)['variables'];
      expect(vars['pool'], _pool);
      return http.Response(
        jsonEncode({
          'data': {
            'transactions': {
              'nodes': [
                _tx('2026-01-01T12:00:10Z',
                    '0xaaaabbbbccccdddd0000000000000000000000000000000000000000000seller',
                    atob: true),
                _tx('2026-01-01T12:00:30Z', '0xbuyer'),
              ],
            },
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final coin = await DexMarketRepository(DexMarkets.snapshot!).fetchCoins();
    expect(coin, isNotEmpty);

    await pumpTrades(
      tester,
      LaunchDetailScreen(controller: WalletController(), coin: coin.first),
    );

    expect(find.text('链上实时 · 最近 2 笔成交', skipOffstage: false), findsOneWidget,
        reason: '回填到的真实成交要如实标注');
    expect(find.textContaining('aaaabbbbcccc', skipOffstage: false), findsNothing,
        reason: '地址显示短格式，不整串贴出来');
  });

  testWidgets('实时不可用：退回快照成交，标注「打包快照」而不是装实时',
      (tester) async {
    final demo = kDemoLaunchCoins;
    expect(demo, isNotEmpty);
    // demo 币本身带 trades（见 launchpad_demo_data），打开后应看到快照标注。
    await pumpTrades(
      tester,
      LaunchDetailScreen(controller: WalletController(), coin: demo.first),
    );
    final note = find.text('打包快照 · 实时数据不可用时显示');
    expect(note, findsOneWidget);
    // 退回快照时必须真的把快照成交行显示出来（不能只挂标注没有行）。
    expect(find.textContaining('买入 ·', skipOffstage: false), findsWidgets,
        reason: 'demo 币自带快照成交，退回时要显示');
  });
}

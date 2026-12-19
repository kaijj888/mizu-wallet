// 「打狗详情页 · 图表」出图：真网回填成交并入 K 线后，截简易曲线图。
//
//   flutter test tool/preview/launch_trades_preview.dart --update-goldens
// 产物：tool/preview/out/launch_trades.png
//
// 数据全部来自主网： markets.json 是打包快照（历史 K 线），
// 最近成交由 transactions(affectedObject) 反查 SwapEvent 得到。

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/core/launchpad_models.dart';
import 'package:mizu_wallet/core/onchain/dex_market_repository.dart';
import 'package:mizu_wallet/core/onchain/live_swap_feed.dart';
import 'package:mizu_wallet/core/onchain/market_snapshot.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    loader.addFont(Future.value(
        ByteData.sublistView(Uint8List.fromList(await f.readAsBytes()))));
    any = true;
  }
  if (any) await loader.load();
}

void main() {
  setUpAll(() async {
    // testWidgets 默认把 HTTP 打回 400；探针要真网，必须解绑。
    HttpOverrides.global = null;
    const noto = ['/tmp/mizu_fonts/NotoSansSC-Regular.otf', '/tmp/mizu_fonts/NotoSansSC-Bold.otf'];
    await _loadFont('Noto Sans SC', noto);
    await _loadFont('Noto Sans CJK SC', noto);
    await _loadFont('Roboto', noto);
    await _loadFont('MaterialIcons', const [
      '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });

  testWidgets('详情页·图表：真网成交并入简易曲线', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final snap = await tester.runAsync(() => DexMarketSnapshot.load());
    if (snap == null) fail('快照加载失败');
    DexMarkets.snapshot = snap;
    addTearDown(() => DexMarkets.snapshot = null);

    final coins = await tester
            .runAsync(() => DexMarketRepository(snap).fetchCoins()) ??
        <LaunchCoin>[];
    final coin = coins.firstWhere((c) => c.isDexPool && c.poolId != null);

    // 真网先拉一次最近成交（runAsync 之外 test binding 会把 HTTP 打回 400），
    // 再用 MockClient 把这批**真实数据**喂给页面 —— golden 里就是真链上成交。
    final poolId = coin.poolId!;
    LiveSwapHub.instance.registerPool(poolId, coinDecimals: coin.decimals);
    final real = await tester.runAsync(
            () => LiveSwapHub.instance.fetchRecent(poolId, limit: 50)) ??
        <LiveSwap>[];
    // ignore: avoid_print
    print('REAL_TRADES=${real.length}');

    LiveSwapHub.instance.clientForTest = MockClient((req) async {
      final q64 = BigInt.one << 64;
      String sqrtFor(double price) =>
          ((q64.toDouble() * math.sqrt(price)).round()).toString();
      return http.Response(
        jsonEncode({
          'data': {
            'transactions': {
              'nodes': [
                for (final s in real)
                  {
                    'digest': 'real_${s.time.millisecondsSinceEpoch}',
                    'effects': {
                      'events': {
                        'nodes': [
                          {
                            'timestamp': s.time.toUtc().toIso8601String(),
                            'sender': {'address': s.sender ?? ''},
                            'contents': {
                              'type': {'repr': '0xcetus::pool::SwapEvent'},
                              'json': {
                                'pool': poolId,
                                'atob': !s.isBuy,
                                'amount_in': (!s.isBuy
                                        ? (s.tokens * 1e9).round()
                                        : (s.sui * 1e9).round())
                                    .toString(),
                                'amount_out': (!s.isBuy
                                        ? (s.sui * 1e9).round()
                                        : (s.tokens * 1e9).round())
                                    .toString(),
                                'after_sqrt_price': sqrtFor(s.price),
                              },
                            },
                          },
                        ],
                      },
                    },
                  },
              ],
            },
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: LaunchDetailScreen(
        controller: WalletController(),
        coin: coin,
      ),
    ));
    await tester.pump();

    // 切到「交易活动」分区，等首屏回填落地（真网 ~2s）。
    await tester.tap(find.text('交易活动', skipOffstage: false).first, warnIfMissed: false);
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(seconds: 4));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await expectLater(
        find.byType(Scaffold), matchesGoldenFile('out/launch_chart.png'));
    // 收尾：hub 的轮询 Timer 不主动停会让 testWidgets 报 pending timer。
    LiveSwapHub.instance.stop();
    await tester.pump(const Duration(milliseconds: 50));
  });
}

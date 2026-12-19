// 「市场深度」多池子出图：合计 + 展开明细。
//
//   flutter test tool/preview/market_pools_preview.dart --update-goldens
// 产物：tool/preview/out/market_pools.png
//
// 数据取自 2026-11-14 对主网 CETUS 的真实读数（13 个池子，其中 9 个已干涸）。

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/core/cetus_pools.dart';
import 'package:mizu_wallet/core/token_profile.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/token_info_cards.dart';

const _coin = '0x06864a6f921804860930db6ddbe2e16acdf8504495ea7481637a1c8b9a8fe54b::cetus::CETUS';

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(await f.readAsBytes()))));
    any = true;
  }
  if (any) await loader.load();
}

CetusPoolInfo _pool(String id, double sui, double fee, {String liq = '1000', double token = 1e9}) => CetusPoolInfo(
      poolId: id,
      coinType: _coin,
      reserveSui: sui,
      reserveToken: token,
      feeRate: fee,
      liquidity: BigInt.parse(liq),
    );

void main() {
  setUpAll(() async {
    const noto = ['/tmp/mizu_fonts/NotoSansSC-Regular.otf', '/tmp/mizu_fonts/NotoSansSC-Bold.otf'];
    await _loadFont('Noto Sans SC', noto);
    await _loadFont('Noto Sans CJK SC', noto);
    await _loadFont('Roboto', noto);
    await _loadFont('MizuSubscript', const ['assets/fonts/MizuSubscript.ttf']);
    await _loadFont('monospace', const ['/tmp/mizu_fonts/NotoSansSC-Regular.otf']);
    await _loadFont('MaterialIcons', const [
      '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });

  testWidgets('市场深度：合计 + 展开', (tester) async {
    tester.view.physicalSize = const Size(1080, 2680);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final pools = [
      _pool('0x2e041f3fd93646dcc877f783c1f2b7fa62d30271bdef1f21ef002cebf857bded', 342393, 0.0025, liq: '9000000'),
      _pool('0xcf0766fa1b2f871bbaed5cf2f381a99f2a8c48db27df7d3c3f633dd54970dee2', 40.1, 0.0010, liq: '300000'),
      _pool('0xfb824e79b517c8e453c83a9c90d899ad9920851e894ae8a180d010ccc47a48d7', 33.7, 0.0015, liq: '200000'),
      _pool('0x1b1740b7d370cd19e4c2292a430ef805c300b6d83c4ed1cfc347505857dfcd30', 29.1, 0.0080, liq: '150000'),
      _pool('0xa9dec70926b90ec281adb5cabd2da629f6bab4133de4bafa91830d7759b0b010', 10.2, 0.0400, liq: '90000'),
      _pool('0xdead000000000000000000000000000000000000000000000000000000000000', 0, 0.0020, liq: '0'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: () {
          final base = AppTheme.dark();
          return base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: 'Noto Sans SC'),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(textStyle: const TextStyle(fontFamily: 'Noto Sans SC')),
            ),
          );
        }(),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TokenMarketCard(
                  profile: const TokenProfile(
                    liquiditySui: 342393,
                    feeBps: 25,
                    poolId: '0x2e041f3fd93646dcc877f783c1f2b7fa62d30271bdef1f21ef002cebf857bded',
                    volumeSui: 1284000,
                    tradeCount: 3821,
                    activeAddresses: 274,
                    windowLabel: '24h',
                  ),
                  pools: pools,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.textContaining('展开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await expectLater(find.byType(Scaffold), matchesGoldenFile('out/market_pools.png'));
  });
}

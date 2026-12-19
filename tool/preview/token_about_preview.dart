// 代币资料区出图：关于 / 链上安全 / 市场深度 / 风险提示。
//
// 只渲染展示组件，不碰余额、行情、交易那几条网络链路 ——
// 组件是纯输入输出，所以截图不依赖任何节点。
//
// 用法：
//   flutter test tool/preview/token_about_preview.dart --update-goldens
// 产物：tool/preview/out/token_about.png

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/coin_inspect.dart';
import 'package:mizu_wallet/core/onchain/market_snapshot.dart';
import 'package:mizu_wallet/core/token_meta_service.dart';
import 'package:mizu_wallet/core/token_profile.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/common.dart';
import 'package:mizu_wallet/widgets/token_info_cards.dart';

const _cetus = '0x06864a6f921804860930db6ddbe2e16acdf8504495ea7481637a1c8b9a8fe54b::cetus::CETUS';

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

void main() {
  setUpAll(() async {
    await _loadFont('NotoSC', const [
      '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
      '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
    ]);
    await _loadFont('MizuSubscript', const ['assets/fonts/MizuSubscript.ttf']);
    await _loadFont('monospace', const ['/tmp/mizu_fonts/NotoSansSC-Regular.otf']);
    await _loadFont('MaterialIcons', const [
      '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });

  testWidgets('token about', (tester) async {
    final now = DateTime(2026, 11, 14, 17, 20);
    DexMarkets.snapshot = DexMarketSnapshot(
      source: 'cetus',
      fetchedAt: now,
      markets: [
        DexMarket(
          poolId: '0x2e041f3fd93646dcc877f783c1f2b7fa62d30271bdef1f21ef002cebf857bded',
          coinType: _cetus,
          symbol: 'CETUS',
          name: 'Cetus Token',
          decimals: 9,
          suiDecimals: 9,
          supply: '1000000000000000000',
          feeBps: 25,
          reserveSui: 343869.0,
          priceSui: 0.0412,
          priceChange: 3.42,
          volumeSui: 26841.0,
          tradeCount: 1287,
          activeAddresses: 214,
          windowStart: now.subtract(const Duration(hours: 5)),
          windowEnd: now,
          candles: const {},
          trades: const [],
        ),
      ],
    );

    final profile = TokenProfiles.of(
      _cetus,
      meta: const TokenChainMeta(
        symbol: 'CETUS',
        decimals: 9,
        iconUrl: null,
        name: 'Cetus Token',
        description: 'CETUS is the native token of Cetus Protocol.',
      ),
      verified: true,
    );

    const inspection = CoinInspection(
      coinType: _cetus,
      name: 'Cetus Token',
      symbol: 'CETUS',
      decimals: 9,
      description: 'CETUS is the native token of Cetus Protocol.',
      supplyRaw: '1000000000000000000',
      supplyState: CoinSupplyState.fixed,
      regulated: false,
      allowGlobalPause: false,
      metaObjectId: '0x054fc3e4593d6b188d7cc77fb110ce12f500d52fa74263d47a5796056728487d',
      metaUpdatedBy: '0x4d6bbe6158c283e7d6be251bfc276b6ff7172bd81a784ce126776ec5336a03e6',
    );

    final base = AppTheme.dark();
    final theme = base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSC', fontFamilyFallback: const ['NotoSC']),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'NotoSC', fontFamilyFallback: const ['NotoSC']),
      // 按钮文字走 ButtonStyle，不继承 DefaultTextStyle，得单独补一次。
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: (base.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontFamily: 'NotoSC', fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );

    await tester.binding.setSurfaceSize(const Size(390, 1120));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: AppBackground(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(AppSpace.page, 16, AppSpace.page, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TokenAboutCard(
                    coinType: _cetus,
                    symbol: 'CETUS',
                    profile: profile,
                    displayName: 'Cetus Token',
                    onOpenUrl: (_) {},
                  ),
                  TokenChainCard(inspection: inspection, symbol: 'CETUS', holdingAmount: 245),
                  TokenMarketCard(profile: profile),
                  TokenRiskCard(verified: true, inspection: inspection, reserveSui: 343869),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    await expectLater(find.byType(Scaffold), matchesGoldenFile('out/token_about.png'));
  });
}

/// 预览工具：把打狗 K 线组件离屏渲染成 PNG，用于人眼检查视觉效果。
///
/// 不在 test/ 下，默认的 `flutter test` 不会跑它，避免视觉微调把 CI 变红。
///
/// 运行：flutter test test/_chart_preview_test.dart --update-goldens
/// 产物：tool/preview/out/*.png
library;

// 预览脚本不在 test/ 目录，analyzer 不认它是在测试里用 mock。
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/launch_candlestick.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _loadFonts() async {
  const candidates = {
    'Roboto': [
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
    ],
    'CJK': [
      '/usr/share/fonts/opentype/noto/NotoSerifCJK-Bold.ttc',
    ],
  };
  for (final entry in candidates.entries) {
    final loader = FontLoader(entry.key);
    var any = false;
    for (final path in entry.value) {
      final file = File(path);
      if (!file.existsSync()) continue;
      loader.addFont(Future.value(
          ByteData.view(Uint8List.fromList(file.readAsBytesSync()).buffer)));
      any = true;
    }
    if (any) {
      try {
        await loader.load();
      } catch (_) {
        // ttc 不支持时忽略，只用西文字体。
      }
    }
  }
}

Widget _wrap(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        backgroundColor: const Color(0xFF0B0D10),
        body: Padding(padding: const EdgeInsets.all(10), child: child),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('chart preview', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 760));
    final coin = kDemoLaunchCoins.first;

    await tester.pumpWidget(_wrap(LaunchCandlestickChart(
      candlesByRange: coin.candles,
      height: 300,
    )));
    await tester.pumpAndSettle();
    await expectLater(find.byType(LaunchCandlestickChart),
        matchesGoldenFile('out/chart_default.png'));

    // 打开 VOL 副图
    await tester.tap(find.text('VOL'));
    await tester.pumpAndSettle();
    await expectLater(find.byType(LaunchCandlestickChart),
        matchesGoldenFile('out/chart_vol.png'));

    // MA + BOLL
    await tester.tap(find.text('MA'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BOLL'));
    await tester.pumpAndSettle();
    await expectLater(find.byType(LaunchCandlestickChart),
        matchesGoldenFile('out/chart_ma_boll.png'));

    // MACD 副图
    await tester.tap(find.text('MACD'));
    await tester.pumpAndSettle();
    await expectLater(find.byType(LaunchCandlestickChart),
        matchesGoldenFile('out/chart_macd.png'));

    // 线图模式
    await tester.tap(find.text('折线'));
    await tester.pumpAndSettle();
    await expectLater(find.byType(LaunchCandlestickChart),
        matchesGoldenFile('out/chart_line.png'));
  });
}

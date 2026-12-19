/// 预览工具：把 K 线的四种手势状态离屏渲染成 PNG，用于人眼检查。
///
/// 不在 test/ 下，默认 `flutter test` 不会跑它。
/// 运行：flutter test tool/preview/chart_gesture_preview.dart --update-goldens
/// 产物：tool/preview/out/chart_v3_*.png
library;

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
    // 主题的 fontFamilyFallback 里写的是这几个名字，注册成别的名字等于没注册。
    'Noto Sans CJK SC': ['/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc'],
    'Roboto': [
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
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
        // ttc 解析失败时忽略，只用西文字体。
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

  testWidgets('chart gesture preview', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 580));
    final coin = kDemoLaunchCoins.first;

    await tester.pumpWidget(_wrap(LaunchCandlestickChart(
      candlesByRange: coin.candles,
      height: 300,
    )));
    await tester.pumpAndSettle();
    await expectLater(find.byType(LaunchCandlestickChart),
        matchesGoldenFile('out/chart_v3_default.png'));

    // 长按读数 + 十字光标
    final chart = find.byType(LaunchCandlestickChart);
    final box = tester.getRect(chart);
    final probe = Offset(box.left + box.width * 0.42, box.top + box.height * 0.62);
    final press = await tester.startGesture(probe);
    await tester.pump(const Duration(milliseconds: 600));
    await press.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 32));
    await expectLater(chart, matchesGoldenFile('out/chart_v3_crosshair.png'));
    await press.up();
    await tester.pumpAndSettle();

    // 捏合放大（两指拉开 = 可见根数变少）
    final center = Offset(box.left + box.width * 0.5, box.top + box.height * 0.6);
    final g1 = await tester.startGesture(center - const Offset(40, 0), pointer: 11);
    final g2 = await tester.startGesture(center + const Offset(40, 0), pointer: 12);
    await tester.pump(const Duration(milliseconds: 16));
    await g1.moveBy(const Offset(-70, 0));
    await g2.moveBy(const Offset(70, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await g1.up();
    await g2.up();
    await tester.pumpAndSettle();
    await expectLater(chart, matchesGoldenFile('out/chart_v3_zoomed.png'));

    // 单指右拖 = 看更早的数据
    await tester.drag(chart, const Offset(240, 0));
    await tester.pumpAndSettle();
    await expectLater(chart, matchesGoldenFile('out/chart_v3_panned.png'));
  });
}

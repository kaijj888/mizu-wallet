/// 预览工具：把 Tab 切换与底栏滑块离屏渲染成 PNG，用于人眼检查动效。
///
/// 不在 test/ 下，默认的 `flutter test` 不会跑它。
///
/// 运行：flutter test tool/preview/motion_preview.dart --update-goldens
/// 产物：tool/preview/out/motion_*.png
library;

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/floating_nav.dart';
import 'package:mizu_wallet/widgets/tab_stage.dart';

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
      loader.addFont(Future.value(ByteData.view(Uint8List.fromList(file.readAsBytesSync()).buffer)));
      any = true;
    }
    if (any) {
      try {
        await loader.load();
      } catch (_) {
        // ttc 不支持时忽略。
      }
    }
  }
}

Widget _wrap(Widget child, {Brightness brightness = Brightness.dark}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
  locale: const Locale('zh'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: child,
);

/// 一屏假页面：配色和层级贴近真实首页，用来判断淡入 / 位移是否看得出来。
Widget _fakePage(String title, String subtitle, Color accent) => Container(
  color: const Color(0xFF0B0D10),
  padding: const EdgeInsets.fromLTRB(20, 64, 20, 0),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: Colors.white)),
      const SizedBox(height: 6),
      Text(subtitle, style: const TextStyle(fontSize: 12, color: Color(0xFF8A94A6))),
      const SizedBox(height: 24),
      Container(
        height: 150,
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [accent, accent.withValues(alpha: 0.35)]),
          borderRadius: BorderRadius.circular(22),
        ),
        child: const Center(
          child: Text('总资产', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
        ),
      ),
      const SizedBox(height: 14),
      for (var i = 0; i < 4; i++) ...[
        Container(
          height: 62,
          decoration: BoxDecoration(
            color: const Color(0xFF12151B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF242A34)),
          ),
        ),
        const SizedBox(height: 10),
      ],
    ],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadFonts();
  });

  testWidgets('tab switch frames', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 780));

    final notifier = ValueNotifier<int>(0);
    addTearDown(notifier.dispose);

    await tester.pumpWidget(
      _wrap(
        ValueListenableBuilder<int>(
          valueListenable: notifier,
          builder: (_, i, _) => Scaffold(
            body: TabStage(
              index: i,
              children: [
                _fakePage('钱包', 'mizu.sui', const Color(0xFF4DA2FF)),
                _fakePage('兑换', 'Swap', const Color(0xFF4FE3C1)),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(find.byType(Scaffold), matchesGoldenFile('out/motion_tab_000.png'));

    notifier.value = 1;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    await expectLater(find.byType(Scaffold), matchesGoldenFile('out/motion_tab_045.png'));

    await tester.pump(const Duration(milliseconds: 75));
    await expectLater(find.byType(Scaffold), matchesGoldenFile('out/motion_tab_120.png'));

    await tester.pump(const Duration(milliseconds: 100));
    await expectLater(find.byType(Scaffold), matchesGoldenFile('out/motion_tab_220.png'));

    await tester.pump(const Duration(milliseconds: 200));
    await expectLater(find.byType(Scaffold), matchesGoldenFile('out/motion_tab_done.png'));
  });

  testWidgets('page push frames', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 780));

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      _wrap(
        Navigator(
          key: navKey,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => _fakePage('钱包', 'mizu.sui', const Color(0xFF4DA2FF)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    navKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => _fakePage('发送', 'Send', const Color(0xFF8B7CFF)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    await expectLater(find.byKey(navKey), matchesGoldenFile('out/motion_push_090.png'));

    await tester.pump(const Duration(milliseconds: 110));
    await expectLater(find.byKey(navKey), matchesGoldenFile('out/motion_push_200.png'));

    await tester.pumpAndSettle();
    await expectLater(find.byKey(navKey), matchesGoldenFile('out/motion_push_done.png'));
  });

  testWidgets('nav slider positions', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 140));

    for (final index in [0, 2, 4]) {
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            backgroundColor: const Color(0xFF0B0D10),
            body: Align(
              alignment: Alignment.bottomCenter,
              child: FloatingNav(index: index, onChanged: (_) {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(find.byType(FloatingNav), matchesGoldenFile('out/motion_nav_$index.png'));
    }
  });
}

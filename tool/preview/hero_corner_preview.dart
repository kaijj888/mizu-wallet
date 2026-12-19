/// 预览工具：复现首页 hero 卡片右上角的「直角光斑」。
///
/// 结构完全照抄 `wallet_screen.dart::_hero()`：
/// 圆角 Container + Stack + `right: -60 / top: -80` 的 230×230 径向光晕。
/// 差别只在 `clipBehavior` —— before 不裁，after 裁到圆角。
///
/// 运行：flutter test tool/preview/hero_corner_preview.dart --update-goldens
/// 产物：tool/preview/out/hero_corner_{before,after}.png
library;

// 预览脚本不在 test/ 目录，默认 `flutter test` 不会跑它。
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const double _radius = 28;

Widget _card({required bool clipped}) => Container(
      margin: const EdgeInsets.all(16),
      height: 420,
      // 与 _hero() 同一处：不裁剪时，负偏移的光晕方盒会在圆角外露出直角。
      clipBehavior: clipped ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF17293F), Color(0xFF0B1A2B), Color(0xFF0D1E31)],
        ),
        borderRadius: BorderRadius.circular(_radius),
        border: Border.all(color: const Color(0xFF243A55)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x241C4B8A),
            blurRadius: 26,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -60,
            top: -80,
            child: Container(
              width: 230,
              height: 230,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [Color(0x334DA2FF), Colors.transparent],
                ),
              ),
            ),
          ),
        ],
      ),
    );

Widget _page({required bool clipped}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Center(child: _card(clipped: clipped)),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('hero corner before', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 520));
    await tester.pumpWidget(_page(clipped: false));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('out/hero_corner_before.png'),
    );
  });

  testWidgets('hero corner after', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 520));
    await tester.pumpWidget(_page(clipped: true));
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('out/hero_corner_after.png'),
    );
  });
}

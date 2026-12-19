// 离屏渲染 LiquidTabs 的拖动 / 吸附过程，用来肉眼确认「跟手」和「回弹」。
//
// 放在 tool/preview 而不是 test/：这里只出图，不做断言，
// 混进 test/ 会被全量测试跑到，白白多几百毫秒。
//
// 用法：
//   flutter test tool/preview/liquid_tabs_preview.dart --update-goldens
// 出图在 tool/preview/out/liquid_*.png
library;

// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/liquid_tabs.dart';

void main() {
  testWidgets('liquid tabs frames', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 200));

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        home: Scaffold(
          backgroundColor: const Color(0xFF0B0D10),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: const _Host(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/liquid_0.png'));

    // 点击第 2 段：看 60 / 120 / 200ms 的中间态。
    final center = tester.getCenter(find.byType(LiquidTabs<int>));
    await tester.tapAt(Offset(center.dx + 80, center.dy));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/liquid_060.png'));

    await tester.pump(const Duration(milliseconds: 60));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/liquid_120.png'));

    await tester.pump(const Duration(milliseconds: 80));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/liquid_200.png'));

    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/liquid_1.png'));

    // 手指拖动：从右段往左拉，停在两段之间，检查滑块是否真的跟手。
    final box = tester.getRect(find.byType(LiquidTabs<int>));
    final gesture = await tester.startGesture(Offset(box.left + box.width * 0.75, box.center.dy));
    await tester.pump();
    await gesture.moveBy(const Offset(-90, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/liquid_drag.png'));

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 90));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/liquid_release_090.png'));

    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/liquid_release_done.png'));
  });
}

class _Host extends StatefulWidget {
  const _Host();

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  int value = 0;

  @override
  Widget build(BuildContext context) => LiquidTabs<int>(
    value: value,
    height: 42,
    onChanged: (v) => setState(() => value = v),
    tabs: const [
      LiquidTab(value: 0, label: '代币', icon: Icons.token_rounded, badge: '21'),
      LiquidTab(value: 1, label: 'NFT', icon: Icons.grid_view_rounded, badge: '0'),
    ],
  );
}

// 量转场的「位移 - 时间」曲线：每 10ms 记录一次新页左边缘。
//
// 手感问题（「啪一下冲进来然后停住」）只能靠这条曲线判断，
// 截图看帧只能看出「到没到位」。
//
// 用法：flutter test tool/perf/transition_probe.dart
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/theme/page_transitions.dart';

class _P extends StatelessWidget {
  const _P();

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.expand());
}

void main() {
  testWidgets('PROBE 位移曲线', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: AppTheme.dark(),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

    final sw = Stopwatch()..start();
    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const _P()));
    await tester.pump(); // 提交导航
    await tester.pump(); // 转场首帧（零时长，不推进动画时钟）

    final w = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    var elapsed = 0;
    for (var i = 0; i <= 32; i++) {
      final r = tester.getRect(find.byType(_P));
      final progress = 1 - (r.left / w);
      // ignore: avoid_print
      print('PROBE t=${elapsed}ms left=${r.left.toStringAsFixed(1)} '
          'progress=${(progress * 100).toStringAsFixed(1)}%');
      await tester.pump(const Duration(milliseconds: 10));
      elapsed += 10;
    }
    sw.stop();
    await tester.pumpAndSettle();

    // 顺便确认实际生效的时长是不是 builder 里声明的那个。
    // ignore: avoid_print
    print('PROBE duration=${const MizuPageTransitionsBuilder().transitionDuration.inMilliseconds}ms');
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/theme/page_transitions.dart';
import 'package:mizu_wallet/widgets/motion.dart';
import 'package:mizu_wallet/widgets/tab_stage.dart';

/// 动效层的行为约束。
///
/// 这些断言不是为了「证明好看」，而是防止后来的人把曲线换回 `easeOutCubic`
/// 或把 `TabStage` 换回 `IndexedStack` —— 那两种改动都能编译通过、都不报错，
/// 但会让整套动效悄悄退化成「硬切」。
void main() {
  group('曲线确实有回弹', () {
    /// 采样整条曲线，取最大值。over 1 就是 overshoot。
    double peak(Curve curve) {
      var m = 0.0;
      for (var i = 0; i <= 200; i++) {
        final v = curve.transform(i / 200);
        if (v > m) m = v;
      }
      return m;
    }

    test('进入曲线把位移摊在整个时长里，不会前 90ms 就冲到位', () {
      // 这是本组最关键的断言。曲线一旦换回「前段极快」的形状
      // （比如 easeOutBack），340ms 的切换里肉眼只看到头 90ms 动了一下，
      // 剩下 250ms 几乎静止 —— 读起来就是「瞬间到位」。
      expect(AppMotionCurves.enter.transform(0.25), lessThan(0.5), reason: '前四分之一时间不该走完一半位移');
      expect(AppMotionCurves.enter.transform(0.5), inInclusiveRange(0.6, 0.92), reason: '中段应该已经走过大半，但不能已经停住');
      expect(AppMotionCurves.enter.transform(0.75), lessThan(1.0), reason: '后半段还得有东西在动');
    });

    test('强回弹曲线有肉眼可见的过冲（> 6%）', () {
      // 按压缩放 0.96 → 1 只有 4% 的幅度，过冲必须够大才看得出来。
      expect(peak(AppMotionCurves.bouncy), greaterThan(1.06));
      expect(peak(AppMotionCurves.bouncy), lessThan(1.2), reason: '过冲太大像抽搐');
    });

    test('所有曲线在 0 / 1 端点收敛，否则页面会停在偏移位置', () {
      for (final curve in [
        AppMotionCurves.enter,
        AppMotionCurves.exit,
        AppMotionCurves.bouncy,
        AppMotionCurves.settle,
        AppMotion.spring,
        AppMotion.bouncy,
      ]) {
        expect(curve.transform(0), closeTo(0, 1e-9));
        expect(curve.transform(1), closeTo(1, 1e-9));
      }
    });
  });

  group('页面转场', () {
    testWidgets('push 过程中新页只做水平位移，全程不缩放', (tester) async {
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          theme: AppTheme.dark(),
          home: const Scaffold(body: SizedBox.expand()),
        ),
      );

      const pageKey = ValueKey('pushed');
      navKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold(key: pageKey, body: SizedBox.expand())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      // 位移：包住新页的 SlideTransition 上应该有非零偏移。
      final slides = tester.widgetList<SlideTransition>(
        find.ancestor(of: find.byKey(pageKey), matching: find.byType(SlideTransition)),
      );
      expect(
        slides.where((w) => w.position.value != Offset.zero),
        isNotEmpty,
        reason: '转场中应该存在水平位移',
      );

      // 缩放：一个都不许有。整页缩放会让 raster cache 每帧失效，
      // 在满屏尺度上还会把 1% 的过冲读成「抖一下」。
      final midRect = tester.getRect(find.byKey(pageKey));
      await tester.pump(const Duration(milliseconds: 60));
      final laterRect = tester.getRect(find.byKey(pageKey));
      expect(laterRect.width, closeTo(midRect.width, 0.01), reason: '转场中宽度变了 = 又被缩放了');
      expect(laterRect.height, closeTo(midRect.height, 0.01), reason: '转场中高度变了 = 又被缩放了');

      await tester.pumpAndSettle();
      final settled = tester.getRect(find.byKey(pageKey));
      expect(settled.left, closeTo(0, 0.5));
      expect(settled.width, closeTo(midRect.width, 0.01));
    });

    testWidgets('转场参数：进入 300ms / 返回 240ms', (tester) async {
      const builder = MizuPageTransitionsBuilder();
      // 300ms 是 Material 3 的标准转场时长，和系统应用一致。
      expect(builder.transitionDuration, const Duration(milliseconds: 300));
      expect(builder.reverseTransitionDuration, const Duration(milliseconds: 240));
    });
  });

  group('TabStage', () {
    Widget harness(ValueNotifier<int> index, List<Widget> pages) => MaterialApp(
      home: ValueListenableBuilder<int>(
        valueListenable: index,
        builder: (_, i, _) => Scaffold(body: TabStage(index: i, children: pages)),
      ),
    );

    testWidgets('初始只显示当前页，其余 Offstage', (tester) async {
      final notifier = ValueNotifier(0);
      addTearDown(notifier.dispose);
      await tester.pumpWidget(
        harness(notifier, [
          const Center(child: Text('A')),
          const Center(child: Text('B')),
          const Center(child: Text('C')),
        ]),
      );

      // 只数 TabStage 自己的 Offstage：MaterialApp 的路由层里也有一个。
      final offstages = tester
          .widgetList<Offstage>(find.descendant(of: find.byType(TabStage), matching: find.byType(Offstage)))
          .toList();
      expect(offstages.length, 3);
      expect(offstages.where((o) => o.offstage).length, 2);
      expect(find.text('A'), findsOneWidget);
    });

    testWidgets('切换过程中两页同时可见，240ms 后旧页隐藏', (tester) async {
      final notifier = ValueNotifier(0);
      addTearDown(notifier.dispose);
      await tester.pumpWidget(
        harness(notifier, [
          const Center(child: Text('A')),
          const Center(child: Text('B')),
        ]),
      );

      notifier.value = 1;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final visible = tester
          .widgetList<Offstage>(find.descendant(of: find.byType(TabStage), matching: find.byType(Offstage)))
          .where((o) => !o.offstage)
          .length;
      expect(visible, 2, reason: '切换期间新旧两页都要在画（新页盖在旧页上）');

      await tester.pump(const Duration(milliseconds: 400));
      final after = tester
          .widgetList<Offstage>(find.descendant(of: find.byType(TabStage), matching: find.byType(Offstage)))
          .where((o) => !o.offstage)
          .length;
      expect(after, 1);
    });

    testWidgets('切走再切回，页面 state 不丢', (tester) async {
      final notifier = ValueNotifier(0);
      addTearDown(notifier.dispose);
      await tester.pumpWidget(
        harness(notifier, [
          const _Field(),
          const Center(child: Text('B')),
        ]),
      );

      await tester.enterText(find.byType(TextField), 'mizu');
      await tester.pump();

      notifier.value = 1;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      notifier.value = 0;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('mizu'), findsOneWidget, reason: 'TabStage 用了 Offstage 而不是重建，输入内容必须还在');
    });

    testWidgets('不可见页面的 ticker 被静音', (tester) async {
      final notifier = ValueNotifier(0);
      addTearDown(notifier.dispose);
      await tester.pumpWidget(
        harness(notifier, [
          const Center(child: Text('A')),
          const Center(child: Text('B')),
        ]),
      );

      // 按内容定位，不按遍历顺序 —— 当前页被提到栈顶，顺序会随 index 变。
      TickerMode modeOf(String text) => tester.widget<TickerMode>(
        find
            .ancestor(
              of: find.text(text, skipOffstage: false),
              matching: find.byType(TickerMode, skipOffstage: false),
            )
            .first,
      );

      expect(modeOf('A').enabled, isTrue);
      expect(modeOf('B').enabled, isFalse);
    });
  });

  group('Entrance', () {
    testWidgets('enabled=false 时不包任何变换，内容立即可见', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Entrance(enabled: false, child: Text('X'))),
      );
      expect(find.text('X'), findsOneWidget);
      expect(find.byType(Opacity), findsNothing);
      expect(find.byType(Transform), findsNothing);
    });

    testWidgets('从不可见翻成可见时才开始播，播完摘掉包装层', (tester) async {
      final visible = ValueNotifier(false);
      addTearDown(visible.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: visible,
            builder: (_, v, _) => Entrance(enabled: v, offset: 20, child: const Text('X')),
          ),
        ),
      );

      expect(find.byType(Opacity), findsNothing);

      visible.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byType(Opacity), findsOneWidget, reason: '刚开始应该处于淡入中');

      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(Opacity), findsNothing, reason: '播完必须摘掉 Opacity，否则列表滚动每帧多一次合成');
    });

    testWidgets('delay 生效：延迟期间仍不可见', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Entrance(delay: Duration(milliseconds: 200), child: Text('X')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 80));
      final opacity = tester.widget<Opacity>(find.byType(Opacity)).opacity;
      expect(opacity, 0, reason: 'delay 期间还没开始淡入');
    });
  });

  test('错峰延迟有上限，不会让第 20 项等半秒', () {
    expect(staggerDelay(0), Duration.zero);
    expect(staggerDelay(3), greaterThan(staggerDelay(1)));
    expect(staggerDelay(50), staggerDelay(6));
  });
}

class _Field extends StatefulWidget {
  const _Field();

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(controller: controller);
}

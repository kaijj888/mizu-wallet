import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/theme/page_transitions.dart';
import 'package:mizu_wallet/widgets/tab_stage.dart';

/// 记录被 push 进来的页面执行了几次 `initState`。
int _probeInits = 0;

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    _probeInits++;
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.expand());
}

class _StageHost extends StatefulWidget {
  const _StageHost();

  @override
  State<_StageHost> createState() => StageHostState();
}

class StageHostState extends State<_StageHost> {
  int index = 0;

  void go(int next) => setState(() => index = next);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TabStage(
      index: index,
      children: const [
        SizedBox.expand(key: ValueKey<String>('tab-0')),
        SizedBox.expand(key: ValueKey<String>('tab-1')),
      ],
    ),
  );
}

/// 逐帧采样某个 widget 在屏幕上的矩形。
Future<List<Rect>> _sampleRects(
  WidgetTester tester,
  Finder finder, {
  int frames = 21, // 21 × 16ms = 336ms > 300ms 转场，保证采到终态
  Duration step = const Duration(milliseconds: 16),
}) async {
  final rects = <Rect>[];
  for (var i = 0; i < frames; i++) {
    rects.add(tester.getRect(finder));
    await tester.pump(step);
  }
  rects.add(tester.getRect(finder));
  return rects;
}

void main() {
  setUp(() => _probeInits = 0);

  testWidgets('push 转场：整段动画里页面尺寸恒定（没有缩放）', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: AppTheme.dark(),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const _Probe()));
    // 第一帧提交导航、第二帧才是转场的首帧。
    await tester.pump();
    await tester.pump();

    final rects = await _sampleRects(tester, find.byType(_Probe));
    await tester.pumpAndSettle();

    final w = rects.first.width;
    final h = rects.first.height;
    for (final r in rects) {
      expect(
        r.width,
        closeTo(w, 0.01),
        reason: '转场中页面宽度变了 = 又有人在整页缩放（raster cache 会每帧失效）',
      );
      expect(r.height, closeTo(h, 0.01), reason: '转场中页面高度变了 = 又有人在整页缩放');
    }
  });

  testWidgets('push 转场：位置单调推进，不允许方向回退（没有过冲）', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: AppTheme.dark(),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const _Probe()));
    // 第一帧提交导航、第二帧才是转场的首帧。
    await tester.pump();
    await tester.pump();

    final rects = await _sampleRects(tester, find.byType(_Probe));
    await tester.pumpAndSettle();

    // 从右侧屏宽推进到 0。
    expect(rects.first.left, greaterThan(rects.first.width * 0.9));
    expect(rects.last.left, closeTo(0, 0.5));

    for (var i = 1; i < rects.length; i++) {
      expect(
        rects[i].left,
        lessThanOrEqualTo(rects[i - 1].left + 0.01),
        reason: '第 $i 帧位置往回退了 ${rects[i - 1].left - rects[i].left}px：'
            '转场曲线带过冲，满屏尺度上看起来就是「抖一下」',
      );
    }
  });

  testWidgets('push 转场结束不会重建目标页（initState 只跑一次）', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: AppTheme.dark(),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const _Probe()));
    await tester.pumpAndSettle();

    expect(
      _probeInits,
      1,
      reason: '转场结束时树结构变了，整页被重新 inflate —— '
          '表现是动画走完却卡一下，且 initState 里的数据请求会发两次',
    );
  });

  testWidgets('转场期间树里不存在任何 ScaleTransition', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: AppTheme.dark(),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

    // `Scaffold` 内部永远有一个 `_FloatingActionButtonTransition`（即使没有
    // FAB 也返回 ScaleTransition），所以不能断言「数量为 0」，只能断言
    // 转场没有**新增**缩放。
    final before = find.byType(ScaleTransition, skipOffstage: false).evaluate().length;

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const _Probe()));
    await tester.pump();
    await tester.pump();

    final during = find.byType(ScaleTransition, skipOffstage: false).evaluate().length;
    expect(
      during,
      lessThanOrEqualTo(before + 1), // 只多出新页 Scaffold 自带的那一个
      reason: '页面转场里又混进了整页缩放；满屏缩放让 raster cache 每帧失效，是掉帧主因',
    );

    await tester.pumpAndSettle();

    // 结束时也应该同构：不再有残留的 Transform 包装被换成裸 child。
    expect(find.byType(_Probe), findsOneWidget);
    expect(_probeInits, 1);
  });

  testWidgets('Tab 切换：只做上浮位移，尺寸全程不变（没有缩放）', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: const _StageHost()));
    await tester.pumpAndSettle();

    final host = tester.state<StageHostState>(find.byType(_StageHost));
    host.go(1);
    await tester.pump();

    final target = find.byKey(const ValueKey<String>('tab-1'), skipOffstage: false);
    final rects = await _sampleRects(tester, target);
    await tester.pumpAndSettle();

    final w = rects.first.width;
    final h = rects.first.height;
    for (final r in rects) {
      expect(r.width, closeTo(w, 0.01), reason: 'Tab 切换时页面被缩放了 —— 上一版这里是 0.94 → 1，就是「抖」的来源');
      expect(r.height, closeTo(h, 0.01));
      // 只允许向上的 8dp 收尾。
      expect(r.top, greaterThanOrEqualTo(rects.last.top - 0.01));
    }
    expect(rects.last.top, closeTo(0, 0.5));
  });

  testWidgets('Tab 切换的位移量不超过 15dp（大位移会显得「整页在晃」）', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: const _StageHost()));
    await tester.pumpAndSettle();

    final host = tester.state<StageHostState>(find.byType(_StageHost));
    host.go(1);
    await tester.pump();

    final target = find.byKey(const ValueKey<String>('tab-1'), skipOffstage: false);
    final rects = await _sampleRects(tester, target);
    await tester.pumpAndSettle();

    final maxDy = rects.map((r) => r.top).reduce((a, b) => a > b ? a : b) - rects.last.top;
    expect(maxDy, lessThanOrEqualTo(15.0));
  });

  test('转场时长与曲线：300ms / 单调减速，不过冲', () {
    expect(const MizuPageTransitionsBuilder().transitionDuration,
        const Duration(milliseconds: 300));
    // 曲线末端必须收敛到 1，且任何时刻不超过 1（过冲 = 抖）。
    for (var i = 0; i <= 100; i++) {
      final v = AppMotionCurves.flow.transform(i / 100);
      expect(v, lessThanOrEqualTo(1.0001), reason: 'flow 曲线在 $i% 处超过 1，会过冲');
    }
    expect(AppMotionCurves.flow.transform(1), closeTo(1, 0.0001));
  });
}

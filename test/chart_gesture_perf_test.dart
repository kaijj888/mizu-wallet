// §五 K 线手势与重绘模型的回归护栏。
//
// 用户原话：「图表很多问题，滑动不流畅，断触」。这两件事在旧版里都有明确
// 的根因，而且都能被量化，不该靠「看着还行」验收：
//
// 1. **滑动不流畅** ← 手指每动一下就走 `setState`，整张卡片（6 个
//    AnimatedContainer chip、读数行、周期条、图例）跟着重建。
//    这里用 `debugOnRebuildDirtyWidget` 直接数：平移 12 帧，重建必须是 0 次。
// 2. **断触** ← `ScaleGestureRecognizer`（单指平移）和 `Scrollable` 的
//    纵向拖拽容差都是 18dp，谁先越线谁赢且随机；赢家换了当前手势就被
//    cancel。这里用「在图表上纵向拖，页面必须滚动」「横向拖，页面不许滚」
//    两条断言把方向判定焊死。
//
// 再加上缩放可达性（双指必须真的改变窗口）与光标不越界。

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/widgets/launch_candlestick.dart';

Widget _app(Widget child, {Size size = const Size(390, 900)}) {
  return MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(body: child),
    ),
  );
}

/// 图表读数行里「时间 xx:xx」的值。读数行始终显示（没光标时显示最新一根），
/// 所以它是「现在窗口停在哪」唯一一个可从外部观察的量。
String? _readoutTime(WidgetTester tester) {
  for (final w in tester.widgetList<Text>(find.byType(Text))) {
    final data = w.data;
    if (data != null && data.startsWith('时间 ')) return data.substring(3);
  }
  return null;
}

/// 数「一次手势期间有多少个 widget 被重建」。
class _RebuildCounter {
  int count = 0;
  final Set<String> types = <String>{};
  RebuildDirtyWidgetCallback? _previous;

  void start() {
    count = 0;
    types.clear();
    _previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (Element element, bool builtOnce) {
      count++;
      types.add(element.widget.runtimeType.toString());
      _previous?.call(element, builtOnce);
    };
  }

  void stop() {
    debugOnRebuildDirtyWidget = _previous;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final coin = kDemoLaunchCoins.first;

  testWidgets('平移 12 帧：一次 widget 重建都没有（只重绘 CustomPaint）',
      (tester) async {
    await tester.pumpWidget(_app(Center(
      child: SizedBox(
        width: 390,
        child: LaunchCandlestickChart(candlesByRange: coin.candles, height: 300),
      ),
    )));
    await tester.pumpAndSettle();

    final box = tester.getRect(find.byType(LaunchCandlestickChart));
    final center = Offset(box.center.dx, box.top + box.height * 0.6);

    final counter = _RebuildCounter()..start();
    final gesture = await tester.startGesture(center);
    for (var i = 0; i < 12; i++) {
      await gesture.moveBy(const Offset(-18, 0));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 16));
    counter.stop();

    expect(counter.count, 0,
        reason: '平移期间重建了 ${counter.count} 次 widget；'
            '视图状态必须只走 ChangeNotifier，不动 widget 树');
    expect(tester.takeException(), isNull);
  });

  testWidgets('长按读数：只重建读数行，不重建整张卡片', (tester) async {
    await tester.pumpWidget(_app(Center(
      child: SizedBox(
        width: 390,
        child: LaunchCandlestickChart(candlesByRange: coin.candles, height: 300),
      ),
    )));
    await tester.pumpAndSettle();

    final box = tester.getRect(find.byType(LaunchCandlestickChart));
    final start = Offset(box.left + box.width * 0.55, box.top + box.height * 0.62);

    final counter = _RebuildCounter()..start();
    final press = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 600));
    final before = counter.count;
    for (var i = 0; i < 8; i++) {
      await press.moveBy(const Offset(-14, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await press.up();
    await tester.pump(const Duration(milliseconds: 16));
    counter.stop();

    // 重建是「读数行 + 图例」两棵小树（ValueListenableBuilder 换根），
    // 加起来二三十个 Text/Wrap 是正常的；关键是**卡片本身**和 6 个
    // AnimatedContainer chip 不能跟着动 —— 那才是旧版掉帧的来源。
    expect(counter.types, isNot(contains('LaunchCandlestickChart')),
        reason: 'State.setState 又把整张卡片重建了');
    expect(counter.types, isNot(contains('AnimatedContainer')),
        reason: '指标 chip / 周期条被带着重建了');
    expect(before, lessThan(60), reason: '进入读数时重建了 $before 次，范围过大');
    // 每跨一根要重排「读数行 7 个 Text + 图例一组」≈ 27 个元素，8 帧最多
    // 跨 8 根 → 上限给 400。旧版整卡重建是每帧 200+，这里会直接爆掉。
    expect(counter.count, lessThan(400),
        reason: '读数期间重建 ${counter.count} 次，说明又回到 setState 老路');
    expect(_readoutTime(tester), isNotNull);
  });

  testWidgets('图表上纵向拖动：页面滚动，图表不吃事件', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(_app(ListView(
      controller: controller,
      children: [
        LaunchCandlestickChart(candlesByRange: coin.candles, height: 300),
        const SizedBox(height: 1200),
      ],
    )));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(LaunchCandlestickChart), const Offset(0, -160));
    await tester.pumpAndSettle();

    expect(controller.offset, greaterThan(80),
        reason: '在图表上纵向拖，页面必须跟着滚 —— 旧版这里会被图表吃掉');
  });

  testWidgets('图表上横向拖动：页面不滚，图表自己平移', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(_app(ListView(
      controller: controller,
      children: [
        LaunchCandlestickChart(candlesByRange: coin.candles, height: 300),
        const SizedBox(height: 1200),
      ],
    )));
    await tester.pumpAndSettle();

    final before = _readoutTime(tester);

    // 点一下左侧，读出「这一根」的时间；再右拖 200px（看更早的数据），
    // 然后点同一处，时间必须变早。
    final box = tester.getRect(find.byType(LaunchCandlestickChart));
    final probe = Offset(box.left + box.width * 0.35, box.top + box.height * 0.62);
    await tester.tapAt(probe);
    await tester.pump(const Duration(milliseconds: 32));
    final t1 = _readoutTime(tester);

    await tester.drag(find.byType(LaunchCandlestickChart), const Offset(200, 0));
    await tester.pumpAndSettle();

    expect(controller.offset, 0, reason: '横向拖动不该带动页面');

    await tester.tapAt(probe);
    await tester.pump(const Duration(milliseconds: 32));
    final t2 = _readoutTime(tester);

    expect(t1, isNotNull);
    expect(t2, isNotNull);
    expect(t2, isNot(t1), reason: '横向拖动后同一位置的蜡烛必须变早');
    expect(before, isNotNull);
  });

  testWidgets('图表在 TabBarView 里：横拖平移图表，不切 Tab', (tester) async {
    // 详情页的图表就在 TabBarView 里，PageView 也是横向拖拽识别器。
    // 这里锁住「图表赢、别把整页滑走」—— 这正是用户说的「断触」的另一半。
    final controller = TabController(length: 2, vsync: const TestVSync());
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(Column(
      children: [
        TabBar(
          controller: controller,
          tabs: const [Tab(text: '图表'), Tab(text: '其它')],
        ),
        Expanded(
          child: TabBarView(
            controller: controller,
            children: [
              LaunchCandlestickChart(candlesByRange: coin.candles, height: 300),
              const Center(child: Text('其它')),
            ],
          ),
        ),
      ],
    )));
    await tester.pumpAndSettle();

    final box = tester.getRect(find.byType(LaunchCandlestickChart));
    final probe = Offset(box.left + box.width * 0.35, box.top + box.height * 0.6);
    await tester.tapAt(probe);
    await tester.pump(const Duration(milliseconds: 32));
    final t1 = _readoutTime(tester);

    await tester.drag(find.byType(LaunchCandlestickChart), const Offset(220, 0));
    await tester.pumpAndSettle();

    expect(controller.index, 0, reason: '横拖图表把整页滑走了，Tab 不该跟着变');
    await tester.tapAt(probe);
    await tester.pump(const Duration(milliseconds: 32));
    expect(_readoutTime(tester), isNot(t1), reason: '横拖没有平移图表');
  });

  testWidgets('双指捏合：可见根数真的变了（同一位置对应另一根）', (tester) async {
    await tester.pumpWidget(_app(Center(
      child: SizedBox(
        width: 390,
        child: LaunchCandlestickChart(candlesByRange: coin.candles, height: 300),
      ),
    )));
    await tester.pumpAndSettle();

    final box = tester.getRect(find.byType(LaunchCandlestickChart));
    final probe = Offset(box.left + box.width * 0.3, box.top + box.height * 0.62);
    await tester.tapAt(probe);
    await tester.pump(const Duration(milliseconds: 32));
    final wide = _readoutTime(tester);

    // 两指拉开 = 放大 = 可见根数变少
    final center = Offset(box.center.dx, box.top + box.height * 0.6);
    final a = await tester.startGesture(center - const Offset(36, 0), pointer: 21);
    final b = await tester.startGesture(center + const Offset(36, 0), pointer: 22);
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 4; i++) {
      await a.moveBy(const Offset(-16, 0));
      await b.moveBy(const Offset(16, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();

    await tester.tapAt(probe);
    await tester.pump(const Duration(milliseconds: 32));
    final zoomed = _readoutTime(tester);

    expect(wide, isNotNull);
    expect(zoomed, isNotNull);
    expect(zoomed, isNot(wide), reason: '缩放没有生效：可见根数没变');
    expect(tester.takeException(), isNull);
  });

  testWidgets('320dp 窄屏 + 长按读数：不溢出、不抛异常', (tester) async {
    await tester.pumpWidget(_app(
      Center(
        child: SizedBox(
          width: 320,
          child: LaunchCandlestickChart(candlesByRange: coin.candles, height: 260),
        ),
      ),
      size: const Size(320, 700),
    ));
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(LaunchCandlestickChart));
    await tester.longPressAt(Offset(box.center.dx, box.center.dy));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

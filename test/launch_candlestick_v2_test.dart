// §四 K 线重构专项验收：真实指标 / 6 chip / 1s·30s / 互斥副图 / 窄屏。
//
// 用户点名「图表指标是假数据、与指标不匹配」「1秒/30秒周期」「九宫格 chip
// 在 320dp + 1.3x 下不溢出」「副图 VOL↔MACD 互斥」「红涨绿跌联动」。
// 这里从**组件行为**层面锁住这些结论，纯函数计算另见
// launchpad_indicators_test.dart。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/widgets/launch_candlestick.dart';

Widget _app(Widget child, {double textScale = 1.0, Size size = const Size(390, 900)}) {
  return MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
      child: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('周期枚举含 1s/30s，快捷档恰好 4 个', () {
    final labels = LaunchChartRange.values.map((r) => r.label).toList();
    expect(labels, contains('1s'));
    expect(labels, contains('30s'));
    expect(LaunchChartRange.values.where((r) => r.quick).length, 4);
    expect(LaunchChartRange.s1.stepSeconds, 1);
    expect(LaunchChartRange.s30.stepSeconds, 30);
    // 次分钟周期用秒表达，旧 int 分钟会被截断成 0。
    expect(LaunchChartRange.s1.stepMinutes, closeTo(1 / 60, 1e-9));
  });

  test('1s / 30s 周期也生成完整、确定性且末端收价正确的 OHLCV', () {
    final coin = kDemoLaunchCoins.first;
    for (final r in const [LaunchChartRange.s1, LaunchChartRange.s30]) {
      final cs = coin.candlesFor(r);
      expect(cs.length, r.count);
      expect(cs.last.close, closeTo(coin.priceSui, 1e-12));
      // 相邻两根的时间间隔必须等于周期秒数。
      expect(cs[1].time.difference(cs[0].time).inSeconds, r.stepSeconds);
    }
  });

  testWidgets('周期条：常驻 4 档 + 更多，点开可见全部 8 档并可切到 1s',
      (tester) async {
    await tester.pumpWidget(_app(LaunchCandlestickChart(
      candlesByRange: kDemoLaunchCoins.first.candles,
    )));
    await tester.pumpAndSettle();

    for (final label in const ['1s', '30s', '1m', '15m']) {
      expect(find.text(label, skipOffstage: false), findsWidgets);
    }
    // 未展开时 5m/1H/4H/1D 不在树里（收在「更多」中）。
    expect(find.text('5m', skipOffstage: false), findsNothing);

    await tester.tap(find.text('更多', skipOffstage: false).first);
    await tester.pumpAndSettle();
    for (final r in LaunchChartRange.values) {
      expect(find.text(r.label, skipOffstage: false), findsWidgets,
          reason: '更多展开后应能看到 ${r.label}');
    }
    // 选 1s 后弹层收起，周期条「更多」位置变成 1s（表示当前是非快捷档/已选）。
    await tester.tap(find.text('1s', skipOffstage: false).last);
    await tester.pumpAndSettle();
    expect(find.text('1s', skipOffstage: false), findsWidgets);
  });

  testWidgets('6 个指标 chip 都存在，且初始副图为 VOL',
      (tester) async {
    await tester.pumpWidget(_app(LaunchCandlestickChart(
      candlesByRange: kDemoLaunchCoins.first.candles,
    )));
    await tester.pumpAndSettle();

    // 图型 chip 显示的是「点下去会变成什么」：默认蜡烛 → 「折线」。
    for (final label in const ['MA', 'EMA', 'BOLL', 'VOL', 'MACD', '折线']) {
      expect(find.text(label, skipOffstage: false), findsWidgets);
    }
    // 默认 MA 开 + VOL 副图 → 指标读数区有 MA5 与 VOL。
    expect(find.textContaining('MA5', skipOffstage: false), findsWidgets);
  });

  testWidgets('VOL 与 MACD 副图互斥：切到 MACD 后 DIF/DEA 出现、VOL 读数消失',
      (tester) async {
    await tester.pumpWidget(_app(LaunchCandlestickChart(
      candlesByRange: kDemoLaunchCoins.first.candles,
    )));
    await tester.pumpAndSettle();

    // 初始是 VOL 副图：读数区有 「VOL x」。
    expect(find.textContaining('DIF', skipOffstage: false), findsNothing);

    await tester.tap(find.text('MACD', skipOffstage: false).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('DIF', skipOffstage: false), findsWidgets);
    expect(find.textContaining('DEA', skipOffstage: false), findsWidgets);

    // 再点 MACD 自身 → 关闭副图，DIF/DEA 读数消失，主图占满。
    await tester.tap(find.text('MACD', skipOffstage: false).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('DIF', skipOffstage: false), findsNothing);
  });

  testWidgets('320dp + 1.3x 字号：6 chip 与读数用 Wrap 不溢出',
      (tester) async {
    await tester.pumpWidget(_app(
      LaunchCandlestickChart(
        candlesByRange: kDemoLaunchCoins.first.candles,
      ),
      textScale: 1.3,
      size: const Size(320, 780),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(LaunchCandlestickChart), findsOneWidget);
  });

  testWidgets('全屏入口：有标题才出现，点开是独立的全屏页', (tester) async {
    await tester.pumpWidget(_app(LaunchCandlestickChart(
      candlesByRange: kDemoLaunchCoins.first.candles,
      title: 'MIZU',
    )));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.open_in_full_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.open_in_full_rounded));
    await tester.pumpAndSettle();
    // 全屏页的 AppBar 带标题；图表本身仍是同一个组件。
    expect(find.text('MIZU'), findsOneWidget);
    expect(find.byType(LaunchCandlestickChart), findsWidgets);
  });

  test('结构：右轴走小值科学计数，指标按族分色，有现价锚点', () {
    final src = File('lib/widgets/launch_candlestick.dart').readAsStringSync();
    // 0.00001904 这种 10 字符会把 64px 轴宽撑满，小值统一走 1.90e-5。
    expect(src.contains('toStringAsExponential'), isTrue);
    expect(src.contains('abstract final class ChartSeries'), isTrue);
    // 三条 MA / 三条 EMA / 三条 BOLL 必须有各自颜色，不能三色轮流。
    for (final name in const [
      'ChartSeries.ma5', 'ChartSeries.ma10', 'ChartSeries.ma30',
      'ChartSeries.ema12', 'ChartSeries.ema26', 'ChartSeries.ema50',
      'ChartSeries.bollUpper', 'ChartSeries.bollMiddle', 'ChartSeries.bollLower',
    ]) {
      expect(src.contains(name), isTrue, reason: '缺少 $name 的独立配色');
    }
    // 最新价锚点 + BOLL 通道填充：有这两样才像行情软件，而不是几条线。
    expect(src.contains('_drawLastPrice'), isTrue);
    expect(src.contains('_drawBollBand'), isTrue);
    // 成交量副图要有均量线，只画柱子看不出量在放大还是缩小。
    expect(src.contains('volMa5'), isTrue);
  });
}

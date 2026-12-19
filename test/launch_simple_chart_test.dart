/// 打狗详情页简易图表的护栏。
///
/// 旧的专业 K 线图给了 8 个周期档位，但链上快照只有 4 档有数据 ——
/// 用户切到 4H/1D 就是一片空白（用户原话「选择时间轴啥也没有」）。
/// 新图表的周期条**只列出真有数据的档位**，这里锁死这个行为。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_currency.dart';
import 'package:mizu_wallet/core/launchpad_models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/widgets/launch_simple_chart.dart';
import 'package:mizu_wallet/widgets/price_chart.dart';

LaunchCandle _candle(int minuteOffset, double close) => LaunchCandle(
      time: DateTime.fromMillisecondsSinceEpoch(
          (1700000000 + minuteOffset * 60) * 1000),
      open: close,
      high: close * 1.01,
      low: close * 0.99,
      close: close,
      volume: 10,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    LaunchpadCurrency.instance.configureForTest(suiUsd: 2.0);
  });

  Widget wrap(Widget child) => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      );

  testWidgets('周期条只显示真有数据的档位：4H 没数据就不出现', (tester) async {
    final candles = <LaunchChartRange, List<LaunchCandle>>{
      LaunchChartRange.m1: [
        _candle(0, 1),
        _candle(1, 1.1),
        _candle(2, 1.2),
      ],
      LaunchChartRange.m5: [
        _candle(0, 1),
        _candle(5, 1.1),
      ],
      // 4H / 1D：快照里根本没有 —— 不得出现在周期条上。
    };
    await tester.pumpWidget(wrap(LaunchSimpleChart(candlesByRange: candles)));

    expect(find.text('1m', skipOffstage: false), findsOneWidget);
    expect(find.text('5m', skipOffstage: false), findsOneWidget);
    expect(find.text('4H', skipOffstage: false), findsNothing);
    expect(find.text('1D', skipOffstage: false), findsNothing);
    // 曲线在画：有数据就该有 PriceChart，而不是「暂无 K 线」。
    expect(find.byType(PriceChart, skipOffstage: false), findsOneWidget);
    expect(find.text('暂无链上 K 线，成交后自动出现'), findsNothing);
  });

  testWidgets('切换到另一个有数据的档位：曲线跟着换', (tester) async {
    final candles = <LaunchChartRange, List<LaunchCandle>>{
      LaunchChartRange.m1: [_candle(0, 1), _candle(1, 1.1)],
      LaunchChartRange.m15: [_candle(0, 2), _candle(15, 2.2)],
    };
    await tester.pumpWidget(wrap(LaunchSimpleChart(candlesByRange: candles)));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('15m', skipOffstage: false));
    await tester.pump(const Duration(milliseconds: 400));

    final chart = tester.widget<PriceChart>(
        find.byType(PriceChart, skipOffstage: false));
    // m15 首根 close=2，换成 USD 后首点是 4（suiUsd=2）。
    expect(chart.series.points.first.value, closeTo(4.0, 1e-6));
    expect(chart.series.points.last.value, closeTo(4.4, 1e-6));
  });

  testWidgets('没有 SUI/USD 报价：按 SUI 原生价画，并标注「SUI 计价」',
      (tester) async {
    LaunchpadCurrency.instance.configureForTest(suiUsd: null);
    final candles = <LaunchChartRange, List<LaunchCandle>>{
      LaunchChartRange.m1: [_candle(0, 0.5), _candle(1, 0.55)],
    };
    await tester.pumpWidget(wrap(LaunchSimpleChart(candlesByRange: candles)));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('SUI 计价'), findsOneWidget);
    final chart = tester.widget<PriceChart>(
        find.byType(PriceChart, skipOffstage: false));
    // 没换算：链上原价直接进曲线。
    expect(chart.series.points.first.value, 0.5);
    expect(chart.valueLabel, isNotNull,
        reason: 'SUI 模式必须用自己的格式化，不能冒充 USD');
  });

  testWidgets('完全没有数据：显示空态而不是画布', (tester) async {
    await tester.pumpWidget(wrap(
        LaunchSimpleChart(candlesByRange: const <LaunchChartRange, List<LaunchCandle>>{})));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('暂无链上 K 线，成交后自动出现'), findsOneWidget);
    expect(find.byType(PriceChart, skipOffstage: false), findsNothing);
  });
}

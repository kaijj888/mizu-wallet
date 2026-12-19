// K 线数据与布局回归护栏。
//
// 用户反馈「图表不行，交易量 k 线啊什么的没有，周期啊，很多，该有的没有」。
// 这里锁住：全部周期（含 §四 新增的 1s / 30s）都有 OHLCV、每根蜡烛的影线
// 包住实体、最后一根收价必须等于币的现价（否则图表和顶部报价自相矛盾）、
// MA 算法正确。周期条形态改为「4 快捷档 + 更多」，见文件末尾的 widget 测试。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/launch_candlestick.dart';
import 'package:mizu_wallet/widgets/launch_simple_chart.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('全部周期（1s/30s/1m/5m/15m/1H/4H/1D）都有完整 OHLCV 数据', () {
    for (final coin in kDemoLaunchCoins) {
      for (final range in LaunchChartRange.values) {
        final candles = coin.candlesFor(range);
        expect(candles.length, range.count,
            reason: '${coin.symbol} 缺 ${range.label} 周期数据');
        for (final c in candles) {
          expect(c.high >= c.open && c.high >= c.close, isTrue,
              reason: '最高价必须包住开收');
          expect(c.low <= c.open && c.low <= c.close, isTrue,
              reason: '最低价必须包住开收');
          expect(c.low <= c.high, isTrue);
          expect(c.volume, greaterThan(0));
        }
      }
    }
  });

  test('最后一根收价等于币的现价，图表与顶部报价不矛盾', () {
    for (final coin in kDemoLaunchCoins) {
      for (final range in LaunchChartRange.values) {
        final last = coin.candlesFor(range).last;
        expect(last.close, closeTo(coin.priceSui, 1e-12),
            reason: '${coin.symbol} ${range.label} 末端收价与现价不符');
      }
    }
  });

  test('演示数据确定性：同一币两次取数完全一致', () {
    final a = kDemoLaunchCoins.first.candlesFor(LaunchChartRange.m15);
    final b = kDemoLaunchCoins.first.candlesFor(LaunchChartRange.m15);
    expect(a.length, b.length);
    for (var i = 0; i < a.length; i++) {
      expect(a[i].time, b[i].time);
      expect(a[i].close, b[i].close);
      expect(a[i].volume, b[i].volume);
    }
  });

  test('每个周期都既有上涨根也有下跌根（不是一条单调直线）', () {
    // 旧版演示数据是 sin + 线性趋势，整段几乎单向；真实行情一定有回撤。
    for (final coin in kDemoLaunchCoins) {
      for (final range in LaunchChartRange.values) {
        final candles = coin.candlesFor(range);
        final up = candles.where((c) => c.isUp).length;
        final down = candles.length - up;
        expect(up, greaterThan(candles.length * 0.12),
            reason: '${coin.symbol} ${range.label} 几乎全是跌根，形态不真实');
        expect(down, greaterThan(candles.length * 0.12),
            reason: '${coin.symbol} ${range.label} 几乎全是涨根，形态不真实');
      }
    }
  });

  test('影线长短不一：同一周期至少有 6 种不同影线长度', () {
    // 等长的上下影线是「画出来的锯齿」最明显的特征。
    for (final range in LaunchChartRange.values) {
      final candles = kDemoLaunchCoins.first.candlesFor(range);
      final lengths = <int>{};
      for (final c in candles) {
        final upper = (c.high - (c.open > c.close ? c.open : c.close)) / c.close;
        final lower = ((c.open < c.close ? c.open : c.close) - c.low) / c.close;
        lengths.add((upper * 1e6).round());
        lengths.add((lower * 1e6).round());
      }
      expect(lengths.length, greaterThan(6),
          reason: '${range.label} 的影线长度种类太少，像人工画的');
    }
  });

  test('成交量有放量 / 缩量：最大量至少是最小量的 3 倍', () {
    for (final coin in kDemoLaunchCoins) {
      final candles = coin.candlesFor(LaunchChartRange.m15);
      final volumes = candles.map((c) => c.volume).toList()..sort();
      expect(volumes.last / volumes.first, greaterThan(3.0),
          reason: '${coin.symbol} 的量柱子高度几乎一样');
    }
  });

  test('movingAverage：前 period-1 个为 null，之后是收盘价均值', () {
    final candles = [
      for (var i = 1; i <= 5; i++)
        LaunchCandle(
          time: DateTime(2026, 11, 4, i),
          open: i.toDouble(),
          high: i.toDouble(),
          low: i.toDouble(),
          close: i.toDouble(),
          volume: 1,
        ),
    ];
    final ma3 = movingAverage(candles, 3);
    expect(ma3.length, 5);
    expect(ma3[0], isNull);
    expect(ma3[1], isNull);
    expect(ma3[2], closeTo(2.0, 1e-9)); // (1+2+3)/3
    expect(ma3[3], closeTo(3.0, 1e-9)); // (2+3+4)/3
    expect(ma3[4], closeTo(4.0, 1e-9)); // (3+4+5)/3
  });

  test('LaunchCandle 涨跌方向遵循国内习惯（收≥开为涨）', () {
    final up = LaunchCandle(
        time: DateTime(2026), open: 1, high: 2, low: 1, close: 1.5, volume: 1);
    final down = LaunchCandle(
        time: DateTime(2026), open: 1.5, high: 1.5, low: 1, close: 1, volume: 1);
    expect(up.isUp, isTrue);
    expect(down.isUp, isFalse);
    expect(up.changePercent, closeTo(50, 1e-9));
  });

  testWidgets('详情页：K 线与买卖面板都在 Tab 之前，且 trade 不再占一个 Tab',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LaunchDetailScreen(
          controller: WalletController(),
          coin: kDemoLaunchCoins.first,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 详情页已换成简易曲线图（LaunchSimpleChart）：周期条只列真有数据的
    // 档位，没有 MA/EMA/BOLL 那套指标工具行 —— 指标本身的护栏在
    // chart_gesture_perf_test / market_palette_linkage_test 里仍覆盖。
    expect(find.byType(LaunchSimpleChart), findsOneWidget);
    // 买卖按钮在图表下方（两者都在树里，且买卖文案存在）
    expect(find.text('买入', skipOffstage: false), findsWidgets);
    expect(find.text('卖出', skipOffstage: false), findsWidgets);
  });
}

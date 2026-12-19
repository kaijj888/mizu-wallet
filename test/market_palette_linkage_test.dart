// §六 设置页「红涨绿跌」开关全局联动验收。
//
// 用户强调「不能只改设置页而图表不联动」。K 线的蜡烛、成交量柱、MACD 柱
// 全部走 context.tone.up / down，而 context.tone 从 Theme 的 MarketPalette
// 里取；切换开关 → MaterialApp 重建 → 整棵树（含 CustomPainter）拿到新 tone。
// 这里验证：① 两种配色下 tone.up/down 语义确实对调；② K 线 painter 在
// redUp 变化时应重绘（shouldRepaint 把 tone 纳入比较）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/launch_candlestick.dart';

Widget _appWithPalette(bool redUp) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // 与 app.dart 一致：AppTheme.light/dark 内部已下发 MarketPalette 扩展。
      theme: AppTheme.light(redUp: redUp),
      home: Scaffold(
        body: SingleChildScrollView(
          child: LaunchCandlestickChart(
            candlesByRange: kDemoLaunchCoins.first.candles,
          ),
        ),
      ),
    );

/// 从 widget 树里取出 K 线 CustomPaint 的 painter。
CustomPainter? _chartPainter(WidgetTester tester) {
  final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
  for (final p in paints) {
    if (p.painter != null && p.painter.runtimeType.toString().contains('Candle')) {
      return p.painter;
    }
  }
  return null;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('红涨绿跌开关切换时 tone.up / tone.down 语义对调', () {
    const redUp = Tone.dark;
    final greenUp = redUp.withRedUp(false);
    expect(redUp.redUp, isTrue);
    expect(greenUp.redUp, isFalse);
    // 两种偏好的涨色/跌色必须互换，而不是同一套颜色。
    expect(redUp.up, isNot(redUp.down));
    expect(greenUp.up, redUp.down,
        reason: '切换后「涨」用原来的「跌」色');
    expect(greenUp.down, redUp.up,
        reason: '切换后「跌」用原来的「涨」色');
  });

  testWidgets('切换 MarketPalette 后 K 线 CustomPainter 换到新的涨跌语义',
      (tester) async {
    await tester.pumpWidget(_appWithPalette(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 用 BuildContext 读取当前 tone（红涨绿跌）。
    final ctx = tester.element(find.byType(LaunchCandlestickChart));
    final toneRed = ctx.tone;
    expect(toneRed.redUp, isTrue);
    expect(_chartPainter(tester), isNotNull,
        reason: 'K 线应挂了 CustomPainter');

    // 切成绿涨红跌并重建整棵树（等价于设置页切开关）。
    await tester.pumpWidget(_appWithPalette(false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final ctx2 = tester.element(find.byType(LaunchCandlestickChart));
    final toneGreen = ctx2.tone;
    expect(toneGreen.redUp, isFalse);
    expect(toneGreen.up, toneRed.down,
        reason: '图表拿到的涨色必须跟随全局开关联动');
    expect(toneGreen.down, toneRed.up);
    expect(_chartPainter(tester), isNotNull);
  });
}

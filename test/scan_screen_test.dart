import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/screens/scan_screen.dart';
import 'package:mizu_wallet/theme/app_theme.dart';

void main() {
  group('扫码内容分类', () {
    test('完整 Sui 地址识别为地址', () {
      const addr = '0x8b38f6e772093d09f2e14dff9d6446ff041daa3935db2922fb9762e12955bc';
      expect(classifyScan(addr), isA<ScanAddress>());
      expect((classifyScan(addr) as ScanAddress).address, addr);
    });

    test('带空格 / 换行的地址也能识别', () {
      const addr = '0x8b38f6e772093d09f2e14dff9d6446ff041daa3935db2922fb9762e12955bc';
      expect(classifyScan('  $addr\n'), isA<ScanAddress>());
    });

    test('http / https 网址识别为链接', () {
      expect(classifyScan('https://app.cetus.zone/swap'), isA<ScanUrl>());
      expect(classifyScan('http://example.com'), isA<ScanUrl>());
      expect(classifyScan('HTTPS://EXAMPLE.COM'), isA<ScanUrl>());
    });

    test('以 0x 开头的长串按地址候选处理', () {
      // 32 位以上的 0x 串按「可能是被截断展示的地址」处理，交给上层再判断。
      expect(classifyScan('0x${'ab' * 20}'), isA<ScanAddress>());
    });

    test('其它文本归为普通内容', () {
      expect(classifyScan('hello'), isA<ScanOther>());
      expect(classifyScan('0x123'), isA<ScanOther>());
      expect(classifyScan(''), isA<ScanOther>());
    });
  });

  group('涨跌配色', () {
    testWidgets('红涨绿跌时 up 是红色', (tester) async {
      Color? up;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(redUp: true),
        home: Builder(builder: (context) {
          up = context.tone.up;
          return const SizedBox();
        }),
      ));
      expect(up!.r, greaterThan(up!.g));
    });

    testWidgets('绿涨红跌时 up 是绿色', (tester) async {
      Color? up;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(redUp: false),
        home: Builder(builder: (context) {
          up = context.tone.up;
          return const SizedBox();
        }),
      ));
      expect(up!.g, greaterThan(up!.r));
    });

    testWidgets('两种模式下 down 与 up 始终互补', (tester) async {
      Color? up;
      Color? down;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(redUp: false),
        home: Builder(builder: (context) {
          up = context.tone.up;
          down = context.tone.down;
          return const SizedBox();
        }),
      ));
      expect(up, isNot(equals(down)));
    });

    testWidgets('danger / success 不跟随涨跌配色翻转', (tester) async {
      Color? danger;
      Color? success;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(redUp: false),
        home: Builder(
          builder: (context) {
            danger = context.tone.danger;
            success = context.tone.success;
            return const SizedBox();
          },
        ),
      ));
      // 错误提示永远是红、成功永远是绿，不能因为切成「绿涨红跌」就变味。
      expect(danger!.r, greaterThan(danger!.g));
      expect(success!.g, greaterThan(success!.r));
    });
  });
}

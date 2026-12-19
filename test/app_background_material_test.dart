// 黄色双下划线回归护栏。
//
// 现象：区块浏览器、交易记录这类页面是**独立路由被 push 出去**的，本身
// 没有 Scaffold。Flutter 在缺少 Material 祖先时会把 DefaultTextStyle 退化成
// 「黄色双下划线」的告警样式，用户看到每个副标题、每个小字下面都有黄线。
//
// 修复：AppBackground（几乎所有页面的根容器）统一提供 Material。
// 本测试同时验证「对照组确实能复现问题」，避免退化成永远通过的空断言。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/widgets/common.dart';

/// 把一个无 Scaffold 的页面作为独立路由 push 出去，返回该页面内部
/// 实际继承到的 DefaultTextStyle。
Future<TextStyle> _pushAndRead(WidgetTester tester, Widget page) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => page,
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    ),
  );
  // page 里放了 Builder，导航过去后会记录该路由内部的 DefaultTextStyle。
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
  // 由 _probe 全局记录
  return _lastStyle!;
}

TextStyle? _lastStyle;

Widget _probe() => Builder(builder: (context) {
      _lastStyle = DefaultTextStyle.of(context).style;
      return const SizedBox.shrink();
    });

void main() {
  setUp(() => _lastStyle = null);

  testWidgets('对照组：裸 Container 的独立路由确实退化成黄色双下划线',
      (tester) async {
    final style = await _pushAndRead(
      tester,
      Container(child: _probe()),
    );
    // 框架告警样式：黄色 + 下划线 + 双线。
    expect(style.decoration, TextDecoration.underline,
        reason: '测试环境必须能复现问题，否则下面的修复断言没有意义');
    expect(style.decorationStyle, TextDecorationStyle.double);
  });

  testWidgets('AppBackground 提供 Material，独立路由下文字不再有黄色双下划线',
      (tester) async {
    final style = await _pushAndRead(
      tester,
      AppBackground(child: _probe()),
    );
    expect(style.decoration, isNot(TextDecoration.underline));
    expect(style.decorationStyle, isNot(TextDecorationStyle.double));
  });

  testWidgets('Material 是透明的，不遮挡背景渐变', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: AppBackground(child: _probe())),
    );
    final material = tester.widget<Material>(find.byType(Material).last);
    expect(material.type, MaterialType.transparency);
  });
}

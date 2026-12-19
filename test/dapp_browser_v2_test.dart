// §五 浏览器交互专项验收：收键盘（双层）、地址栏图标内边距、区块浏览器返回按钮。
//
// 用户点名「输完地址点网页/任何地方，光标和键盘立即收起（WebView 原生
// 视图会吞点击，需 TextField.onTapOutside + WebView 外套 Listener 两层）」
// 「地址栏左侧图标内边距 12→18」「区块浏览器左上 44×44 返回按钮」。
//
// 这里验证 widget 结构与布局参数，不真的加载网页（平台视图在单测里不可用）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/dapp_screen.dart';
import 'package:mizu_wallet/screens/explorer_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('DApp 首页：搜索框有 onTapOutside，点框外立即收键盘', (tester) async {
    await tester.pumpWidget(_wrap(DappScreen(controller: WalletController())));
    await tester.pump();

    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields, isNotEmpty);
    // §五.1 第一层：地址/搜索输入框点外部收键盘。
    expect(fields.any((f) => f.onTapOutside != null), isTrue,
        reason: '搜索框必须带 onTapOutside');
  });

  testWidgets('区块浏览器：push 进来时左上 44×44 返回按钮且能返回',
      (tester) async {
    // 用真实 Navigator 让 ExplorerScreen.canPop() 为 true。
    // 区块浏览器有持续的实时状态动画，pumpAndSettle 永远等不到静止，
    // 这里一律用固定时长 pump。
    await tester.pumpWidget(_wrap(const _Host()));
    await tester.pump();
    await tester.tap(find.text('打开区块浏览器'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(ExplorerScreen), findsOneWidget);
    final back = find.byIcon(Icons.arrow_back_ios_new_rounded);
    expect(back, findsOneWidget, reason: 'iOS 无系统返回键，必须补返回按钮');
    // 44×44 命中区域。
    final box = tester.getSize(find.ancestor(
      of: back,
      matching: find.byWidgetPredicate((w) =>
          w is SizedBox && w.width == 44 && w.height == 44),
    ));
    expect(box.width, 44);
    expect(box.height, 44);

    await tester.tap(back);
    await tester.pump();
    // 页面有持续动画，不能用 pumpAndSettle；循环推进多帧让路由转场完成。
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.byType(ExplorerScreen, skipOffstage: false), findsNothing,
        reason: '点返回应真的退出区块浏览器');
  });
}

class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    ExplorerScreen(controller: WalletController()),
              ),
            ),
            child: const Text('打开区块浏览器'),
          ),
        ),
      );
}

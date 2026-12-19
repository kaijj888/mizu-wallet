// 步骤进度条的回归。
//
// 事故：导入 / 观察这两页压根不在「创建四步」里，却照样画 `1/4` 的进度条，
// 永远停在 25% —— 用户原话「跟tm没用一样」。这里锁住两件事：
//   1. 导入 / 观察页不出现进度条，改为模式标签；
//   2. 创建流程里的进度条带「第 N / 4 步」，条才有意义。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/onboarding_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppTheme.dark(),
      home: child,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('导入钱包：没有假进度条，只有模式标签', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrap(OnboardingScreen(controller: WalletController())));
    await tester.pump();

    await tester.tap(find.text('导入已有钱包'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(LinearProgressIndicator), findsNothing, reason: '导入页不该有进度条');
    expect(find.text('导入模式'), findsOneWidget);
    // 提交按钮仍在，流程没被改坏。
    expect(find.text('验证并导入'), findsOneWidget);
  });

  testWidgets('观察钱包：同样没有假进度条', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrap(OnboardingScreen(controller: WalletController())));
    await tester.pump();

    await tester.tap(find.textContaining('观察'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('观察模式'), findsOneWidget);
  });

  testWidgets('创建流程：进度条带「第 1 / 4 步」', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrap(OnboardingScreen(controller: WalletController())));
    await tester.pump();

    await tester.tap(find.text('创建新钱包'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('第 1 / 4 步'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsWidgets);
  });
}

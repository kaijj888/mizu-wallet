/// 打狗平台主屏 UI 回归：三分区、发射入口、同名币提示、安全说明。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: child,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('三分区 Tab、发射入口与安全说明都渲染', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrap(Scaffold(
      body: LaunchpadScreen(
        controller: WalletController(),
        repository: const DemoLaunchpadRepository(),
      ),
    )));
    await tester.pump();
    // _load() 是异步的：列表只在 _loading=false 后渲染，需要真实事件循环驱动 future。
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();

    expect(find.text('打狗平台', skipOffstage: false), findsOneWidget);
    // 三个分区标题
    expect(find.text('新币', skipOffstage: false), findsWidgets);
    expect(find.text('即将打满', skipOffstage: false), findsWidgets);
    expect(find.text('已迁移', skipOffstage: false), findsWidgets);
    // 发射入口
    expect(find.text('发射代币', skipOffstage: false), findsWidgets);
    // 安全说明（为什么只有官方币）
    expect(find.text('为什么这里只有官方币', skipOffstage: false), findsOneWidget);
    // 数据源必须如实标注为「离线预览」，绝不伪装成链上实时。
    expect(find.text('离线预览', skipOffstage: false), findsWidgets);
    expect(find.textContaining('未接入官方 core 包', skipOffstage: false),
        findsWidgets);
    // 并且提供真正能接通链上的配置入口（否则链上路径是死代码）。
    expect(find.byTooltip('数据源设置', skipOffstage: false), findsOneWidget);
  });

  testWidgets('新币列表出现同名币警告，且两个 MIZU 并列展示', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrap(Scaffold(
      body: LaunchpadScreen(
        controller: WalletController(),
        repository: const DemoLaunchpadRepository(),
      ),
    )));
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();

    // 默认在「新币」分区，两个同名 MIZU 都在这一分区。
    // 标题带「· N」计数后缀，所以用包含匹配。
    expect(find.textContaining('发现同名币', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('绝不合并', skipOffstage: false), findsWidgets);
    // 同名币名称出现两次（卡片里）
    expect(find.text('Mizu Water', skipOffstage: false), findsNWidgets(2));
  });

  testWidgets('切换到「已迁移」分区后显示毕业池相关信息', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrap(Scaffold(
      body: LaunchpadScreen(
        controller: WalletController(),
        repository: const DemoLaunchpadRepository(),
      ),
    )));
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('已迁移', skipOffstage: false).first);
    await tester.pump();
    await tester.pumpAndSettle();

    // 已迁移分区说明
    expect(find.textContaining('流动性已迁移', skipOffstage: false), findsWidgets);
  });

  testWidgets('窄屏 320dp 不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrap(Scaffold(
      body: LaunchpadScreen(
        controller: WalletController(),
        repository: const DemoLaunchpadRepository(),
      ),
    )));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
  });
}

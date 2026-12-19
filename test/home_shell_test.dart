import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter/services.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/home_shell.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/screens/wallet_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';

import 'sui_fixtures.dart';

void main() {
  setUpAll(() {
    // 全局 mock（跨 zone 生效）：runAsync 里发起的 channel 调用也需要 handler
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => {'flutter.': <String, Object>{}},
    );
    // 用离线样本替换真实节点，断言渲染链路而不是网络
    SuiApi.instance.clientForTest = suiMockClient();
  });

  testWidgets('HomeShell 五个 tab 在 IndexedStack 中同步 build 不崩', (tester) async {
    final controller = WalletController();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: HomeShell(controller: controller),
    ));
    // IndexedStack 会同步构建全部 5 页，任何一页 build 抛异常此处即失败
    await tester.pump();
    expect(find.byType(HomeShell), findsOneWidget);
    // fake-async 环境下 http mock 的 future 需要真实事件循环驱动
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 800)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(HomeShell), findsOneWidget);
    // v4.7：第三个 tab 由「区块浏览器」改为「打狗平台」，
    // 区块浏览器移到「应用」页顶部作为钱包原生工具入口。
    // 所以这里不再断言 TPS（那是旧区块浏览器页的统计网格），
    // 改为验证新结构：打狗平台页已构建、三个分区标题都在。
    // IndexedStack 把非当前页放进 Offstage，必须关掉 skipOffstage 才找得到。
    expect(find.byType(LaunchpadScreen, skipOffstage: false), findsOneWidget,
        reason: '第三个 tab 应渲染打狗平台');
    expect(find.text('新币', skipOffstage: false), findsWidgets,
        reason: '打狗平台应有「新币」分区');
    expect(find.text('即将打满', skipOffstage: false), findsWidgets,
        reason: '打狗平台应有「即将打满」分区');
    expect(find.text('已迁移', skipOffstage: false), findsWidgets,
        reason: '打狗平台应有「已迁移」分区');
  });

  testWidgets('钱包页扫一扫只在主页出现一次，顶栏不再重复', (tester) async {
    // 回归护栏：扫一扫曾经同时出现在**顶栏**和**主页三宫格**里，
    // 同一个功能两个入口（用户反馈「顶部右上角的那个扫一扫难道不能删了」）。
    //
    // 现在：顶栏只保留网络标识，扫一扫统一放在主页三宫格。
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({
      'current_address': '0x1111111111111111111111111111111111111111111111111111111111111111',
    });
    final controller = WalletController();
    await controller.initialize();
    // 钱包页在 overview == null 时整块被 LoadingView 顶掉，三宫格不渲染，
    // 所以要先注入一份 overview 缓存。
    controller.cacheOverview(
      controller.address!,
      const WalletOverview(balances: [], objects: []),
    );

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: WalletScreen(controller: controller, onOpenActivity: () {}),
      ),
    ));
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await tester.pump();

    // 顶栏（账号 + 网络标识所在的那一行）不应该再有扫码图标。
    //
    // 判定方式：用「Mainnet」文字的位置定位顶栏行，
    // 顶栏行的下边界就是分界线 —— 扫码图标必须在它下面。
    final netText = find.text('Mainnet');
    expect(netText, findsOneWidget, reason: '顶栏应有网络标识');
    final topBarBottom = tester.getBottomRight(netText).dy + 12;

    final scanIcons = find.byIcon(Icons.qr_code_scanner_rounded);
    for (final e in scanIcons.evaluate()) {
      final box = tester.getRect(find.byWidget(e.widget));
      expect(
        box.top >= topBarBottom,
        isTrue,
        reason: '顶栏行（y < $topBarBottom）不应再有扫码图标（它在 y=${box.top}）',
      );
    }

    // 主页三宫格里必须有「扫一扫」这一格。
    expect(find.text('扫一扫'), findsOneWidget, reason: '主页三宫格应有「扫一扫」');
  });

  testWidgets('顶栏网络标识必须贴到屏幕右边缘', (tester) async {
    // 回归护栏：之前顶栏用了 `Flexible` 包账号区，Row 会先把剩余空间
    // 按 flex 比例分给它，于是「网络标识 + 扫一扫」被挤到屏幕中间，
    // 右边空出一大片（用户反馈「二维码和选择网络的跑到中间了」）。
    //
    // 现在顶栏只留网络标识，它必须贴在内容区右边缘。
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final controller = WalletController();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: WalletScreen(controller: controller, onOpenActivity: () {}),
      ),
    ));
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await tester.pump();

    final netText = find.text('Mainnet');
    expect(netText, findsOneWidget, reason: '顶栏应有网络标识');

    final screenWidth = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    final netRight = tester.getTopRight(netText).dx;
    // 页面左右各留 AppSpace.page = 20dp 的边距，
    // 网络 chip 内部还有 ~9dp 内边距，所以右边界落在屏宽 - 30dp 左右是正常的。
    //
    // 回归要防的是「按钮组被挤到屏幕中间」：
    // 旧实现里顶栏用 `Flexible` 包账号区，Row 把剩余空间先分给它，
    // 右侧按钮组就停在了屏幕中间（右边距一两百 dp）。
    // 这里用 40dp 作为阈值：正常是 30dp，被挤走时是 100dp+。
    expect(
      screenWidth - netRight,
      lessThan(40),
      reason: '网络标识应贴近内容区右边缘，实际右边距 ${screenWidth - netRight}dp（屏宽 $screenWidth）',
    );
  });

  testWidgets('钱包页「合约工坊」入口只出现一次', (tester) async {
    // 回归护栏：钱包页曾经在两处放合约工坊入口 ——
    // hero 三宫格里的一个小按钮（图标 Icons.code_rounded）
    // + 下面一整张「合约工坊」卡片（图标 Icons.construction_rounded），
    // 同一个功能出现两次（用户反馈「合约工坊怎么有 2 个」）。
    // 现在只保留下面那张信息更全的卡片，hero 三宫格换成了「收款码」。
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final controller = WalletController();
    // 钱包页在 overview == null 时会用 LoadingView 把整个 hero 顶掉，
    // 合约工坊卡片根本不渲染 —— 所以要先让 controller 有地址，
    // 再预注入一份 overview 缓存，让页面直接走「已加载」分支。
    SharedPreferences.setMockInitialValues({
      'current_address': '0x1111111111111111111111111111111111111111111111111111111111111111',
    });
    await controller.initialize();
    controller.cacheOverview(
      controller.address!,
      const WalletOverview(balances: [], objects: []),
    );

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: WalletScreen(controller: controller, onOpenActivity: () {}),
      ),
    ));
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
    await tester.pump();

    expect(
      find.byIcon(Icons.code_rounded),
      findsNothing,
      reason: 'hero 三宫格不应再有合约工坊入口（与下方独立卡片重复）',
    );
    // 保留的那张卡片图标要在。
    expect(
      find.byIcon(Icons.construction_rounded),
      findsOneWidget,
      reason: '钱包页应保留合约工坊独立卡片',
    );
  });
}

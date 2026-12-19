// 详情页图表的「生命周期」护栏。
//
// 两件事会让图表体验断崖式变差，而且都只在不看代码时才会发现：
//
// 1. `TabBarView` 默认销毁滑出视口的子页 —— 切到「基础信息」再切回来，
//    K 线整棵重建：光标、缩放、平移全丢，还要重排一次。这里用 State
//    实例同一性锁住「不重建」。
// 2. 这个页面每个 setState（输入金额、切滑点、报价回填、开关法币）都会
//    重建整页。图表卡里有 6 个 AnimatedContainer chip，必须靠 widget
//    实例复用来跳过这棵子树，否则每敲一个数字就重排一遍。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_prefs.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/launch_simple_chart.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LaunchpadConfig.instance.configureForTest();
    LaunchpadPrefs.instance.configureForTest(
      quickAmounts: LaunchpadPrefs.defaultQuickAmounts,
      slippageBps: 500,
    );
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: LaunchDetailScreen(
        controller: WalletController(),
        coin: kDemoLaunchCoins.first,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> tapMainTab(WidgetTester tester, String label) async {
    await tester.tap(find.descendant(
      of: find.byKey(const ValueKey<String>('launch-main-tabs')),
      matching: find.text(label),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('切到基础信息再切回来：K 线 State 不重建（光标/缩放不丢）',
      (tester) async {
    await pump(tester);
    final before = tester.state(find.byType(LaunchSimpleChart));

    await tapMainTab(tester, '基础信息');
    // 保活生效时，图表仍在树里（只是被 PageView 挪到视口外）。
    expect(find.byType(LaunchSimpleChart, skipOffstage: false),
        findsOneWidget);

    await tapMainTab(tester, '图表');
    final after = tester.state(find.byType(LaunchSimpleChart));
    expect(identical(before, after), isTrue,
        reason: '切 Tab 把图表销毁重建了，视图状态会全部丢失');
  });

  testWidgets('父级 setState（切价格/市值）不重建图表卡', (tester) async {
    await pump(tester);
    final before =
        tester.widget<LaunchSimpleChart>(find.byType(LaunchSimpleChart));

    // 点顶部价格区：切「价格 ⇄ 市值」，只影响表头。
    await tester.tap(find.text('现价').first);
    await tester.pump(const Duration(milliseconds: 200));

    final after =
        tester.widget<LaunchSimpleChart>(find.byType(LaunchSimpleChart));
    expect(identical(before, after), isTrue,
        reason: '父级 setState 把图表 widget 也重建了，实例没复用');
  });
}

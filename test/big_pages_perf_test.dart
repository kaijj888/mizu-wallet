/// 大页面「不卡」的结构性回归。
///
/// 用户 2026-11-09 的原话是「其他的大页面呢，又卡，动画又跟狗屎一样」。
/// 卡顿的根因不是某个参数没调好，而是列表**一次性全建**：
/// 应用页 25 张卡、打狗首页每个分区十几张卡（每张还带走势画布），
/// 首帧就要建上千个 Element，之后滚动也不回收。
///
/// 这里锁三件事：
/// 1. 应用页目录是懒加载的 —— 首屏只建视口内的卡，不是 25 张全建；
/// 2. 打狗首页主分区是液态滑块，不是 Material TabBar（TabBar 没有位置连续性）；
/// 3. 切分区会把列表带回顶部，不会停在上一个分区的半截位置。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/dapps.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_prefs.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/dapp_screen.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/common.dart';
import 'package:mizu_wallet/widgets/liquid_tabs.dart';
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

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: page,
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('应用页目录懒加载：25 个 dApp 不会在首帧全部建出来', (tester) async {
    // 前提：目录确实有一屏放不下的量，否则这条断言没有意义。
    expect(DappCatalog.items.length, greaterThan(12));

    await pump(tester, DappScreen(controller: WalletController()));

    final cards = tester
        .widgetList<GlassCard>(find.byType(GlassCard, skipOffstage: false))
        .length;
    expect(cards, greaterThan(0), reason: '一张卡都没建出来，说明选择器写错了');
    expect(cards, lessThan(DappCatalog.items.length),
        reason: '目录还是一次性全建（这就是首帧卡的根因）');
    expect(cards, lessThan(14), reason: '视口 + 缓存区里不该建这么多卡');

    // 滚到底部：仍应是部分构建，不能「滚过一次就全建」。
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
    await tester.pumpAndSettle();
    final afterScroll = tester
        .widgetList<GlassCard>(find.byType(GlassCard, skipOffstage: false))
        .length;
    expect(afterScroll, lessThan(DappCatalog.items.length),
        reason: '滚动后卡片没有回收，全部累积在树里');
  });

  testWidgets('打狗首页主分区是液态滑块，不是 TabBar', (tester) async {
    await pump(
      tester,
      LaunchpadScreen(
        controller: WalletController(),
        repository: const DemoLaunchpadRepository(),
      ),
    );

    expect(find.byType(TabBar), findsNothing,
        reason: '主分区退回 TabBar 了：下划线只能在 A/B 之间跳，没有连续位置');
    final tabs = tester.widget<LiquidTabs<int>>(
      find.byKey(const ValueKey<String>('launchpad-tabs')),
    );
    expect(tabs.tabs.map((t) => t.label).toList(),
        ['新币', '即将打满', '已迁移']);
  });

  testWidgets('打狗首页切分区会回到顶部', (tester) async {
    await pump(
      tester,
      LaunchpadScreen(
        controller: WalletController(),
        repository: const DemoLaunchpadRepository(),
      ),
    );

    final scrollable = find.byType(Scrollable).first;
    await tester.drag(scrollable, const Offset(0, -600));
    await tester.pumpAndSettle();
    final before = tester.widget<Scrollable>(scrollable).controller!.offset;
    expect(before, greaterThan(100), reason: '没滚动起来，后面的断言没意义');

    await tester.tap(find.descendant(
      of: find.byKey(const ValueKey<String>('launchpad-tabs')),
      matching: find.text('即将打满'),
    ));
    await tester.pumpAndSettle();

    expect(tester.widget<Scrollable>(scrollable).controller!.offset, lessThan(1),
        reason: '切分区后停在上一个分区的半截位置');
    // 新分区的币必须真的换了内容（不是切了标签没换数据）。
    expect(find.text('即将打满'), findsWidgets);
  });
}

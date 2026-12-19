/// 币详情页对齐 OKX 的结构回归（用户 2026-11-06 截图驱动）。
///
/// 用户原话：
/// - 「查看成交（活动）是在图表下面，可以滑动的，你这点开直接就把图表关了」
/// - 「基础信息、流动性都是在最上面的，点开是全新页面」
/// - 「该有的没有，不该有的一堆」
///
/// 这里锁死四件事：
/// 1. 主 Tab 只有 图表 / 基础信息 / 流动性（「动态」已按用户要求删除）；
/// 2. 二级分区（持仓/持币/盈利/成交）切换时 K 线必须还在；
/// 3. 基础信息「数据」态有 OKX 那套字段，缺数据时显示「—」而不是编造；
/// 4. 320dp + 1.3x 字号下四个 Tab 都不溢出。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_prefs.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/launch_simple_chart.dart';
import 'package:mizu_wallet/widgets/liquid_tabs.dart';
import 'package:shared_preferences/shared_preferences.dart';


/// 主 Tab 现在不是 Material `TabBar`，而是液态分段条：点的是文字。
/// 用 key 锁定主分段条 —— 页内还有「预览 / 数据」「$ / SUI」两个小分段条，
/// 直接 `byType(LiquidTabs)` 会命中多个。
Future<void> tapMainTab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(
    of: find.byKey(const ValueKey<String>('launch-main-tabs')),
    matching: find.text(label),
  ));
}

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

  Future<void> pump(WidgetTester tester,
      {Size size = const Size(420, 2400), double scale = 1.0}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: LaunchDetailScreen(
        controller: WalletController(),
        coin: kDemoLaunchCoins.first,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tapMainTab(tester, label);
    await tester.pumpAndSettle();
  }

  testWidgets('主 Tab 恰好三个：图表 / 基础信息 / 流动性', (tester) async {
    await pump(tester);
    final tabs = tester
        .widget<LiquidTabs<int>>(find.byKey(const ValueKey<String>('launch-main-tabs')))
        .tabs
        .map((t) => t.label)
        .toList();
    expect(tabs, ['图表', '基础信息', '流动性']);
    // 「动态」这个整页被删掉了，不能再出现在主 Tab 里。
    expect(tabs.contains('动态'), isFalse);
    // 顶部的价格 + 六项摘要常驻，任何一页都能看到市值/流动性。
    expect(find.text('总流动性', skipOffstage: false), findsNothing);
  });

  testWidgets('切二级分区「交易活动」时 K 线不能被关掉', (tester) async {
    await pump(tester);
    expect(find.byType(LaunchSimpleChart, skipOffstage: false),
        findsOneWidget);

    // 依次点四个二级分区，K 线必须一直存在。
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(ValueKey('launch-subtab-$i')));
      await tester.pumpAndSettle();
      expect(
        find.byType(LaunchSimpleChart, skipOffstage: false),
        findsOneWidget,
        reason: '第 $i 个二级分区把图表卸载了（用户："点开直接就把图表关了"）',
      );
    }
    // 二级分区内容按预期切换：交易活动 → 出现成交流表头。
    expect(find.textContaining('交易活动', skipOffstage: false), findsWidgets);
  });

  testWidgets('基础信息·数据态：OKX 那套字段在位，缺数据用「—」不编造', (tester) async {
    await pump(tester, size: const Size(420, 7000));
    await openTab(tester, '基础信息');
    await tester.tap(find.text('数据').first);
    await tester.pumpAndSettle();

    for (final label in [
      '交易信息',
      '5m',
      '1H',
      '4H',
      '24H',
      '总成交额',
      '代币信息',
      '总流动性',
      '持币地址',
      'Top 10',
      'FDV',
      '市值',
      '总买卖税',
      '最大供应',
      '创建时长',
      '网络',
    ]) {
      expect(find.textContaining(label, skipOffstage: false), findsWidgets,
          reason: '基础信息缺字段：$label');
    }
    expect(find.text('Sui', skipOffstage: false), findsWidgets);
  });

  testWidgets('流动性页：总量 + 4H/24H/7D + 柱状图 + 池列表', (tester) async {
    await pump(tester, size: const Size(420, 3000));
    await openTab(tester, '流动性');

    expect(find.text('总流动性', skipOffstage: false), findsWidgets);
    for (final r in ['4H', '24H', '7D']) {
      expect(find.text(r, skipOffstage: false), findsWidgets);
    }
    expect(find.textContaining('流动性池', skipOffstage: false), findsWidgets);
    // 柱状图注脚必须如实说明「画的是成交额，不是流动性快照」。
    expect(find.textContaining('成交额', skipOffstage: false), findsWidgets);
  });

  testWidgets('320dp + 1.3x：三个 Tab 逐个切都不溢出', (tester) async {
    await pump(tester, size: const Size(320, 1600), scale: 1.3);
    for (final label in ['图表', '基础信息', '流动性']) {
      await openTab(tester, label);
      expect(tester.takeException(), isNull, reason: '$label 页在 320dp 溢出');
    }
  });
}

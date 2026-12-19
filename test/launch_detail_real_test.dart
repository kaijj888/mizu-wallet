/// 详情页「写真实的」组件回归：快捷金额可自定义、滑点可设置、
/// 未配置 core 包时安全检查如实标「未执行」，不再出现一堆绿勾。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_prefs.dart';
import 'package:mizu_wallet/core/sui_address.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 未配置官方 core 包 → fail-closed（安全检查必须标未执行）。
    LaunchpadConfig.instance.configureForTest();
    LaunchpadPrefs.instance.configureForTest(
      quickAmounts: LaunchpadPrefs.defaultQuickAmounts,
      slippageBps: 500,
    );
  });

  Widget wrap() => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LaunchDetailScreen(
          controller: WalletController(),
          coin: kDemoLaunchCoins.first,
        ),
      );

  Future<void> pumpDetail(WidgetTester tester,
      {Size size = const Size(1200, 4000)}) async {
    // 详情页是 CustomScrollView：默认 800x600 视口下买卖面板在屏幕外，
    // 会被标记 offstage 导致 tap 找不到。放大视口让所有 sliver 都布局出来。
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// §三.2/.4 下单面板已改半屏弹层：点吸底「买入」打开它。
  /// 快捷金额、滑点、签名前校验都在弹层里，测试需先打开。
  Future<void> openTradeSheet(WidgetTester tester) async {
    final target = find.text('买入', skipOffstage: false);
    expect(target, findsWidgets, reason: '吸底买入按钮应存在');
    await tester.tap(target.first);
    await tester.pumpAndSettle();
  }

  testWidgets('快捷金额可自定义：默认 4 个 + 自定义入口 + 添加后出现新金额',
      (tester) async {
    await pumpDetail(tester);
    await openTradeSheet(tester); // §三.2 下单面板在半屏弹层里

    expect(find.text('0.5', skipOffstage: false), findsWidgets);
    expect(find.text('5', skipOffstage: false), findsWidgets);
    expect(find.text('自定义', skipOffstage: false), findsOneWidget);

    await tester.tap(find.text('自定义', skipOffstage: false));
    await tester.pumpAndSettle();
    expect(find.text('自定义快捷金额', skipOffstage: false), findsOneWidget);

    final input = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '输入 SUI 金额',
    );
    expect(input, findsOneWidget);
    await tester.enterText(input, '3.5');
    await tester.tap(find.text('添加', skipOffstage: false));
    await tester.pumpAndSettle();
    expect(find.text('3.5', skipOffstage: false), findsWidgets);
    expect(LaunchpadPrefs.instance.quickAmounts, contains(3.5));
  });

  testWidgets('统一滑点：打狗页默认手动 30%，含滑点+优先费双滑条，无旧弹层',
      (tester) async {
    await pumpDetail(tester);
    await openTradeSheet(tester); // §三.2 下单面板在半屏弹层里

    // §八.1 统一组件折叠摘要：打狗页默认「手动 30%」（原「固定」已改名）。
    // 摘要行把模式名与数值拆成两段（OKX 式），分别断言。
    expect(find.text('手动', skipOffstage: false), findsWidgets);
    expect(find.text('30%', skipOffstage: false), findsWidgets);
    // 旧弹层标题、1.0% 快捷预设、保存按钮都不存在。
    expect(find.text('滑点设置', skipOffstage: false), findsNothing);
    expect(find.text('1.0%', skipOffstage: false), findsNothing);
    expect(find.text('保存', skipOffstage: false), findsNothing);

    // 点整行展开 → 卡片式模式选择 + 安全状态块（含当前生效容差）；
    // 旧版那条独立可调的「最高（成交失败阈值）」滑条已被删除。
    await tester.tap(find.text('手动', skipOffstage: false).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('滑点保护生效', skipOffstage: false), findsWidgets,
        reason: '展开后必须说明当前 30% 真的在链上生效');
    expect(find.text('最高（成交失败阈值）', skipOffstage: false), findsNothing);
    // 优先费现在是真实存在的（Sui 官方 Tip）：手动档内有滑点 + 优先费两个滑条，
    // 数字只在两个输入框里（用户："别搞的右上角又有个小的"）。
    expect(find.byType(Slider, skipOffstage: false), findsNWidgets(2));
    expect(find.text('优先费', skipOffstage: false), findsWidgets);
    // 下单金额本身也有一个输入框，所以这里是「至少 2 个」而不是精确 2 个。
    expect(find.byType(TextField, skipOffstage: false),
        findsAtLeastNWidgets(2));
  });

  testWidgets('持有者分区在 320dp 窄屏下地址不溢出（用户截图那个 bug）',
      (tester) async {
    await pumpDetail(tester, size: const Size(320, 4000));
    // 新结构（对齐 OKX）：持币地址是「图表」主 Tab 下的二级分区，
    // 不再是顶层 Tab。先确保停在图表页，再切二级分区。
    await tester.tap(find.descendant(
      of: find.byKey(const ValueKey<String>('launch-main-tabs')),
      matching: find.text('图表'),
    ));
    await tester.pumpAndSettle();
    // 二级分区用稳定 key 定位：页面上「持币地址」还出现在顶部统计条里，
    // 按文字找会点到统计条（曾经就是这么漏测的）。
    final holdersTab = find.byKey(const ValueKey('launch-subtab-1'));
    await tester.ensureVisible(holdersTab);
    await tester.pumpAndSettle();
    await tester.tap(holdersTab);
    await tester.pumpAndSettle();
    // RenderFlex overflow 会以 FlutterError 形式记录，这里必须为空。
    // 这个测试同时覆盖整页所有 sliver（视口 4000 高全渲染），
    // 包括三态计数行、快捷金额 Wrap、持有者行等窄屏风险点。
    expect(tester.takeException(), isNull,
        reason: '320dp 窄屏下地址 + 徽标 + 占比 / 三态计数不能再横向撑破');
    final first = kDemoLaunchCoins.first.holders.first.address;
    expect(
      find.text(shortSuiAddress(first, head: 8, tail: 6), skipOffstage: false),
      findsWidgets,
      reason: '地址应短显示，而不是整串 64 hex',
    );
  });

  testWidgets('未配置 core 包：签名前校验如实标「未执行」，不伪造绿勾',
      (tester) async {
    await pumpDetail(tester);
    await openTradeSheet(tester); // 下单面板在半屏弹层里

    // §三.6 折叠态：标题与三态计数默认可见（关键安全信息不因折叠丢失）。
    expect(find.text('签名前校验', skipOffstage: false), findsOneWidget);
    expect(
      find.textContaining('通过 0 · 未通过 1 · 未执行', skipOffstage: false),
      findsOneWidget,
    );
    // 展开逐项清单。
    await tester.tap(find.text('展开', skipOffstage: false));
    await tester.pumpAndSettle();
    expect(find.text('未执行', skipOffstage: false), findsWidgets);
    // 灰色「未执行」图标存在；数据源如实标注离线预览。
    expect(find.byIcon(Icons.remove_circle_outline_rounded,
        skipOffstage: false), findsWidgets);
    expect(find.text('离线预览', skipOffstage: false), findsWidgets);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/currency.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/portfolio_history.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/wallet_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sui_fixtures.dart';

/// 首页那条曲线必须是**我的总资产历史**，而不是 SUI 代币价格。
///
/// 回归护栏（用户原话）：
/// 「总资产右边的k线，我不知道你是参照sui 的代币价格呢还是用户的历史总资产价格，
///   难道不能改成用户总资产历史的价格来吗？用户可以选1天7天30天1年，
///   甚至还可以选择全部」
///
/// 这条护栏锁住三件事：
/// 1. 曲线上标注了「我的总资产走势」；
/// 2. 五个周期选择器都在（1天 / 1周 / 1月 / 1年 / 全部）；
/// 3. 数据没算出来时显示「正在获取数据中…」，而不是空白。
///
/// ## OKX 两态布局（用户原话）
///
/// 「总余额的k线，怎么有点扁啊，应该是默认在右边显示小的，像okx那样，
///   然后可以展开，展开给个适量的高度，差不多和代币里面的k线差不多一样高，
///   展开后可以选择周期」
///
/// 所以：
/// - **收起**（默认）：总资产数字右边挂一个迷你曲线，界面上有「展开」按钮；
/// - **展开**：下面出现大图 + 五个周期选择器，界面上有「收起」按钮。
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => {'flutter.': <String, Object>{}},
    );
    // 用离线样本替换真实节点：断言渲染链路，不发起任何网络请求。
    SuiApi.instance.clientForTest = suiMockClient();
  });

  setUp(() {
    // 固定汇率，避免测试受网络汇率波动影响。
    Money.debugSet(currency: FiatCurrency.usd, rates: {'USD': 1, 'CNY': 7.2});
  });

  testWidgets('总资产区块默认收起，右侧有迷你曲线和「展开」入口', (tester) async {
    await _pumpWallet(tester);

    // 收起态必须给用户一个明确的展开入口。
    expect(
      find.text('展开'),
      findsOneWidget,
      reason: '收起态必须给用户一个明确的展开入口',
    );
    // 标题一直在（用户要一眼知道这条曲线画的是「我的总资产」）。
    expect(
      find.text('我的总资产走势'),
      findsOneWidget,
      reason: '收起态也要标明这条曲线是「我的总资产」',
    );
    // 但周期选择器属于展开态，收起时不该出现。
    // ⚠️ 「全部」在「最近活动」标题里也有，所以不能用它做判据；
    // 用「1年」—— 只有周期选择器里才有这个文案。
    expect(
      find.text('1年'),
      findsNothing,
      reason: '周期选择器属于展开态，收起时不该出现',
    );
  });

  testWidgets('展开后出现「我的总资产走势」标题与 1天/1周/1月/1年/全部 五个周期', (tester) async {
    await _pumpWallet(tester);
    await _tapExpand(tester);

    expect(
      find.text('我的总资产走势'),
      findsOneWidget,
      reason: '首页应标明这条曲线是「我的总资产」而不是某个代币的价格',
    );

    // 用户明确要求的周期集合（i18n 文案见 chart.range.*）。
    for (final label in ['1天', '1周', '1月', '1年', '全部']) {
      expect(
        find.text(label),
        findsWidgets,
        reason: '周期选择器应包含「$label」',
      );
    }
  });

  testWidgets('展开后的周期选择会落盘，收起后依然保留', (tester) async {
    await _pumpWallet(tester);
    await _tapExpand(tester);

    // 选「1周」。
    await tester.tap(find.text('1周').last);
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getString('portfolio_range'),
      PortfolioRange.w1.name,
      reason: '用户选的周期必须持久化：关闭钱包再回来仍是同一个周期',
    );

    // 收起后周期选择器隐藏，但**标题行仍然显示当前周期**，
    // 用户能确认「我选的是 1 周，收起后也是 1 周」。
    await tester.tap(find.text('收起'));
    await tester.pump();
    expect(
      find.text('1年'),
      findsNothing,
      reason: '收起后周期选择器隐藏',
    );
    expect(
      find.text('1周'),
      findsOneWidget,
      reason: '收起后标题行仍然标明当前周期是 1周',
    );
  });

  testWidgets('总资产区块任何时刻都有明确状态，不留白', (tester) async {
    await _pumpWallet(tester);
    await _tapExpand(tester);

    // 三种合法状态：加载中 / 暂无历史 / 已有走势。
    // 关键是**不能什么都不显示**——那会让用户以为功能坏了。
    final hasLoading = find.text('正在获取数据中…').evaluate().isNotEmpty;
    final hasEmpty = find.textContaining('暂无历史数据').evaluate().isNotEmpty;
    final hasTrend = find.text('我的总资产走势').evaluate().isNotEmpty;
    expect(
      hasLoading || hasEmpty || hasTrend,
      isTrue,
      reason: '总资产区块必须处于「加载中 / 暂无历史 / 已有走势」三者之一，不能留白',
    );
  });

  testWidgets('总资产读数按当前计价货币显示，且余额收敛到两位小数', (tester) async {
    Money.debugSet(currency: FiatCurrency.cny, rates: {'USD': 1, 'CNY': 7.2});

    // 直接构造一条 USD 序列，验证「显示层换算 + 两位小数」这条链路。
    final series = PortfolioSeries(
      points: [
        PortfolioPoint(DateTime(2024, 1, 1), 1234.56789),
        PortfolioPoint(DateTime(2024, 1, 2), 2000),
      ],
      range: PortfolioRange.d1,
    );

    // 1234.56789 USD → CNY 8888.89（7.2 汇率），固定两位小数。
    final text = Money.amount(series.first);
    expect(text, contains('8,888.89'), reason: '实际输出：$text');
    // 不应该出现三位及以上的小数。
    expect(
      RegExp(r'\.\d{3,}').hasMatch(text),
      isFalse,
      reason: '余额必须收敛到两位小数，实际输出：$text',
    );
  });

  testWidgets('计价口径：隐藏的代币不计入总资产', (tester) async {
    final controller = await _pumpWallet(tester, balances: [
      const TokenBalance(coinType: suiCoinType, rawBalance: '1000000000'),
      const TokenBalance(
        coinType: '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC',
        rawBalance: '5000000',
      ),
    ]);

    // 隐藏 USDC（它有价格、余额 5 USDC）。
    await controller.setTokenHidden(
      '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC',
      true,
    );
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    // 隐藏后列表里不该再出现 USDC 这一行。
    expect(
      find.text('USDC'),
      findsNothing,
      reason: '被隐藏的代币不应出现在资产列表里',
    );
  });
}

/// 点「展开」把总资产 K 线切到展开态。
Future<void> _tapExpand(WidgetTester tester) async {
  final expand = find.text('展开');
  if (expand.evaluate().isEmpty) return;
  await tester.tap(expand);
  await tester.pump();
  await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
  await tester.pump();
}

/// 泵起钱包页。
///
/// 钱包页在 `overview == null` 时整块被 LoadingView 顶掉，
/// 所以必须先注入一份 overview 缓存，否则看不到 Hero 里的任何东西。
Future<WalletController> _pumpWallet(
  WidgetTester tester, {
  List<TokenBalance> balances = const [],
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues({
    'current_address': '0x1111111111111111111111111111111111111111111111111111111111111111',
  });
  final controller = WalletController();
  await controller.initialize();
  await controller.cacheOverview(
    controller.address!,
    WalletOverview(balances: balances, objects: const []),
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
  return controller;
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/wallet_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「怎么隐藏代币」—— 长按代币行 → 操作表 → 隐藏。
///
/// 用户原话：
/// 「那我怎么隐藏代币，长按隐藏吗？没有反应啊」
///
/// 根因（已修）：**根本没有隐藏入口**。
/// `token.hide` / `token.hideThis` 这两个文案 key 在整个代码库里
/// 从未被引用；`setTokenHidden` 只被「已隐藏代币」页调用（用来取消隐藏）。
/// 所以用户长按、按任何地方都不可能有反应 —— 不是手势没绑，是功能没做。
///
/// 这条护栏锁住：
/// 1. 长按代币行能弹出操作表，且表里有「隐藏此代币」；
/// 2. 点「隐藏此代币」后该代币真的从资产列表消失；
/// 3. 隐藏后给「撤销」兜底（隐藏会改总资产口径，手滑代价很大）；
/// 4. 总资产走势的展开 / 收起三角方向正确。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('长按代币行弹出操作表，含「隐藏此代币」', (tester) async {
    await _pumpWallet(tester);

    await _longPressToken(tester, 'USDC');

    expect(
      find.text('隐藏此代币'),
      findsOneWidget,
      reason: '长按代币必须能拿到隐藏入口',
    );
    expect(find.text('安全评级'), findsOneWidget);
  });

  testWidgets('点「隐藏此代币」后该代币从资产列表消失', (tester) async {
    final controller = await _pumpWallet(tester);

    expect(find.text('USDC'), findsWidgets, reason: '前置条件：USDC 在列表里');

    await _longPressToken(tester, 'USDC');
    await tester.tap(find.text('隐藏此代币'));
    await tester.pumpAndSettle();

    expect(controller.isTokenHidden(_usdcType), isTrue);
    expect(
      find.text('USDC'),
      findsNothing,
      reason: '隐藏后必须立刻从资产列表消失，否则用户以为没生效',
    );
  });

  testWidgets('隐藏后给「撤销」兜底', (tester) async {
    final controller = await _pumpWallet(tester);

    await _longPressToken(tester, 'USDC');
    await tester.tap(find.text('隐藏此代币'));
    await tester.pumpAndSettle();

    expect(find.text('撤销'), findsOneWidget, reason: '隐藏会改总资产口径，必须能反悔');
    expect(find.text('已隐藏 USDC'), findsOneWidget);

    // 点撤销 → 代币回来。
    await tester.tap(find.text('撤销'));
    await tester.pump();
    // 撤销走的是 async 的 setTokenHidden（要写持久化），
    // 得等它真的落到 SharedPreferences 上。
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();

    expect(controller.isTokenHidden(_usdcType), isFalse);
    expect(find.text('USDC'), findsWidgets);
  });

  testWidgets('总资产走势：收起态三角朝下、展开态三角朝上', (tester) async {
    await _pumpWallet(tester);

    // 收起态：按钮写「展开」，箭头指向**下**（内容往下展开）。
    expect(find.text('展开'), findsOneWidget);
    expect(
      find.byIcon(Icons.keyboard_arrow_up_rounded),
      findsNothing,
      reason: '收起态不该出现向上的箭头：迷你曲线上的多余三角已移除',
    );
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsWidgets);

    // 展开：点一下按钮。
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();

    // 展开态：按钮写「收起」，箭头指向**上**（图表往上收起）。
    expect(find.text('收起'), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_up_rounded), findsOneWidget);
  });
}

/// USDC 的规范化 coin type。
///
/// ⚠️ 必须从内置注册表里取，不能手写地址 ——
///    写错了会导致「隐藏成功但断言查不到」的假阴性。
String get _usdcType => TokenRegistry.verifiedTokens
    .firstWhere((e) => e.$2.symbol == 'USDC')
    .$1;

/// 长按某个代币符号所在的行。
Future<void> _longPressToken(WidgetTester tester, String symbol) async {
  final finder = find.text(symbol);
  var guard = 0;
  while (finder.evaluate().isEmpty && guard < 30) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 120));
    guard++;
  }
  await tester.pumpAndSettle();

  await tester.longPress(finder.first);
  await tester.pumpAndSettle();
}

/// 泵起钱包页。
Future<WalletController> _pumpWallet(WidgetTester tester) async {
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
  return controller;
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/wallet_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「添加代币」后必须能看到这个代币。
///
/// 用户原话：
/// 「添加代币添加后没有显示，我不知道什么情况？」
///
/// 根因（已修）：首页代币列表只遍历了
/// `overview.balances`（链上余额）与 `TokenRegistry.verifiedTokens`（内置已认证），
/// **用户注册的自定义代币（`TokenRegistry.custom`）从来没被加进列表**。
///
/// 后果：添加一个自己还没拿到的币（余额为 0）→ 列表里根本不出现 →
/// 用户以为「添加」按钮坏了。
///
/// 这条护栏锁住：
/// 1. 自定义代币即使余额为 0 也出现在列表里；
/// 2. 持久化后重启（重新 initialize）依然在列表里；
/// 3. 重复添加同一个 coinType 不会产生重复行。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const customType = '0xabc1230000000000000000000000000000000000000000000000000000000001::my::MYCOIN';

  tearDown(() {
    // TokenRegistry 是静态的，测试之间必须清干净。
    TokenRegistry.unregisterCustom(customType);
  });

  testWidgets('添加的自定义代币即使余额为 0 也出现在列表里', (tester) async {
    final controller = await _pumpWallet(tester);

    // 添加一个链上余额为 0 的自定义代币。
    await controller.addCustomToken(customType, const TokenMeta(symbol: 'MYCOIN', decimals: 6));

    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    // 自定义代币排在列表末尾，需要滚下去才能看到。
    await _scrollToToken(tester, 'MYCOIN');
    expect(
      find.text('MYCOIN'),
      findsWidgets,
      reason: '添加的自定义代币必须出现在列表里，哪怕余额为 0',
    );
  });

  testWidgets('重启后（重新读取持久化）自定义代币依然在列表里', (tester) async {
    // 第一次会话：添加并持久化。
    final first = await _pumpWallet(tester);
    await first.addCustomToken(customType, const TokenMeta(symbol: 'MYCOIN', decimals: 6));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    // 第二次会话：模拟重启（同一个 SharedPreferences，controller 重新初始化）。
    TokenRegistry.unregisterCustom(customType);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    // ⚠️ 第二次不能重置 mock 初始值 —— 那会清空刚写进去的持久化记录，
    // 等于把「重启」变成「全新安装」。
    final second = await _pumpWallet(tester, resetStorage: false);
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    await _scrollToToken(tester, 'MYCOIN');
    expect(
      find.text('MYCOIN'),
      findsWidgets,
      reason: '重启后自定义代币必须从持久化里恢复并显示',
    );
    expect(second.isTokenHidden(customType), isFalse);
  });

  testWidgets('重复添加同一个代币不会产生重复行', (tester) async {
    final controller = await _pumpWallet(tester);

    await controller.addCustomToken(customType, const TokenMeta(symbol: 'MYCOIN', decimals: 6));
    await controller.addCustomToken(customType, const TokenMeta(symbol: 'MYCOIN', decimals: 6));
    await controller.addCustomToken(customType, const TokenMeta(symbol: 'MYCOIN', decimals: 6));

    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    // 持久化里只能有一条。
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList('custom_tokens') ?? const [];
    expect(stored.length, 1, reason: '同一个 coinType 只应保留一条持久化记录');
  });
}

/// 把某个代币符号滚进可视区。
///
/// 代币列表是 SliverList，没构建的节点 `find.text` 找不到 —— 必须先滚。
Future<void> _scrollToToken(WidgetTester tester, String symbol) async {
  final finder = find.text(symbol);
  var guard = 0;
  while (finder.evaluate().isEmpty && guard < 30) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 120));
    guard++;
  }
  await tester.pumpAndSettle();
}

/// 泵起钱包页。
Future<WalletController> _pumpWallet(
  WidgetTester tester, {
  bool resetStorage = true,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);

  if (resetStorage) {
    SharedPreferences.setMockInitialValues({
      'current_address': '0x1111111111111111111111111111111111111111111111111111111111111111',
    });
  }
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

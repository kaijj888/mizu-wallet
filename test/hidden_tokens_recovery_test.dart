import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/hidden_tokens_screen.dart';
import 'package:mizu_wallet/screens/wallet_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「我隐藏了代币，那我如何找到我已隐藏的代币？」
///
/// 用户原话（附截图）：
/// 「我隐藏了代币，那我如何找到我已隐藏的代币？」
/// 「我tm隐藏认证有余额的也这样」
///
/// 截图暴露了三个**互相叠加**的缺陷：
///
/// 1. **隐藏列表只从 `balances`（链上有余额的代币）里筛**
///    → 余额为 0 的隐藏代币不在 balances 里，隐藏列表里也没有，
///    **它彻底消失了，里都找不到**；
/// 2. **首页「查看已隐藏代币」入口的数量统计用的是同一套口径**
///    → 余额为 0 时数量算成 0，入口**直接不渲染**；
///    → 而且入口排在代币列表**最后一项**，代币一多就翻不到；
/// 3. **风险文案只有两级**：`risky(2) → 冒名`，**其余一律「未经验证」**
///    → 官方认证的 SUI 被写成「该代币未经验证，合约为发行方未知，
///    请谨慎交互」—— 用户看到自己最信任的主币被标成未知合约。
///
/// 这条护栏把三件事都锁住。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TokenRegistry.unregisterCustom(_zeroBalanceType);
  });

  testWidgets('首页：隐藏后「查看已隐藏代币」入口立刻出现在列表顶部', (tester) async {
    final controller = await _pumpWallet(tester);

    // 前置条件：还没有隐藏任何代币 → 入口不该出现。
    expect(find.textContaining('查看已隐藏代币'), findsNothing);

    // 隐藏 USDC。
    await controller.setTokenHidden(_usdcType, true);
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    // ⚠️ 入口必须在**列表顶部**（旧实现排在最后一项，代币一多就翻不到）。
    expect(find.textContaining('查看已隐藏代币'), findsOneWidget);

    // 第一个 GlassCard 应该是「查看已隐藏代币」入口。
    expect(
      find.descendant(
        of: find.byType(GlassCard).first,
        matching: find.textContaining('查看已隐藏代币'),
      ),
      findsOneWidget,
      reason: '隐藏入口必须排在代币列表最前面，否则用户找不到',
    );
  });

  testWidgets('隐藏列表：官方认证代币显示「官方认证代币」而不是「未经验证」', (tester) async {
    final controller = await _pumpWallet(tester);
    // 隐藏 SUI —— 官方认证、且有余额。
    await controller.setTokenHidden(_suiType, true);

    await tester.pumpWidget(_hiddenPage(controller));
    await tester.pumpAndSettle();

    expect(find.text('SUI'), findsWidgets);
    expect(
      find.text('官方认证代币'),
      findsOneWidget,
      reason: '官方认证的币不能被标成「未经验证」——那是误导',
    );
    expect(
      find.textContaining('未经验证，合约为发行方未知'),
      findsNothing,
      reason: 'SUI 是官方认证的，绝不能出现「合约与发行方未知」',
    );
  });

  testWidgets('隐藏列表：余额为 0 的隐藏代币也要能查到', (tester) async {
    final controller = await _pumpWallet(tester);
    // 注册一个余额为 0 的自定义代币并隐藏它。
    TokenRegistry.registerCustom(
      _zeroBalanceType,
      const TokenMeta(symbol: 'ZEROBAL', decimals: 6),
    );
    await controller.setTokenHidden(_zeroBalanceType, true);

    await tester.pumpWidget(_hiddenPage(controller));
    await tester.pumpAndSettle();

    expect(
      find.text('ZEROBAL'),
      findsOneWidget,
      reason: '余额为 0 的隐藏代币也必须出现在隐藏列表里，否则它彻底消失',
    );
  });

  testWidgets('隐藏列表：自动隐藏的高危代币也能查到', (tester) async {
    final controller = await _pumpWallet(tester);
    // 自动隐藏开关打开 + 有一个冒名 USDC（有余额）。
    await controller.setAutoHideRisk(true);
    const fakeUsdc =
        '0x1111111111111111111111111111111111111111111111111111111111111111::usdc::USDC';

    await tester.pumpWidget(_hiddenPage(controller, balances: [
      TokenBalance(coinType: fakeUsdc, rawBalance: '1000000'),
    ]));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('冒名'),
      findsOneWidget,
      reason: '自动隐藏的冒名币同样从资产列表消失了，用户有权知道它在哪',
    );
  });
}

/// USDC 的规范化 coin type。
String get _usdcType => TokenRegistry.verifiedTokens
    .firstWhere((e) => e.$2.symbol == 'USDC')
    .$1;

/// SUI 的规范化 coin type。
String get _suiType => TokenRegistry.verifiedTokens
    .firstWhere((e) => e.$2.symbol == 'SUI')
    .$1;

/// 一个余额为 0 的自定义代币。
const _zeroBalanceType =
    '0xabc1230000000000000000000000000000000000000000000000000000000001::my::ZEROBAL';

/// 隐藏代币页。
Widget _hiddenPage(WalletController controller, {List<TokenBalance>? balances}) {
  return MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: ThemeData.dark(useMaterial3: true),
    home: Scaffold(
      body: HiddenTokensScreen(
        controller: controller,
        balances: balances ?? const [],
      ),
    ),
  );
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

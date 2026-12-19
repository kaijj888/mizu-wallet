import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/activity_screen.dart';
import 'package:mizu_wallet/screens/address_screen.dart';
import 'package:mizu_wallet/screens/asset_detail_screen.dart';
import 'package:mizu_wallet/screens/dapp_screen.dart';
import 'package:mizu_wallet/screens/explorer_screen.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/screens/contract_screen.dart';
import 'package:mizu_wallet/screens/home_shell.dart';
import 'package:mizu_wallet/screens/multisig_screen.dart';
import 'package:mizu_wallet/screens/node_screen.dart';
import 'package:mizu_wallet/screens/settings_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';

import 'sui_fixtures.dart';

/// 机型适配回归：
/// 1. 320dp 窄屏（小屏安卓 / 分屏）
/// 2. 系统字号放大到 1.3 / 1.5（设置 → 显示 → 字体大小）
/// 3. 横屏（高度压到 360）
///
/// 任何 RenderFlex overflow 都会被 takeException 捕获，测试直接失败。
/// 只在真的溢出时 dump 渲染树，方便定位是哪个 Row/Column。
void expectNoOverflow(WidgetTester tester) {
  final error = tester.takeException();
  if (error != null) debugDumpRenderTree();
  expect(error, isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SuiApi.instance.clientForTest = suiMockClient();
  });

  tearDown(() {
    SuiApi.instance.clientForTest = null;
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Size size = const Size(360, 740),
    double textScale = 1.0,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: child,
    ));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump();
  }

  group('首页', () {
    for (final size in const [Size(320, 640), Size(360, 740), Size(412, 915)]) {
      for (final scale in const [1.0, 1.3, 1.5]) {
        testWidgets('${size.width.toInt()}×${size.height.toInt()} · ${scale}x', (tester) async {
          await pump(tester, HomeShell(controller: WalletController()), size: size, textScale: scale);
          expectNoOverflow(tester);
        });
      }
    }

    testWidgets('横屏 740×360 不溢出', (tester) async {
      await pump(tester, HomeShell(controller: WalletController()), size: const Size(740, 360));
      expectNoOverflow(tester);
    });
  });

  group('详情页', () {
    testWidgets('资产详情 320dp + 1.3x', (tester) async {
      final controller = WalletController();
      await pump(
        tester,
        AssetDetailScreen(
          controller: controller,
          token: const TokenBalance(coinType: suiCoinType, rawBalance: '1234567890123'),
        ),
        size: const Size(320, 640),
        textScale: 1.3,
      );
      final e = tester.takeException();
      expect(e, isNull);
    });

    testWidgets('设置页 320dp + 1.5x', (tester) async {
      await pump(tester, SettingsScreen(controller: WalletController()), size: const Size(320, 640), textScale: 1.5);
      expectNoOverflow(tester);
    });

    testWidgets('合约页 320dp + 1.3x', (tester) async {
      await pump(tester, ContractScreen(controller: WalletController()), size: const Size(320, 640), textScale: 1.3);
      expectNoOverflow(tester);
    });

    testWidgets('多签页 320dp + 1.3x', (tester) async {
      await pump(tester, MultisigScreen(controller: WalletController()), size: const Size(320, 640), textScale: 1.3);
      expectNoOverflow(tester);
    });

    testWidgets('节点页 320dp + 1.3x', (tester) async {
      await pump(tester, NodeScreen(network: 'mainnet'), size: const Size(320, 640), textScale: 1.3);
      expectNoOverflow(tester);
    });

    testWidgets('兑换页 320dp + 1.3x', (tester) async {
      await pump(tester, Scaffold(body: SwapScreen(controller: WalletController())), size: const Size(320, 640), textScale: 1.3);
      expectNoOverflow(tester);
    });

    testWidgets('区块浏览器 320dp + 1.3x', (tester) async {
      await pump(tester, Scaffold(body: ExplorerScreen(controller: WalletController())), size: const Size(320, 640), textScale: 1.3);
      expectNoOverflow(tester);
    });

    testWidgets('地址详情 320dp + 1.3x', (tester) async {
      await pump(
        tester,
        Scaffold(
          body: AddressScreen(
            controller: WalletController(),
            address: '0x34729f8dd6d4e9bf5243b327c6462552a2d092808c537b9bbae7ee1a0e080a39',
          ),
        ),
        size: const Size(320, 640),
        textScale: 1.3,
      );
      expectNoOverflow(tester);
    });

    testWidgets('交易列表 320dp + 1.3x', (tester) async {
      await pump(tester, Scaffold(body: ActivityScreen(controller: WalletController())), size: const Size(320, 640), textScale: 1.3);
      expectNoOverflow(tester);
    });

    testWidgets('DApp 浏览器 320dp + 1.3x', (tester) async {
      await pump(tester, Scaffold(body: DappScreen(controller: WalletController())), size: const Size(320, 640), textScale: 1.3);
      expectNoOverflow(tester);
    });
  });
}

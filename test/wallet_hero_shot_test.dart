import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/currency.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/wallet_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sui_fixtures.dart';

/// 渲染钱包页 Hero，导出成图，用于人工核对「我的总资产走势」区块的观感。
///
/// 不是护栏测试（护栏在 portfolio_chart_test.dart），
/// 这个只是把真实渲染结果落成 PNG，方便肉眼检查排版。
void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (call) async => {'flutter.': <String, Object>{}},
    );
    SuiApi.instance.clientForTest = suiMockClient();
  });

  testWidgets('渲染钱包页 Hero', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    Money.debugSet(currency: FiatCurrency.usd, rates: {'USD': 1, 'CNY': 7.2});

    SharedPreferences.setMockInitialValues({
      'current_address': '0x1111111111111111111111111111111111111111111111111111111111111111',
    });
    final controller = WalletController();
    await controller.initialize();
    controller.cacheOverview(
      controller.address!,
      const WalletOverview(
        balances: [
          TokenBalance(coinType: suiCoinType, rawBalance: '123456789000'),
        ],
        objects: [],
      ),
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
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 800)));
    await tester.pump(const Duration(milliseconds: 400));

    // toImage / writeAsBytes 必须在真实事件循环里跑，
    // fake-async 环境下会一直挂着直到超时。
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('walletHero')).first,
      );
      final image = await boundary.toImage(pixelRatio: 2.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('test/shots/wallet_hero.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });
}

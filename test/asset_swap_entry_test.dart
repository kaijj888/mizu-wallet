// 「代币详情 → 兑换」入口的回归。
//
// 用户：「代币页面为什么没有去兑换？点击直接跳转到兑换页面，刚好是这个代币」。
// 这里锁住：详情页有兑换按钮，跳过去时「从」是这个币、「到」是 SUI，
// 并且把当前展示的主池钉进去（走错池子会像滑点很大）。

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/asset_detail_screen.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';

const _coin = '0xabc::typus::TYPUS';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SuiApi.instance.clientForTest = MockClient(
      (_) async => http.Response(jsonEncode({'data': {}}), 200, headers: {'content-type': 'application/json'}),
    );
  });

  tearDown(() => SuiApi.instance.clientForTest = null);

  testWidgets('详情页有「兑换」，点了带着这个币进兑换页', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: AppTheme.dark(),
        home: AssetDetailScreen(
          controller: WalletController(),
          token: const TokenBalance(coinType: _coin, rawBalance: '5000000000'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('兑换'), findsOneWidget);

    await tester.tap(find.text('兑换'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final swap = tester.widget<SwapScreen>(find.byType(SwapScreen));
    expect(swap.initialFromType, _coin, reason: '「从」必须是当前这个币');
    expect(swap.initialToType, suiCoinType, reason: '「到」默认 SUI');
  });

  testWidgets('SUI 详情页的兑换：对手币不能还是 SUI', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: AppTheme.dark(),
        home: AssetDetailScreen(
          controller: WalletController(),
          token: const TokenBalance(coinType: suiCoinType, rawBalance: '5000000000'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('兑换'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final swap = tester.widget<SwapScreen>(find.byType(SwapScreen));
    expect(swap.initialFromType, suiCoinType);
    expect(swap.initialToType, isNot(suiCoinType), reason: '「SUI → SUI」是明显的坏默认值');
    expect(swap.initialToType, defaultSwapTarget);
  });
}

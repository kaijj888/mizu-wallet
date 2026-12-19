// 兑换页代币选择器回归护栏。
// 用户反馈「兑换页面只有那几个币吗？只能选那几个币吗？」。
// 旧实现只遍历 TokenRegistry.swappable（7 个内置币），自定义币完全进不来。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/token_picker.dart';

const _customType =
    '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa::meme::MYTOK';
const _newType =
    '0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb::coin::NEWCOIN';

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TokenRegistry.unregisterCustom(_customType);
    TokenRegistry.unregisterCustom(_newType);
  });

  tearDown(() {
    TokenRegistry.unregisterCustom(_customType);
    TokenRegistry.unregisterCustom(_newType);
  });

  testWidgets('用户自定义代币与内置币同时出现在选择器里', (tester) async {
    TokenRegistry.registerCustom(
        _customType, const TokenMeta(symbol: 'MYTOK', decimals: 6));
    await tester.pumpWidget(_wrap(TokenPickerSheet(
      controller: WalletController(),
      currentType: suiCoinType,
    )));
    await tester.pump();

    expect(find.text('MYTOK', skipOffstage: false), findsOneWidget);
    expect(find.text('SUI', skipOffstage: false), findsWidgets);
    expect(find.text('USDC', skipOffstage: false), findsWidgets);
  });

  testWidgets('搜索按代号过滤，不会只剩固定的几个币', (tester) async {
    TokenRegistry.registerCustom(
        _customType, const TokenMeta(symbol: 'MYTOK', decimals: 6));
    await tester.pumpWidget(_wrap(TokenPickerSheet(
      controller: WalletController(),
      currentType: suiCoinType,
    )));
    await tester.pump();

    await tester.enterText(find.byType(TextField).first, 'MYTOK');
    await tester.pump();
    // 输入框本身也算一个 Text，所以这里用 findsWidgets（≥1）而不是精确 1 个。
    expect(find.text('MYTOK', skipOffstage: false), findsWidgets);
    expect(find.text('SUI', skipOffstage: false), findsNothing);
    // 自定义币那一行确实还在：用 ListTile 的祖先关系锁定，而不是数文字。
    expect(
      find.ancestor(
        of: find.text('MYTOK', skipOffstage: false).last,
        matching: find.byType(ListTile),
      ),
      findsOneWidget,
    );
  });

  testWidgets('粘贴完整合约类型会给出「查询并添加」入口', (tester) async {
    await tester.pumpWidget(_wrap(TokenPickerSheet(
      controller: WalletController(),
      currentType: suiCoinType,
    )));
    await tester.pump();

    await tester.enterText(find.byType(TextField).first, _newType);
    await tester.pump();

    expect(find.text('按合约类型添加', skipOffstage: false), findsOneWidget);
    expect(find.text('查询并添加', skipOffstage: false), findsOneWidget);
  });

  testWidgets('已登记的合约类型不会重复出现添加入口', (tester) async {
    await tester.pumpWidget(_wrap(TokenPickerSheet(
      controller: WalletController(),
      currentType: suiCoinType,
    )));
    await tester.pump();

    await tester.enterText(find.byType(TextField).first, suiCoinType);
    await tester.pump();
    expect(find.text('按合约类型添加', skipOffstage: false), findsNothing);
  });
}

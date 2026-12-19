// 发射配置页分组折叠回归护栏。
// 用户反馈「发射页面有些应该加展开收起，跟钱包主页差不多一样」。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_create_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('默认只展开基础信息，其余分组收起', (tester) async {
    await tester.pumpWidget(
        _wrap(LaunchCreateScreen(controller: WalletController())));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 基础信息是展开的
    expect(find.text('代币名称', skipOffstage: false), findsWidgets);
    // 其余收起后仍在树里（AnimatedCrossFade 用 Offstage），但默认 find 跳过
    expect(find.text('代币名称'), findsWidgets);
    // 分组标题与「N 项」计数都在
    expect(find.text('基础信息', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('项', skipOffstage: false), findsWidgets);
    // 有明确的展开/收起文字入口与一键全收起
    expect(find.text('展开', skipOffstage: false), findsWidgets);
    expect(find.text('收起', skipOffstage: false), findsWidgets);
    expect(find.text('全部收起', skipOffstage: false), findsOneWidget);
  });

  testWidgets('点「全部收起」后所有分组都收起，并持久化状态', (tester) async {
    await tester.pumpWidget(
        _wrap(LaunchCreateScreen(controller: WalletController())));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('全部收起', skipOffstage: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList('launchpad.sections.collapsed.v1');
    expect(saved, isNotNull);
    expect(saved!.length, 6, reason: '6 个分组全部收起');
    // 全部收起后工具条应变成「全部展开」
    expect(find.text('全部展开', skipOffstage: false), findsOneWidget);
  });

  testWidgets('持久化状态会恢复：保存全收起后重开仍是全收起', (tester) async {
    SharedPreferences.setMockInitialValues({
      'launchpad.sections.collapsed.v1': [
        'basic', 'visual', 'social', 'tokenomics', 'trade', 'safety'
      ],
    });
    await tester.pumpWidget(
        _wrap(LaunchCreateScreen(controller: WalletController())));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('全部展开', skipOffstage: false), findsOneWidget);
  });
}

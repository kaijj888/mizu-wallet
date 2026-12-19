// 渲染真机页面截图，用于人工检查布局。
//
// 用法：
//   flutter test test/shot_tool_test.dart --update-goldens
// 产物落在 test/shots/ 下。
//
// 注意：golden 测试在 CI 上会因为字体渲染差异而抖动，
// 所以这里只作为「本地看一眼」的工具，不进全量测试。

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/explorer_screen.dart';
import 'package:mizu_wallet/screens/wallet_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';

String _txNode(int i) => jsonEncode({
      'digest': 'DIGEST${i}0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8091',
      'sender': {'address': '0x34729f8dd6d4e9bf5243b327c6462552a2d092808c537b9bbae7ee1a0e080a39'},
      'effects': {'status': 'SUCCESS', 'timestamp': '2026-10-31T21:00:0$i.000Z', 'balanceChanges': {'nodes': [
        {'owner': {'address': '0x34729f8dd6d4e9bf5243b327c6462552a2d092808c537b9bbae7ee1a0e080a39'}, 'coinType': {'repr': '0x2::sui::SUI'}, 'amount': '-1000000000'},
        {'owner': {'address': '0x9abc'}, 'coinType': {'repr': '0x5d4b302506645c37ff133b98c4b50a5ae148a00000000000000000000000000::usdc::USDC'}, 'amount': '5000000'},
      ]}},
    });

String _ckptNode(int i) => jsonEncode({
      'sequenceNumber': 340266000 + i,
      'digest': 'CKPT${i}0a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8091',
      'timestamp': '2026-10-31T21:00:0$i.000Z',
      'networkTotalTransactions': '641455000$i',
      'transactions': {'nodes': [
        {'digest': 'D$i'}
      ]},
    });

http.Response _respond(Map<String, dynamic> data) =>
    http.Response(jsonEncode({'data': data}), 200, headers: {'content-type': 'application/json'});

void main() {
  setUpAll(() {
    SuiApi.instance.clientForTest = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final query = body['query'] as String;
      if (query.contains('NetworkOverview')) {
        return _respond({
          'epoch': {
            'epochId': 1297,
            'referenceGasPrice': '750',
            'startTimestamp': '2026-10-30T00:00:00Z',
            'fundSize': '1928000000000000000',
            'protocolConfigs': {'protocolVersion': 100},
          },
          'checkpoint': {'sequenceNumber': 340266278, 'networkTotalTransactions': '6414550145'},
          'checkpoints': {'nodes': List.generate(10, _ckptNode)},
        });
      }
      if (query.contains('query Transactions')) {
        return _respond({
          'transactions': {
            'nodes': List.generate(10, _txNode),
            'pageInfo': {'hasPreviousPage': true, 'startCursor': 'cursor-tx'},
          },
        });
      }
      if (query.contains('query Checkpoints')) {
        return _respond({
          'checkpoints': {
            'nodes': List.generate(10, _ckptNode),
            'pageInfo': {'hasPreviousPage': true, 'startCursor': 'cursor-ck'},
          },
        });
      }
      if (query.contains('query WalletOverview')) {
        return _respond({
          'address': {
            'balance': {'balance': '1250000000', 'coinType': {'repr': '0x2::sui::SUI'}},
            'objects': {
              'nodes': [
                {
                  'address': '0xcoin1',
                  'version': '1',
                  'digest': 'cd1',
                  'contents': {'json': {'balance': '25000000', 'coinType': {'repr': '0x2::sui::SUI'}}},
                },
              ],
            },
          },
        });
      }
      return _respond({'epoch': null});
    });
  });

  Widget wrap(Widget child) => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(body: child),
      );

  testWidgets('shot: 区块浏览器', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(ExplorerScreen(controller: WalletController())));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 2));

    await expectLater(
      find.byType(ExplorerScreen),
      matchesGoldenFile('shots/explorer.png'),
    );
  });

  testWidgets('shot: 钱包页顶部', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final controller = WalletController();
    await tester.pumpWidget(wrap(WalletScreen(controller: controller, onOpenActivity: () {})));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await expectLater(
      find.byType(WalletScreen),
      matchesGoldenFile('shots/wallet.png'),
    );
  });

  testWidgets('shot: 钱包页整屏（顶栏 + hero + 合约工坊卡）', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final controller = WalletController();
    await tester.pumpWidget(wrap(WalletScreen(controller: controller, onOpenActivity: () {})));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // 只截顶栏到合约工坊卡片这一段，方便核对「三个入口 + 一张卡」的层级。
    await expectLater(
      find.byType(WalletScreen),
      matchesGoldenFile('shots/wallet_full.png'),
    );
  });
}

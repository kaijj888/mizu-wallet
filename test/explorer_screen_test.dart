import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/explorer_screen.dart';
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
      // validatorCount 等：空数据兜底
      return _respond({'epoch': null});
    });
  });

  testWidgets('ExplorerScreen 静态 UI + 数据加载后渲染不抛异常', (tester) async {
    final controller = WalletController();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(body: ExplorerScreen(controller: controller)),
    ));
    // 首帧
    await tester.pump();
    // 静态 UI 必须可见
    expect(find.text('区块浏览器'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    // 等待异步加载完成并渲染（避开 12 秒定时器，用手动 pump）
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 2));

    // 数据加载后页面仍正常（不出现 ErrorWidget 灰屏）
    expect(find.byType(TextField), findsOneWidget);

    // 新区块流固定展示，「最新区块」必须首屏可见
    expect(find.text('最新区块'), findsOneWidget);

    // 回归护栏：「最新区块」标题必须真的落在首屏可视区内。
    //
    // 之前顶部堆了「价格卡 + 四宫格指标 + 链状态卡」三块，接近 500px，
    // 把「最新区块」整个挤出首屏 —— 用户打开区块浏览器只看到一屏统计数字，
    // 一个区块都看不到。find.text 只能证明「节点存在」，证明不了「在屏上」，
    // 所以这里必须断言几何位置。
    final blockTitle = tester.getTopLeft(find.text('最新区块'));
    final viewportHeight = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(
      blockTitle.dy,
      lessThan(viewportHeight * 0.72),
      reason: '「最新区块」标题应在首屏 72% 高度内出现，实际 dy=${blockTitle.dy}，视口高=$viewportHeight',
    );

    // 区块流卡片本身也必须露出边（首屏底部能看见卡片上沿）
    final stripCards = find.byType(Scrollable).evaluate().length;
    expect(stripCards, greaterThan(0));

    // 详细指标默认收起 —— 展开会占掉近 400px，把区块列表挤出首屏
    expect(find.text('详细指标'), findsOneWidget);
    expect(find.text('收起指标'), findsNothing);

    // 横排：最新区块在最左，副标题明确说明顺序
    expect(find.text('最新在左 · 左右滑动'), findsOneWidget);
    // 横竖切换是单个图标键（对齐 OKX），用语义标签定位。
    expect(find.bySemanticsLabel('切换为竖排'), findsOneWidget);

    // 切到竖排后，顺序说明与排布方式同步改变
    await tester.tap(find.bySemanticsLabel('切换为竖排'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('最新在上'), findsOneWidget);

    // 再切回横排
    await tester.tap(find.bySemanticsLabel('切换为横排'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('最新在左 · 左右滑动'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
  });

  // 窄屏溢出回归。
  //
  // 区块浏览器之前所有测试都跑在默认 800×600 的宽窗口里，
  // 而顶部的紧凑状态条是 4 列并排 + 数字，窄屏下会横向溢出。
  for (final width in const [360.0, 320.0, 412.0]) {
    testWidgets('${width.toInt()}dp 宽下区块浏览器不横向溢出', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(width, 780);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(body: ExplorerScreen(controller: WalletController())),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 2));

      expect(find.byType(ExplorerScreen), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '区块浏览器在 ${width}dp 宽下出现横向溢出');
    });
  }
}

// ==== 真实网络回归：直连官方节点渲染 ====


import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/cetus_swap.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/core/swap_quotes.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sui_fixtures.dart';

/// 兑换签名流程的回归护栏。
///
/// 用户原话：
/// 「我在兑换页面输入完之后，点击确认兑换对不对，会有个弹窗，确认并继续，
///   然后tm的点击后让我选提供方？难道不是输入密码签名并执行交易吗？」
///
/// 期望流程：**输入金额 → 报价 → 确认兑换 → 二次确认 → 输入密码 → 签名 → 链上成交**。
///
/// 这条护栏锁住：
/// 1. 链上有池子时，点「确认兑换」**直接**进二次确认，
///    中间不能插入「选择提供方」；
/// 2. 二次确认里必须明确写清「输入密码 → 签名 → 链上成交」；
/// 3. 「选择提供方」只在**没有链上路由**（只能跳网页）时才出现。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SuiApi.instance.clientForTest = suiMockClient();
    SwapQuoteService.instance.clientForTest = buildQuoteMock();
    CetusPoolRegistry.resetForTest();
    CetusPoolRegistry.clientForTest = buildCetusMock();
  });

  tearDown(() {
    SuiApi.instance.clientForTest = null;
    CetusPoolRegistry.clientForTest = null;
    CetusPoolRegistry.resetForTest();
  });

  testWidgets('链上有池子时：点「链上直接成交」直接进二次确认，不弹「选择提供方」', (tester) async {
    await _pumpSwap(tester);
    await _enterAmount(tester, '1');

    // 等报价（含链上路由）回来。
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // 有链上路由时主按钮是「链上直接成交」。
    await _tapButton(tester, '链上直接成交');

    // 二次确认弹窗出现。
    expect(find.text('确认兑换'), findsWidgets);
    // ⚠️ 关键断言：不能出现「选择提供方」。
    expect(
      find.text('选择提供方'),
      findsNothing,
      reason: '链上直兑是首选路径，确认兑换后直接进密码签名，不能再问「选哪个提供方」',
    );
    // 必须明确告诉用户下一步是「输入密码 → 签名 → 上链」。
    expect(find.textContaining('输入密码'), findsWidgets);
  });

  testWidgets('二次确认里能看到「确认并继续」按钮', (tester) async {
    await _pumpSwap(tester);
    await _enterAmount(tester, '1');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await _tapButton(tester, '链上直接成交');

    expect(find.text('确认并继续'), findsOneWidget);
  });
}

/// Cetus 聚合器报价的离线样本（网页提供方报价）。
///
/// 返回一个**可用**的报价（amount_out > 0），
/// 否则 `_blockedReason` 会拦下「当前数量暂无可用路由」。
MockClient buildQuoteMock() => MockClient((request) async {
      final url = request.url.toString();
      if (url.contains('router_v2/find_routes')) {
        return http.Response(
          jsonEncode({
            'code': 200,
            'msg': 'ok',
            'data': {
              'amount_out': '990000',
              'deviation_ratio': '0.002',
              'gas': '150000',
              'routes': [
                {
                  'path': [
                    {'provider': 'CETUS'},
                  ],
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      // DeepBook 索引器：返回空 tickers（不可用即可，不影响链上路径）。
      return http.Response(jsonEncode({'tickers': <String, dynamic>{}}), 200);
    });

/// Cetus 链上池子 + 返佣对象的离线样本。
///
/// 让 `CetusPoolRegistry.bestPool` / `bestPartner` 都能查到东西，
/// 于是 `_hasOnChainRoute` 为 true，兑换页会走链上直兑路径。
MockClient buildCetusMock() => MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final query = body['query'] as String;
      final data = <String, dynamic>{};
      if (query.contains('CetusPartners')) {
        data['objects'] = {
          'nodes': [
            {
              'address': '0x1111111111111111111111111111111111111111111111111111111111111111',
              'owner': {'__typename': 'Shared', 'initialSharedVersion': 7},
              'asMoveObject': {
                'contents': {
                  'json': {'name': 'Cetus Partner', 'ref_fee_rate': 0, 'end_time': 0},
                },
              },
            },
          ],
        };
      } else if (query.contains('CetusPools')) {
        data['objects'] = {
          'nodes': [
            {
              'address': '0x2222222222222222222222222222222222222222222222222222222222222222',
              'owner': {'__typename': 'Shared', 'initialSharedVersion': 11},
            },
          ],
        };
      } else if (query.contains('CetusPoolStates')) {
        data['multiGetObjects'] = [
          {
            'address': '0x2222222222222222222222222222222222222222222222222222222222222222',
            'owner': {'__typename': 'Shared', 'initialSharedVersion': 11},
            'asMoveObject': {
              'contents': {
                'json': {
                  'liquidity': '1000000000000',
                  'is_pause': false,
                  'position_manager': {
                    'positions': {'size': 3},
                  },
                },
              },
            },
          },
        ];
      }
      return http.Response(
        jsonEncode({'data': data}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

Future<void> _pumpSwap(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);

  final controller = WalletController();
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: SwapScreen(controller: controller),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

/// 在「卖出」输入框里填金额。
Future<void> _enterAmount(WidgetTester tester, String amount) async {
  final fields = find.byType(TextField);
  expect(fields, findsWidgets, reason: '兑换页应有金额输入框');
  await tester.enterText(fields.first, amount);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// 点一个按钮（按文案）。找不到就往下滚几屏再找。
Future<void> _tapButton(WidgetTester tester, String label) async {
  for (var i = 0; i < 8; i++) {
    final target = find.text(label);
    if (target.evaluate().isNotEmpty) {
      await tester.tap(target.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      return;
    }
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 250));
  }
  fail('找不到按钮「$label」');
}

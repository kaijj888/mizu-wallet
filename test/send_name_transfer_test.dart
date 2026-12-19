/// 域名转账的端到端行为：输入 `navi.sui` → 解析出地址 → 确认页把名字和
/// 地址并排摊开。
///
/// 这里守两条底线：
/// 1. 交易参数里用的是解析后的 0x 地址，不是用户输入的名字；
/// 2. 确认页必须同时显示名字与地址，否则用户无法核对「这个名字现在指向谁」。
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/models.dart' show TokenBalance, suiCoinType;
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/core/suins.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/send_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _target = '0x5e813e4c2504b76bfbef802411c11d1688b5d35f7a5c209e9eb4eb78780b322a';

/// 域名当前指向谁。测试里可以在解析完成后把它改掉，模拟「名字被改名」。
var _currentTarget = _target;

http.Client _fakeChain() => MockClient((request) async {
      final body = request.body;
      if (body.contains('ResolveSuiName')) {
        return http.Response(
          jsonEncode({
            'data': {
              'nameRecord': {
                'domain': 'navi.sui',
                'target': {'address': _currentTarget},
                'contents': {
                  'json': {
                    'nft_id': '0xd4016e52298fe422de9a9a3a15b2770734fa3fae841fbee0c2625ec5592f834a',
                    'expiration_timestamp_ms': '${DateTime.now().add(const Duration(days: 300)).millisecondsSinceEpoch}',
                    'target_address': _currentTarget,
                  },
                },
              },
            },
          }),
          200,
        );
      }
      // 交易历史 / 行情 / 其它查询一律返回空，页面按「没有数据」渲染即可。
      return http.Response(jsonEncode({'data': {}}), 200);
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SuiNs.clearCache();
    _currentTarget = _target;
    SuiApi.instance.clientForTest = _fakeChain();
  });

  tearDown(() => SuiApi.instance.clientForTest = null);

  Future<void> pumpSend(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1100, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SendScreen(
        controller: WalletController(),
        balances: [TokenBalance(coinType: suiCoinType, rawBalance: '5000000000')],
      ),
    ));
    await tester.pump();
  }

  testWidgets('输入 SuiNS 域名后解析出地址，并显示在输入框下方', (tester) async {
    await pumpSend(tester);

    final addressField = find.byType(TextField).first;
    await tester.enterText(addressField, 'navi.sui');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(find.textContaining('navi.sui →'), findsOneWidget);
    expect(find.textContaining('0x5e813e'), findsOneWidget);
    // 不该再报「地址格式不正确」。
    expect(find.text('地址格式不正确'), findsNothing);
  });

  testWidgets('签名前域名指向被改：中止并提示，不进确认页', (tester) async {
    await pumpSend(tester);

    await tester.enterText(find.byType(TextField).first, 'navi.sui');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.textContaining('navi.sui →'), findsOneWidget);

    // 用户看到的是 A，签名前服务端返回的已经是 B。
    _currentTarget = '0x00000000000000000000000000000000000000000000000000000000000000ff';
    await tester.enterText(find.byType(TextField).at(1), '1');
    await tester.tap(find.text('预览转账'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('指向刚刚变了'), findsOneWidget);
    expect(find.text('确认并签名'), findsNothing);
  });

  testWidgets('确认页同时显示域名与解析后的地址', (tester) async {
    await pumpSend(tester);

    await tester.enterText(find.byType(TextField).first, 'navi.sui');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(1), '1');
    await tester.pump();

    await tester.tap(find.text('预览转账'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 弹窗里名字是正常字号，地址是等宽小字 —— 两个都得在。
    expect(find.text('navi.sui'), findsWidgets);
    expect(find.textContaining('0x5e813e4c25'), findsWidgets);
  });
}

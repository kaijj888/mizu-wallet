// SuiNS 域名转账出图：付款页「输入 alice.sui → 解析到地址」，
// 收款页「名字 / 地址 / 二维码」。这类东西只能靠看：状态行的层级、
// 域名和地址谁大谁小、二维码切换按钮会不会挤。
//
// 用法：
//   flutter test tool/preview/suins_preview.dart --update-goldens
// 产物：tool/preview/out/suins.png

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/models.dart' show TokenBalance, suiCoinType;
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/receive_screen.dart';
import 'package:mizu_wallet/screens/send_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _address = '0xa81a2328b7bbf70ab196d6aca400b5b0721dec7615bf272d95e0b0df04517e72';
const _domain = 'mysten.sui';

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(await f.readAsBytes()))));
    any = true;
  }
  if (any) await loader.load();
}

http.Client _chain() => MockClient((request) async {
      final body = request.body;
      if (body.contains('ResolveSuiName')) {
        return http.Response(
          jsonEncode({
            'data': {
              'nameRecord': {
                'domain': _domain,
                // target 为空 → 走 NFT 持有者回落，正好把这条路径也画出来。
                'target': null,
                'contents': {
                  'json': {
                    'nft_id': '0x9dc2cd7decc92ec8a66ba32167fb7ec279b30bc36c3216096035db7d750aa89f',
                    'expiration_timestamp_ms': '${DateTime.now().add(const Duration(days: 200)).millisecondsSinceEpoch}',
                    'target_address': null,
                  },
                },
              },
            },
          }),
          200,
        );
      }
      if (body.contains('SuiNameOwner')) {
        return http.Response(
          jsonEncode({
            'data': {
              'object': {
                'owner': {
                  '__typename': 'AddressOwner',
                  'address': {'address': _address},
                },
              },
            },
          }),
          200,
        );
      }
      if (body.contains('ReverseSuiName')) {
        return http.Response(
          jsonEncode({
            'data': {
              'address': {
                'defaultNameRecord': {'domain': _domain},
              },
            },
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'data': {}}), 200);
    });

void main() {
  setUpAll(() async {
    // 字体必须在 setUpAll 里加载：testWidgets 的 body 跑在 FakeAsync 里。
    await _loadFont('NotoSC', const [
      '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
      '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
    ]);
    await _loadFont('MizuSubscript', const ['assets/fonts/MizuSubscript.ttf']);
    // 预览环境没有系统等宽字体，地址会变成豆腐块：把 monospace 这个 family
    // 指向同一份 Noto，至少让「地址长什么样」看得清。
    await _loadFont('monospace', const ['/tmp/mizu_fonts/NotoSansSC-Regular.otf']);
    // 图标字体也要显式加载，否则截图里的 Icon 全是方块。
    await _loadFont('MaterialIcons', const [
      '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });

  testWidgets('SuiNS 域名转账', (tester) async {
    SharedPreferences.setMockInitialValues({});
    SuiApi.instance.clientForTest = _chain();
    addTearDown(() => SuiApi.instance.clientForTest = null);

    await tester.binding.setSurfaceSize(const Size(900, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final base = AppTheme.dark();
    TextStyle? withFont(TextStyle? style) => style?.copyWith(
          fontFamily: 'NotoSC',
          fontFamilyFallback: const ['NotoSC'],
        );
    final buttonText = WidgetStatePropertyAll(
      const TextStyle(fontFamily: 'NotoSC', fontSize: 15, fontWeight: FontWeight.w700),
    );
    final theme = base.copyWith(
      textTheme: base.textTheme.apply(fontFamily: 'NotoSC', fontFamilyFallback: const ['NotoSC']),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'NotoSC', fontFamilyFallback: const ['NotoSC']),
      // 按钮的文字样式走 ButtonStyle，不继承 DefaultTextStyle，单独补一次。
      filledButtonTheme: FilledButtonThemeData(
        style: (base.filledButtonTheme.style ?? const ButtonStyle()).copyWith(textStyle: buttonText),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: (base.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(textStyle: buttonText),
      ),
      textButtonTheme: TextButtonThemeData(
        style: (base.textButtonTheme.style ?? const ButtonStyle()).copyWith(textStyle: buttonText),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        hintStyle: withFont(base.inputDecorationTheme.hintStyle),
        helperStyle: withFont(base.inputDecorationTheme.helperStyle),
        errorStyle: withFont(base.inputDecorationTheme.errorStyle),
      ),
    );

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ColoredBox(
        color: const Color(0xFF05070D),
        child: Row(
          children: [
            SizedBox(
              width: 390,
              height: 1000,
              child: SendScreen(
                controller: WalletController(),
                balances: [TokenBalance(coinType: suiCoinType, rawBalance: '4200000000')],
                initialRecipient: _domain,
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 390,
              height: 1000,
              child: const ReceiveScreen(address: _address),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();
    // 域名防抖 420ms + 解析往返。
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 300));

    // 金额也填上，看真实的「名字 + 金额」两行排布。
    final fields = find.descendant(of: find.byType(SendScreen), matching: find.byType(TextField));
    if (fields.evaluate().length > 1) {
      await tester.enterText(fields.at(1), '128.5');
      await tester.pump();
    }

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('out/suins.png'),
    );
  });
}

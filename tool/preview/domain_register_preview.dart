// 注册/续费页出图：可用 / 已占用 / 续费 三种状态并排。
//
// 用法：
//   flutter test tool/preview/domain_register_preview.dart --update-goldens
// 产物：tool/preview/out/domain_register.png

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/core/suins.dart';
import 'package:mizu_wallet/core/suins_pricing.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/domain_register_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _holder = '0x5e813e4c2504b76bfbef802411c11d1688b5d35f7a5c209e9eb4eb78780b322a';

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

/// 与链上同构的定价表：3 位 0.5 SUI、4 位 0.1 SUI、5–63 位 0.01 SUI。
Map<String, dynamic> _pricingField() => {
      'contents': {
        'type': {
          'repr': '0xd22b24490e0bae52676651b4f56660a5ff8022a2576e0089f79b3c88d44e08f0::pricing_config::PricingConfig',
        },
        'json': {
          'id': '0xc2fcac9e92d1d2df69bc3f5389ac4722fd10b8db65010a5064054c7858cd1843',
          'name': {'dummy_field': false},
          'value': {
            'pricing': {
              'contents': [
                {
                  'key': {'pos0': '3', 'pos1': '3'},
                  'value': '500000000',
                },
                {
                  'key': {'pos0': '4', 'pos1': '4'},
                  'value': '100000000',
                },
                {
                  'key': {'pos0': '5', 'pos1': '63'},
                  'value': '10000000',
                },
              ],
            },
          },
        },
      },
    };

http.Client _chain() => MockClient((request) async {
      final body = request.body;
      if (body.contains('SuiNsPricing')) {
        return http.Response(
          jsonEncode({
            'data': {
              'object': {
                'dynamicFields': {'nodes': [_pricingField()]},
              },
            },
          }),
          200,
        );
      }
      if (body.contains('ResolveSuiName')) {
        final name = (jsonDecode(body)['variables'] as Map)['name'] as String;
        // alice.sui 已被占用；hello.sui 空着；mysten.sui 是「自己的」用于续费。
        if (name == 'hello.sui') {
          return http.Response(jsonEncode({'data': {'nameRecord': null}}), 200);
        }
        return http.Response(
          jsonEncode({
            'data': {
              'nameRecord': {
                'domain': name,
                'target': {'address': _holder},
                'contents': {
                  'json': {
                    'nft_id': '0x1',
                    'expiration_timestamp_ms': '${DateTime.now().add(const Duration(days: 260)).millisecondsSinceEpoch}',
                    'target_address': _holder,
                  },
                },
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
    await _loadFont('NotoSC', const [
      '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
      '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
    ]);
    await _loadFont('MizuSubscript', const ['assets/fonts/MizuSubscript.ttf']);
    await _loadFont('monospace', const ['/tmp/mizu_fonts/NotoSansSC-Regular.otf']);
    await _loadFont('MaterialIcons', const [
      '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });

  testWidgets('注册页三种状态', (tester) async {
    SharedPreferences.setMockInitialValues({});
    SuiNs.clearCache();
    SuiNsPricing.clearCache();
    SuiApi.instance.clientForTest = _chain();
    addTearDown(() {
      SuiApi.instance.clientForTest = null;
      SuiNsPricing.clearCache();
    });

    await tester.binding.setSurfaceSize(const Size(1230, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final base = AppTheme.dark();
    final theme = base.copyWith(
      appBarTheme: base.appBarTheme.copyWith(
        titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(fontFamily: 'NotoSC'),
      ),
      textTheme: base.textTheme.apply(fontFamily: 'NotoSC', fontFamilyFallback: const ['NotoSC']),
      primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'NotoSC', fontFamilyFallback: const ['NotoSC']),
      filledButtonTheme: FilledButtonThemeData(
        style: (base.filledButtonTheme.style ?? const ButtonStyle()).copyWith(
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontFamily: 'NotoSC', fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: (base.textButtonTheme.style ?? const ButtonStyle()).copyWith(
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontFamily: 'NotoSC', fontSize: 14, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );

    final controller = WalletController();

    Widget page(String query, {bool renew = false}) => SizedBox(
          width: 400,
          height: 900,
          child: DomainRegisterScreen(controller: controller, initialQuery: query, renew: renew),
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
            page('hello'),
            const SizedBox(width: 12),
            page('alice'),
            const SizedBox(width: 12),
            page('mysten', renew: true),
          ],
        ),
      ),
    ));
    // debounce 450ms + 两次网络往返
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    await expectLater(find.byType(Row).first, matchesGoldenFile('out/domain_register.png'));
  });
}

// 域名页出图：列表（含主域名 / 未设解析 / 已过期三种状态）+ 详情页。
//
// 用法：
//   flutter test tool/preview/domains_preview.dart --update-goldens
// 产物：tool/preview/out/domains.png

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
import 'package:mizu_wallet/core/suins_domain.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/domain_detail_screen.dart';
import 'package:mizu_wallet/screens/domains_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _me = '0xa81a2328b7bbf70ab196d6aca400b5b0721dec7615bf272d95e0b0df04517e72';
const _alice = '0x5e813e4c2504b76bfbef802411c11d1688b5d35f7a5c209e9eb4eb78780b322a';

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

Map<String, dynamic> _nft(String name, {required int days}) => {
      'address': '0x${name.hashCode.toRadixString(16).padLeft(64, '0')}',
      'contents': {
        'json': {
          'domain_name': name,
          'expiration_timestamp_ms': '${DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch}',
          'image_url': 'QmaLFg4tQYansFpyRqmDfABdkUVy66dHtnkH15v1LPzcY',
        },
      },
    };

final _domains = [
  _nft('mysten.sui', days: 720),
  _nft('alice.sui', days: 300),
  _nft('old.sui', days: -20),
];

http.Client _chain() => MockClient((request) async {
      final body = request.body;
      if (body.contains('MySuiNsDomains')) {
        return http.Response(
          jsonEncode({
            'data': {
              'address': {
                'objects': {
                  'nodes': _domains,
                  'pageInfo': {'hasNextPage': false, 'endCursor': null},
                },
              },
            },
          }),
          200,
        );
      }
      if (body.contains('ResolveSuiName')) {
        final name = (jsonDecode(body)['variables'] as Map)['name'] as String;
        // alice.sui 故意不设解析地址，展示「未设置」状态。
        final target = name == 'alice.sui' ? null : (name == 'old.sui' ? _alice : _me);
        return http.Response(
          jsonEncode({
            'data': {
              'nameRecord': {
                'domain': name,
                'target': target == null ? null : {'address': target},
                'contents': {
                  'json': {
                    'nft_id': '0x1',
                    'expiration_timestamp_ms': '${DateTime.now().add(const Duration(days: 700)).millisecondsSinceEpoch}',
                    'target_address': target,
                  },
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
                'defaultNameRecord': {'domain': 'mysten.sui'},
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

  testWidgets('域名列表与详情', (tester) async {
    SharedPreferences.setMockInitialValues({});
    SuiNs.clearCache();
    SuiApi.instance.clientForTest = _chain();
    addTearDown(() => SuiApi.instance.clientForTest = null);

    await tester.binding.setSurfaceSize(const Size(800, 900));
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
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: (base.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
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
    final domain = SuiNsDomain(
      name: 'mysten.sui',
      nftId: '0x9dc2cd7decc92ec8a66ba32167fb7ec279b30bc36c3216096035db7d750aa89f',
      expiresAt: DateTime.now().add(const Duration(days: 720)),
      target: _me,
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
              height: 900,
              child: DomainsScreen(controller: controller, address: _me),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 390,
              height: 900,
              child: DomainDetailScreen(controller: controller, domain: domain, selfAddress: _me),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 300));

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('out/domains.png'),
    );
  });
}

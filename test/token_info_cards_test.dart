import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/coin_inspect.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/core/token_meta_service.dart';
import 'package:mizu_wallet/core/token_profile.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/token_info_cards.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cetus = '0x06864a6f921804860930db6ddbe2e16acdf8504495ea7481637a1c8b9a8fe54b::cetus::CETUS';

http.Client _chain({
  required String supplyState,
  required String regulatedState,
  required bool pause,
  String? denyCap,
}) =>
    MockClient((request) async {
      if (!request.body.contains('CoinInspect')) {
        return http.Response(jsonEncode({'data': {}}), 200);
      }
      return http.Response(
        jsonEncode({
          'data': {
            'coinMetadata': {
              'name': 'Cetus Token',
              'symbol': 'CETUS',
              'decimals': 9,
              'description': 'CETUS is the native token of Cetus Protocol.',
              'iconUrl': null,
              'supply': '1000000000000000000',
              'supplyState': supplyState,
              'allowGlobalPause': pause,
              'regulatedState': regulatedState,
              'address': '0x054fc3e4593d6b188d7cc77fb110ce12f500d52fa74263d47a5796056728487d',
              'denyCap': denyCap == null ? null : {'address': denyCap},
              'previousTransaction': {
                'digest': '3towLBLNxntk8wUWF1or3aF8f6wqKEhgxRufAgWXE6Sp',
                'sender': {'address': '0x4d6bbe6158c283e7d6be251bfc276b6ff7172bd81a784ce126776ec5336a03e6'},
                'effects': {'timestamp': '2025-10-13T15:22:58.955Z'},
              },
            },
          },
        }),
        200,
      );
    });

Widget _host(Widget child) {
  final base = AppTheme.dark();
  return MaterialApp(
    theme: base,
    locale: const Locale('zh'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CoinInspect.clearCache();
  });

  tearDown(() => SuiApi.instance.clientForTest = null);

  group('链上体检字段映射', () {
    test('FIXED + 无 DenyCap：不可增发、不可冻结、不可暂停', () async {
      SuiApi.instance.clientForTest = _chain(
        supplyState: 'FIXED',
        regulatedState: 'UNREGULATED',
        pause: false,
      );
      final data = await CoinInspect.fetch(_cetus);
      expect(data, isNotNull);
      expect(data!.supplyState, CoinSupplyState.fixed);
      expect(data.regulated, isFalse);
      expect(data.allowGlobalPause, isFalse);
      expect(data.supplyLabel, '10.00 亿');
      expect(data.metaObjectId, startsWith('0x054fc3e4'));
      // 时间戳是 UTC，展示前转本地时区。
      expect(data.metaUpdatedAt, isNotNull);
    });

    test('REGULATED：即便 denyCap 字段没返回，也判定为可冻结', () async {
      SuiApi.instance.clientForTest = _chain(
        supplyState: 'BURN_ONLY',
        regulatedState: 'REGULATED',
        pause: true,
      );
      final data = await CoinInspect.fetch(_cetus);
      expect(data!.supplyState, CoinSupplyState.burnOnly);
      expect(data.regulated, isTrue);
      expect(data.allowGlobalPause, isTrue);
    });

    test('有 denyCap 对象也算可冻结', () async {
      SuiApi.instance.clientForTest = _chain(
        supplyState: 'FIXED',
        regulatedState: 'UNREGULATED',
        pause: false,
        denyCap: '0x0000000000000000000000000000000000000000000000000000000000000001',
      );
      final data = await CoinInspect.fetch(_cetus);
      expect(data!.regulated, isTrue);
    });

    test('supplyState 缺失（老币）→ unknown，不能假装固定上限', () async {
      SuiApi.instance.clientForTest = _chain(
        supplyState: '',
        regulatedState: 'UNREGULATED',
        pause: false,
      );
      final data = await CoinInspect.fetch(_cetus);
      expect(data!.supplyState, CoinSupplyState.unknown);
    });

    test('查询失败返回 null，不抛给页面', () async {
      SuiApi.instance.clientForTest = MockClient((request) async => http.Response('boom', 500));
      expect(await CoinInspect.fetch(_cetus), isNull);
    });
  });

  group('代币资料', () {
    test('未核验代币不给内置官网，避免假币借 symbol 导流', () {
      final profile = TokenProfiles.of(
        _cetus,
        meta: const TokenChainMeta(
          symbol: 'CETUS',
          decimals: 9,
          iconUrl: null,
          name: 'Cetus Token',
          description: null,
        ),
        verified: false,
      );
      expect(profile.website, isNull);
      expect(profile.tagline, isNull);
      expect(profile.builtIn, isFalse);
    });

    test('已核验代币拿到分类、定位与文档', () {
      final profile = TokenProfiles.of(
        _cetus,
        meta: const TokenChainMeta(
          symbol: 'CETUS',
          decimals: 9,
          iconUrl: null,
          name: 'Cetus Token',
          description: null,
        ),
        verified: true,
      );
      expect(profile.category, 'DEX');
      expect(profile.tagline, contains('集中流动性'));
      expect(profile.website, 'https://cetus.zone');
      expect(profile.docs, isNotNull);
      expect(profile.builtIn, isTrue);
    });

    test('链上简介里的官网优先于内置白名单', () {
      final profile = TokenProfiles.of(
        _cetus,
        meta: const TokenChainMeta(
          symbol: 'CETUS',
          decimals: 9,
          iconUrl: null,
          name: 'Cetus Token',
          description: 'Official site: https://example.org/cetus and https://x.com/CetusProtocol',
        ),
        verified: true,
      );
      expect(profile.website, 'https://example.org/cetus');
      expect(profile.twitter, 'https://x.com/CetusProtocol');
    });
  });

  group('风险提示', () {
    testWidgets('全绿时给一句明确的结论，而不是空白卡', (tester) async {
      const data = CoinInspection(
        coinType: _cetus,
        supplyState: CoinSupplyState.fixed,
        regulated: false,
        allowGlobalPause: false,
      );
      await tester.pumpWidget(_host(
        const TokenRiskCard(verified: true, inspection: data, reserveSui: 184320),
      ));
      expect(find.textContaining('未发现风险信号'), findsOneWidget);
    });

    testWidgets('未声明供应 + 可冻结 + 可暂停：三条都要出现', (tester) async {
      const data = CoinInspection(
        coinType: _cetus,
        supplyState: CoinSupplyState.unknown,
        regulated: true,
        allowGlobalPause: true,
      );
      await tester.pumpWidget(_host(
        const TokenRiskCard(verified: true, inspection: data, reserveSui: 184320),
      ));
      expect(find.textContaining('供应上限未声明'), findsOneWidget);
      expect(find.textContaining('DenyCap'), findsOneWidget);
      expect(find.textContaining('一键暂停'), findsOneWidget);
    });

    testWidgets('未核验 + 池子太薄也要提示', (tester) async {
      const data = CoinInspection(
        coinType: _cetus,
        supplyState: CoinSupplyState.fixed,
        regulated: false,
        allowGlobalPause: false,
      );
      await tester.pumpWidget(_host(
        const TokenRiskCard(verified: false, inspection: data, reserveSui: 320),
      ));
      expect(find.textContaining('不在钱包核验名单'), findsOneWidget);
      expect(find.textContaining('不足 1000'), findsOneWidget);
    });
  });

  group('持仓占比', () {
    testWidgets('245 / 10 亿 = 0.0000245%：不用科学计数，也不写 0.00%', (tester) async {
      const data = CoinInspection(
        coinType: _cetus,
        decimals: 9,
        supplyRaw: '1000000000000000000',
        supplyState: CoinSupplyState.fixed,
      );
      await tester.pumpWidget(_host(
        const TokenChainCard(inspection: data, symbol: 'CETUS', holdingAmount: 245),
      ));
      expect(find.textContaining('0.0000245%'), findsOneWidget);
    });

    testWidgets('没有供应量时不渲染占比行', (tester) async {
      const data = CoinInspection(
        coinType: _cetus,
        supplyState: CoinSupplyState.fixed,
      );
      await tester.pumpWidget(_host(
        const TokenChainCard(inspection: data, symbol: 'CETUS', holdingAmount: 245),
      ));
      expect(find.text('持仓占供应'), findsNothing);
    });
  });

  testWidgets('完全没资料时给一句实话，不塞占位符', (tester) async {
    final profile = TokenProfiles.of(
      '0x1::unknown::UNKNOWN',
      meta: const TokenChainMeta(
        symbol: 'UNKNOWN',
        decimals: 9,
        iconUrl: null,
        name: 'Unknown',
        description: null,
      ),
      verified: false,
    );
    await tester.pumpWidget(_host(
      TokenAboutCard(
        coinType: '0x1::unknown::UNKNOWN',
        symbol: 'UNKNOWN',
        profile: profile,
        onOpenUrl: (_) {},
      ),
    ));
    expect(find.textContaining('没有在链上填写简介'), findsOneWidget);
  });
}

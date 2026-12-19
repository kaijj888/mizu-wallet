import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/core/suins.dart';
import 'package:mizu_wallet/core/suins_pricing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SuiNS 报价：定价表读链上 → 可用性查 GraphQL → 组合成一条报价。
///
/// 为什么值得单测：价格是「用户会不会真的付钱」的唯一依据。
/// 长度差一位价格差 50 倍（3 位 0.5 SUI vs 5 位 0.01 SUI），
/// 这一层算错，页面就会用假数字劝人付款。
class _FakeNode {
  _FakeNode({this.nameRecord, this.pricing});
  final Map<String, dynamic>? nameRecord;
  final Map<String, dynamic>? pricing;
  int pricingCalls = 0;

  static Map<String, dynamic> _field(String type, Map<String, dynamic> value) => {
        'contents': {
          'type': {'repr': type},
          'json': {'id': '0xfield', 'name': {'dummy_field': false}, 'value': value},
        },
      };

  http.Client client() => MockClient((request) async {
        final body = request.body;
        if (body.contains('SuiNsPricing')) {
          pricingCalls++;
          return http.Response(
            jsonEncode({
              'data': {
                'object': {
                  'dynamicFields': {
                    'nodes': [
                      // 无关的字段：验证解析是按类型挑的，不是「拿第一个」。
                      _field('$package::suins::Admin', {'dummy_field': false}),
                      if (pricing != null)
                        _field('$package::pricing_config::PricingConfig', {'pricing': pricing}),
                    ],
                  },
                },
              },
            }),
            200,
          );
        }
        if (body.contains('ResolveSuiName')) {
          return http.Response(jsonEncode({'data': {'nameRecord': nameRecord}}), 200);
        }
        if (body.contains('SuiNameOwner')) {
          return http.Response(jsonEncode({'data': {'object': {'owner': null}}}), 200);
        }
        return http.Response(jsonEncode({'data': {}}), 200);
      });
}

const package = '0xd22b24490e0bae52676651b4f56660a5ff8022a2576e0089f79b3c88d44e08f0';

/// 链上真实结构：`vector<(Range, u64)>` 被 GraphQL 展开成 contents 数组。
Map<String, dynamic> _realPricing() => {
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
    };

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
  });
  setUp(() {
    SuiNs.clearCache();
    SuiNsPricing.clearCache();
  });
  tearDown(() {
    SuiApi.instance.clientForTest = null;
    SuiNsPricing.clearCache();
  });

  test('定价表按链上结构解析，并算出 3/4/5 位的年价', () async {
    SuiApi.instance.clientForTest = _FakeNode(pricing: _realPricing()).client();

    final rules = await SuiNsPricing.rules();
    expect(rules.length, 3);
    expect(rules[0].minLen, 3);
    expect(rules[0].mistPerYear, BigInt.from(500000000));
    expect(rules[2].maxLen, 63);
    expect(rules[2].mistPerYear, BigInt.from(10000000));
    expect(rules[2].covers(12), isTrue);
    expect(rules[2].covers(3), isFalse);
  });

  test('未注册 + 5 位名字 = 0.01 SUI/年，3 年合计 0.03', () async {
    SuiApi.instance.clientForTest = _FakeNode(pricing: _realPricing()).client();

    final quote = await SuiNsPricing.quote('hello', years: 3);
    expect(quote.status, SuiNsQuoteStatus.available);
    expect(quote.length, 5);
    expect(quote.suiPerYear, closeTo(0.01, 1e-9));
    expect(quote.totalSui, closeTo(0.03, 1e-9));
  });

  test('3 位名字走 0.5 SUI 档，不是 0.01（差 50 倍）', () async {
    SuiApi.instance.clientForTest = _FakeNode(pricing: _realPricing()).client();

    final quote = await SuiNsPricing.quote('abc');
    expect(quote.status, SuiNsQuoteStatus.available);
    expect(quote.suiPerYear, closeTo(0.5, 1e-9));
  });

  test('已注册 → taken，并带回持有人与到期时间', () async {
    SuiApi.instance.clientForTest = _FakeNode(
      pricing: _realPricing(),
      nameRecord: {
        'domain': 'alice.sui',
        'target': {'address': '0x5e813e4a1c9d0b3f2a7c8e1d4b6f9a0c2e5d7b8f1a3c5e7d9b0f2a4c6e8d0b32'},
        'contents': {
          'json': {
            'nft_id': '0xnft',
            'expiration_timestamp_ms': '${DateTime.now().add(const Duration(days: 100)).millisecondsSinceEpoch}',
            'target_address': '0x5e813e4a1c9d0b3f2a7c8e1d4b6f9a0c2e5d7b8f1a3c5e7d9b0f2a4c6e8d0b32',
          },
        },
      },
    ).client();

    final quote = await SuiNsPricing.quote('alice.sui');
    expect(quote.status, SuiNsQuoteStatus.taken);
    expect(quote.holder, isNotNull);
    expect(quote.available, isFalse);
  });

  test('已过期 → reclaimable（能重新注册）', () async {
    SuiApi.instance.clientForTest = _FakeNode(
      pricing: _realPricing(),
      nameRecord: {
        'domain': 'old.sui',
        'target': null,
        'contents': {
          'json': {
            'nft_id': '0xnft',
            'expiration_timestamp_ms': '${DateTime.now().subtract(const Duration(days: 10)).millisecondsSinceEpoch}',
            'target_address': null,
          },
        },
      },
    ).client();

    final quote = await SuiNsPricing.quote('old.sui');
    expect(quote.status, SuiNsQuoteStatus.reclaimable);
    expect(quote.available, isTrue);
  });

  test('多级域名 = 不支持，不是格式错误', () async {
    SuiApi.instance.clientForTest = _FakeNode(pricing: _realPricing()).client();
    final quote = await SuiNsPricing.quote('a.b.sui');
    expect(quote.status, SuiNsQuoteStatus.unsupported);
  });

  test('大写 / 非法字符 = 格式错误，且不发请求', () async {
    final fake = _FakeNode(pricing: _realPricing());
    SuiApi.instance.clientForTest = fake.client();
    final quote = await SuiNsPricing.quote('alice_.sui');
    expect(quote.status, SuiNsQuoteStatus.invalid);
    expect(fake.pricingCalls, 0);
  });

  test('定价表拿不到时仍能判断可用性（价格留空而不是编一个）', () async {
    SuiApi.instance.clientForTest = _FakeNode().client();

    final quote = await SuiNsPricing.quote('hello');
    expect(quote.status, SuiNsQuoteStatus.available);
    expect(quote.mistPerYear, isNull);
    expect(quote.totalSui, isNull);
  });
}

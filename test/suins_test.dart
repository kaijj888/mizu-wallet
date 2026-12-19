import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/core/suins.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一组按 GraphQL 操作名分派的假响应。
///
/// 现实里 `nameRecord` 与 `object(owner)` 是两条请求，这里用同一个 MockClient
/// 计数，顺便验证「target 为空时必须补查 NFT 持有者」这条回落路径。
class _FakeNode {
  _FakeNode(this.nameRecord, {this.owner});
  final Map<String, dynamic>? nameRecord;
  final Map<String, dynamic>? owner;
  int calls = 0;

  http.Client client() => MockClient((request) async {
        calls++;
        final body = request.body;
        if (body.contains('ResolveSuiName')) {
          return http.Response(jsonEncode({'data': {'nameRecord': nameRecord}}), 200);
        }
        if (body.contains('SuiNameOwner')) {
          return http.Response(jsonEncode({'data': {'object': {'owner': owner}}}), 200);
        }
        if (body.contains('ReverseSuiName')) {
          return http.Response(jsonEncode({'data': {'address': null}}), 200);
        }
        return http.Response(jsonEncode({'data': {}}), 200);
      });
}

Map<String, dynamic> _record({
  String domain = 'alice.sui',
  String? target,
  String? nftId = '0xabc',
  int? expiresMs,
}) =>
    {
      'domain': domain,
      'target': target == null ? null : {'address': target},
      'contents': {
        'json': {
          'nft_id': nftId,
          'expiration_timestamp_ms': '${expiresMs ?? DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch}',
          'target_address': target,
        },
      },
    };

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 节点选择 / 自定义节点都从 SharedPreferences 读，测试里给个空实现。
    SharedPreferences.setMockInitialValues({});
  });
  setUp(SuiNs.clearCache);
  tearDown(() => SuiApi.instance.clientForTest = null);

  group('SuiNs.normalize', () {
    test('接受一级 .sui 名称并统一小写', () {
      expect(SuiNs.normalize('alice.sui'), 'alice.sui');
      expect(SuiNs.normalize('Alice.SUI'), 'alice.sui');
      expect(SuiNs.normalize('  alice.sui  '), 'alice.sui');
      expect(SuiNs.normalize('a1-b2.sui'), 'a1-b2.sui');
    });

    test('@ 前缀补后缀', () {
      expect(SuiNs.normalize('@alice'), 'alice.sui');
      expect(SuiNs.normalize('@alice.sui'), 'alice.sui');
    });

    test('拒绝裸名字、非 .sui 后缀、非法字符', () {
      expect(SuiNs.normalize('alice'), isNull);
      expect(SuiNs.normalize('alice.eth'), isNull);
      expect(SuiNs.normalize('alice_.sui'), isNull);
      expect(SuiNs.normalize('-alice.sui'), isNull);
      expect(SuiNs.normalize('alice-.sui'), isNull);
      expect(SuiNs.normalize(''), isNull);
    });

    test('多级域名识别为不支持而不是非法', () {
      expect(SuiNs.normalize('a.b.sui'), isNull);
      expect(SuiNs.isSubName('a.b.sui'), isTrue);
      expect(SuiNs.isSubName('alice.sui'), isFalse);
    });

    test('长度上限与官方一致（63）', () {
      final long = 'a' * 63;
      expect(SuiNs.normalize('$long.sui'), isNotNull);
      expect(SuiNs.normalize('${'a' * 64}.sui'), isNull);
    });
  });

  group('SuiNs.resolve', () {
    test('target_address 存在时直接返回补零地址', () async {
      final node = _FakeNode(_record(target: '0x5e813E4c2504b76bfbef802411c11d1688b5d35f7a5c209e9eb4eb78780b322a'));
      SuiApi.instance.clientForTest = node.client();

      final result = await SuiNs.resolve('navi.sui');
      expect(result.isOk, isTrue);
      expect(result.domain, 'navi.sui');
      expect(result.address, '0x5e813e4c2504b76bfbef802411c11d1688b5d35f7a5c209e9eb4eb78780b322a');
      expect(node.calls, 1, reason: '有 target 时不应该再查 owner');
    });

    test('target 为空时回落到 NFT 持有者', () async {
      final node = _FakeNode(
        _record(target: null),
        owner: {
          '__typename': 'AddressOwner',
          'address': {'address': '0xa81a2328b7bbf70ab196d6aca400b5b0721dec7615bf272d95e0b0df04517e72'},
        },
      );
      SuiApi.instance.clientForTest = node.client();

      final result = await SuiNs.resolve('mysten.sui');
      expect(result.isOk, isTrue);
      expect(result.address, '0xa81a2328b7bbf70ab196d6aca400b5b0721dec7615bf272d95e0b0df04517e72');
      expect(node.calls, 2);
    });

    test('NFT 被 shared object 持有时没有可转账地址', () async {
      final node = _FakeNode(_record(target: null), owner: {'__typename': 'Shared'});
      SuiApi.instance.clientForTest = node.client();

      final result = await SuiNs.resolve('mysten.sui');
      expect(result.status, SuiNameStatus.noAddress);
      expect(result.address, isNull);
    });

    test('过期域名直接拒绝', () async {
      final node = _FakeNode(_record(
        target: '0x5e813e4c2504b76bfbef802411c11d1688b5d35f7a5c209e9eb4eb78780b322a',
        expiresMs: DateTime.now().subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      ));
      SuiApi.instance.clientForTest = node.client();

      final result = await SuiNs.resolve('alice.sui');
      expect(result.status, SuiNameStatus.expired);
      expect(result.address, isNull);
    });

    test('未注册域名返回 notFound', () async {
      final node = _FakeNode(null);
      SuiApi.instance.clientForTest = node.client();

      final result = await SuiNs.resolve('nobody-here.sui');
      expect(result.status, SuiNameStatus.notFound);
    });

    test('结果有缓存，重复解析不重复打节点', () async {
      final node = _FakeNode(_record(target: '0x5e813e4c2504b76bfbef802411c11d1688b5d35f7a5c209e9eb4eb78780b322a'));
      SuiApi.instance.clientForTest = node.client();

      await SuiNs.resolve('navi.sui');
      await SuiNs.resolve('navi.sui');
      await SuiNs.resolve('NAVI.sui');
      expect(node.calls, 1);
    });

    test('并发解析同一域名只发一次请求', () async {
      final node = _FakeNode(_record(target: '0x5e813e4c2504b76bfbef802411c11d1688b5d35f7a5c209e9eb4eb78780b322a'));
      SuiApi.instance.clientForTest = node.client();

      await Future.wait([SuiNs.resolve('navi.sui'), SuiNs.resolve('navi.sui')]);
      expect(node.calls, 1);
    });

    test('非法输入不发请求', () async {
      final node = _FakeNode(_record());
      SuiApi.instance.clientForTest = node.client();

      final result = await SuiNs.resolve('Alice Doe');
      expect(result.status, SuiNameStatus.invalid);
      expect(node.calls, 0);
    });

    test('多级域名明确标记为不支持', () async {
      final node = _FakeNode(_record());
      SuiApi.instance.clientForTest = node.client();

      final result = await SuiNs.resolve('sub.alice.sui');
      expect(result.status, SuiNameStatus.unsupported);
      expect(node.calls, 0);
    });
  });
}

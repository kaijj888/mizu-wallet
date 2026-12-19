import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/dapps.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/core/swap_quotes.dart';

/// v4.2 增量验收：节点清单、提供方报价、DApp 目录、合约编辑器。
void main() {
  group('节点清单', () {
    test('主网至少 5 个节点，且全部是 https', () {
      final nodes = SuiApi.builtInNodes('mainnet');
      expect(nodes.length, greaterThanOrEqualTo(5));
      for (final node in nodes) {
        expect(node.url.startsWith('https://'), isTrue, reason: '${node.name} 不是 https');
      }
    });

    test('节点 id 不重复，且带分组与说明', () {
      for (final network in ['mainnet', 'testnet', 'devnet']) {
        final nodes = SuiApi.builtInNodes(network);
        final ids = nodes.map((node) => node.id).toSet();
        expect(ids.length, nodes.length, reason: '$network 存在重复 id');
        for (final node in nodes) {
          expect(node.note.isNotEmpty, isTrue, reason: '${node.name} 缺少来源说明');
          expect(node.builtIn, isTrue);
        }
      }
    });

    test('主网至少有一个官方节点与三个公共网关', () {
      final nodes = SuiApi.builtInNodes('mainnet');
      expect(nodes.where((node) => node.tier == NodeTier.official).length, greaterThanOrEqualTo(2));
      expect(nodes.where((node) => node.tier == NodeTier.public).length, greaterThanOrEqualTo(3));
    });
  });

  group('DApp 目录', () {
    test('条目不少于 25 条，且名称与域名唯一', () {
      expect(DappCatalog.items.length, greaterThanOrEqualTo(25));
      final names = DappCatalog.items.map((dapp) => dapp.name).toSet();
      expect(names.length, DappCatalog.items.length, reason: '有重名的 dApp');
      final hosts = DappCatalog.items.map((dapp) => Uri.parse(dapp.url).host).toSet();
      expect(hosts.length, DappCatalog.items.length, reason: '有重复域名');
    });

    test('每条都有分类、描述与图标', () {
      for (final dapp in DappCatalog.items) {
        expect(dapp.category.isNotEmpty, isTrue, reason: '${dapp.name} 缺分类');
        expect(dapp.description.isNotEmpty, isTrue, reason: '${dapp.name} 缺描述');
        expect(dapp.icon.isNotEmpty, isTrue, reason: '${dapp.name} 缺图标');
      }
    });
  });

  group('提供方报价', () {
    const from = '0x2::sui::SUI';
    const to = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';

    String cetusResponse(int out) => jsonEncode({
          'code': 200,
          'msg': 'Success',
          'data': {
            'amount_in': 1000000000,
            'amount_out': out,
            'deviation_ratio': '0.0035',
            'gas': 35000,
            'routes': [
              {
                'path': [
                  {'provider': 'AFTERMATH', 'from': from, 'target': to},
                ],
                'amount_out': out,
              },
            ],
          },
        });

    test('四个提供方都拿到真实报价，并按输出量排序', () async {
      SwapQuoteService.instance.clientForTest = MockClient((request) async {
        if (request.url.host.contains('deepbook-indexer')) {
          return http.Response(
            jsonEncode({
              'SUI_USDC': {'last_price': 0.9, 'base_volume': 100.0},
            }),
            200,
          );
        }
        final out = request.url.queryParameters['providers'] == 'FLOWX' ? 890000 : 896905;
        return http.Response(cetusResponse(out), 200);
      });

      final venues = await SwapQuoteService.instance.fetch(
        fromType: from,
        toType: to,
        amountRaw: '1000000000',
        toDecimals: 6,
        fromDecimals: 9,
        spotRate: 0.9,
        force: true,
      );

      expect(venues.length, 4);
      expect(venues.every((venue) => venue.available), isTrue);
      // 输出量大的排前面。
      for (var i = 1; i < venues.length; i++) {
        expect(venues[i - 1].amountOut!, greaterThanOrEqualTo(venues[i].amountOut!));
      }
      // Cetus 聚合路径来自真实返回的 provider。
      expect(venues.first.hops, isNotEmpty);
      expect(venues.first.feeSui, isNotNull);
    });

    test('金额与价格是字符串时也能正确解析（真实接口就是字符串）', () async {
      // ⚠️ 回归护栏：
      // Cetus 聚合器 / DeepBook 索引器返回的 `amount_out`、`gas`、`last_price`
      // 都是**字符串**。之前用 `as num?` 强转 → TypeError 被 catch 吞掉 →
      // 所有提供方报价永远「不可用」→ 兑换页只能显示
      // 「当前数量暂无可用路由，请调整数量」。
      SwapQuoteService.instance.clientForTest = MockClient((request) async {
        if (request.url.host.contains('deepbook-indexer')) {
          return http.Response(
            jsonEncode({
              'SUI_USDC': {'last_price': '0.9', 'base_volume': '100.0'},
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'code': 200,
            'msg': 'Success',
            'data': {
              'amount_in': '1000000000',
              'amount_out': '896905',
              'deviation_ratio': '0.0035',
              'gas': '35000',
              'routes': [
                {
                  'path': [
                    {'provider': 'AFTERMATH', 'from': from, 'target': to},
                  ],
                },
              ],
            },
          }),
          200,
        );
      });

      final venues = await SwapQuoteService.instance.fetch(
        fromType: from,
        toType: to,
        amountRaw: '1000000000',
        toDecimals: 6,
        fromDecimals: 9,
        spotRate: 0.9,
        force: true,
      );

      final cetus = venues.firstWhere((v) => v.id == 'cetus');
      expect(cetus.available, isTrue, reason: '字符串金额必须解析成功');
      expect(cetus.amountOut, isNotNull);
      expect(cetus.amountOut, closeTo(0.896905, 0.000001));
      // gas 是字符串也要能换算。
      expect(cetus.feeSui, isNotNull);

      final deepbook = venues.firstWhere((v) => v.id == 'deepbook');
      expect(deepbook.available, isTrue, reason: '字符串价格必须解析成功');
      expect(deepbook.amountOut, isNotNull);
    });

    test('接口报错时标记为不可用，而不是给出假数字', () async {
      SwapQuoteService.instance.clientForTest = MockClient((request) async {
        return http.Response(jsonEncode({'code': 400, 'msg': 'Providers is required'}), 400);
      });

      final venues = await SwapQuoteService.instance.fetch(
        fromType: from,
        toType: to,
        amountRaw: '1000000000',
        toDecimals: 6,
        fromDecimals: 9,
        spotRate: 0.9,
        force: true,
      );

      expect(venues.length, 4);
      expect(venues.every((venue) => !venue.available), isTrue);
      expect(venues.every((venue) => venue.amountOut == null), isTrue);
      expect(venues.first.note.isNotEmpty, isTrue, reason: '不可用必须说明原因');
    });

    test('DeepBook 认得 SUI/USDC 交易对', () async {
      SwapQuoteService.instance.clientForTest = MockClient((request) async {
        if (request.url.host.contains('deepbook-indexer')) {
          return http.Response(
            jsonEncode({
              'SUI_USDC': {'last_price': 0.9, 'base_volume': 100.0},
            }),
            200,
          );
        }
        return http.Response(cetusResponse(896905), 200);
      });

      final venues = await SwapQuoteService.instance.fetch(
        fromType: from,
        toType: to,
        amountRaw: '1000000000',
        toDecimals: 6,
        fromDecimals: 9,
        spotRate: 0.9,
        force: true,
      );

      final deepbook = venues.firstWhere((venue) => venue.id == 'deepbook');
      expect(deepbook.available, isTrue);
      // 1 SUI × 0.9 × 0.998（手续费）
      expect(deepbook.amountOut, closeTo(0.8982, 0.0001));
    });

    tearDown(() => SwapQuoteService.instance.clientForTest = null);
  });
}

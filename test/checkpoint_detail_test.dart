import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/checkpoint_screen.dart';
import 'package:mizu_wallet/screens/explorer_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';

/// 区块详情页回归测试。
///
/// 三条主线：
/// 1. **字段名**：Sui GraphQL 的字段名一旦被「凭记忆」写错，整页就是空的。
///    这里用与生产节点真实响应一致的样本，逐个断言
///    `previousCheckpointDigest` / `contentBcs` / `validatorSignatures.signersMap`
///    / `epoch.validatorSet.contents.json` 这些**经 introspection 实测确认**的字段
///    确实被解析到。样本里刻意放一个「看起来像但其实不是」的字段
///    （`previousBlockDigest`）来验证代码不会误读它。
/// 2. **降级**：验证者列表为空 / 分页中途断掉 / epoch 数据缺失时，
///    详情页不能崩，其余字段照常显示。
/// 3. **入口**：区块列表点一下必须能进详情页（之前点区块没反应）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    SuiApi.instance.clientForTest = null;
  });

  // ---------------------------------------------------------------------------
  // 样本：形状与生产节点 graphql.mainnet.sui.io 真实响应一致
  // ---------------------------------------------------------------------------

  /// 区块详情主体：字段名全部按 introspection 实测结果。
  final checkpointDetailFixture = {
    'checkpoint': {
      'sequenceNumber': 340931363,
      'digest': 'EFC1XmvqubGBQr1DjitmbHBkKmTbfPHELg5h8irNbqJC',
      // 父块摘要的真名：previousCheckpointDigest。
      'previousCheckpointDigest': 'AjMTGJWDYLQ9aYxyduvBakSypbdKAsqL1eG6xuQqDJvk',
      'contentDigest': '14GM1eBwNmwBsLU2SjNfprCSNPDFrm846cAaXdgoDwBN',
      'artifactsDigest': '6WTNecEAUZFCfLQ38Pwyw5QDPJkeJTLvH8hPSy2PmFdT',
      'timestamp': '2026-11-02T18:06:29.735Z',
      'networkTotalTransactions': 6435178240,
      // Base64，解码后 8 字节 → 区块大小 8 B。
      'contentBcs': 'AAAAAAAAAAE=',
      'summaryBcs': 'EwUAAAAAAAAjM1IUAAAAAAAHkX8BAAAAIA==',
      'rollingGasSummary': {
        'computationCost': 1596084589840,
        'storageCost': 210115355822000,
        'storageRebate': 209930693599399,
        'nonRefundableStorageFee': 20995280201,
      },
      'validatorSignatures': {
        'signature': 'uNYDLfaFIeJ8cGGwQtdNFryJqiOmV/QdzJJgrwo6',
        'signersMap': [0, 1, 2, 3, 5],
      },
      'epoch': {
        'epochId': 1299,
        'startTimestamp': '2026-11-02T00:05:44.092Z',
        'endTimestamp': null,
        'referenceGasPrice': '100',
        'totalCheckpoints': 272631,
        'totalTransactions': 9520647,
      },
      'transactions': {
        'nodes': [
          {
            'digest': 'TX_A',
            'sender': {'address': '0xaaaa'},
            'effects': {'status': 'SUCCESS', 'timestamp': '2026-11-02T18:06:29.700Z'},
          },
          {
            'digest': 'TX_B',
            'sender': {'address': '0xbbbb'},
            'effects': {'status': 'FAILURE', 'timestamp': '2026-11-02T18:06:29.710Z'},
          },
        ],
        'pageInfo': {'hasNextPage': false, 'endCursor': 'cursor-1'},
      },
    },
  };

  /// 验证者分页第一页：contents.json 里才有名字 / 地址 / 质押量。
  final validatorPageFixture = {
    'checkpoint': {
      'epoch': {
        'epochId': 1299,
        'validatorSet': {
          'activeValidators': {
            'nodes': [
              {
                'atRisk': 0,
                'contents': {
                  'json': {
                    'metadata': {
                      'sui_address': '0xval1',
                      'name': 'InfStones',
                    },
                    'voting_power': 13,
                    'gas_price': '250000',
                    'commission_rate': 700,
                    'staking_pool': {'sui_balance': '9396197491934379'},
                  },
                },
              },
              {
                'atRisk': 0,
                'contents': {
                  'json': {
                    'metadata': {
                      'sui_address': '0xval2',
                      'name': 'Obelisk',
                    },
                    'voting_power': 41,
                    'gas_price': '1000',
                    'commission_rate': 500,
                    'staking_pool': {'sui_balance': '29463349697587720'},
                  },
                },
              },
              {
                'atRisk': 0,
                'contents': {
                  'json': {
                    'metadata': {
                      'sui_address': '0xval3',
                      'name': 'Astro-Stakers',
                    },
                    'voting_power': 55,
                    'gas_price': '1000',
                    'commission_rate': 600,
                    'staking_pool': {'sui_balance': '38636190176817274'},
                  },
                },
              },
            ],
            'pageInfo': {'hasNextPage': false, 'endCursor': null},
          },
        },
      },
    },
  };

  /// 验证者总数 / 总质押量：ValidatorSet.contents.json。
  final validatorTotalsFixture = {
    'checkpoint': {
      'epoch': {
        'epochId': 1299,
        'validatorSet': {
          'contents': {
            'json': {
              'total_stake': '7075756285645238976',
              'active_validators': [
                {'metadata': {'sui_address': '0xval1'}},
                {'metadata': {'sui_address': '0xval2'}},
                {'metadata': {'sui_address': '0xval3'}},
              ],
            },
          },
        },
      },
    },
  };

  /// 区块列表用的指标（GraphQL 别名批量查询）。
  final checkpointMetricsFixture = {
    'c0': {
      'sequenceNumber': 340931363,
      'contentBcs': 'AAAAAAAAAAE=',
      'validatorSignatures': {'signersMap': [0, 1, 2, 3, 5]},
    },
  };

  http.Response respond(Map<String, dynamic> data) => http.Response(
        jsonEncode({'data': data}),
        200,
        headers: {'content-type': 'application/json'},
      );

  /// 按 GraphQL operation 名分发的 mock。
  MockClient buildClient({
    Map<String, dynamic>? detail,
    Map<String, dynamic>? validators,
    Map<String, dynamic>? totals,
    Map<String, dynamic>? metrics,
    Map<String, dynamic>? checkpoints,
  }) {
    return MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final query = body['query'] as String;
      if (query.contains('CheckpointDetailFull')) {
        return respond(detail ?? checkpointDetailFixture);
      }
      if (query.contains('CheckpointValidators')) {
        return respond(validators ?? validatorPageFixture);
      }
      if (query.contains('CheckpointValidatorTotals')) {
        return respond(totals ?? validatorTotalsFixture);
      }
      if (query.contains('CheckpointMetrics')) {
        return respond(metrics ?? checkpointMetricsFixture);
      }
      if (query.contains('query Checkpoints')) {
        return respond(checkpoints ?? {
          'checkpoints': {
            'nodes': [
              {
                'sequenceNumber': 340931363,
                'digest': 'EFC1XmvqubGBQr1DjitmbHBkKmTbfPHELg5h8irNbqJC',
                'timestamp': '2026-11-02T18:06:29.735Z',
                'networkTotalTransactions': '6435178240',
                'transactions': {
                  'nodes': [
                    {'digest': 'TX_A'},
                  ],
                },
              },
            ],
            'pageInfo': {'hasPreviousPage': true, 'startCursor': 'cursor-ck'},
          },
        });
      }
      if (query.contains('query Transactions')) {
        return respond({
          'transactions': {
            'nodes': [
              {
                'digest': 'TX_LIST_1',
                'sender': {'address': '0xcccc'},
                'effects': {'status': 'SUCCESS', 'timestamp': '2026-11-02T18:06:29.700Z'},
              },
            ],
            'pageInfo': {'hasPreviousPage': false, 'startCursor': 'cursor-tx'},
          },
        });
      }
      if (query.contains('NetworkOverview')) {
        return respond({
          'epoch': {
            'epochId': 1299,
            'referenceGasPrice': '100',
            'startTimestamp': '2026-11-02T00:05:44.092Z',
          },
          'checkpoint': {'sequenceNumber': 340931363, 'networkTotalTransactions': '6435178240'},
          'checkpoints': {'nodes': []},
        });
      }
      // 其余查询（链指标等）返回空壳，不影响被测逻辑。
      return respond({'epoch': null, 'checkpoint': null});
    });
  }

  // ---------------------------------------------------------------------------
  // 1. 字段名解析
  // ---------------------------------------------------------------------------

  group('checkpointDetail 字段解析', () {
    test('区块头字段按 introspection 实测的字段名解析', () async {
      SuiApi.instance.clientForTest = buildClient();
      final detail = await SuiApi.instance.checkpointDetail(340931363, network: 'mainnet');

      expect(detail.sequence, 340931363);
      expect(detail.digest, 'EFC1XmvqubGBQr1DjitmbHBkKmTbfPHELg5h8irNbqJC');
      // 父块摘要：字段名是 previousCheckpointDigest。
      expect(detail.previousDigest, 'AjMTGJWDYLQ9aYxyduvBakSypbdKAsqL1eG6xuQqDJvk');
      expect(detail.contentDigest, '14GM1eBwNmwBsLU2SjNfprCSNPDFrm846cAaXdgoDwBN');
      expect(detail.artifactsDigest, '6WTNecEAUZFCfLQ38Pwyw5QDPJkeJTLvH8hPSy2PmFdT');
      expect(detail.timestamp, '2026-11-02T18:06:29.735Z');
      expect(detail.networkTotalTransactions, 6435178240);
    });

    test('epoch 与 gas 字段解析', () async {
      SuiApi.instance.clientForTest = buildClient();
      final detail = await SuiApi.instance.checkpointDetail(340931363, network: 'mainnet');

      expect(detail.epoch, 1299);
      expect(detail.epochStart, '2026-11-02T00:05:44.092Z');
      // 当前 epoch 的 endTimestamp 在链上就是 null。
      expect(detail.epochEnd, isNull);
      expect(detail.referenceGasPrice, BigInt.from(100));
      expect(detail.epochTotalCheckpoints, 272631);
      expect(detail.epochTotalTransactions, BigInt.from(9520647));

      expect(detail.gasComputation, BigInt.from(1596084589840));
      expect(detail.gasStorage, BigInt.from(210115355822000));
      expect(detail.gasStorageRebate, BigInt.from(209930693599399));
      expect(detail.gasNonRefundable, BigInt.from(20995280201));
    });

    test('contentBcs / summaryBcs 解码出字节数（区块大小）', () async {
      SuiApi.instance.clientForTest = buildClient();
      final detail = await SuiApi.instance.checkpointDetail(340931363, network: 'mainnet');

      // 'AAAAAAAAAAE=' 解码后是 8 字节。
      expect(detail.sizeBytes, 8);
      expect(detail.sizeLabel, '8 B');
      expect(detail.summaryBytes, greaterThan(0));
    });

    test('validatorSignatures 解析出聚合签名与签名者位图', () async {
      SuiApi.instance.clientForTest = buildClient();
      final detail = await SuiApi.instance.checkpointDetail(340931363, network: 'mainnet');

      expect(detail.aggregatedSignature, 'uNYDLfaFIeJ8cGGwQtdNFryJqiOmV/QdzJJgrwo6');
      expect(detail.signers, [0, 1, 2, 3, 5]);
      expect(detail.signerCount, 5);
    });

    test('区块内交易解析：digest / sender / status / timestamp', () async {
      SuiApi.instance.clientForTest = buildClient();
      final detail = await SuiApi.instance.checkpointDetail(340931363, network: 'mainnet');

      expect(detail.transactions, hasLength(2));
      expect(detail.transactions.first.digest, 'TX_A');
      expect(detail.transactions.first.sender, '0xaaaa');
      expect(detail.transactions.first.status, 'SUCCESS');
      expect(detail.transactions.first.success, isTrue);
      expect(detail.transactions.last.status, 'FAILURE');
      expect(detail.transactions.last.success, isFalse);
      expect(detail.hasMoreTransactions, isFalse);
    });

    test('字段名写错时解析结果必须为空（防回归）', () async {
      // 把真名换成看起来很像的 previousBlockDigest：
      // 如果代码还在读 previousCheckpointDigest，这里就必须是 null。
      final wrong = jsonDecode(jsonEncode(checkpointDetailFixture)) as Map<String, dynamic>;
      final cp = wrong['checkpoint'] as Map<String, dynamic>;
      cp['previousBlockDigest'] = cp.remove('previousCheckpointDigest');
      SuiApi.instance.clientForTest = buildClient(detail: wrong);

      final detail = await SuiApi.instance.checkpointDetail(340931363, network: 'mainnet');
      expect(detail.previousDigest, isNull);
    });

    test('区块不存在时抛 checkpointNotFound', () async {
      SuiApi.instance.clientForTest = buildClient(detail: const {});
      await expectLater(
        SuiApi.instance.checkpointDetail(340931363, network: 'mainnet'),
        throwsA(isA<SuiApiException>()),
      );
    });
  });

  // ---------------------------------------------------------------------------
  // 2. 验证者列表与降级
  // ---------------------------------------------------------------------------

  group('验证者列表', () {
    test('从 contents.json 解析名字 / 地址 / 质押量 / 票权', () async {
      SuiApi.instance.clientForTest = buildClient();
      final list = await SuiApi.instance.checkpointValidators(
        340931363,
        network: 'mainnet',
        signers: const [0, 1, 2, 3, 5],
      );

      expect(list, hasLength(3));
      expect(list[0].name, 'InfStones');
      expect(list[0].address, '0xval1');
      expect(list[0].stakingAmount, BigInt.from(9396197491934379));
      expect(list[0].votingPower, 13);
      expect(list[0].commissionRate, closeTo(0.07, 0.0001));
      // signersMap = [0,1,2,3,5]：第 0 / 1 / 2 个验证者签了本块。
      expect(list[0].signed, isTrue);
      expect(list[1].signed, isTrue);
      expect(list[2].signed, isTrue);
      // 下标 4 超出名单长度 → 不在 signersMap 里 → 未签名。
      expect(list.where((item) => !item.signed), isEmpty);
    });

    test('未落在 signersMap 里的验证者标记为未签名', () async {
      SuiApi.instance.clientForTest = buildClient();
      final list = await SuiApi.instance.checkpointValidators(
        340931363,
        network: 'mainnet',
        // 只签了第 0 个。
        signers: const [0],
      );
      expect(list[0].signed, isTrue);
      expect(list[1].signed, isFalse);
      expect(list[2].signed, isFalse);
    });

    test('总验证者数与总质押量来自 validatorSet.contents.json', () async {
      SuiApi.instance.clientForTest = buildClient();
      final totals = await SuiApi.instance.checkpointValidatorTotals(340931363, network: 'mainnet');

      expect(totals.total, 3);
      expect(totals.staked, BigInt.from(7075756285645238976));
    });

    test('验证者列表为空时降级为空数组而不抛异常', () async {
      SuiApi.instance.clientForTest = buildClient(
        validators: const {
          'checkpoint': {
            'epoch': {
              'epochId': 1299,
              'validatorSet': {
                'activeValidators': {'nodes': [], 'pageInfo': {'hasNextPage': false}},
              },
            },
          },
        },
      );
      final list = await SuiApi.instance.checkpointValidators(340931363, network: 'mainnet');
      expect(list, isEmpty);
    });

    test('验证者分页中断（hasNextPage 但无 endCursor）时停止且不抛异常', () async {
      SuiApi.instance.clientForTest = buildClient(
        validators: const {
          'checkpoint': {
            'epoch': {
              'epochId': 1299,
              'validatorSet': {
                'activeValidators': {
                  'nodes': [
                    {
                      'atRisk': 0,
                      'contents': {
                        'json': {
                          'metadata': {'sui_address': '0xval1', 'name': 'A'},
                          'voting_power': 1,
                          'staking_pool': {'sui_balance': '10'},
                        },
                      },
                    },
                  ],
                  'pageInfo': {'hasNextPage': true, 'endCursor': null},
                },
              },
            },
          },
        },
      );
      final list = await SuiApi.instance.checkpointValidators(340931363, network: 'mainnet');
      expect(list, hasLength(1));
      expect(list.first.name, 'A');
    });

    test('contents.json 缺失（非列表节点）时跳过该条', () async {
      SuiApi.instance.clientForTest = buildClient(
        validators: const {
          'checkpoint': {
            'epoch': {
              'epochId': 1299,
              'validatorSet': {
                'activeValidators': {
                  'nodes': [
                    {'atRisk': 0},
                    {
                      'atRisk': 0,
                      'contents': {
                        'json': {
                          'metadata': {'sui_address': '0xval2', 'name': 'B'},
                          'voting_power': 2,
                          'staking_pool': {'sui_balance': '20'},
                        },
                      },
                    },
                  ],
                  'pageInfo': {'hasNextPage': false},
                },
              },
            },
          },
        },
      );
      final list = await SuiApi.instance.checkpointValidators(340931363, network: 'mainnet');
      expect(list, hasLength(1));
      expect(list.first.name, 'B');
    });

    test('总质押量查询失败时降级为 0 而不是抛异常', () async {
      SuiApi.instance.clientForTest = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final query = body['query'] as String;
        if (query.contains('CheckpointValidatorTotals')) {
          return http.Response(
            jsonEncode({'errors': [{'message': 'boom'}]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return respond(checkpointDetailFixture);
      });
      final totals = await SuiApi.instance.checkpointValidatorTotals(340931363, network: 'mainnet');
      expect(totals.total, 0);
      expect(totals.staked, BigInt.zero);
    });

    test('proposer 用签名者中票权最高者推算（schema 里没有 proposer 字段）', () async {
      SuiApi.instance.clientForTest = buildClient();
      final detail = await SuiApi.instance.checkpointDetail(340931363, network: 'mainnet');
      final validators = await SuiApi.instance.checkpointValidators(
        340931363,
        network: 'mainnet',
        signers: detail.signers,
      );
      final merged = CheckpointDetail(
        sequence: detail.sequence,
        digest: detail.digest,
        validators: validators,
        signers: detail.signers,
      );

      final proposer = SuiApi.checkpointProposer(merged);
      // signersMap = [0,1,2,3,5]，签名的三个里票权最高的是 Astro-Stakers（55）。
      expect(proposer, isNotNull);
      expect(proposer!.name, 'Astro-Stakers');
      expect(proposer.votingPower, 55);
    });

    test('没有任何签名者时 proposer 退回到全体里票权最高者', () async {
      SuiApi.instance.clientForTest = buildClient();
      final validators = await SuiApi.instance.checkpointValidators(
        340931363,
        network: 'mainnet',
        signers: const [],
      );
      final merged = CheckpointDetail(
        sequence: 1,
        digest: 'x',
        validators: validators,
      );
      final proposer = SuiApi.checkpointProposer(merged);
      expect(proposer?.name, 'Astro-Stakers');
    });
  });

  // ---------------------------------------------------------------------------
  // 3. 链上实时指标
  // ---------------------------------------------------------------------------

  group('链上实时指标', () {
    /// `checkpoints(last: N)` 在生产节点上返回的是**升序**（最旧在前），
    /// 这里刻意按真实顺序喂样本：如果实现依赖上游顺序，
    /// 出块速度会算出负数而被条件过滤掉（恒为 null）。
    Map<String, dynamic> chainFixture({bool descending = false}) {
      final nodes = [
        {
          'sequenceNumber': 100,
          'timestamp': '2026-11-02T18:00:00.000Z',
          'networkTotalTransactions': '1000',
        },
        {
          'sequenceNumber': 101,
          'timestamp': '2026-11-02T18:00:00.250Z',
          'networkTotalTransactions': '1030',
        },
        {
          'sequenceNumber': 102,
          'timestamp': '2026-11-02T18:00:00.500Z',
          'networkTotalTransactions': '1060',
        },
      ];
      return {
        'epoch': {
          'epochId': 1299,
          'startTimestamp': '2026-11-02T00:05:44.092Z',
          'endTimestamp': null,
          'totalCheckpoints': 272631,
          'totalTransactions': 9520647,
        },
        'checkpoint': {
          'sequenceNumber': 102,
          'timestamp': '2026-11-02T18:00:00.500Z',
          'networkTotalTransactions': '1060',
        },
        'checkpoints': {
          'nodes': descending ? nodes.reversed.toList() : nodes,
        },
        'epochs': {
          'nodes': [
            {
              'epochId': 1298,
              'startTimestamp': '2026-11-01T00:05:44.085Z',
              'endTimestamp': '2026-11-02T00:05:44.092Z',
            },
          ],
        },
      };
    }

    test('出块速度与 TPS 按区块序号区间计算（不依赖上游顺序）', () async {
      SuiApi.instance.clientForTest = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final query = body['query'] as String;
        if (query.contains('ChainMetrics')) return respond(chainFixture());
        return respond({'epoch': null});
      });

      final metrics = await SuiApi.instance.chainMetrics(network: 'mainnet');
      expect(metrics.height, 102);
      // 2 个区块 / 0.5 秒 → 0.25 s/块。
      expect(metrics.secondsPerBlock, closeTo(0.25, 0.001));
      // 60 笔交易 / 0.5 秒 → 120 TPS。
      expect(metrics.tps, closeTo(120, 0.5));
      expect(metrics.epoch, 1299);
    });

    test('节点返回降序时结果不变（顺序无关）', () async {
      SuiApi.instance.clientForTest = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final query = body['query'] as String;
        if (query.contains('ChainMetrics')) {
          return respond(chainFixture(descending: true));
        }
        return respond({'epoch': null});
      });

      final metrics = await SuiApi.instance.chainMetrics(network: 'mainnet');
      expect(metrics.secondsPerBlock, closeTo(0.25, 0.001));
      expect(metrics.tps, closeTo(120, 0.5));
    });

    test('当前 epoch 用上一 epoch 的实际时长推算进度与剩余时间', () async {
      SuiApi.instance.clientForTest = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final query = body['query'] as String;
        if (query.contains('ChainMetrics')) return respond(chainFixture());
        return respond({'epoch': null});
      });

      final metrics = await SuiApi.instance.chainMetrics(network: 'mainnet');
      // 上一个 epoch 恰好 24 小时（链上实际会有几毫秒的漂移）。
      expect(
        metrics.epochDurationMs,
        closeTo(const Duration(hours: 24).inMilliseconds, 1000),
      );
      expect(metrics.epochProgressPercent, isNotNull);
      expect(metrics.epochRemaining, isNotNull);
    });
  });

  // ---------------------------------------------------------------------------
  // 4. 区块列表指标
  // ---------------------------------------------------------------------------

  group('区块列表指标', () {
    test('批量取到区块大小与签名者数', () async {
      SuiApi.instance.clientForTest = buildClient();
      final metrics = await SuiApi.instance.checkpointMetrics(
        const [340931363],
        network: 'mainnet',
      );

      expect(metrics[340931363]!.sizeBytes, 8);
      expect(metrics[340931363]!.signerCount, 5);
    });

    test('指标查询失败时返回空表而不抛异常', () async {
      SuiApi.instance.clientForTest = MockClient((request) async {
        return http.Response(
          jsonEncode({'errors': [{'message': 'boom'}]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final metrics = await SuiApi.instance.checkpointMetrics(
        const [340931363],
        network: 'mainnet',
      );
      expect(metrics, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // 4. 入口：区块列表点击进详情页
  // ---------------------------------------------------------------------------

  group('区块列表 → 详情页', () {
    testWidgets('点击最新区块卡片进入区块详情页', (tester) async {
      SuiApi.instance.clientForTest = buildClient();

      final controller = WalletController();
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(body: ExplorerScreen(controller: controller)),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 2));

      // 区块流在首屏下方，滚过去才能看到区块卡。
      await tester.scrollUntilVisible(
        find.text('#340,931,363').first,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('#340,931,363'), findsWidgets);

      await tester.tap(find.text('#340,931,363').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(seconds: 1));

      // 进入了 CheckpointScreen：区块高度 + 摘要 + 验证者区块都在。
      expect(find.byType(CheckpointScreen), findsOneWidget);
      expect(find.text('区块详情'), findsOneWidget);
      expect(find.text('#340,931,363'), findsWidgets);
      // 父块摘要（previousCheckpointDigest）必须被显示出来。
      expect(find.text('AjMTGJWDYLQ9aYxyduvBakSypbdKAsqL1eG6xuQqDJvk'), findsOneWidget);
      // 验证者名字来自 contents.json（列表在页面下方，滚过去）。
      await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('InfStones'), findsOneWidget);
      expect(find.text('Obelisk'), findsOneWidget);
    });

    testWidgets('区块详情页展示区块内交易并可点进交易详情', (tester) async {
      SuiApi.instance.clientForTest = buildClient();

      final controller = WalletController();
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: CheckpointScreen(controller: controller, sequence: 340931363),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(seconds: 1));

      // 区块内的两笔交易在页面下方，滚过去。
      await tester.scrollUntilVisible(
        find.textContaining('TX_A'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));

      // 区块内的两笔交易都列出来了。
      expect(find.textContaining('TX_A'), findsOneWidget);
      expect(find.textContaining('TX_B'), findsOneWidget);
      // 区块内交易小节标题。
      expect(find.text('区块内交易'), findsOneWidget);
    });

    testWidgets('验证者名单缺失时详情页仍能渲染区块头', (tester) async {
      SuiApi.instance.clientForTest = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final query = body['query'] as String;
        if (query.contains('CheckpointValidators')) {
          return http.Response(
            jsonEncode({'errors': [{'message': 'boom'}]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (query.contains('CheckpointValidatorTotals')) {
          return http.Response(
            jsonEncode({'errors': [{'message': 'boom'}]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return respond(checkpointDetailFixture);
      });

      final controller = WalletController();
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: CheckpointScreen(controller: controller, sequence: 340931363),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(seconds: 1));

      // 区块头照常显示。
      expect(find.text('区块详情'), findsOneWidget);
      expect(find.text('AjMTGJWDYLQ9aYxyduvBakSypbdKAsqL1eG6xuQqDJvk'), findsOneWidget);

      // 验证者区块给出「暂时拿不到」的提示而不是崩溃。
      await tester.scrollUntilVisible(
        find.text('暂时拿不到验证者名单'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('暂时拿不到验证者名单'), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // 视觉快照（本地人工检查用，跑 `flutter test --update-goldens` 生成）
  // ---------------------------------------------------------------------------

  testWidgets('shot: 区块详情页', (tester) async {
    SuiApi.instance.clientForTest = buildClient();
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final controller = WalletController();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(
        body: CheckpointScreen(controller: controller, sequence: 340931363),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(seconds: 1));

    await expectLater(
      find.byType(CheckpointScreen),
      matchesGoldenFile('shots/checkpoint_detail.png'),
    );
  });

  // 窄屏溢出回归。
  //
  // 之前这个文件里的测试都跑在默认 800×600 的宽窗口里，
  // 而顶部的「#340,931,363」用 26px 等宽字体，在真机 360dp 宽下
  // 单行就要 280px+，把右侧「区块高度」标签顶出屏幕 ——
  // RenderFlex overflow 90px，真机上是一条黄黑条纹 + 文字被截断。
  //
  // 这里用**真实 mock** 渲染（前面的窄屏测试用通用 mock，
  // 区块详情根本没数据，护栏形同虚设），逐个窄屏宽度断言无溢出。
  for (final width in const [360.0, 320.0, 412.0]) {
    testWidgets('${width.toInt()}dp 宽下区块详情页不横向溢出', (tester) async {
      SuiApi.instance.clientForTest = buildClient();
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = Size(width, 780);
      addTearDown(tester.view.reset);

      final controller = WalletController();
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: CheckpointScreen(controller: controller, sequence: 340931363),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(seconds: 1));

      // 数据真的渲染出来了（否则下面的溢出断言是空转）
      expect(find.text('#340,931,363'), findsWidgets);

      // 区块高度必须完整显示在屏幕内，不能被截断
      final heightText = find.text('#340,931,363').first;
      final right = tester.getBottomRight(heightText).dx;
      expect(
        right,
        lessThanOrEqualTo(width),
        reason: '区块高度文字超出 ${width}dp 屏幕右边界（right=$right）',
      );

      expect(tester.takeException(), isNull, reason: '区块详情页在 ${width}dp 宽下出现横向溢出');
    });
  }
}

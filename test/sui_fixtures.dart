import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 离线 GraphQL 样本：形状与官方节点真实响应一致（数字用字符串传输、
/// 列表包在 `nodes` 里、方法调用嵌在 `kind.commands`），供解析层与
/// widget 测试共用，测试过程中不发起任何网络请求。
const overviewFixture = {
  'epoch': {
    'epochId': 1297,
    'referenceGasPrice': '750',
    'startTimestamp': '2026-02-01T08:00:00.000Z',
    'fundSize': '8000000000000000000',
    'protocolConfigs': {'protocolVersion': 71},
  },
  'checkpoint': {
    'sequenceNumber': 123456789,
    'networkTotalTransactions': '9876543210',
  },
  'checkpoints': {
    'nodes': [
      {
        'timestamp': '2026-02-01T08:00:00.000Z',
        'transactions': {
          'nodes': [
            {'digest': 'A1'},
            {'digest': 'A2'},
          ],
        },
      },
      {
        'timestamp': '2026-02-01T08:00:00.300Z',
        'transactions': {
          'nodes': [
            {'digest': 'B1'},
            {'digest': 'B2'},
            {'digest': 'B3'},
          ],
        },
      },
    ],
  },
};

const txsFixture = {
  'transactions': {
    'nodes': [
      {
        'digest': '9xQm2vT7kR1sLp4bY8nCz3dEw6Fh5Jg2Kp1Ln0Mm7Tt',
        'sender': {'address': '0xabc0000000000000000000000000000000000000000000000000000000000001'},
        'kind': {
          '__typename': 'ProgrammableTransaction',
          'commands': {
            'nodes': [
              {
                '__typename': 'MoveCallCommand',
                'function': {
                  'name': 'swap_exact_input',
                  'module': {
                    'name': 'router',
                    'package': {'address': '0xdeep0000000000000000000000000000000000000000000000000000000000'},
                  },
                },
              },
              {'__typename': 'TransferObjectsCommand'},
            ],
          },
        },
        'effects': {
          'status': 'SUCCESS',
          'timestamp': '2026-02-01T08:01:02.000Z',
          'checkpoint': {'sequenceNumber': 123456780},
          'gasEffects': {
            'gasSummary': {
              'computationCost': '1000000',
              'storageCost': '2000000',
              'storageRebate': '500000',
            },
          },
          'balanceChanges': {
            'nodes': [
              {
                'owner': {'address': '0xabc0000000000000000000000000000000000000000000000000000000000001'},
                'coinType': {'repr': '0x2::sui::SUI'},
                'amount': '-12000000000',
              },
              {
                'owner': {'address': '0xabc0000000000000000000000000000000000000000000000000000000000001'},
                'coinType': {'repr': '0x5d4b302506645c37ff133b98c4b50a5ae14841659738d6d733d59d0d217a93bf::coin::COIN'},
                'amount': '4201000000',
              },
            ],
          },
        },
      },
    ],
    'pageInfo': {'hasPreviousPage': true, 'startCursor': 'cursor-1'},
  },
};

const ckptFixture = {
  'checkpoints': {
    'nodes': [
      {
        'sequenceNumber': 200,
        'digest': 'Cp2',
        'timestamp': '2026-02-01T08:00:00.600Z',
        'networkTotalTransactions': '9876543220',
        'transactions': {
          'nodes': [
            {'digest': 'X1'},
            {'digest': 'X2'},
          ],
        },
      },
      {
        'sequenceNumber': 199,
        'digest': 'Cp1',
        'timestamp': '2026-02-01T08:00:00.300Z',
        'networkTotalTransactions': '9876543218',
        'transactions': {
          'nodes': [
            {'digest': 'Y1'},
          ],
        },
      },
    ],
    'pageInfo': {'hasPreviousPage': true, 'startCursor': 'cp-cursor'},
  },
};

const validatorsFixture = {
  'epoch': {
    'validatorSet': {
      'activeValidators': {
        'nodes': [
          {'atRisk': 0},
          {'atRisk': 0},
          {'atRisk': 0},
        ],
        'pageInfo': {'hasNextPage': false, 'endCursor': null},
      },
    },
  },
};

/// 单笔交易详情（形状与官方节点真实响应一致）。
///
/// 覆盖 PTB 的**六种输入类型**（Pure / MoveValue / OwnedOrImmutable /
/// SharedInput / Receiving / BalanceWithdraw）与多条余额变化，
/// 用来锁住「输入」分区和「余额变化」分区的解析。
const txDetailFixture = {
  'transaction': {
    'digest': '9xQm2vT7kR1sLp4bY8nCz3dEw6Fh5Jg2Kp1Ln0Mm7Tt',
    'sender': {'address': '0xaaa0000000000000000000000000000000000000000000000000000000000001'},
    'gasInput': {
      'gasPrice': '1000',
      'gasBudget': '10000000',
      'gasSponsor': {'address': '0xaaa0000000000000000000000000000000000000000000000000000000000001'},
    },
    'kind': {
      '__typename': 'ProgrammableTransaction',
      'inputs': {
        'nodes': [
          // Pure.bytes 是 Base64 标量（BCS 序列化后 base64 编码），
          // 这里是 8 字节 u64 的真实编码 —— 解码回来正好 8 字节。
          {'__typename': 'Pure', 'bytes': 'AAAAAAAAAAA='},
          {'__typename': 'MoveValue', 'type': {'repr': 'u64'}},
          {
            '__typename': 'OwnedOrImmutable',
            'object': {'address': '0xbbb0000000000000000000000000000000000000000000000000000000000002'},
          },
          {
            '__typename': 'SharedInput',
            'address': '0xccc0000000000000000000000000000000000000000000000000000000000003',
            'initialSharedVersion': '42',
            'mutable': true,
          },
          {
            '__typename': 'Receiving',
            'object': {'address': '0xddd0000000000000000000000000000000000000000000000000000000000004'},
          },
          {
            '__typename': 'BalanceWithdraw',
            'type': {'repr': '0x2::sui::SUI'},
          },
        ],
      },
      'commands': {
        'nodes': [
          {
            '__typename': 'MoveCallCommand',
            'function': {
              'name': 'swap_exact_input',
              'module': {
                'name': 'router',
                'package': {'address': '0xdeep0000000000000000000000000000000000000000000000000000000000'},
              },
            },
          },
          {'__typename': 'TransferObjectsCommand'},
        ],
      },
    },
    'effects': {
      'status': 'SUCCESS',
      'timestamp': '2026-02-01T08:01:02.000Z',
      'checkpoint': {'sequenceNumber': 123456780},
      'epoch': {'epochId': 1297},
      'gasEffects': {
        'gasSummary': {
          'computationCost': '1000000',
          'storageCost': '2000000',
          'storageRebate': '500000',
        },
      },
      'balanceChanges': {
        'nodes': [
          {
            'owner': {'address': '0xaaa0000000000000000000000000000000000000000000000000000000000001'},
            'coinType': {'repr': '0x2::sui::SUI'},
            'amount': '-12000000000',
          },
          {
            'owner': {'address': '0xaaa0000000000000000000000000000000000000000000000000000000000001'},
            'coinType': {'repr': '0x5d4b302506645c37ff133b98c4b50a5ae14841659738d6d733d59d0d217a93bf::coin::COIN'},
            'amount': '4201000000',
          },
          {
            'owner': {'address': '0xeee0000000000000000000000000000000000000000000000000000000000005'},
            'coinType': {'repr': '0x5d4b302506645c37ff133b98c4b50a5ae14841659738d6d733d59d0d217a93bf::coin::COIN'},
            'amount': '4201000000',
          },
        ],
      },
      'objectChanges': {
        'nodes': [
          {
            'address': '0xfff0000000000000000000000000000000000000000000000000000000000006',
            'idCreated': true,
            'idDeleted': false,
            'outputState': {
              'address': '0xfff0000000000000000000000000000000000000000000000000000000000006',
              'asMoveObject': {
                'contents': {
                  'type': {'repr': '0x2::nft::NFT'},
                  'json': {'name': 'Genesis NFT'},
                },
              },
            },
          },
        ],
      },
    },
  },
};

MockClient suiMockClient() => MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final operation = body['query'] as String;
      // 按 operation 名精确分发：Checkpoints 查询里含 networkTotalTransactions，
      // 用 contains('Transactions') 会误命中，这里取查询头部的名字。
      final name = RegExp(r'query\s+(\w+)').firstMatch(operation)?.group(1) ?? '';
      final data = switch (name) {
        'NetworkOverview' => overviewFixture,
        'Transactions' => txsFixture,
        'Checkpoints' => ckptFixture,
        'Validators' => validatorsFixture,
        'TransactionDetail' => txDetailFixture,
        _ => const <String, dynamic>{},
      };
      return http.Response(
        jsonEncode({'data': data}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

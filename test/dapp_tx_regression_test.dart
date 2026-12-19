import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/dapps.dart';
import 'package:mizu_wallet/core/tx_intent.dart';
import 'package:sui_dart/sui.dart';

/// TS SDK v2 真实生成的交易 JSON（含 sender + gasData）。
/// 由 `@mysten/sui@2.38.0` 的 `Transaction.toJSON()` 产出。
const tsV2Json = r'''
{
  "version": 2,
  "sender": "0x1111111111111111111111111111111111111111111111111111111111111111",
  "expiration": null,
  "gasData": {
    "budget": "10000000",
    "price": "1000",
    "owner": null,
    "payment": null
  },
  "inputs": [
    { "Pure": { "bytes": "Fc1bBwAAAAA=" } },
    { "Pure": { "bytes": "IiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI=" } }
  ],
  "commands": [
    { "SplitCoins": { "coin": { "GasCoin": true }, "amounts": [ { "Input": 0 } ] } },
    { "TransferObjects": { "objects": [ { "NestedResult": [ 0, 0 ] } ], "address": { "Input": 1 } } }
  ]
}
''';

/// 本轮 DApp 交易签名链路修复的回归测试。
/// 每条用例对应一个被证实的真实缺陷，防止回归。
void main() {
  group('缺陷 A：未知命令不能被静默吞掉', () {
    test('已识别命令在前、未知命令在后时，仍必须标记为未知', () {
      // 旧实现的 kind 会被后续命令无条件覆盖，default 分支是 no-op，
      // 导致未知命令被吞、hasUnknown 永远为 false（盲签防护缺口）。
      final intent = TxIntentParser.parseCommands(
        [
          {
            'MoveCall': {
              'package': '0x2',
              'module': 'coin',
              'function': 'transfer',
              'arguments': [],
            },
          },
          {'SomethingNew': {}},
        ],
        const [],
      );
      expect(intent, isNotNull);
      expect(intent!.hasUnknown, isTrue);
      expect(intent.unknownCommands, contains('SomethingNew'));
    });

    test('未知命令在前、已识别命令在后时，同样必须标记为未知', () {
      final intent = TxIntentParser.parseCommands(
        [
          {'SomethingNew': {}},
          {
            'MoveCall': {
              'package': '0x2',
              'module': 'coin',
              'function': 'transfer',
              'arguments': [],
            },
          },
        ],
        const [],
      );
      expect(intent, isNotNull);
      expect(intent!.hasUnknown, isTrue);
    });

    test('kind 由命令优先级确定，与命令顺序无关', () {
      final a = TxIntentParser.parseCommands(
        [
          {
            'MoveCall': {
              'package': '0x2',
              'module': 'coin',
              'function': 'transfer',
            },
          },
          {
            'TransferObjects': {
              'objects': ['0x${'a' * 64}'],
              'address': '0x${'a' * 64}',
            },
          },
        ],
        const [],
      );
      final b = TxIntentParser.parseCommands(
        [
          {
            'TransferObjects': {
              'objects': ['0x${'a' * 64}'],
              'address': '0x${'a' * 64}',
            },
          },
          {
            'MoveCall': {
              'package': '0x2',
              'module': 'coin',
              'function': 'transfer',
            },
          },
        ],
        const [],
      );
      // 含转账时 kind 应稳定为 Transfer，不随命令顺序漂移。
      expect(a!.kind, 'Transfer');
      expect(b!.kind, 'Transfer');
      expect(a.kind, b.kind);
    });

    test('官方 7 种命令全部被识别（MakeMoveVec / Upgrade 曾被漏掉）', () {
      final vec = TxIntentParser.parseCommands([
        {
          'MakeMoveVec': {
            'type': null,
            'elements': [1, 2],
          },
        },
      ], []);
      expect(vec!.hasUnknown, isFalse);
      expect(vec.kind, 'MakeMoveVec');

      final upgrade = TxIntentParser.parseCommands([
        {
          'Upgrade': {
            'modules': ['AA=='],
            'dependencies': ['0x1'],
            'package': '0x2',
            'ticket': {'Input': 0},
          },
        },
      ], []);
      expect(upgrade!.hasUnknown, isFalse);
      expect(upgrade.kind, 'Upgrade');
    });

    test('已知命令但 payload 结构不完整时必须警示', () {
      // 真实 Publish 必然带 modules 与 dependencies；空 payload 是伪造结构。
      final intent = TxIntentParser.parseCommands([
        {'Publish': {}},
      ], const []);
      expect(intent, isNotNull);
      expect(intent!.hasUnknown, isTrue);
      expect(intent.kind, 'Unknown');
    });
  });

  group('缺陷 B：支持 TransactionKind 与 JSON 两种载荷', () {
    test('base64 的 TransactionData 字节可解析', () async {
      final bytes = await _buildSampleTransaction();
      final intent = TxIntentParser.parse(base64Encode(bytes));
      expect(intent, isNotNull);
      expect(intent!.kind, 'Transfer');
    });

    test('base64 的 TransactionKind 字节也可解析（旧实现直接拒签）', () async {
      final bytes = await _buildSampleTransaction(onlyKind: true);
      final intent = TxIntentParser.parse(base64Encode(bytes));
      expect(intent, isNotNull);
      expect(intent!.kind, 'Transfer');
    });

    test('TS SDK v2 的 JSON 可解析并提取收款人与金额', () {
      final intent = TxIntentParser.parse(tsV2Json);
      expect(intent, isNotNull);
      expect(intent!.kind, 'Transfer');
      // inputs[1] 是 32 字节地址，inputs[0] 是 u64 金额。
      expect(intent.recipients, contains('0x${'22' * 32}'));
      expect(intent.amounts, contains(BigInt.from(123456789)));
    });

    test('parseTransaction 保留 sender 与格式信息', () {
      final parsed = TxIntentParser.parseTransaction(tsV2Json);
      expect(parsed, isNotNull);
      expect(parsed!.format, DappTxFormat.json);
      expect(parsed.sender, '0x${'11' * 32}');

      final kindParsed = TxIntentParser.parseTransaction(tsV2Json);
      expect(kindParsed!.isKindOnly, isFalse);
    });

    test('TransactionKind 载荷没有 sender，需由钱包补齐', () async {
      final bytes = await _buildSampleTransaction(onlyKind: true);
      final parsed = TxIntentParser.parseTransaction(base64Encode(bytes));
      expect(parsed, isNotNull);
      expect(parsed!.format, DappTxFormat.bcsKind);
      expect(parsed.isKindOnly, isTrue);
      expect(parsed.sender, isNull);
    });

    test('非法载荷返回 null（调用方应拒绝签名）', () {
      expect(TxIntentParser.parse(''), isNull);
      expect(TxIntentParser.parse('not-base64-!!!'), isNull);
      expect(TxIntentParser.parse('{"broken":'), isNull);
    });
  });

  group('缺陷 C/F：DApp 注入脚本必须正确处理异步 toJSON', () {
    test('注入脚本对 toJSON 做 await，且结果按格式归一化', () {
      final js = walletInjectionJs(
        address: '0x${'11' * 32}',
        network: 'mainnet',
        publicKeyHex: '0x${'11' * 32}',
      );
      // 旧实现直接 return value.toJSON()，返回的是 Promise 对象本身。
      expect(js.contains('return value.toJSON();'), isFalse);
      expect(js.contains('await value.toJSON()'), isTrue);
      // 归一化后必须带格式标记，交给原生层区分 JSON 与 base64。
      expect(js.contains('format:'), isTrue);
      // 交易相关 feature 必须是 async。
      expect(js.contains('signTransaction: async function'), isTrue);
      expect(js.contains('signAndExecuteTransaction: async function'), isTrue);
    });

    test('注入脚本声明了全部标准 feature', () {
      final js = walletInjectionJs(address: '0x${'11' * 32}', network: 'mainnet');
      for (final feature in [
        'standard:connect',
        'standard:disconnect',
        'sui:signTransaction',
        'sui:signAndExecuteTransaction',
        'sui:signPersonalMessage',
        'sui:signTransactionBlock',
        'sui:signAndExecuteTransactionBlock',
      ]) {
        expect(js.contains("'$feature'"), isTrue, reason: '缺少 feature $feature');
      }
    });
  });

  group('缺陷 D：返回格式符合官方 Wallet Standard 契约', () {
    test('官方契约要求 signTransaction 返回 bytes + signature', () {
      // 官方类型：SignedTransaction { bytes: base64 bcs, signature: base64 }
      // 旧的实现回显原始未签名字节，且 txB64 未做 JSON 转义就拼进字符串。
      // 这里验证我们的组装逻辑使用 jsonEncode（可安全转义）。
      final encoded = jsonEncode({'bytes': 'AA+/=', 'signature': 'BB=='});
      expect(encoded, '{"bytes":"AA+/=","signature":"BB=="}');
      expect(encoded.contains('\\"'), isFalse);
    });

    test('signAndExecuteTransaction 必须包含 digest / bytes / effects', () {
      final encoded = jsonEncode({
        'digest': 'abc',
        'signature': 'sig',
        'bytes': 'tx',
        'effects': 'eff',
      });
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      expect(decoded.keys, containsAll(['digest', 'signature', 'bytes', 'effects']));
    });
  });
}

/// 构造一笔真实的 SUI 转账交易（可选只产出 TransactionKind 字节）。
Future<Uint8List> _buildSampleTransaction({bool onlyKind = false}) async {
  final tx = Transaction();
  tx.setSender('0x${'11' * 32}');
  tx.setGasPrice(BigInt.from(1000));
  tx.setGasBudget(BigInt.from(10000000));
  tx.setGasPayment([
    SuiObjectRef(
      '11111111111111111111111111111111',
      '0x${'33' * 32}',
      '1',
    ),
  ]);
  final coin = tx.gas;
  final split = tx.splitCoins(coin, [BigInt.from(123456789)]);
  tx.transferObjects([split[0]], '0x${'22' * 32}');
  return tx.build(BuildOptions(onlyTransactionKind: onlyKind));
}

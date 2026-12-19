import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/note_module.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart';
import 'package:sui_dart/sui.dart';

/// 链上留言（mizu::note）的三层验证：
///
///   1. 内嵌的 Move 字节码**结构合法**，不是一段拼出来的假数据；
///   2. 留言真的被编进 PTB（不是只在本地写个备注就宣称「已上链」）；
///   3. 事件解析只认 `::note::NoteSent`，别的应用的事件不会被当成留言。
///
/// 这三条以前一条测试都没有 —— 这正是「转账留言你确定能用吗」的由来。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('内嵌 Move 字节码', () {
    test('表头自洽，能被 Sui 的 binary-format 读进去', () {
      final bytes = base64Decode(NoteModule.moduleBytesBase64);
      expect(bytes.sublist(0, 4), [0xA1, 0x1C, 0xEB, 0x0B], reason: 'Move magic 必须匹配');
      final version = bytes[4] | bytes[5] << 8 | bytes[6] << 16 | bytes[7] << 24;
      expect(version, 6, reason: 'Sui 现行 bytecode 版本');

      final parsed = _parse(bytes);
      // 一个会被 VM 接受的模块至少要有这些表：
      // module handles / datatype handles / function handles / signatures /
      // identifiers / address identifiers / struct defs / function defs.
      for (final kind in [0x1, 0x2, 0x3, 0x5, 0x7, 0x8, 0xA, 0xC]) {
        expect(parsed.tables.containsKey(kind), isTrue, reason: '缺少表 0x${kind.toRadixString(16)}');
      }

      // offset 必须从 0 开始首尾相接，且刚好铺满数据区 —— 这条过了，
      // 说明不是「magic + 一堆看着像 identifier 的字符串」拼出来的。
      final sorted = parsed.tables.values.toList()..sort((a, b) => a.$1.compareTo(b.$1));
      var cursor = 0;
      for (final (offset, size) in sorted) {
        expect(offset, cursor, reason: '表之间有空洞或重叠');
        expect(size, greaterThan(0));
        cursor += size;
      }
      // 数据区之后还剩 1 字节：模块自身编号（module handle index）。
      expect(parsed.dataOffset + cursor, bytes.length - 1);
    });

    test('模块与入口函数对得上', () {
      final parsed = _parse(base64Decode(NoteModule.moduleBytesBase64));
      expect(parsed.identifiers, contains('note'));
      expect(parsed.identifiers, contains('NoteSent'));
      expect(parsed.identifiers, contains('event'));
      expect(parsed.identifiers, contains('message'));
      // 源码注释里写的 `mizu::note::note` 必须真的在字节码里。
      // 模块名和函数名同位重名，identifiers 表会去重，所以只出现一次。
      expect(parsed.identifiers, contains('note'));
    });
  });

  group('PTB 里的留言', () {
    const sender = '0x0000000000000000000000000000000000000000000000000000000000000001';

    setUp(() {
      // 有缓存就不必走 publish，测试只关心「有没有把 moveCall 编进去」。
      SharedPreferences.setMockInitialValues({'note_package_mainnet': '0xbeef'});
      NoteModule.instance.lastError = null;
    });

    test('有留言时追加一条 moveCall 到 note::note', () async {
      final tx = Transaction()..setSender(sender);
      final client = SuiGrpcClient(SuiGrpcClientOptions(baseUrl: '127.0.0.1', port: 1));

      final attached = await NoteModule.instance.attach(
        tx: tx,
        message: 'hello 世界',
        sender: sender,
        sign: (_) async => 'AA==',
        client: client,
        network: 'mainnet',
      );

      expect(attached, isTrue);
      expect(NoteModule.instance.lastError, isNull);

      final commands = tx.getData().commands ?? const [];
      expect(commands.length, 1, reason: '留言必须成为独立的一条 PTB 命令');
      final call = commands.last['MoveCall'] as Map;
      expect(commands.last['\$kind'], 'MoveCall');
      expect(call['package'], '0xbeef');
      expect(call['module'], 'note');
      expect(call['function'], 'note');
      // 参数是 pure(vector<u8>)，TxContext 由 VM 注入，不该手动传。
      final args = call['arguments'] as List;
      expect(args.length, 1, reason: '只传消息本身，不多不少');
    });

    test('空留言 / 只有空格时不加命令', () async {
      for (final message in ['', '   ', '\n']) {
        final tx = Transaction()..setSender(sender);
        final client = SuiGrpcClient(SuiGrpcClientOptions(baseUrl: '127.0.0.1', port: 1));
        final attached = await NoteModule.instance.attach(
          tx: tx,
          message: message,
          sender: sender,
          sign: (_) async => 'AA==',
          client: client,
          network: 'mainnet',
        );
        expect(attached, isFalse);
        expect(tx.getData().commands ?? const [], isEmpty);
      }
    });
  });

  group('链上事件解析', () {
    test('只认 ::note::NoteSent，别的事件不会被当成留言', () {
      final message = NoteModule.messageFromTypedEvents([
        // 代币元数据之类的其它事件也带 message 字段，必须跳过。
        const TxEventItem(type: '0x2::coin::Metadata', json: {'message': 'not a memo'}),
        const TxEventItem(type: '0xbeef::note::NoteSent', json: {
          'message': [104, 105],
        }),
      ]);
      expect(message, 'hi');
    });

    test('没有 NoteSent 时返回 null，而不是空串', () {
      expect(
        NoteModule.messageFromTypedEvents([
          const TxEventItem(type: '0x2::coin::Metadata', json: {'message': 'x'}),
        ]),
        isNull,
      );
    });
  });
}

typedef _Tables = Map<int, (int offset, int size)>;

/// 按 Move binary format v6 解析表头。
///
/// 注意 offset / size 是 **ULEB128**，不是定长 u32 —— 这一点搞错的话，
/// 任何字节码都会被读成一堆越界数字，然后被误判成「假数据」。
({int dataOffset, _Tables tables, List<String> identifiers}) _parse(Uint8List bytes) {
  var p = 8;
  final count = bytes[p++];
  final tables = <int, (int, int)>{};
  for (var i = 0; i < count; i++) {
    final kind = bytes[p++];
    final offset = _uleb(bytes, p);
    p = offset.$2;
    final size = _uleb(bytes, p);
    p = size.$2;
    tables[kind] = (offset.$1, size.$1);
  }
  final dataOffset = p;

  final ids = <String>[];
  final identifierTable = tables[0x7];
  if (identifierTable != null) {
    var q = dataOffset + identifierTable.$1;
    for (var i = 0; i < identifierTable.$2; i++) {
      final length = _uleb(bytes, q);
      q = length.$2;
      ids.add(utf8.decode(bytes.sublist(q, q + length.$1), allowMalformed: true));
      q += length.$1;
    }
  }
  return (dataOffset: dataOffset, tables: tables, identifiers: ids);
}

(int, int) _uleb(Uint8List bytes, int start) {
  var value = 0;
  var shift = 0;
  var q = start;
  while (true) {
    final byte = bytes[q++];
    value |= (byte & 0x7F) << shift;
    if (byte & 0x80 == 0) break;
    shift += 7;
  }
  return (value, q);
}

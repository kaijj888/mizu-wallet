import 'dart:convert';
import 'dart:typed_data';

import 'package:sui_dart/sui.dart';

/// DApp 待签交易的载荷格式。
enum DappTxFormat {
  /// TS SDK `Transaction.toJSON()` 产出的 JSON（SerializedTransactionDataV2）。
  json,

  /// base64 编码的 TransactionData BCS（含 sender 与 gasData）。
  bcsData,

  /// base64 编码的 TransactionKind BCS（只有 PTB，没有 sender / gasData）。
  bcsKind,
}

/// DApp 待签交易的可读解析结果。
class ParsedTxIntent {
  const ParsedTxIntent({
    required this.kind,
    this.package,
    this.module,
    this.function,
    this.recipients = const [],
    this.amounts = const [],
    this.coinTypes = const [],
    this.raw = '',
    this.unknownCommands = const [],
  });

  /// 主导命令类型：Transfer / MoveCall / SplitCoins / MergeCoins /
  /// Publish / MakeMoveVec / Upgrade / Unknown。
  ///
  /// 由「已成功解析的命令集合」按固定优先级确定，与命令出现顺序无关。
  final String kind;

  /// Move 调用目标
  final String? package;
  final String? module;
  final String? function;

  /// 转账收款人（已去重）
  final List<String> recipients;

  /// 转账金额（原始最小单位整数，已去重）
  final List<BigInt> amounts;

  /// 涉及的代币类型
  final List<String> coinTypes;

  /// 原始命令描述（无法解析时用于展示）
  final String raw;

  /// 无法解析的命令名（命令名未知，或已知命令的 payload 结构不完整）。
  ///
  /// 独立于 [kind]：一笔交易里只要有一条命令没看懂，就必须警示用户，
  /// 哪怕其余命令都解析成功。
  final List<String> unknownCommands;

  bool get isTransfer => kind == 'Transfer';
  bool get hasTransfer => recipients.isNotEmpty;

  /// 是否包含无法识别的命令：需要额外警示用户。
  bool get hasUnknown => unknownCommands.isNotEmpty;
}

/// 一笔已解析的 DApp 待签交易：可读意图 + 可继续组装的 Transaction。
class ParsedDappTx {
  const ParsedDappTx({
    required this.transaction,
    required this.intent,
    required this.format,
    this.sender,
  });

  /// sui_dart 的 Transaction 对象，可 setSender / build 后签名。
  final Transaction transaction;

  /// 可读意图（用于向用户展示）。
  final ParsedTxIntent intent;

  /// 载荷格式。
  final DappTxFormat format;

  /// DApp 声明的 sender；TransactionKind 载荷与未设置 sender 时为 null。
  final String? sender;

  /// 载荷是否只含 PTB（无 sender / gasData），需要钱包补齐。
  bool get isKindOnly => format == DappTxFormat.bcsKind;
}

/// 解析 DApp 提交的待签 PTB，提取收款人 / 金额 / 代币 / Move 调用目标。
///
/// 安全动机：此前钱包对 DApp 交易「盲签」—— 只显示域名就让用户签任意字节，
/// 恶意站点可借此诱导转账。这里把链上真实意图解析出来给用户核对。
///
/// 真实 PTB（sui_dart TransactionData）的命令格式为：
/// ```json
/// {"$kind":"TransferObjects","TransferObjects":{"objects":[...],"address":{...}}}
/// {"$kind":"SplitCoins","SplitCoins":{"coin":{...},"amounts":[...]}}
/// {"$kind":"MoveCall","MoveCall":{"package":"0x2","module":"coin","function":"..."}}
/// ```
/// 输入项格式为 `{"$kind":"Pure","Pure":{"bytes":"<base64>"}}`。
///
/// TS SDK v2 的 JSON 形态不带 `$kind`（`{"SplitCoins":{...}}`），两种形态都要支持。
abstract final class TxIntentParser {
  /// 官方 Sui PTB 支持的全部命令类型。
  static const Set<String> _knownCommandTypes = {
    'MoveCall',
    'TransferObjects',
    'SplitCoins',
    'MergeCoins',
    'Publish',
    'MakeMoveVec',
    'Upgrade',
  };

  /// 命令类型 → 展示用的 kind 标签。
  static const Map<String, String> _kindLabels = {
    'MoveCall': 'MoveCall',
    'TransferObjects': 'Transfer',
    'SplitCoins': 'SplitCoins',
    'MergeCoins': 'MergeCoins',
    'Publish': 'Publish',
    'MakeMoveVec': 'MakeMoveVec',
    'Upgrade': 'Upgrade',
  };

  /// 多命令交易时 kind 的取值优先级（最能代表交易性质者优先）。
  static const List<String> _kindPriority = [
    'Transfer',
    'SplitCoins',
    'MergeCoins',
    'MoveCall',
    'Publish',
    'MakeMoveVec',
    'Upgrade',
  ];

  /// 解析 DApp 提交的交易载荷，返回可读意图。解析失败返回 null（调用方应拒绝签名）。
  ///
  /// 支持三种载荷：
  /// - TS SDK `toJSON()` 的 JSON 字符串
  /// - base64 编码的 TransactionData BCS
  /// - base64 编码的 TransactionKind BCS
  static ParsedTxIntent? parse(String payload) => parseTransaction(payload)?.intent;

  /// 解析交易载荷并保留 Transaction 对象，供签名流程继续组装。
  static ParsedDappTx? parseTransaction(String payload) {
    final trimmed = payload.trim();
    if (trimmed.isEmpty) return null;

    // TS SDK v2 的 toJSON() 返回 JSON 字符串。
    if (trimmed.startsWith('{')) {
      try {
        return _build(Transaction.from(trimmed), DappTxFormat.json);
      } catch (_) {
        return null;
      }
    }

    final Uint8List bytes;
    try {
      bytes = base64Decode(trimmed);
    } catch (_) {
      return null;
    }

    // TransactionData 与 TransactionKind 的 BCS 布局互斥：
    // 用 fromBytes 解析 kind 字节会越界，用 fromKind 解析 data 字节会报参数错误。
    try {
      return _build(Transaction.fromBytes(bytes), DappTxFormat.bcsData);
    } catch (_) {
      // 不是完整交易数据，继续按 TransactionKind 尝试。
    }
    try {
      return _build(Transaction.fromKind(bytes), DappTxFormat.bcsKind);
    } catch (_) {
      return null;
    }
  }

  static ParsedDappTx? _build(Transaction tx, DappTxFormat format) {
    final data = tx.getData();
    final commands = data.commands;
    if (commands == null || commands.isEmpty) return null;
    final intent = parseCommands(commands, data.inputs);
    if (intent == null) return null;
    return ParsedDappTx(
      transaction: tx,
      intent: intent,
      format: format,
      sender: data.sender,
    );
  }

  /// 解析命令列表（供测试与复用）。
  static ParsedTxIntent? parseCommands(
    List<Map<dynamic, dynamic>> commands,
    List<Map<String, dynamic>>? inputs,
  ) {
    if (commands.isEmpty) return null;
    final recipients = <String>{};
    final amounts = <BigInt>{};
    final coinTypes = <String>{};
    final unknown = <String>[];
    final recognized = <String>{};
    String? package;
    String? module;
    String? function;
    final rawParts = <String>[];

    for (final command in commands) {
      final type = _commandType(command);
      final payload = type == null ? null : command[type];

      // 命令名必须受官方支持才走已知分支；否则一律按未知指令警示。
      if (type == null || !_knownCommandTypes.contains(type)) {
        final label = type == null || type.isEmpty ? 'Unknown' : type;
        unknown.add(label);
        rawParts.add(label);
        continue;
      }

      if (type == 'MoveCall') {
        final call = _asMap(payload);
        final pkg = call['package']?.toString();
        final mod = call['module']?.toString();
        final fn = call['function']?.toString();
        if (pkg == null || pkg.isEmpty || mod == null || mod.isEmpty || fn == null || fn.isEmpty) {
          // 已知命令但 payload 不完整：无法向用户解释这笔交易，必须警示。
          unknown.add('MoveCall');
          rawParts.add('MoveCall(?)');
        } else {
          package = pkg;
          module = mod;
          function = fn;
          recognized.add(_kindLabels['MoveCall']!);
          rawParts.add('MoveCall ${pkg.split('::').first}::$mod::$fn');
        }
      } else if (type == 'TransferObjects') {
        final transfer = _asMap(payload);
        final objects = transfer['objects'];
        final address = transfer['address'];
        if (objects is! List || address == null) {
          unknown.add('TransferObjects');
          rawParts.add('TransferObjects(?)');
        } else {
          for (final object in objects) {
            final resolved = _resolveAddress(object, inputs);
            if (resolved != null) recipients.add(resolved);
          }
          // 收款人常直接挂在 address 字段（PTB 的 transfer 目标）。
          final direct = _resolveAddress(address, inputs);
          if (direct != null) recipients.add(direct);
          recognized.add(_kindLabels['TransferObjects']!);
          rawParts.add('TransferObjects ×${objects.length}');
        }
      } else if (type == 'SplitCoins') {
        final split = _asMap(payload);
        final coin = split['coin'];
        final amountsRaw = split['amounts'];
        if (coin == null || amountsRaw is! List) {
          unknown.add('SplitCoins');
          rawParts.add('SplitCoins(?)');
        } else {
          final coinType = _coinTypeOf(coin, inputs);
          if (coinType != null) coinTypes.add(coinType);
          for (final amount in amountsRaw) {
            final value = _asBigInt(amount) ?? _resolveAmount(amount, inputs);
            if (value != null) amounts.add(value);
          }
          recognized.add(_kindLabels['SplitCoins']!);
          rawParts.add('SplitCoins');
        }
      } else if (type == 'MergeCoins') {
        final merge = _asMap(payload);
        if (merge['destination'] == null || merge['sources'] is! List) {
          unknown.add('MergeCoins');
          rawParts.add('MergeCoins(?)');
        } else {
          recognized.add(_kindLabels['MergeCoins']!);
          rawParts.add('MergeCoins');
        }
      } else if (type == 'Publish') {
        final publish = _asMap(payload);
        if (publish['modules'] is! List || publish['dependencies'] is! List) {
          // 真实 Publish 必然带 modules 与 dependencies，空 payload 是伪造结构。
          unknown.add('Publish');
          rawParts.add('Publish(?)');
        } else {
          recognized.add(_kindLabels['Publish']!);
          rawParts.add('Publish ×${(publish['modules'] as List).length}');
        }
      } else if (type == 'MakeMoveVec') {
        final vec = _asMap(payload);
        if (vec['elements'] is! List) {
          unknown.add('MakeMoveVec');
          rawParts.add('MakeMoveVec(?)');
        } else {
          recognized.add(_kindLabels['MakeMoveVec']!);
          rawParts.add('MakeMoveVec ×${(vec['elements'] as List).length}');
        }
      } else if (type == 'Upgrade') {
        final upgrade = _asMap(payload);
        if (upgrade['modules'] is! List ||
            upgrade['dependencies'] is! List ||
            upgrade['package'] == null ||
            upgrade['ticket'] == null) {
          unknown.add('Upgrade');
          rawParts.add('Upgrade(?)');
        } else {
          recognized.add(_kindLabels['Upgrade']!);
          rawParts.add('Upgrade');
        }
      }
    }

    // 输入里的 coin 类型（SplitCoins 的 coin 参数常指向输入项）。
    for (final input in inputs ?? const <Map<String, dynamic>>[]) {
      final type = _coinTypeOfInput(input);
      if (type != null) coinTypes.add(type);
    }

    // kind 由已成功解析的命令按固定优先级决定，与命令顺序无关。
    var kind = 'Unknown';
    for (final candidate in _kindPriority) {
      if (recognized.contains(candidate)) {
        kind = candidate;
        break;
      }
    }
    return ParsedTxIntent(
      kind: kind,
      package: package,
      module: module,
      function: function,
      recipients: recipients.toList(),
      amounts: amounts.toList(),
      coinTypes: coinTypes.toList(),
      raw: rawParts.join(' · '),
      unknownCommands: unknown.toList(),
    );
  }

  /// 取命令类型名。
  ///
  /// 优先用 `$kind`（sui_dart / 链上 BCS 形态）；TS SDK v2 的 JSON 没有 `$kind`，
  /// 此时取 payload 的键名。
  static String? _commandType(Map<dynamic, dynamic> command) {
    final kind = command[r'$kind'];
    if (kind is String && kind.isNotEmpty) return kind;
    for (final key in command.keys) {
      final name = key.toString();
      if (name == r'$kind') continue;
      return name;
    }
    return null;
  }

  static Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map) return value.cast<String, dynamic>();
    return const {};
  }

  /// 解析收款地址。支持：
  /// - Pure 输入的 32 字节地址（base64）
  /// - Input 引用（{"Input":1,"type":"pure"}）
  /// - NestedResult（无法还原为地址，跳过）
  static String? _resolveAddress(dynamic object, List<Map<String, dynamic>>? inputs) {
    if (object is String) {
      if (object.startsWith('0x') && object.length == 66) return object;
      final index = int.tryParse(object);
      if (index != null && inputs != null && index < inputs.length) {
        return _addressOfInput(inputs[index]);
      }
      return null;
    }
    if (object is Map) {
      final map = object.cast<String, dynamic>();
      // Input 引用：{"Input": 1, "type": "pure"}
      final inputIndex = map['Input'];
      if (inputIndex is int && inputs != null && inputIndex < inputs.length) {
        return _addressOfInput(inputs[inputIndex]);
      }
      // 直接带地址的输入
      final direct = map['address'] ?? map['receivingAddress'];
      if (direct is String && direct.startsWith('0x')) return direct;
      final nested = map['NestedResult'];
      if (nested is List && nested.length == 2 && inputs != null) {
        final first = nested[0];
        if (first is int && first < inputs.length) {
          return _addressOfInput(inputs[first]);
        }
      }
    }
    return null;
  }

  /// 从输入项解析 32 字节地址（Pure.bytes 是 base64 编码的 BCS bytes）。
  static String? _addressOfInput(Map<String, dynamic> input) {
    final pure = input['Pure'];
    if (pure is Map) {
      final bytes = pure['bytes'];
      if (bytes is String) {
        final decoded = _tryBase64(bytes);
        if (decoded != null && decoded.length == 32) {
          return '0x${_toHex(decoded)}';
        }
      }
      if (bytes is List && bytes.length == 32) {
        return '0x${_toHex(Uint8List.fromList(bytes.map((b) => (b as int) & 0xff).toList()))}';
      }
    }
    final object = input['Object'];
    if (object is Map) {
      final address = object['address'];
      if (address is String) return address;
    }
    final immutable = input['Immutable'];
    if (immutable is Map) {
      final address = immutable['address'];
      if (address is String) return address;
    }
    return null;
  }

  /// 解析 coin 类型（`0x2::coin::Coin<T>`）。
  static String? _coinTypeOf(dynamic coin, List<Map<String, dynamic>>? inputs) {
    if (coin is Map) {
      final map = coin.cast<String, dynamic>();
      final inputIndex = map['Input'];
      if (inputIndex is int && inputs != null && inputIndex < inputs.length) {
        return _coinTypeOfInput(inputs[inputIndex]);
      }
      final nested = map['NestedResult'];
      if (nested is List && nested.length == 2 && inputs != null) {
        final first = nested[0];
        if (first is int && first < inputs.length) {
          return _coinTypeOfInput(inputs[first]);
        }
      }
    }
    return null;
  }

  static String? _coinTypeOfInput(Map<String, dynamic> input) {
    final pure = input['Pure'];
    if (pure is Map) {
      final type = pure['type'];
      if (type is String) {
        final match = RegExp(r'0x[0-9a-fA-F]{64}::[a-zA-Z_][a-zA-Z0-9_]*::[A-Za-z][A-Za-z0-9_]*')
            .firstMatch(type);
        if (match != null) return match.group(0);
      }
    }
    return null;
  }

  static BigInt? _asBigInt(dynamic value) {
    if (value is BigInt) return value;
    if (value is int) return BigInt.from(value);
    if (value is String) return BigInt.tryParse(value);
    return null;
  }

  /// 金额在真实 PTB 里是 Pure 输入引用：{"Input":0,"type":"pure"}，
  /// 其值是 BCS 编码的 u64（小端）。
  static BigInt? _resolveAmount(dynamic value, List<Map<String, dynamic>>? inputs) {
    if (value is! Map || inputs == null) return null;
    final map = value.cast<String, dynamic>();
    final inputIndex = map['Input'];
    if (inputIndex is! int || inputIndex < 0 || inputIndex >= inputs.length) return null;
    final pure = inputs[inputIndex]['Pure'];
    if (pure is! Map) return null;
    final bytes = pure['bytes'];
    if (bytes is! String) return null;
    final decoded = _tryBase64(bytes);
    if (decoded == null || decoded.length < 8) return null;
    // BCS u64：8 字节小端。
    var value64 = BigInt.zero;
    for (var i = 7; i >= 0; i--) {
      value64 = (value64 << 8) | BigInt.from(decoded[i]);
    }
    return value64;
  }

  static Uint8List? _tryBase64(String value) {
    try {
      return base64Decode(value);
    } catch (_) {
      return null;
    }
  }

  static String _toHex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

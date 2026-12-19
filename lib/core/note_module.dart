import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart';
import 'package:sui_dart/sui.dart';

import 'models.dart';
import 'sui_api.dart';

/// 真上链留言：Mizu note 模块。
///
/// 模块源码（Move）：
/// ```move
/// module mizu::note {
///     use sui::event;
///     public struct NoteSent has drop, store { message: vector<u8> }
///     public entry fun note(message: vector<u8>, _ctx: &mut TxContext) {
///         event::emit(NoteSent { message })
///     }
/// }
/// ```
/// 用户首次带留言转账时自动发布该模块（一次性 gas），之后每笔留言转账
/// 通过 PTB 附加 `moveCall mizu::note::note` 在链上 emit NoteSent 事件，
/// 任何人都可以在交易详情/区块浏览器看到留言内容——完全上链、可验证。
/// 留言没能上链的明确原因。
///
/// 存在的意义是**不允许静默降级**：以前发布失败会被当成「没有留言」，
/// 用户以为写了、实际上链上什么都没有。现在必须能把原因说出来。
class NoteException implements Exception {
  const NoteException(this.reason);

  final String reason;

  @override
  String toString() => reason;
}

class NoteModule {
  NoteModule._();
  static final instance = NoteModule._();

  /// 最近一次 attach 失败的原因（null = 成功或没试过）。
  ///
  /// 发送页据此提示「留言没上去」，详情页据此标「本地备注」。
  String? lastError;

  /// 编译产物（sui move build --dump-bytecode-as-base64）。
  /// 为空表示本构建未内嵌模块字节码，留言退化为本地备注。
  static const String moduleBytesBase64 =
      'oRzrCwYAAAAJAQAIAggMAxQVBCkCBSsZB0RQCJQBYAr0AQgM/AEUAAYBCAIEAgkAAAMAAQEHAAMCAgAABgABAAEKBAUAAgMHAQED'
      'AwcCAwACBgIKAgcIAgABBggCAQUBCgIBCAEBCAABCQAITm90ZVNlbnQGU3RyaW5nCVR4Q29udGV4dARlbWl0BWV2ZW50B21lc3Nh'
      'Z2UEbm90ZQZzZW5kZXIGc3RyaW5nCnR4X2NvbnRleHQEdXRmOAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'
      'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgACAgcFBQgBAAEEAAEICwEu'
      'EQMLABEBEgA4AAIA';

  /// 0x1 / 0x2 / 0x3 framework 依赖。
  static const _deps = [
    '0x0000000000000000000000000000000000000000000000000000000000000001',
    '0x0000000000000000000000000000000000000000000000000000000000000002',
  ];

  /// 发布留言模块的 gas 预算。
  ///
  /// budget 只是**上限**，实际按用量收费、剩余退回，所以宁可给足：
  /// 之前写死 0.02 SUI，遇到存储费上涨就直接 InsufficientGas，
  /// 而发布失败又被当成「没有留言」，用户完全看不出发生了什么。
  static BigInt _gasBudget = BigInt.from(50000000);

  /// 允许外部注入链上估算值。
  static void setGasBudget(BigInt value) {
    if (value > BigInt.zero) _gasBudget = value;
  }

  bool get available => moduleBytesBase64.isNotEmpty;

  Future<String?> _packageId(String network) async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString('note_package_$network');
  }

  Future<void> _savePackageId(String network, String packageId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('note_package_$network', packageId);
  }

  Future<void> _clearPackageId(String network) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove('note_package_$network');
    } catch (_) {
      // 清不掉只是下次继续失败，不影响本笔转账。
    }
  }

  /// 确保 note 包已发布；返回 packageId。
  ///
  /// 失败时抛 [NoteException] —— 调用方必须能区分「留言没上去」和
  /// 「转账失败」，这两件事的后果完全不同。
  Future<String?> ensurePackage({
    required String sender,
    required Future<String> Function(Uint8List) sign,
    required SuiGrpcClient client,
    required String network,
  }) async {
    if (!available) return null;
    final existing = await _packageId(network);
    if (existing != null) return existing;

    final tx = Transaction();
    tx.setSender(sender);
    tx.setGasBudget(_gasBudget);
    tx.publish([moduleBytesBase64], _deps);
    final bytes = await tx.build(BuildOptions(client: client.core));
    final signature = await sign(bytes);
    final result = await client.executeTransaction(
      bytes,
      [signature],
      include: const TransactionIncludeOptions(effects: true),
    );

    // 关键：发布失败不会抛异常，只体现在 status 上。
    // 不检查的话会拿着一个「没上链」的 digest 去查包地址，
    // 查不到就当成留言不可用，而用户已经付了 gas。
    if (!result.status.success) {
      final reason = result.status.error?.message ?? 'unknown';
      throw NoteException('note package publish failed: $reason');
    }

    // 优先从本次交易的 effects 里直接取新发布的包地址。
    // 之前唯一的来源是 GraphQL 回查：多一次网络往返，而且一旦查询
    // 超时/被限流，就会出现「包已经发布成功，但拿不到 ID」——
    // 下次再带留言会**重复发布**，重复花 gas。
    var packageId = _packageIdFromEffects(result);
    packageId ??= await SuiApi.instance.publishedPackageId(result.digest, network: network);
    if (packageId == null) {
      throw const NoteException('note package published but id not found');
    }
    await _savePackageId(network, packageId);
    return packageId;
  }

  /// 从执行结果里找新发布的 Move 包。
  ///
  /// Sui 把「发布包」表示成一个 created 的 `0x2::package::Package` 对象，
  /// 它的 objectId 就是调用时要用的 packageId。
  static String? _packageIdFromEffects(TransactionResponse result) {
    final objects = result.effects?.changedObjects;
    if (objects == null) return null;
    for (final object in objects) {
      final type = object.objectType ?? '';
      if (!type.contains('::package::Package')) continue;
      // sui_dart 把 gRPC 枚举映射成首字母大写的字符串（'Created'）。
      if (object.idOperation == 'Created') return object.objectId;
    }
    return null;
  }

  /// 交易内附加链上留言（返回是否成功附加）。
  ///
  /// **失败不阻断转账**：钱必须能转出去，留言只是附加信息。
  /// 但失败原因会写进 [lastError]，调用方必须把它显示出来，
  /// 并把留言作为本地备注保存 —— 用户写的字不能凭空消失。
  Future<bool> attach({
    required Transaction tx,
    required String message,
    required String sender,
    required Future<String> Function(Uint8List) sign,
    required SuiGrpcClient client,
    required String network,
  }) async {
    lastError = null;
    if (!available || message.trim().isEmpty) return false;
    try {
      final packageId = await _packageId(network) ??
          await ensurePackage(
            sender: sender,
            sign: sign,
            client: client,
            network: network,
          );
      if (packageId == null) {
        lastError = 'note module unavailable';
        return false;
      }
      final data = utf8.encode(message.trim()).toList();
      tx.moveCall(
        '$packageId::note::note',
        arguments: [tx.pureVector(data, 'u8')],
      );
      return true;
    } catch (error) {
      lastError = error is NoteException ? error.reason : error.toString();
      // 缓存的包地址可能已经失效（换了网络、测试网重置）。
      // 留着它只会让后续每笔留言都失败，清掉让下次重新发布。
      await _clearPackageId(network);
      return false;
    }
  }

  /// 从交易事件里解析链上留言（NoteSent）。
  ///
  /// 必须按事件类型过滤：链上任何含 `message` 字段的事件（例如代币元数据
  /// 更新、别的应用的事件）都会被误当成留言渲染出来。
  static String? messageFromTypedEvents(List<TxEventItem> events) {
    for (final event in events) {
      if (!event.type.endsWith('::note::NoteSent')) continue;
      final contents = event.json;
      if (contents == null) continue;
      final message = contents['message'];
      if (message is String) {
        try {
          if (message.startsWith('[')) {
            final codes = (jsonDecode(message) as List).cast<int>();
            return utf8.decode(codes, allowMalformed: true);
          }
        } catch (_) {}
        return message;
      }
      final list = contents['message'] as List?;
      if (list != null) {
        try {
          return utf8.decode(list.cast<int>(), allowMalformed: true);
        } catch (_) {
          return null;
        }
      }
    }
    return null;
  }

  static String? messageFromEvents(List<Map<String, dynamic>> events) {
    for (final event in events) {
      // 事件类型形如 "0x<pkg>::note::NoteSent"（模块内结构名）。
      final typeRepr = (event['type'] as Map?)?['repr']?.toString() ?? '';
      if (!typeRepr.endsWith('::note::NoteSent')) continue;
      final contents = (event['contents'] as Map?)?['json'] as Map?;
      if (contents == null) continue;
      final message = contents['message'];
      if (message is String) {
        try {
          // message 是 vector<u8> 的 JSON 数组表示
          if (message.startsWith('[')) {
            final codes = (jsonDecode(message) as List).cast<int>();
            return utf8.decode(codes, allowMalformed: true);
          }
        } catch (_) {}
        return message;
      }
      final list = contents['message'] as List?;
      if (list != null) {
        try {
          return utf8.decode(list.cast<int>(), allowMalformed: true);
        } catch (_) {
          return null;
        }
      }
    }
    return null;
  }
}

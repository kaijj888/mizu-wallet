/// 官方 core 包配置的**链上探测**。
///
/// ## 为什么必须有
///
/// `LaunchpadConfig.save()` 只校验**格式**（32 字节 64 位 hex、不是系统地址），
/// 不校验**这个包到底存不存在、是不是发射台 core 包**。
///
/// 后果：用户填错一个包 ID → App 立刻显示「链上实时」→ 查询返回空 →
/// 列表空空如也 → 用户完全不知道是「链上真没币」还是「我填错了」。
/// 那不是体验，是让人瞎猜。
///
/// 所以保存之后必须做一次真实探测，把结论如实告诉用户：
/// - 包对象在不在？
/// - Registry 对象在不在？
/// - 事件类型能不能查得到？
///
/// 探测失败**不阻止**保存（用户可能先存着），但必须**明确告知**，
/// 并让界面回到「离线预览」而不是假装在链上。
library;

import 'launchpad_config.dart';
import 'launchpad_policy.dart';
import 'sui_address.dart';
import 'sui_api.dart';

/// 一次探测的结论。
class LaunchpadProbeResult {
  const LaunchpadProbeResult({
    required this.packageExists,
    required this.registryExists,
    required this.eventQueryOk,
    required this.error,
    this.packageAddress,
    this.originalId,
    this.upgradedId,
  });

  /// `object(address: packageId).asMovePackage` 能查到。
  final bool packageExists;

  /// `object(address: registryId).asMoveObject` 能查到。
  final bool registryExists;

  /// 按官方完整事件类型查询没有报字段/类型错误。
  final bool eventQueryOk;

  /// 失败原因（成功时为空）。
  final String? error;

  /// 链上返回的包地址（规范化）。
  final String? packageAddress;

  /// `linkage[].originalId`（血缘起点）。
  final String? originalId;

  /// `linkage[].upgradedId`（当前版本）。
  final String? upgradedId;

  bool get ok => packageExists && registryExists && eventQueryOk;

  /// 探测时发现的官方血缘地址（可写回配置）。
  List<String> get lineageHints => [
        ?originalId,
        ?upgradedId,
      ];
}

/// GraphQL 探针抽象。
///
/// 默认实现走 `SuiApi`（公共节点 + 节点故障自动切换）；
/// 抽出接口是为了让「包不存在」「不是 Move 包」「Registry 不是对象」
/// 这几种分支能被单元测试覆盖 —— 这些都是主网实测踩出来的判定。
abstract class LaunchpadProbe {
  Future<Map<String, dynamic>> rawQuery(
    String operation,
    Map<String, dynamic> variables, {
    required String network,
  });
}

class _SuiProbe implements LaunchpadProbe {
  @override
  Future<Map<String, dynamic>> rawQuery(
    String operation,
    Map<String, dynamic> variables, {
    required String network,
  }) =>
      SuiApi.instance.rawQuery(operation, variables, network: network);
}

/// 链上探测器。
class LaunchpadVerifier {
  LaunchpadVerifier({LaunchpadProbe? probe}) : _probe = probe ?? _SuiProbe();

  final LaunchpadProbe _probe;

  /// 探测官方包 + Registry 是否真实存在。
  Future<LaunchpadProbeResult> probe({
    String? packageId,
    String? registryId,
    String network = 'mainnet',
  }) async {
    final pkgRaw = packageId ?? LaunchpadConfig.instance.packageId;
    final regRaw = registryId ?? LaunchpadConfig.instance.registryId;

    final pkg = normalizeSuiAddress(pkgRaw);
    final reg = normalizeSuiAddress(regRaw);
    if (pkg == null || reg == null) {
      return const LaunchpadProbeResult(
        packageExists: false,
        registryExists: false,
        eventQueryOk: false,
        error: '包 ID 或 Registry ID 格式非法',
      );
    }

    var packageExists = false;
    var registryExists = false;
    var eventQueryOk = false;
    String? packageAddress;
    String? originalId;
    String? upgradedId;
    String? error;

    // ① 包对象。
    try {
      final data = await _probe.rawQuery(
        _packageProbeQuery(),
        {'packageId': pkg},
        network: network,
      );
      final obj = data['object'] as Map?;
      if (obj == null) {
        error = '链上查不到这个包对象（地址可能不存在）';
      } else {
        final mp = obj['asMovePackage'] as Map?;
        if (mp == null) {
          error = '这个地址不是 Move 包（可能是普通对象或输入）';
        } else {
          packageExists = true;
          packageAddress = normalizeSuiAddress(mp['address'] as String?);
          // linkage 是 **[Linkage!] 列表**（官方 schema），不是单个对象。
          final linkages = (mp['linkage'] as List? ?? const <dynamic>[])
              .whereType<Map>()
              .toList();
          for (final l in linkages) {
            final o = l['originalId'] as String?;
            final u = l['upgradedId'] as String?;
            if (o != null && originalId == null) originalId = normalizeSuiAddress(o);
            if (u != null && upgradedId == null) upgradedId = normalizeSuiAddress(u);
          }
        }
      }
    } catch (e) {
      error ??= '包对象查询失败：$e';
    }

    // ② Registry 对象。
    try {
      final data = await _probe.rawQuery(
        _registryProbeQuery(),
        {'objectId': reg},
        network: network,
      );
      // ⚠️ 必须看 `asMoveObject` 是否为 null，不能只看 `object != null`。
      // 主网实测：`0x2`（一个真实的包）返回的是
      //   {"object": {"asMoveObject": null}}
      // —— `object` 非 null，但里面根本没有 MoveObject。
      // 只判 `object != null` 会把「这是个包」误判成「Registry 存在」。
      final obj = data['object'] as Map?;
      registryExists = obj != null && obj['asMoveObject'] != null;
      if (!registryExists) {
        error ??= obj == null
            ? '链上查不到 Registry 对象（地址可能不存在）'
            : '这个地址上不是 Registry 类型的对象';
      }
    } catch (e) {
      error ??= 'Registry 查询失败：$e';
    }

    // ③ 事件类型查询能否跑通（只验字段合法性与类型可查，不要求真有币）。
    try {
      await _probe.rawQuery(
        _eventProbeQuery(),
        {'eventType': LaunchpadPolicy.officialEventType},
        network: network,
      );
      eventQueryOk = true;
    } catch (e) {
      error ??= '事件类型查询失败：$e';
    }

    return LaunchpadProbeResult(
      packageExists: packageExists,
      registryExists: registryExists,
      eventQueryOk: eventQueryOk,
      error: error,
      packageAddress: packageAddress,
      originalId: originalId,
      upgradedId: upgradedId,
    );
  }

  /// 探包：只查 `asMovePackage` 的最小字段。
  static String _packageProbeQuery() => '''
query ProbePackage(\$packageId: SuiAddress!) {
  object(address: \$packageId) {
    asMovePackage {
      address
      linkage { originalId upgradedId version }
    }
  }
}
''';

  /// 探 Registry：只确认对象存在。
  static String _registryProbeQuery() => '''
query ProbeRegistry(\$objectId: SuiAddress!) {
  object(address: \$objectId) {
    asMoveObject { address }
  }
}
''';

  /// 探事件类型：用**完整包前缀类型**做最小化查询，验证字段与过滤条件都成立。
  ///
  /// ⚠️ 主网实测纠正（2026-11-06）：
  /// - 旧注释声称官方支持 `::module::Event` 后缀写法 —— 生产节点实测报
  ///   `Invalid filter format`，只接受 `package[::module[::type]]` 完整前缀；
  /// - 旧查询声明了必需变量 `$first: Int!`，但 [probe] 调用时**只传了 eventType**，
  ///   GraphQL 会直接返回变量缺失错误 → `eventQueryOk` 恒 false → 探测永远不通过
  ///   → 用户填了真实 core 包也永远被赶回「离线预览」。这是链上真实路径被堵死的根因之一。
  /// 现在去掉未使用的变量，改用与仓储一致的 `last: 1` 取最新一条（探测只需证明查询能跑通）。
  static String _eventProbeQuery() => '''
query ProbeEvent(\$eventType: String!) {
  events(last: 1, filter: { type: \$eventType }) {
    pageInfo { hasPreviousPage }
    nodes {
      contents { type { repr } }
      transactionModule { name package { address } }
    }
  }
}
''';
}

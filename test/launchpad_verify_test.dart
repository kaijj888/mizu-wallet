/// 官方 core 包链上探测。
///
/// 这些判定分支都是**主网实测**踩出来的：
/// - `0x2`（真实的包）作为 Registry 探测时返回的是
///   `{"object": {"asMoveObject": null}}` —— `object` 非 null，但里面没有
///   MoveObject。只判 `object != null` 会把「这是个包」误判成「Registry 存在」。
/// - `MovePackage.linkage` 是 **[Linkage!] 列表**，不是单个对象。
///   当成 Map 读会抛 CastError，第一次升级就会把所有真币误杀。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_verify.dart';

class _FakeProbe implements LaunchpadProbe {
  _FakeProbe({
    this.package,
    this.registry,
    this.eventThrows = false,
  });

  /// 包查询返回的 `object` 字段（null = 地址不存在）。
  final Map<String, dynamic>? package;

  /// Registry 查询返回的 `object` 字段。
  final Map<String, dynamic>? registry;

  final bool eventThrows;

  @override
  Future<Map<String, dynamic>> rawQuery(
    String operation,
    Map<String, dynamic> variables, {
    required String network,
  }) async {
    if (operation.contains('ProbePackage')) {
      return {'object': package};
    }
    if (operation.contains('ProbeRegistry')) {
      return {'object': registry};
    }
    if (eventThrows) {
      throw StateError('事件查询失败');
    }
    return {
      'events': {
        'pageInfo': {'hasNextPage': false},
        'nodes': <dynamic>[],
      }
    };
  }
}

void main() {
  const pkg = '0xabababababababababababababababababababababababababababababababab';
  const reg = '0xcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd';

  test('包 / Registry 都存在且事件查询正常 → 通过', () async {
    final v = LaunchpadVerifier(probe: _FakeProbe(
      package: {
        'asMovePackage': {
          'address': pkg,
          'linkage': [
            {
              'originalId':
                  '0x0000000000000000000000000000000000000000000000000000000000000001',
              'upgradedId':
                  '0x0000000000000000000000000000000000000000000000000000000000000002',
              'version': 0,
            }
          ],
        }
      },
      registry: {
        'asMoveObject': {'address': reg}
      },
    ));

    final r = await v.probe(packageId: pkg, registryId: reg);
    expect(r.ok, isTrue);
    expect(r.packageExists, isTrue);
    expect(r.registryExists, isTrue);
    expect(r.eventQueryOk, isTrue);
    expect(r.error, isNull);
    // linkage 是列表，originalId / upgradedId 必须各自解析出来。
    expect(r.originalId,
        '0x0000000000000000000000000000000000000000000000000000000000000001');
    expect(r.upgradedId,
        '0x0000000000000000000000000000000000000000000000000000000000000002');
    expect(r.lineageHints.length, 2);
  });

  test('包地址不存在（object 为 null）→ 不通过', () async {
    final v = LaunchpadVerifier(probe: _FakeProbe(
      package: null,
      registry: {
        'asMoveObject': {'address': reg}
      },
    ));
    final r = await v.probe(packageId: pkg, registryId: reg);
    expect(r.ok, isFalse);
    expect(r.packageExists, isFalse);
    expect(r.error, contains('查不到这个包对象'));
  });

  test('地址存在但不是 Move 包 → 不通过', () async {
    final v = LaunchpadVerifier(probe: _FakeProbe(
      package: {'asMovePackage': null},
      registry: {
        'asMoveObject': {'address': reg}
      },
    ));
    final r = await v.probe(packageId: pkg, registryId: reg);
    expect(r.ok, isFalse);
    expect(r.packageExists, isFalse);
    expect(r.error, contains('不是 Move 包'));
  });

  test('Registry 地址存在但不是 MoveObject（主网实测 0x2 的情况）→ 不通过',
      () async {
    final v = LaunchpadVerifier(probe: _FakeProbe(
      package: {
        'asMovePackage': {'address': pkg, 'linkage': <dynamic>[]}
      },
      // 主网实测：0x2 返回的就是这个形状 —— object 非 null，asMoveObject 为 null。
      registry: {'asMoveObject': null},
    ));
    final r = await v.probe(packageId: pkg, registryId: reg);
    expect(r.ok, isFalse);
    expect(r.registryExists, isFalse,
        reason: 'object 非 null 不等于 Registry 存在，必须看 asMoveObject');
    expect(r.error, contains('不是 Registry 类型的对象'));
  });

  test('Registry 地址不存在 → 不通过', () async {
    final v = LaunchpadVerifier(probe: _FakeProbe(
      package: {
        'asMovePackage': {'address': pkg, 'linkage': <dynamic>[]}
      },
      registry: null,
    ));
    final r = await v.probe(packageId: pkg, registryId: reg);
    expect(r.registryExists, isFalse);
    expect(r.error, contains('查不到 Registry 对象'));
  });

  test('事件查询报错 → 不通过（不能当成「链上没币」）', () async {
    final v = LaunchpadVerifier(probe: _FakeProbe(
      package: {
        'asMovePackage': {'address': pkg, 'linkage': <dynamic>[]}
      },
      registry: {
        'asMoveObject': {'address': reg}
      },
      eventThrows: true,
    ));
    final r = await v.probe(packageId: pkg, registryId: reg);
    expect(r.ok, isFalse);
    expect(r.eventQueryOk, isFalse);
    expect(r.error, contains('事件类型查询失败'));
  });

  test('ID 格式非法 → 直接不通过，不发请求', () async {
    final v = LaunchpadVerifier(probe: _FakeProbe());
    final r = await v.probe(packageId: 'NOT_AN_ID', registryId: reg);
    expect(r.ok, isFalse);
    expect(r.error, contains('格式非法'));
  });

  test('linkage 为空列表时不影响通过（未升级的包本来就没有血缘）', () async {
    final v = LaunchpadVerifier(probe: _FakeProbe(
      package: {
        'asMovePackage': {'address': pkg, 'linkage': <dynamic>[]}
      },
      registry: {
        'asMoveObject': {'address': reg}
      },
    ));
    final r = await v.probe(packageId: pkg, registryId: reg);
    expect(r.ok, isTrue);
    expect(r.originalId, isNull);
    expect(r.lineageHints, isEmpty);
  });

  test('§9.4 探测查询变量齐全：不再声明未传值的 first（旧 bug 会让探测永远失败）',
      () async {
    final captured = _CapturingProbe();
    final v = LaunchpadVerifier(probe: captured);
    await v.probe(packageId: pkg, registryId: reg);

    // 找到事件探测那次调用：查询里声明的变量必须都在 variables 里有值。
    final eventCall = captured.calls.firstWhere(
      (c) => c.$1.contains('ProbeEvent'),
      orElse: () => throw StateError('没有发起事件探测查询'),
    );
    final query = eventCall.$1;
    final vars = eventCall.$2;
    // GraphQL 变量声明形如 $name: Type!；逐个核对都传了值。
    final declared = RegExp(r'\$(\w+)\s*:').allMatches(query).map((m) => m.group(1)!).toSet();
    for (final name in declared) {
      expect(vars.containsKey(name), isTrue,
          reason: '查询声明了变量 $name 却没传值 → 生产节点报 Variable not defined → 探测永远失败');
    }
    expect(declared, isNot(contains('first')),
        reason: '旧版声明 first:Int! 却只传 eventType，主网实测报 Variable first is not defined');
    expect(query.contains('last: 1'), isTrue, reason: '探测与仓储一致，取最新一条');
  });
}

/// 记录每次 rawQuery 的（查询文本, 变量表），用于核对变量完整性。
class _CapturingProbe implements LaunchpadProbe {
  final List<(String, Map<String, dynamic>)> calls = [];

  @override
  Future<Map<String, dynamic>> rawQuery(
    String operation,
    Map<String, dynamic> variables, {
    required String network,
  }) async {
    calls.add((operation, Map<String, dynamic>.from(variables)));
    if (operation.contains('ProbePackage')) {
      return {
        'object': {
          'asMovePackage': {'address': '0x${'a' * 64}', 'linkage': <dynamic>[]}
        }
      };
    }
    if (operation.contains('ProbeRegistry')) {
      return {
        'object': {
          'asMoveObject': {'address': '0x${'b' * 64}'}
        }
      };
    }
    return {
      'events': {
        'pageInfo': {'hasPreviousPage': false},
        'nodes': <dynamic>[],
      }
    };
  }
}

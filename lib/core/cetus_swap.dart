import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:sui_dart/sui.dart';
import 'package:sui_dart/types/sui_bcs.dart';

/// Cetus CLMM 链上兑换。
///
/// 兑换页之前只能跳 Cetus 网页 —— 那等于把最核心的功能外包了。
/// 这里直接构造 PTB 调 Cetus 的链上兑换入口，**签名与参数顺序全部按链上
/// 真实交易逐项核对过**（取自主网真实交易原文 + 目标模块反汇编）。
///
/// ```move
/// // 0xf023e3b3…::cetus::swap_a2b / swap_b2a
/// public fun swap_a2b<Ty0, Ty1>(
///     config: &GlobalConfig,     // Arg0
///     pool: &mut Pool<Ty0, Ty1>, // Arg1
///     partner: &mut Partner,      // Arg2  推荐返佣对象
///     coin: Coin<Ty0>,            // Arg3  输入币（按值传入，面额即数量）
///     clock: &Clock,              // Arg4
///     ctx: &mut TxContext         // Arg5（运行时注入）
/// ): Coin<Ty1>                   // ← 输出币
/// ```
///
/// 踩过的坑（都写在这里了，别再踩）：
/// 1. **老路由包 `0x3a5aa90f::router::swap` 已经废弃**（2024-11 之后主网再没被
///    调用过），它的 `GlobalConfig` 版本校验会对不上新配置，直接 abort。
///    现在主网在用的是 `0xf023e3b3::cetus::swap_a2b / swap_b2a`。
/// 2. **`swap` 返回值只有一个**（旧版 `router::swap` 返回两个，会报
///    `InvalidResultArity`）。新接口把 flash_swap / repay 全部包在内部了。
/// 3. **没有 `amount` 参数**：数量就是输入 coin 的面额，所以必须先
///    `splitCoins` 出刚好要换的量。
/// 4. **必须传 `Partner`**：它是推荐返佣对象，用返佣率 0 的那个最划算。
/// 5. **滑点保护不在 swap 里**：swap 自己没有 `amount_limit`，
///    要用 `0x2::coin::split` 按最小到手数切一刀（切不动就 abort）。
class CetusSwap {
  const CetusSwap._();

  /// Cetus 链上兑换包（`cetus` 模块所在包）。
  static const swapPackage = '0xf023e3b3f684fc037a990e5f67e55aa5dfc3eb586916582f670a97e78fca464e';

  /// Cetus 全局配置对象（单例，全网共用）。
  static const globalConfig = '0xdaa46292632c3c4d8f31f23ea0f9b36a28ff3677e9684980e4438403a67a3d8f';

  /// GlobalConfig 的共享版本号（initialSharedVersion，永不变）。
  static const globalConfigVersion = 1574190;

  /// Sui Clock（`0x6`）。
  static const clock = '0x0000000000000000000000000000000000000000000000000000000000000006';

  /// Clock 的共享版本号。
  static const clockVersion = 1;

  /// Cetus 核心包（池子 / 配置 / partner 都在这里）。
  static const corePackage = '0x1eabed72c53feb3805120a081dc15963c204dc8d091542592abaf7a35689b2fb';

  /// Cetus 池子结构类型前缀（`0x1eabed72…::pool::Pool`）。
  static const poolTypePrefix = '$corePackage::pool::Pool';

  /// Cetus 推荐返佣对象类型（`0x1eabed72…::partner::Partner`）。
  static const partnerType = '$corePackage::partner::Partner';

  /// a2b 方向的默认价格边界（Q64.96，即 MIN_SQRT_PRICE）。
  static final sqrtPriceLimitA2B = BigInt.from(4295048016);

  /// b2a 方向的默认价格边界（Q64.96，即 MAX_SQRT_PRICE）。
  static final sqrtPriceLimitB2A = BigInt.parse('79226673515401279992447579055');

  /// 池子结构类型字符串（按给定的 A/B 顺序）。
  static String poolType(String coinA, String coinB) => '$poolTypePrefix<$coinA, $coinB>';
}

/// 一个 Cetus 池子。
///
/// [coinA] / [coinB] 的顺序就是链上 `Pool<A, B>` 的泛型顺序，
/// 构造 `swap` 调用时 `typeArguments` 必须与之一致。
class CetusPool {
  const CetusPool({
    required this.id,
    required this.coinA,
    required this.coinB,
    required this.initialSharedVersion,
    required this.liquidity,
    this.positions = 0,
    this.paused = false,
  });

  /// 池子对象 id。
  final String id;

  /// 池子的 A 币类型。
  final String coinA;

  /// 池子的 B 币类型。
  final String coinB;

  /// 共享版本号（PTB 引用 shared 对象时必须用 initialSharedVersion）。
  final int initialSharedVersion;

  /// 当前区间流动性，用来给同币对的多个池子排序。
  final BigInt liquidity;

  /// LP 仓位数量。
  final int positions;

  /// 池子是否被暂停（暂停的池子直接跳过）。
  final bool paused;

  /// 是否包含某个币种。
  bool contains(String coinType) =>
      _sameType(coinA, coinType) || _sameType(coinB, coinType);
}

/// Cetus 推荐返佣对象（Partner）。
///
/// swap 必须传一个 Partner，链上会按它的 `ref_fee_rate` 把手续费分一部分给它。
/// 所以要挑**返佣率为 0** 的，用户才不会被多扣钱。
class CetusPartner {
  const CetusPartner({
    required this.id,
    required this.initialSharedVersion,
    required this.refFeeRate,
    required this.name,
    this.endTime = 0,
  });

  final String id;
  final int initialSharedVersion;

  /// 返佣比例（万分比）。
  final int refFeeRate;

  /// 名字（链上可读字段）。
  final String name;

  /// 返佣截止时间（unix 秒）。
  final int endTime;

  /// 是否还在有效期内。
  bool get active => endTime == 0 || endTime > DateTime.now().millisecondsSinceEpoch ~/ 1000;
}

/// 币种类型比较：忽略 0x 前导零与大小写差异。
bool _sameType(String a, String b) {
  final x = a.toLowerCase().replaceFirst(RegExp(r'^0x'), '').replaceFirst(RegExp(r'^0+'), '');
  final y = b.toLowerCase().replaceFirst(RegExp(r'^0x'), '').replaceFirst(RegExp(r'^0+'), '');
  return x == y;
}

/// 路由中的一跳：在一个池子里换一次方向。
class CetusRouteHop {
  const CetusRouteHop({required this.pool, required this.partner, required this.a2b});

  /// 所在池子。
  final CetusPool pool;

  /// 使用的推荐返佣对象。
  final CetusPartner partner;

  /// true = 从池子的 A 币换成 B 币（a2b）；false = 从 B 币换成 A 币。
  final bool a2b;

  String get coinA => pool.coinA;

  String get coinB => pool.coinB;

  /// 这一跳实际使用的输入币类型。
  String get inputType => a2b ? coinA : coinB;

  /// 这一跳实际产出的币类型。
  String get outputType => a2b ? coinB : coinA;
}

/// Cetus 池子注册表：按币对找出链上真实存在的池子。
///
/// Cetus 聚合器 `find_routes` 返回的 `path[].id` **不是链上 pool object id**
/// （用它 `multiGetObjects` 查不到），那是聚合器自己的路由 id，所以不能拿来
/// 上链。这里改为直接按**池子对象类型**在链上枚举：
///
/// ```graphql
/// objects(first: 40, filter: {type: "0x1eab…::pool::Pool<USDC, SUI>"})
/// ```
///
/// 同一币对常有十几个池子（费率、tick 间距、深度都不同），按流动性排序取最优。
class CetusPoolRegistry {
  const CetusPoolRegistry._();

  static const _endpoints = <String, String>{
    'mainnet': 'https://graphql.mainnet.sui.io/graphql',
    'testnet': 'https://graphql.testnet.sui.io/graphql',
    'devnet': 'https://graphql.devnet.sui.io/graphql',
  };

  /// 币对 → 池子列表 的内存缓存（同一币对不重复打链上）。
  static final Map<String, List< CetusPool>> _cache = {};

  /// 返佣对象缓存。
  static CetusPartner? _partner;

  /// 测试注入点：替换成 MockClient 就能离线验证池子发现逻辑。
  // ignore: avoid_setters_without_getters
  static set clientForTest(http.Client? client) => _client = client ?? http.Client();

  static http.Client _client = http.Client();

  /// 清空缓存（测试用，避免上一个用例的池子泄漏到下一个）。
  static void resetForTest() {
    _cache.clear();
    _partner = null;
  }

  /// 找出两个币种之间的所有 Cetus 池子（按流动性从高到低）。
  static Future<List<CetusPool>> poolsFor(
    String coinX,
    String coinY, {
    String network = 'mainnet',
    bool force = false,
  }) async {
    final key = '$network|${coinX.toLowerCase()}|${coinY.toLowerCase()}';
    if (!force) {
      final cached = _cache[key];
      if (cached != null) return cached;
    }
    final pools = await _discover(coinX, coinY, network: network);
    _cache[key] = pools;
    return pools;
  }

  /// 找出最优的一个池子；没有可用池子返回 null。
  static Future<CetusPool?> bestPool(
    String coinX,
    String coinY, {
    String network = 'mainnet',
    bool force = false,
  }) async {
    final pools = await poolsFor(coinX, coinY, network: network, force: force);
    return pools.isEmpty ? null : pools.first;
  }

  /// 挑一个返佣对象：优先返佣率 0 且在有效期内。
  static Future<CetusPartner?> bestPartner({String network = 'mainnet', bool force = false}) async {
    if (!force && _partner != null) return _partner;
    final endpoint = _endpoints[network] ?? _endpoints['mainnet']!;
    const operation = r'''
      query CetusPartners($type: String!) {
        objects(first: 30, filter: {type: $type}) {
          nodes {
            address
            owner { __typename ... on Shared { initialSharedVersion } }
            asMoveObject { contents { json } }
          }
        }
      }
    ''';
    try {
      final body = await _post(endpoint, operation, {'type': CetusSwap.partnerType});
      final nodes = (body['objects']?['nodes'] as List?) ?? const [];
      final candidates = <CetusPartner>[];
      for (final raw in nodes) {
        if (raw is! Map) continue;
        final node = Map<String, dynamic>.from(raw);
        final id = node['address'] as String?;
        if (id == null) continue;
        final owner = node['owner'] as Map?;
        final version = owner?['initialSharedVersion'];
        final contents = (node['asMoveObject'] as Map?)?['contents'] as Map?;
        final json = contents?['json'];
        final state = json is Map ? Map<String, dynamic>.from(json) : const <String, dynamic>{};
        final rate = int.tryParse('${state['ref_fee_rate'] ?? '0'}') ?? 0;
        final end = int.tryParse('${state['end_time'] ?? '0'}') ?? 0;
        candidates.add(CetusPartner(
          id: id,
          initialSharedVersion: version is int ? version : 0,
          refFeeRate: rate,
          name: '${state['name'] ?? ''}',
          endTime: end,
        ));
      }
      if (candidates.isEmpty) return null;
      candidates.sort((a, b) {
        if (a.active != b.active) return a.active ? -1 : 1;
        return a.refFeeRate.compareTo(b.refFeeRate);
      });
      _partner = candidates.first;
      return _partner;
    } catch (_) {
      return null;
    }
  }

  /// 清空缓存（切换网络或长时间挂起后调用）。
  static void clearCache() {
    _cache.clear();
    _partner = null;
  }

  /// 链上枚举 + 读取状态。
  static Future<List<CetusPool>> _discover(
    String coinX,
    String coinY, {
    required String network,
  }) async {
    final endpoint = _endpoints[network] ?? _endpoints['mainnet']!;
    // 两种泛型顺序都要查：池子可以是 Pool<A,B> 也可以是 Pool<B,A>。
    final found = <CetusPool>[];
    for (final ordering in <List<String>>[
      [coinX, coinY],
      [coinY, coinX],
    ]) {
      final type = CetusSwap.poolType(ordering[0], ordering[1]);
      final ids = await _queryPoolIds(endpoint, type);
      if (ids.isEmpty) continue;
      final details = await _queryPoolStates(endpoint, ids);
      for (final entry in details) {
        found.add(CetusPool(
          id: entry.id,
          coinA: ordering[0],
          coinB: ordering[1],
          initialSharedVersion: entry.version,
          liquidity: entry.liquidity,
          positions: entry.positions,
          paused: entry.paused,
        ));
      }
    }
    found.removeWhere((p) => p.paused);
    found.sort((a, b) {
      final byLiquidity = b.liquidity.compareTo(a.liquidity);
      if (byLiquidity != 0) return byLiquidity;
      return b.positions.compareTo(a.positions);
    });
    return found;
  }

  /// 按对象类型查出池子 id 与共享版本。
  static Future<List<({String id, int version})>> _queryPoolIds(
    String endpoint,
    String type,
  ) async {
    const operation = r'''
      query CetusPools($type: String!) {
        objects(first: 40, filter: {type: $type}) {
          nodes {
            address
            owner { __typename ... on Shared { initialSharedVersion } }
          }
        }
      }
    ''';
    try {
      final body = await _post(endpoint, operation, {'type': type});
      final nodes = (body['objects']?['nodes'] as List?) ?? const [];
      final result = <({String id, int version})>[];
      for (final raw in nodes) {
        if (raw is! Map) continue;
        final node = Map<String, dynamic>.from(raw);
        final id = node['address'] as String?;
        if (id == null) continue;
        final owner = node['owner'] as Map?;
        final version = owner?['initialSharedVersion'];
        result.add((id: id, version: version is int ? version : 0));
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  /// 读取池子状态：流动性、LP 仓位数、是否暂停。
  static Future<List<({String id, int version, BigInt liquidity, int positions, bool paused})>>
      _queryPoolStates(
    String endpoint,
    List<({String id, int version})> ids,
  ) async {
    const operation = r'''
      query CetusPoolStates($keys: [ObjectKey!]!) {
        multiGetObjects(keys: $keys) {
          address
          owner { __typename ... on Shared { initialSharedVersion } }
          asMoveObject { contents { json } }
        }
      }
    ''';
    try {
      final body = await _post(endpoint, operation, {
        'keys': ids.map((e) => {'address': e.id}).toList(),
      });
      final nodes = (body['multiGetObjects'] as List?) ?? const [];
      final result = <({String id, int version, BigInt liquidity, int positions, bool paused})>[];
      for (final raw in nodes) {
        if (raw is! Map) continue;
        final node = Map<String, dynamic>.from(raw);
        final id = node['address'] as String?;
        if (id == null) continue;
        final owner = node['owner'] as Map?;
        final shared = owner?['initialSharedVersion'];
        final contents = (node['asMoveObject'] as Map?)?['contents'] as Map?;
        final json = contents?['json'];
        final state = json is Map ? Map<String, dynamic>.from(json) : const <String, dynamic>{};
        result.add((
          id: id,
          version: shared is int ? shared : 0,
          liquidity: BigInt.tryParse('${state['liquidity'] ?? '0'}') ?? BigInt.zero,
          positions: _positionsOf(state),
          paused: state['is_pause'] == true,
        ));
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  /// LP 仓位数量：Cetus 把它放在 `position_manager.positions.size`。
  static int _positionsOf(Map<String, dynamic> state) {
    try {
      final manager = state['position_manager'] as Map?;
      final positions = manager?['positions'] as Map?;
      final size = positions?['size'];
      if (size is int) return size;
      if (size is String) return int.tryParse(size) ?? 0;
    } catch (_) {
      // 状态结构变了就当没有仓位数，不影响主流程。
    }
    return 0;
  }

  /// GraphQL 请求（国际网关会拒绝没有 UA 的请求）。
  static Future<Map<String, dynamic>> _post(
    String endpoint,
    String query,
    Map<String, dynamic> variables,
  ) async {
    final response = await _client
        .post(
          Uri.parse(endpoint),
          headers: const {
            'content-type': 'application/json',
            'accept': 'application/json',
            'user-agent': 'Mozilla/5.0 (Linux; Android 14) Chrome/126.0 Mobile Safari/537.36',
          },
          body: jsonEncode({'query': query, 'variables': variables}),
        )
        .timeout(const Duration(seconds: 15));
    final body = jsonDecode(response.body);
    if (body is! Map) return const {};
    if (body['errors'] != null) return const {};
    final data = body['data'];
    return data is Map ? data.cast<String, dynamic>() : const {};
  }
}

/// 构造 Cetus swap 的 PTB。
///
/// 每一跳调用一次 `cetus::swap_a2b` / `swap_b2a`，上一跳的输出就是下一跳的输入，
/// 因此多跳路由（例如 SUI → FLX → USDC）也在一笔 PTB 里原子完成。
class CetusSwapBuilder {
  const CetusSwapBuilder._();

  /// 构造结果。
  static CetusSwapBuild build({
    required Transaction tx,
    required List<CetusRouteHop> hops,
    required TransactionResult inputCoin,
    required BigInt amountIn,
    BigInt? minAmountOut,
  }) {
    if (hops.isEmpty) throw const CetusSwapException('swap.emptyRoute');

    var current = inputCoin.toJson();
    Map<String, dynamic>? output;

    for (final hop in hops) {
      final a2b = hop.a2b;
      final result = tx.moveCall(
        // a2b：从池子 A 币换到 B 币；b2a：反过来。
        '${CetusSwap.swapPackage}::cetus::${a2b ? 'swap_a2b' : 'swap_b2a'}',
        // 泛型参数必须与池子的 `Pool<CoinA, CoinB>` **同序**，不是「输入币在前」。
        typeArguments: [hop.coinA, hop.coinB],
        arguments: [
          tx.sharedObjectRef(
            SharedObjectRef(CetusSwap.globalConfig, CetusSwap.globalConfigVersion, false),
          ),
          tx.sharedObjectRef(
            SharedObjectRef(hop.pool.id, hop.pool.initialSharedVersion, true),
          ),
          tx.sharedObjectRef(
            SharedObjectRef(hop.partner.id, hop.partner.initialSharedVersion, true),
          ),
          current,
          tx.sharedObjectRef(SharedObjectRef(CetusSwap.clock, CetusSwap.clockVersion, false)),
        ],
      );
      current = result.toJson();
      output = current;
    }

    final outputRef = output!;
    // 滑点保护：`swap` 自己没有 amount_limit。
    // 用 `0x2::coin::split` 按最小到手数切一刀 —— 切不动就直接 abort，
    // 等价于「到手少于下限就不成交」。
    Map<String, dynamic>? guard;
    if (minAmountOut != null && minAmountOut > BigInt.zero) {
      final outputType = hops.last.outputType;
      guard = tx
          .moveCall(
            '0x2::coin::split',
            typeArguments: [outputType],
            arguments: [outputRef, tx.pure.u64(minAmountOut)],
          )
          .toJson();
    }

    return CetusSwapBuild(output: outputRef, guard: guard, hops: hops);
  }
}

/// 构造好的兑换 PTB 片段。
class CetusSwapBuild {
  const CetusSwapBuild({required this.output, required this.hops, this.guard});

  /// 产出币的参数（`Result`）。
  final Map<String, dynamic> output;

  /// 滑点保护切出来的「最少到手」那一份。
  final Map<String, dynamic>? guard;

  /// 实际走的 hops。
  final List<CetusRouteHop> hops;
}

/// 链上兑换失败。
class CetusSwapException implements Exception {
  const CetusSwapException(this.code, [this.args = const {}]);
  final String code;
  final Map<String, String> args;

  @override
  String toString() => 'CetusSwapException($code, $args)';
}

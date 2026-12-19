/// Cetus `SwapEvent` 的**实时增量流**（全局单例）。
///
/// 快照（`assets/onchain/markets.json`）解决的是「有真实历史」，但历史是冻的：
/// 用户停在列表页或详情页看盘，链上在成交，价格和 K 线一动不动 ——
/// 和假数据的观感一样。
///
/// 设计要点：**一次请求服务所有池子**。
///
/// `SwapEvent` 是 Cetus 的全局事件类型，`events(last: 50)` 拿到的是全链最近
/// 50 条，里面天然混着多个池子。按池子各发一个请求是浪费（列表页 5 个币
/// 就是 5 倍流量），所以这里只轮询一次，本地按 `pool` 分发。
///
/// 8 秒一次、单请求 50 条，对公共节点几乎没有压力。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../cetus_swap.dart';
import 'market_snapshot.dart';

/// 一条实时成交。
class LiveSwap {
  const LiveSwap({
    required this.poolId,
    required this.time,
    required this.isBuy,
    required this.sui,
    required this.tokens,
    required this.price,
    this.sender,
  });

  final String poolId;
  final DateTime time;

  /// true = 用 SUI 买币（`atob == false`）。
  final bool isBuy;

  final double sui;
  final double tokens;

  /// SUI per token。
  final double price;

  /// 发起人（事件 sender）。首屏回填时有值，轮询增量时也有。
  final String? sender;
}

/// 全局实时成交流。
class LiveSwapHub {
  LiveSwapHub._();

  static final LiveSwapHub instance = LiveSwapHub._();

  static const _endpoint = 'https://graphql.mainnet.sui.io/graphql';
  static const interval = Duration(seconds: 8);

  static const _query = '''
query {
  events(last: 50, filter: {type: "${CetusSwap.corePackage}::pool::SwapEvent"}) {
    nodes { timestamp sender { address } contents { json } }
  }
}''';

  /// 按池子反查最近成交。`affectedObject` 只接受 SuiAddress，
  /// 所以用变量传，别拼字符串（池子 ID 来自链上，仍然按不可信输入处理）。
  static const _recentQuery = '''
query(\$pool: SuiAddress!, \$n: Int!) {
  transactions(last: \$n, filter: {affectedObject: \$pool}) {
    nodes {
      effects {
        events {
          nodes {
            timestamp
            sender { address }
            contents { json type { repr } }
          }
        }
      }
    }
  }
}''';

  final Map<String, StreamController<LiveSwap>> _controllers = {};
  final Map<String, Set<String>> _seen = {};
  final Map<String, ({int coin, int sui})> _decimals = {};

  Timer? _timer;
  http.Client? _client;
  bool _busy = false;
  bool _primed = false;
  int _failures = 0;

  /// 连续失败次数（UI 可据此显示「连接不稳」）。
  int get failures => _failures;

  bool get isRunning => _timer != null;

  /// 只用于测试注入。
  set clientForTest(http.Client? c) {
    _client?.close();
    _client = c;
  }

  /// 把一个池子的两侧精度登记进来。
  ///
  /// 默认只认 `markets.json` 里的 5 个池子（那是打包快照）。但钱包里
  /// 任何有 Cetus 池子的代币都应该能看实时成交，所以详情页进来时
  /// 用 `CetusPools.bestFor` 拿到的精度在这里补登记一次。
  void registerPool(String poolId, {required int coinDecimals, int suiDecimals = 9}) {
    if (poolId.isEmpty) return;
    _decimals[poolId] = (coin: coinDecimals, sui: suiDecimals);
  }

  /// 订阅某个池子的成交。**必须**在不需要时 `cancel`，否则 controller 常驻。
  Stream<LiveSwap> streamFor(String poolId) {
    final c = _controllers.putIfAbsent(
        poolId, () => StreamController<LiveSwap>.broadcast());
    _seen.putIfAbsent(poolId, () => <String>{});
    // 有人订阅就开轮询；没人订阅时不会启动。
    start();
    return c.stream;
  }

  /// widget 测试里不发请求：`Timer.periodic` 常驻会让 `testWidgets`
  /// 收尾时报 `A Timer is still pending`，而且测的是排版不是网络。
  /// 需要测实时逻辑时用 [clientForTest] + 直接调 [_poll]。
  static bool get _isTest => Platform.environment['FLUTTER_TEST'] == 'true';

  void start() {
    if (_timer != null) return;
    if (_isTest) return;
    _loadDecimals();
    _poll(prime: true);
    _timer = Timer.periodic(interval, (_) {
      // 所有订阅者都走了就停掉，别在后台空转。
      if (_controllers.isEmpty) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      _poll();
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    stop();
    for (final c in _controllers.values) {
      c.close();
    }
    _controllers.clear();
    _seen.clear();
    _client?.close();
    _client = null;
    _decimals.clear();
    _primed = false;
  }

  /// 从快照里取每个池子的两边精度：算价格必须知道量纲。
  void _loadDecimals() {
    final snap = DexMarkets.snapshot;
    if (snap == null) return;
    for (final m in snap.markets) {
      _decimals[m.poolId] = (coin: m.decimals, sui: m.suiDecimals);
    }
  }

  /// 供测试驱动一次轮询（`start()` 在 `flutter test` 环境下不发请求）。
  @visibleForTesting
  Future<void> pollForTest({bool prime = false}) => _poll(prime: prime);

  Future<void> _poll({bool prime = false}) async {
    if (_busy) return;
    // 快照可能在 Hub 启动之后才加载完（main 里是 await，但测试与热重载
    // 路径不保证），每次轮询补一次映射，成本是一次 List 遍历。
    if (_decimals.isEmpty) _loadDecimals();
    _busy = true;
    try {
      final client = _client ??= http.Client();
      final resp = await client
          .post(
            Uri.parse(_endpoint),
            headers: const {
              'content-type': 'application/json',
              'accept': 'application/json',
              'user-agent':
                  'Mozilla/5.0 (Linux; Android 14) Chrome/126.0 Mobile Safari/537.36',
            },
            body: jsonEncode({'query': _query, 'variables': <String, dynamic>{}}),
          )
          .timeout(const Duration(seconds: 12));
      final body = jsonDecode(resp.body);
      if (body is! Map || body['errors'] != null) {
        _failures++;
        return;
      }
      final nodes = (body['data']?['events']?['nodes'] as List?) ?? const [];
      final batch = <LiveSwap>[];
      for (final raw in nodes) {
        final n = raw as Map;
        final j = n['contents']?['json'];
        if (j is! Map) continue;
        final poolId = '${j['pool'] ?? ''}';
        final seen = _seen[poolId];
        // 只关心有订阅者、且快照里有精度信息的池子。
        if (seen == null || !_decimals.containsKey(poolId)) continue;
        final ts = DateTime.tryParse('${n['timestamp']}')?.toLocal();
        if (ts == null) continue;
        final key = '${n['timestamp']}|${j['amount_in']}|${j['amount_out']}|'
            '${n['sender']?['address']}';
        if (!seen.add(key)) continue;
        // 去重集合要限长：App 开着几小时，每个池子攒几千个键纯属浪费。
        if (seen.length > 600) seen.remove(seen.first);
        final swap = _parse(poolId, ts, j, sender: '${n['sender']?['address'] ?? ''}');
        if (swap != null) batch.add(swap);
      }
      _failures = 0;
      if (prime && !_primed) {
        // 首次只登记、不派发：否则会把快照已经画过的成交再放一遍，
        // K 线头部会突然粗一圈，成交量也算两遍。
        _primed = true;
        return;
      }
      for (final s in batch) {
        _controllers[s.poolId]?.add(s);
      }
    } catch (_) {
      _failures++;
    } finally {
      _busy = false;
    }
  }

  LiveSwap? _parse(String poolId, DateTime time, Map j, {String? sender}) {
    final d = _decimals[poolId];
    if (d == null) return null;
    final sqrt = _bigInt(j['after_sqrt_price']);
    if (sqrt == null || sqrt <= BigInt.zero) return null;

    // Cetus 的 sqrt_price 是 Q64.64：price_raw = (sqrt / 2^64)^2，
    // 再按两边精度差还原成人类单位（B per A）。
    final q64 = BigInt.one << 64;
    final ratio = sqrt.toDouble() / q64.toDouble();
    final raw = ratio * ratio;
    if (!raw.isFinite || raw <= 0) return null;
    final price = raw * math.pow(10, d.coin - d.sui);
    if (!price.isFinite || price <= 0) return null;

    final atob = j['atob'] == true;
    final amountIn = _bigInt(j['amount_in']) ?? BigInt.zero;
    final amountOut = _bigInt(j['amount_out']) ?? BigInt.zero;
    final suiRaw = atob ? amountOut : amountIn;
    final tokRaw = atob ? amountIn : amountOut;
    if (suiRaw <= BigInt.zero) return null;

    return LiveSwap(
      poolId: poolId,
      time: time,
      isBuy: !atob,
      sui: suiRaw.toDouble() / math.pow(10, d.sui),
      tokens: tokRaw.toDouble() / math.pow(10, d.coin),
      price: price.toDouble(),
      sender: (sender == null || sender.isEmpty) ? null : sender,
    );
  }

  /// 拉某个池子**最近**的成交（`transactions(affectedObject:)` 反查）。
  ///
  /// 为什么需要它：`_poll(prime: true)` 故意不派发首屏那 50 条（否则会和快照
  /// 重复计一遍成交量），结果详情页刚打开时成交列表是空的、K 线停在快照那一
  /// 刻，用户看到的还是「死图」。这里补一次历史，打开即有最近成交；之后仍由
  /// 8 秒轮询做增量。
  ///
  /// `SwapEvent` 没有按池子过滤的字段，但 Transaction 的 `affectedObject`
  /// 支持，且会连带返回 effects 里的所有事件 —— 一次查询就能拿到该池子的
  /// 真实成交，不用扫全链。
  Future<List<LiveSwap>> fetchRecent(String poolId, {int limit = 50}) async {
    if (poolId.isEmpty || !_decimals.containsKey(poolId)) return const <LiveSwap>[];
    // 主网节点限制：transactions 分页每页最多 50（实测 60 直接
    // 「Page size is too large: 60 > 50」整查询失败）。
    final n = limit.clamp(1, 50);
    final client = _client ??= http.Client();
    try {
      final resp = await client
          .post(
            Uri.parse(_endpoint),
            headers: const {
              'content-type': 'application/json',
              'accept': 'application/json',
              'user-agent':
                  'Mozilla/5.0 (Linux; Android 14) Chrome/126.0 Mobile Safari/537.36',
            },
            body: jsonEncode({
              'query': _recentQuery,
              'variables': {'pool': poolId, 'n': n},
            }),
          )
          .timeout(const Duration(seconds: 15));
      final body = jsonDecode(resp.body);
      if (body is! Map || body['errors'] != null) return const <LiveSwap>[];
      final nodes = (body['data']?['transactions']?['nodes'] as List?) ?? const [];
      final out = <LiveSwap>[];
      for (final raw in nodes) {
        final events = (raw['effects']?['events']?['nodes'] as List?) ?? const [];
        for (final e in events) {
          final repr = '${e['contents']?['type']?['repr'] ?? ''}';
          if (!repr.endsWith('::pool::SwapEvent')) continue;
          final j = e['contents']?['json'];
          if (j is! Map || '${j['pool'] ?? ''}' != poolId) continue;
          final ts = DateTime.tryParse('${e['timestamp']}')?.toLocal();
          if (ts == null) continue;
          // 一个事务里可能有同一池子的事件多次出现（Cetus 会同时发
          // pool 事件和 partner 事件），只取第一条，避免成交笔数翻倍。
          final s = _parse(poolId, ts, j, sender: '${e['sender']?['address'] ?? ''}');
          if (s != null) out.add(s);
          break;
        }
      }
      out.sort((a, b) => a.time.compareTo(b.time));
      return out;
    } catch (_) {
      return const <LiveSwap>[];
    }
  }

  static BigInt? _bigInt(Object? v) {
    if (v is String) return BigInt.tryParse(v);
    if (v is int) return BigInt.from(v);
    return null;
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// 链上 DEX 价格。
///
/// ## 为什么必须有这个
///
/// 用户反馈：「很多代币还没有报价，极度严重」。
///
/// 根因实测：Sui 生态绝大多数代币**根本没上 CEX**。
/// 实测 Binance + Gate 的全量行情表里：
///
/// | 代币 | Binance | Gate |
/// |------|---------|------|
/// | SUI | ✅ | ✅ |
/// | USDC / USDT | ✅ | ✅ |
/// | DEEP | ❌ | ✅ |
/// | WAL / CETUS | ✅ | ✅ |
/// | NSUI / BUIDL / SCNSL / AAA … | ❌ | ❌ |
///
/// 也就是说，交易所行情这条路**结构性地覆盖不了 Sui 长尾币**。
///
/// 但这些币在 **Cetus 等 DEX 上有流动性**——价格是真实存在的，
/// 只是不在交易所的行情表里。链上池子里的 `current_sqrt_price`
/// 就是这个价格的权威来源。
///
/// ## 换算公式
///
/// Cetus CLMM 池子状态里的 `current_sqrt_price` 是 **Q64.96** 定点数：
///
/// ```text
/// sqrtPrice = current_sqrt_price / 2^64
/// rawRatio = sqrtPrice²                    // raw_B / raw_A
/// humanRatio = rawRatio × 10^(decA − decB) // 人类单位的 A→B 比率
/// ```
///
/// 实测校准（SUI/USDC 池，链上实测）：
/// `1 SUI = 1.1159 USDC`，与当时交易所价 1.115 吻合（误差 < 0.1%）。
class OnChainPriceService {
  OnChainPriceService._();
  static final instance = OnChainPriceService._();

  /// 缓存：coinType → USD 价。
  static final Map<String, double> _cache = {};

  /// 缓存时间戳。
  static final Map<String, DateTime> _cacheTime = {};

  /// 价格缓存有效期（秒）。DEX 价格波动比交易所慢，3 分钟足够。
  static const _ttl = Duration(minutes: 3);

  /// Cetus 核心包（池子类型所在）。
  static const _cetusCore = '0x1eabed72c53feb3805120a081dc15963c204dc8d091542592abaf7a35689b2fb';

  /// USDC 类型（定价锚：链上最深的稳定币池）。
  static const _usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';

  static const _endpoints = <String, String>{
    'mainnet': 'https://graphql.mainnet.sui.io/graphql',
    'testnet': 'https://graphql.testnet.sui.io/graphql',
    'devnet': 'https://graphql.devnet.sui.io/graphql',
  };

  /// 同步读缓存。
  static double? cached(String coinType) {
    final key = normalizeCoinType(coinType);
    final price = _cache[key];
    if (price == null) return null;
    final at = _cacheTime[key];
    if (at == null || DateTime.now().difference(at) > _ttl) return null;
    return price;
  }

  /// 批量补价：给一串 coinType 查链上 USD 价。
  ///
  /// 只查**缺价**的币，已有的（交易所报价）不重复查。
  static Future<Map<String, double>> fetchMissing(
    Iterable<String> coinTypes, {
    String network = 'mainnet',
  }) async {
    final result = <String, double>{};
    final pending = <String>[];
    for (final type in coinTypes) {
      final key = normalizeCoinType(type);
      if (key.isEmpty) continue;
      final hit = cached(key);
      if (hit != null) {
        result[key] = hit;
        continue;
      }
      pending.add(key);
    }
    if (pending.isEmpty) return result;

    // 并发上限 4：每个币要打 2~3 次 GraphQL，别把节点打爆。
    const chunkSize = 4;
    for (var i = 0; i < pending.length; i += chunkSize) {
      final chunk = pending.skip(i).take(chunkSize);
      final prices = await Future.wait(
        chunk.map((type) => priceOf(type, network: network)),
      );
      for (var j = 0; j < chunk.length; j++) {
        final price = prices[j];
        if (price != null && price > 0) {
          result[chunk.elementAt(j)] = price;
        }
      }
    }
    return result;
  }

  /// 查某个 coinType 的链上 USD 价。拿不到返回 null。
  static Future<double?> priceOf(
    String coinType, {
    String network = 'mainnet',
  }) async {
    final key = normalizeCoinType(coinType);
    if (key.isEmpty) return null;
    if (key == suiCoinType) return null; // SUI 由交易所定价，不用 DEX 反推
    if (key == _usdc) return 1.0;

    final hit = cached(key);
    if (hit != null) return hit;

    try {
      // 1) 找与 USDC 的池子（两种泛型顺序都要试）。
      final pool = await _bestPool(key, _usdc, network: network);
      if (pool == null) return null;

      // 2) 池子里的 rawRatio → 人类单位比率。
      final decA = coinDecimals(pool.coinA);
      final decB = coinDecimals(pool.coinB);
      final rawRatio = _rawRatio(pool.sqrtPrice);
      if (rawRatio == null) return null;
      final humanRatio = rawRatio * _pow10(decA - decB);

      // 3) 归一化成「1 个目标币 = 多少 USDC」。
      final price = pool.coinA == key
          ? (humanRatio > 0 ? 1 / humanRatio : null) // A→B 比率反过来
          : humanRatio;
      if (price == null || price <= 0 || !price.isFinite) return null;

      _cache[key] = price;
      _cacheTime[key] = DateTime.now();
      return price;
    } catch (_) {
      return null;
    }
  }

  /// 找两个币种之间流动性最大的池子。
  static Future<_Pool?> _bestPool(
    String coinX,
    String coinY, {
    required String network,
  }) async {
    final endpoint = _endpoints[network] ?? _endpoints['mainnet']!;
    final orders = <List<String>>[
      [coinX, coinY],
      [coinY, coinX],
    ];
    _Pool? best;
    for (final order in orders) {
      final type = '$_cetusCore::pool::Pool<${order[0]}, ${order[1]}>';
      final pools = await _queryPools(
        endpoint,
        type,
        coinA: order[0],
        coinB: order[1],
      );
      for (final pool in pools) {
        if (best == null || pool.liquidity > best.liquidity) best = pool;
      }
    }
    return best;
  }

  static Future<List<_Pool>> _queryPools(
    String endpoint,
    String type, {
    required String coinA,
    required String coinB,
  }) async {
    const operation = r'''
      query DexPools($type: String!) {
        objects(first: 12, filter: {type: $type}) {
          nodes {
            asMoveObject { contents { json } }
          }
        }
      }
    ''';
    try {
      final response = await http
          .post(
            Uri.parse(endpoint),
            headers: const {
              'content-type': 'application/json',
              'accept': 'application/json',
              'user-agent': 'Mozilla/5.0 (Linux; Android 14) Chrome/126.0 Mobile Safari/537.36',
            },
            body: jsonEncode({'query': operation, 'variables': {'type': type}}),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return const [];
      final body = jsonDecode(response.body);
      if (body is! Map || body['errors'] != null) return const [];
      final nodes = (((body['data'] as Map?)?['objects'] as Map?)?['nodes']) as List? ?? const [];
      final result = <_Pool>[];
      for (final raw in nodes) {
        if (raw is! Map) continue;
        final json = ((raw['asMoveObject'] as Map?)?['contents'] as Map?)?['json'];
        if (json is! Map) continue;
        final state = json.cast<String, dynamic>();
        final liquidity = BigInt.tryParse('${state['liquidity'] ?? '0'}') ?? BigInt.zero;
        final sqrtPrice = BigInt.tryParse('${state['current_sqrt_price'] ?? '0'}') ?? BigInt.zero;
        if (liquidity <= BigInt.zero || sqrtPrice <= BigInt.zero) continue;
        if (state['is_pause'] == true) continue;
        result.add(_Pool(
          coinA: coinA,
          coinB: coinB,
          liquidity: liquidity,
          sqrtPrice: sqrtPrice,
        ));
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  /// Q64.96 定点平方根价 → raw 比率。
  static double? _rawRatio(BigInt sqrtPrice) {
    // sqrtPrice 是 u128，Q64.96 → 除以 2^64 再平方。
    // double 有 53 位尾数，对 u128 会丢精度，但价格只需要 ~6 位有效数字，
    // 这里的相对误差远小于 0.01%，可以接受。
    final value = sqrtPrice.toDouble() / 18446744073709551616.0;
    if (!value.isFinite || value <= 0) return null;
    final ratio = value * value;
    if (!ratio.isFinite || ratio <= 0) return null;
    return ratio;
  }

  static double _pow10(int exponent) {
    var value = 1.0;
    for (var i = 0; i < exponent.abs(); i++) {
      value *= 10;
    }
    return exponent >= 0 ? value : 1 / value;
  }
}

/// 一个 Cetus 池子。
class _Pool {
  const _Pool({
    required this.coinA,
    required this.coinB,
    required this.liquidity,
    required this.sqrtPrice,
  });

  final String coinA;
  final String coinB;
  final BigInt liquidity;
  final BigInt sqrtPrice;
}

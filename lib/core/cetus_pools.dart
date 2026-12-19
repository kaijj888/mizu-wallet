/// Cetus 池子的链上实时读数。
///
/// ## 为什么不能只靠本地快照
///
/// 钱包里打包的 `assets/onchain/markets.json` 只覆盖 5 个 meme 池 —— 那是
/// 打狗页要用的。但代币详情页面对的是**任意**代币，用户点开 CETUS、USDC
/// 一样想知道「这东西有多深、手续费多少、池子在哪」。
///
/// Cetus 的池子对象类型带完整泛型参数：
///
/// ```text
/// 0x1eab…b2fb::pool::Pool<0x0686…e54b::cetus::CETUS, 0x2::sui::SUI>
/// ```
///
/// 所以可以直接按类型过滤拿到池子对象，里面 `coin_a` / `coin_b` 就是两侧
/// 的实时余额，`fee_rate` 是费率（1e-6 口径），`liquidity` 用来挑主池。
/// 这是一次普通 GraphQL 查询，不需要任何第三方索引服务。
///
/// 注意：这里只读池子状态，**不猜历史成交** —— 成交额和笔数仍然只来自
/// 抓取脚本产出的快照，拿不到就不显示。
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'models.dart';
import 'sui_api.dart';

/// Cetus 主网池子包地址（Cetus 的 CLMM）。
const _cetusPackage = '0x1eabed72c53feb3805120a081dc15963c204dc8d091542592abaf7a35689b2fb';

/// SUI 的完整类型（GraphQL 的类型过滤要求 64 位地址写法）。
const _suiType = '0x0000000000000000000000000000000000000000000000000000000000000002::sui::SUI';

class CetusPoolInfo {
  const CetusPoolInfo({
    required this.poolId,
    required this.coinType,
    required this.reserveSui,
    required this.reserveToken,
    required this.feeRate,
    required this.liquidity,
    this.tickSpacing,
  });

  final String poolId;
  final String coinType;

  /// SUI 侧储备（人类可读单位）。
  final double reserveSui;

  /// 代币侧储备（人类可读单位）。
  final double reserveToken;

  /// 费率，0–1 的小数（0.0025 = 0.25%）。
  final double feeRate;

  /// 池子当前活跃流动性，用来在多个池子里挑主池。
  final BigInt liquidity;

  final int? tickSpacing;

  int get feeBps => (feeRate * 10000).round();

  bool get isEmpty => reserveSui <= 0 || reserveToken <= 0;
}

abstract final class CetusPools {
  static final Map<String, (DateTime, List<CetusPoolInfo>)> _cache = {};
  static const _ttl = Duration(minutes: 5);

  /// 某个代币在 Cetus 上的**全部** SUI 交易对池子，按活跃流动性从大到小。
  ///
  /// 为什么不能只要「最好的那一个」：同一个币在 Cetus 上常有多个费率档池子
  /// （0.05% / 0.25% / 1%），甚至同费率还有历史遗留的重复池。只报最大那个，
  /// 用户会以为「这币就 5k 深度」——实际可能另一个池子还有几十万。
  /// 总额和明细都要能摊开看。
  ///
  /// 注意口径：**只统计 Cetus 的 SUI 交易对**。Bluefin / Turbos / 其他
  /// 计价货币（USDC 对）不在这里，页面上必须写清楚，不能冒充「全链深度」。
  static Future<List<CetusPoolInfo>> allFor(
    String coinType, {
    String network = 'mainnet',
    int? decimals,
    bool forceRefresh = false,
  }) async {
    final token = normalizeCoinType(coinType);
    // SUI 自己不需要找池子。
    if (token.endsWith('::sui::SUI')) return const [];
    if (!forceRefresh) {
      final hit = _cache[token];
      if (hit != null && DateTime.now().difference(hit.$1) < _ttl) return hit.$2;
    }
    try {
      final data = await SuiApi.instance.rawQuery(
        r'''
        query CetusPools($a: String!, $b: String!) {
          a: objects(first: 50, filter: { type: $a }) {
            nodes { address asMoveObject { contents { type { repr } json } } }
          }
          b: objects(first: 50, filter: { type: $b }) {
            nodes { address asMoveObject { contents { type { repr } json } } }
          }
        }
        ''',
        {
          'a': '$_cetusPackage::pool::Pool<$token, $_suiType>',
          'b': '$_cetusPackage::pool::Pool<$_suiType, $token>',
        },
        network: network,
        timeout: const Duration(seconds: 14),
      );

      final list = _parse(data, token, decimals ?? coinDecimals(token));
      _cache[token] = (DateTime.now(), list);
      return list;
    } catch (_) {
      return const [];
    }
  }

  /// 主池 = 活跃流动性最大的那个；下单默认走它。
  static Future<CetusPoolInfo?> bestFor(
    String coinType, {
    String network = 'mainnet',
    int? decimals,
    bool forceRefresh = false,
  }) async {
    final list = await allFor(coinType, network: network, decimals: decimals, forceRefresh: forceRefresh);
    // 下单池按**活跃流动性**挑，不是按储备：两个池子储备一样时，tick 附近
    // 的流动性才是滑点大小的决定因素。
    CetusPoolInfo? best;
    for (final pool in list) {
      if (pool.isEmpty) continue;
      if (best == null || pool.liquidity > best.liquidity) best = pool;
    }
    return best;
  }

  /// 从 GraphQL 结果里解析出池子，按 `liquidity` 降序。
  ///
  /// 空池子（某一侧储备为 0，或 liquidity 为 0）排在最后：它们不能成交，
  /// 但「有这个池子」本身是信息，只有全是空池时才退化成它们。
  static List<CetusPoolInfo> _parse(Map<String, dynamic> data, String token, int decimals) {
    final out = <CetusPoolInfo>[];
    for (final key in const ['a', 'b']) {
      // 别名的连接直接挂在 `data.a` 上（不是 data.a.objects）——
      // 这条是拿真实节点核对出来的，mock 结构写错过一次。
      final nodes = (data[key] as Map?)?['nodes'] as List?;
      if (nodes == null) continue;
      for (final raw in nodes) {
        final node = (raw as Map).cast<String, dynamic>();
        final contents = ((node['asMoveObject'] as Map?)?['contents'] as Map?)?.cast<String, dynamic>();
        if (contents == null) continue;
        final repr = ((contents['type'] as Map?)?['repr'] as String?) ?? '';
        final json = (contents['json'] as Map?)?.cast<String, dynamic>();
        final id = node['address'] as String?;
        if (json == null || id == null) continue;

        // 泛型顺序决定 coin_a / coin_b 哪边是 SUI。不能靠「谁是 a」硬猜：
        // Pool<SUI, X> 和 Pool<X, SUI> 都存在。
        final args = _genericArgs(repr);
        if (args.length != 2) continue;
        final suiIsA = _isSui(args[0]);
        final suiIsB = _isSui(args[1]);
        if (suiIsA == suiIsB) continue; // 两个都是 SUI 或都不是，跳过

        final a = double.tryParse('${json['coin_a'] ?? ''}') ?? 0;
        final b = double.tryParse('${json['coin_b'] ?? ''}') ?? 0;
        final suiRaw = suiIsA ? a : b;
        final tokenRaw = suiIsA ? b : a;
        final feeRate = (double.tryParse('${json['fee_rate'] ?? ''}') ?? 0) / 1e6;
        final liquidity = BigInt.tryParse('${json['liquidity'] ?? ''}') ?? BigInt.zero;

        final pool = CetusPoolInfo(
          poolId: id,
          coinType: token,
          reserveSui: suiRaw / math.pow(10, 9),
          reserveToken: tokenRaw / math.pow(10, decimals),
          feeRate: feeRate,
          liquidity: liquidity,
          tickSpacing: (json['tick_spacing'] as num?)?.toInt(),
        );
        out.add(pool);
      }
    }
    if (out.isEmpty) return const [];
    // 排序用**储备**而不是 `liquidity`：列表是给人看的，用户读到的是
    // 「5763 SUI」，那就得按这个数从大到小。`liquidity` 只决定「下单走哪个池子」。
    // 实测过 CETUS 的 13 个池子：按 liquidity 排会出现「10 SUI 的池子」
    // 压在「33 SUI 的池子」上面，看着就是错的。
    out.sort((x, y) => y.reserveSui.compareTo(x.reserveSui));
    final alive = out.where((p) => !p.isEmpty).toList();
    if (alive.isEmpty) return out;
    return [...alive, ...out.where((p) => p.isEmpty)];
  }

  /// 从 `Pool<A, B>` 里抠出泛型参数。类型里可能嵌套泛型（例如
  /// `Balance<X>`），所以按尖括号深度切，不按逗号硬分。
  static List<String> _genericArgs(String repr) {
    final open = repr.indexOf('<');
    if (open < 0 || !repr.endsWith('>')) return const [];
    final inner = repr.substring(open + 1, repr.length - 1);
    final parts = <String>[];
    var depth = 0;
    final buffer = StringBuffer();
    for (var i = 0; i < inner.length; i++) {
      final ch = inner[i];
      if (ch == '<') depth++;
      if (ch == '>') depth--;
      if (ch == ',' && depth == 0) {
        parts.add(buffer.toString().trim());
        buffer.clear();
        continue;
      }
      buffer.write(ch);
    }
    if (buffer.isNotEmpty) parts.add(buffer.toString().trim());
    return parts;
  }

  static bool _isSui(String type) => type.endsWith('::sui::SUI');

  static void clearCache() => _cache.clear();

  /// 暴露给测试：泛型解析是这块最容易出错的地方（嵌套 `Balance<T>`）。
  @visibleForTesting
  static List<String> testGenericArgs(String repr) => _genericArgs(repr);
}

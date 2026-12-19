import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../l10n/app_localizations.dart';

/// 兑换提供方的真实报价。
///
/// 之前的实现只有三个「提供方」，其中两个是把 Cetus 的报价乘上
/// 1.0015 / 0.9985 造出来的 —— 数字是假的，用户点进去还是跳到别人的网页，
/// 所以「很多都是不可用」。
///
/// 现在每个提供方都对应一个**实测可用**的真实接口：
///   - Cetus 聚合：不限 DEX，让聚合器自己路由；
///   - Aftermath / FlowX：指定 `providers` 走单池路由；
///   - DeepBook：订单簿索引器的真实成交价（标注为参考价）。
///
/// 拿不到就标记为不可用并说明原因，不给用户「点了才发现不行」的假选项。

/// 一个提供方的报价快照。
class VenueQuote {
  const VenueQuote({
    required this.id,
    required this.name,
    required this.kindKey,
    this.amountOut,
    this.priceImpact,
    this.hops = const [],
    this.feeSui,
    this.available = false,
    this.noteKey,
    this.noteArgs = const {},
    this.noteText = '',
    this.slippagePercent,
  });

  final String id;
  final String name;

  /// 提供方类型的 i18n key（`swap.venue.kind.*`）：聚合器 / DEX / 订单簿。
  final String kindKey;

  /// 输出数量（已按目标代币精度换算）。
  final double? amountOut;

  /// 相对现货价的滑点百分比（正数表示比现货差）。
  final double? priceImpact;

  /// 交易路径上的 DEX。
  final List<String> hops;

  /// 预估网络费（SUI）。
  final double? feeSui;

  /// 是否可用。
  final bool available;

  /// 说明文字的 i18n key（`swap.quote.*`）。为空时用 [noteText]。
  final String? noteKey;

  /// 说明文字里的占位符参数。
  final Map<String, String> noteArgs;

  /// 来自远端接口的原始文字（无法本地化时直接展示）。
  final String noteText;

  /// 该提供方返回的动态滑点建议。
  final double? slippagePercent;

  /// 提供方类型（按当前语言渲染）。
  String get kind => AppLocalizations.tOf(kindKey);

  /// 说明文字（按当前语言渲染）。
  String get note {
    final key = noteKey;
    if (key == null || key.isEmpty) return noteText;
    return AppLocalizations.tOf(key, noteArgs);
  }
}

/// 报价聚合服务。
class SwapQuoteService {
  SwapQuoteService._();
  static final instance = SwapQuoteService._();

  /// 测试注入点：替换成 MockClient 就能离线验证解析逻辑。
  // ignore: avoid_setters_without_getters
  set clientForTest(http.Client? client) => _client = client ?? http.Client();

  http.Client _client = http.Client();

  static const _cetusRouter = 'https://api-sui.cetus.zone/router_v2/find_routes';
  static const _deepBookTicker = 'https://deepbook-indexer.mainnet.mystenlabs.com/ticker';

  /// 报价缓存：同样的币对与金额，30 秒内不重复打网络。
  final Map<String, _CacheEntry> _cache = {};

  /// 拿一批提供方报价（并发）。
  Future<List<VenueQuote>> fetch({
    required String fromType,
    required String toType,
    required String amountRaw,
    required int toDecimals,
    required int fromDecimals,
    required double? spotRate,
    bool force = false,
  }) async {
    final key = '$fromType|$toType|$amountRaw';
    final cached = _cache[key];
    if (!force && cached != null && DateTime.now().difference(cached.at) < const Duration(seconds: 30)) {
      return cached.quotes;
    }

    final amountIn = double.tryParse(amountRaw) ?? 0;
    final results = await Future.wait([
      _cetusQuote(fromType, toType, amountRaw, toDecimals,
          providers: null, id: 'cetus', name: 'Cetus', kindKey: 'swap.venue.kind.aggregator'),
      _cetusQuote(fromType, toType, amountRaw, toDecimals,
          providers: 'AFTERMATH', id: 'aftermath', name: 'Aftermath', kindKey: 'swap.venue.kind.dex'),
      _cetusQuote(fromType, toType, amountRaw, toDecimals,
          providers: 'FLOWX', id: 'flowx', name: 'FlowX', kindKey: 'swap.venue.kind.dex'),
      _deepBookQuote(fromType, toType, amountIn, toDecimals, fromDecimals: fromDecimals, spotRate: spotRate),
    ]);

    final quotes = results.cast<VenueQuote>();
    // 输出量大的排前面；不可用的沉底。
    quotes.sort((a, b) {
      if (a.available != b.available) return a.available ? -1 : 1;
      return (b.amountOut ?? 0).compareTo(a.amountOut ?? 0);
    });
    _cache[key] = _CacheEntry(DateTime.now(), quotes);
    return quotes;
  }

  /// Cetus 路由接口。`providers` 为空表示让聚合器自己选最优路径。
  Future<VenueQuote> _cetusQuote(
    String fromType,
    String toType,
    String amountRaw,
    int toDecimals, {
    required String? providers,
    required String id,
    required String name,
    required String kindKey,
  }) async {
    final uri = Uri.parse(
      '$_cetusRouter'
      '?from=${Uri.encodeComponent(fromType)}'
      '&target=${Uri.encodeComponent(toType)}'
      '&amount=$amountRaw'
      '&byAmountIn=true'
      '&depth=3'
      '${providers == null ? '' : '&providers=$providers'}',
    );
    try {
      final response = await _client.get(uri).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        return VenueQuote(
          id: id,
          name: name,
          kindKey: kindKey,
          noteKey: 'swap.quote.httpStatus',
          noteArgs: {'code': '${response.statusCode}'},
        );
      }
      final body = jsonDecode(response.body);
      if (body is! Map) {
        return VenueQuote(id: id, name: name, kindKey: kindKey, noteKey: 'swap.quote.badFormat');
      }
      if (body['code'] != 200) {
        final message = (body['msg'] ?? '').toString();
        return VenueQuote(
          id: id,
          name: name,
          kindKey: kindKey,
          noteKey: message.isEmpty ? 'swap.quote.noLiquidity' : null,
          noteText: message.isEmpty ? '' : _shorten(message),
        );
      }
      final data = body['data'];
      if (data is! Map) {
        return VenueQuote(id: id, name: name, kindKey: kindKey, noteKey: 'swap.quote.noLiquidity');
      }
      // ⚠️ `amount_out` 真实接口返回的是**字符串**（例如 "990000"），
      // 直接 `as num?` 会抛 TypeError，被下面的 catch 吞掉 →
      // **所有提供方报价永远解析失败**，界面只能显示
      // 「当前数量暂无可用路由，请调整数量」。
      // 这里必须像 deviation_ratio 一样做字符串兜底。
      final rawOutValue = data['amount_out'];
      final rawOut = rawOutValue is num
          ? rawOutValue.toDouble()
          : double.tryParse('${rawOutValue ?? ''}');
      if (rawOut == null || rawOut <= 0) {
        return VenueQuote(id: id, name: name, kindKey: kindKey, noteKey: 'swap.quote.noPairLiquidity');
      }
      final hops = <String>[];
      final routes = data['routes'];
      if (routes is List && routes.isNotEmpty) {
        final path = (routes.first as Map)['path'];
        if (path is List) {
          for (final hop in path) {
            if (hop is! Map) continue;
            final provider = hop['provider'] ?? hop['id'];
            if (provider is String && provider.isNotEmpty) hops.add(provider.toUpperCase());
          }
        }
      }
      // 注意：真实接口返回的是字符串（"-0.00402982"），直接 as num? 会抛类型错误。
      final rawDeviation = data['deviation_ratio'];
      final deviation = rawDeviation is num
          ? rawDeviation.toDouble()
          : double.tryParse('${rawDeviation ?? ''}');
      // 建议滑点不低于 0.5%：真实 deviation 可能只有万分之几，
      // 照搬过去会让自动模式几乎不接受任何价格波动。
      // deviation_ratio 是「实际成交价相对报价的偏离」：
      // 正数表示比预期差、负数表示比预期好。主网实测常是负数（例如 -0.0040），
      // 直接当滑点用会得到 0，所以取绝对值再换算成百分比。
      final slippage = deviation == null || deviation == 0
          ? null
          : (deviation.abs() <= 1 ? deviation.abs() * 100 : deviation.abs()).clamp(0.5, 50.0).toDouble();
      // gas 是 units，参考单价 1000 MIST/unit（与主网常态接近），换算成 SUI。
      // ⚠️ 同样是字符串，必须兜底。
      final rawGas = data['gas'];
      final gasUnits = (rawGas is num ? rawGas.toDouble() : double.tryParse('${rawGas ?? ''}'));
      final fee = gasUnits == null ? null : gasUnits * 1000 / 1e9;
      return VenueQuote(
        id: id,
        name: name,
        kindKey: kindKey,
        amountOut: rawOut / _pow10(toDecimals),
        hops: hops.isEmpty ? const ['ROUTER'] : hops.take(3).toList(),
        feeSui: fee,
        available: true,
        slippagePercent: slippage,
        noteKey: hops.isEmpty ? 'swap.quote.aggregatedRoute' : 'swap.quote.route',
        noteArgs: hops.isEmpty ? const {} : {'path': hops.take(3).join(' → ')},
      );
    } catch (error) {
      return VenueQuote(id: id, name: name, kindKey: kindKey, noteText: _shorten(error.toString()));
    }
  }

  /// DeepBook 订单簿：用索引器的真实成交价估算输出。
  ///
  /// 订单簿没有「路由」，价格随深度变化，所以这里明确标注成「参考价」。
  Future<VenueQuote> _deepBookQuote(
    String fromType,
    String toType,
    double amountRaw,
    int toDecimals, {
    required int fromDecimals,
    required double? spotRate,
  }) async {
    const id = 'deepbook';
    const name = 'DeepBook';
    const kindKey = 'swap.venue.kind.orderbook';
    final pair = _deepBookPair(fromType, toType);
    if (pair == null) {
      return const VenueQuote(
        id: id,
        name: name,
        kindKey: kindKey,
        noteKey: 'swap.quote.noPair',
      );
    }
    try {
      final response = await _client.get(Uri.parse(_deepBookTicker)).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        return const VenueQuote(id: id, name: name, kindKey: kindKey, noteKey: 'swap.quote.indexerUnavailable');
      }
      final body = jsonDecode(response.body);
      if (body is! Map) return const VenueQuote(id: id, name: name, kindKey: kindKey, noteKey: 'swap.quote.badFormat');
      final entry = body[pair];
      if (entry is! Map) return const VenueQuote(id: id, name: name, kindKey: kindKey, noteKey: 'swap.quote.noPair');
      // ⚠️ DeepBook 索引器的价格也是**字符串**（例如 "3.42"），
      // `as num?` 会抛 TypeError 被 catch 吞掉 → 报价永远不可用。
      final rawPrice = entry['last_price'];
      final price = (rawPrice is num ? rawPrice.toDouble() : double.tryParse('${rawPrice ?? ''}')) ?? 0;
      if (price <= 0) {
        return const VenueQuote(id: id, name: name, kindKey: kindKey, noteKey: 'swap.quote.noTradePrice');
      }
      // 手续费 0.2%（DeepBook 挂单费率）。
      // 关键：入参是链上最小单位，必须先按源代币精度换算成人类单位，
      // 否则会算出大 1e9 倍的荒谬输出量。
      final amountIn = amountRaw / _pow10(fromDecimals);
      final out = amountIn * price * 0.998;
      return VenueQuote(
        id: id,
        name: name,
        kindKey: kindKey,
        amountOut: out,
        hops: const ['DEEPBOOK'],
        feeSui: 0.002,
        available: true,
        noteKey: 'swap.quote.orderBookRef',
      );
    } catch (error) {
      return VenueQuote(id: id, name: name, kindKey: kindKey, noteText: _shorten(error.toString()));
    }
  }

  /// 把币种类型映射成 DeepBook 的交易对 key。
  static String? _deepBookPair(String fromType, String toType) {
    const sui = '0x2::sui::SUI';
    const usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';
    const suiUsde = '0x375f70cf2ae4c00bf37117d0c85a2c71545e6ee05c4a5c7d282cd66a4504b068::sui_usde::SUI_USDE';

    const pairs = <String, String>{
      '$sui|$usdc': 'SUI_USDC',
      '$usdc|$sui': 'SUI_USDC',
      '$sui|$suiUsde': 'SUI_SUIUSDE',
      '$suiUsde|$sui': 'SUI_SUIUSDE',
      '$usdc|$suiUsde': 'USDSUI_USDC',
      '$suiUsde|$usdc': 'USDSUI_USDC',
    };
    final direct = pairs['$fromType|$toType'];
    if (direct != null) return direct;
    // 只认识 SUIUSDE 的 USDSUI 变体做特判（不同主网的 type 不一致）。
    if (fromType.contains('usdsui') && toType.contains('usdc')) return 'USDSUI_USDC';
    if (fromType.contains('usdc') && toType.contains('usdsui')) return 'USDSUI_USDC';
    return null;
  }

  static double _pow10(int decimals) {
    var value = 1.0;
    for (var i = 0; i < decimals; i++) {
      value *= 10;
    }
    return value;
  }

  static String _shorten(String message) {
    final text = message.replaceAll(RegExp(r'^Exception:\s*'), '').split('\n').first.trim();
    if (text.length <= 28) return text;
    return '${text.substring(0, 28)}…';
  }
}

class _CacheEntry {
  const _CacheEntry(this.at, this.quotes);
  final DateTime at;
  final List<VenueQuote> quotes;
}

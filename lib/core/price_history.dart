import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../l10n/app_localizations.dart';
import 'models.dart';
import 'price_service.dart';

/// 一个币种在「能不能拿到 K 线」这件事上的类别。
enum MarketKind {
  /// 交易所有 USDT 交易对，正常拉 K 线。
  spot,

  /// 稳定币，价格锚定 1 美元。
  stable,

  /// 已知没有任何交易所交易对。
  none,
}

/// 图表时间区间。
enum ChartRange {
  h1('chart.range.h1', Duration(hours: 1), '1m', 60, 1),
  d1('chart.range.d1', Duration(days: 1), '15m', 96, 1),
  w1('chart.range.w1', Duration(days: 7), '1h', 168, 7),
  m1('chart.range.m1', Duration(days: 30), '4h', 180, 30),
  y1('chart.range.y1', Duration(days: 365), '1d', 365, 365);

  const ChartRange(this.labelKey, this.span, this.binanceInterval, this.limit, this.coingeckoDays);

  /// 区间名称的 i18n key（`chart.range.*`）。
  final String labelKey;
  final Duration span;

  /// Binance K 线粒度。
  final String binanceInterval;

  /// 取多少根 K 线（保证覆盖整个区间）。
  final int limit;

  /// 没有交易所交易对时回退 CoinGecko 用。
  final int coingeckoDays;

  /// 区间名称（按当前语言渲染）。
  String get label => AppLocalizations.tOf(labelKey);
}

class PricePoint {
  const PricePoint(this.time, this.value, {this.volume = 0});
  final DateTime time;
  final double value;
  final double volume;
}

class PriceSeries {
  const PriceSeries({required this.points, required this.range, required this.source});
  final List<PricePoint> points;
  final ChartRange range;
  final String source;

  bool get isEmpty => points.length < 2;

  double get first => points.first.value;
  double get last => points.last.value;

  /// 区间涨跌幅（%）。以区间首个点为基准，和主流行情软件一致。
  double get changePercent {
    if (points.length < 2 || first <= 0) return 0;
    return (last - first) / first * 100;
  }

  double get high => points.map((p) => p.value).reduce(math.max);
  double get low => points.map((p) => p.value).reduce(math.min);
}

/// 价格历史：交易所 K 线优先，CoinGecko 兜底，稳定币按锚定价兜底。
///
/// 为什么不只用 CoinGecko：国内基本不可达，且免费额度经常 429，
/// 详情页打开就是一片空白。Binance 的 `data-api.binance.vision`
/// 与 Gate 的现货 K 线都不需要 key，覆盖 SUI 及主流币，速度也快得多。
abstract final class PriceHistory {
  static final Map<String, _CacheEntry> _cache = {};
  static const _ttl = Duration(seconds: 45);

  /// 币种的行情类别 —— 决定「拿不到 K 线」时该说什么。
  ///
  /// 旧实现全归成一句「暂无 K 线数据」，用户以为钱包坏了。
  /// 实际有三种完全不同的情况：
  /// - 有交易对，只是这次网络失败 → 可以重试；
  /// - 稳定币，设计上就锚定 1 美元 → 本来就不该有剧烈波动；
  /// - 长尾币，任何交易所都没有 USDT 对 → 重试一万次也没用。
  static MarketKind marketKind(String symbol) {
    final base = _baseSymbol(symbol);
    if (_stableBases.contains(base)) return MarketKind.stable;
    if (_noMarketBases.contains(base)) return MarketKind.none;
    return MarketKind.spot;
  }

  /// 稳定币：与美元 1:1 锚定，没有 USDT 交易对是正常的。
  static const _stableBases = {
    'USDC', 'USDT', 'AUSD', 'USDSUI', 'SUIUSDE', 'USDE', 'DAI', 'FDUSD', 'USDY',
  };

  /// 目前所有已接入的交易所都没有 USDT 对的长尾币。
  ///
  /// 这不是白名单，只是「已知无对」——列在这里的币不要再发
  /// `SENDUSDT` 这种注定 400 的请求，直接如实告诉用户。
  static const _noMarketBases = {'SEND', 'TYPUS', 'GY', 'CETUS.E'};

  static String _key(String symbol, ChartRange range) => '${symbol.toUpperCase()}|${range.name}';


  /// 同步读缓存（切区间时先画旧数据，避免闪白）。
  static PriceSeries? cached(String symbol, ChartRange range) {
    final entry = _cache[_key(symbol, range)];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.time) > const Duration(minutes: 10)) return null;
    return entry.series;
  }

  static Future<PriceSeries?> fetch({
    required String symbol,
    String? coingeckoId,
    required ChartRange range,
    bool force = false,
  }) async {
    final key = _key(symbol, range);
    final hit = _cache[key];
    if (!force && hit != null && DateTime.now().difference(hit.time) < _ttl) {
      return hit.series;
    }

    final base = _baseSymbol(symbol);
    // 已知无交易对：不要再发三次注定失败的请求，白白让用户等 20 秒。
    if (_noMarketBases.contains(base)) return hit?.series;
    final attempts = <Future<PriceSeries?> Function()>[
      () => _binance(base, range),
      () => _gate(base, range),
      // USDT 没有 `USDTUSDT` 这个自指交易对，但 `USDCUSDT` 一直在。
      // 取倒数就是 USDT 的美元价，波动和真实行情一致。
      if (base == 'USDT') () => _binanceInverse('USDC', range),
      if (base == 'USDT') () => _gateInverse('USDC', range),
      if (coingeckoId != null && coingeckoId.isNotEmpty) () => _coingecko(coingeckoId, range),
    ];

    for (final attempt in attempts) {
      try {
        final series = await attempt();
        if (series != null && !series.isEmpty) {
          _cache[key] = _CacheEntry(series, DateTime.now());
          return series;
        }
      } catch (_) {
        // 换下一个源。全部失败返回 null，由 UI 显示占位，不抛到页面。
      }
    }

    // 稳定币兜底：所有源都拿不到时，按锚定汇率画一条平线。
    //
    // 这不是编数据 —— 稳定币的产品定义就是 1:1 锚定美元，
    // 画一条 1.00 的线比「暂无 K 线数据」更接近事实。
    // 序列的 source 会明确写成「锚定 $1」，不会冒充交易所行情。
    if (_stableBases.contains(base)) {
      final anchor = await _stableAnchor(base, range);
      if (anchor != null) {
        _cache[key] = _CacheEntry(anchor, DateTime.now());
        return anchor;
      }
    }

    // 全挂：返回上一次的旧曲线，总比空白强。
    return hit?.series;
  }

  /// 锚定序列：以当前报价（拿不到就是 1.0）为中心，画一条平线。
  static Future<PriceSeries?> _stableAnchor(String base, ChartRange range) async {
    double value = 1.0;
    try {
      final quotes = await PriceService.fetchAll();
      for (final entry in quotes.entries) {
        final symbol = TokenRegistry.metaOf(entry.key)?.symbol;
        if (symbol == null) continue;
        if (_baseSymbol(symbol) == base && entry.value.usd > 0) {
          value = entry.value.usd;
          break;
        }
      }
    } catch (_) {
      // 报价也拿不到就用 1.0：稳定币锚定价本身就是 1。
    }
    if (!value.isFinite || value <= 0) value = 1.0;

    final now = DateTime.now();
    // 用和真实 K 线相同的粒度和点数，图表渲染路径完全一致。
    final stepMs = range.span.inMilliseconds ~/ (range.limit - 1).clamp(1, 1 << 30);
    final points = List<PricePoint>.generate(
      range.limit,
      (i) => PricePoint(
        now.subtract(Duration(milliseconds: stepMs * (range.limit - 1 - i))),
        value,
      ),
    );
    return PriceSeries(points: points, range: range, source: '锚定 \$1');
  }

  /// 交易对里的基础币种：`SUI` / `WAL`；稳定币和包装币做一次归一。
  ///
  /// 三件旧实现没做的事（每一条都会让整页 K 线空掉）：
  /// 1. **剥掉跨链后缀**：注册表把 Wormhole 版叫 `USDC.e`，直接拼成
  ///    `USDC.EUSDT` 会被交易所判为非法交易对；
  /// 2. **封装币按标的归口**：`xBTC` / `hBTC` 都是 1:1 锚定 BTC 的封装资产，
  ///    交易所只有 `WBTCUSDT` / `BTCUSDT`；
  /// 3. **去掉空格与连字符**：自定义代币的 symbol 常常带这些。
  static String _baseSymbol(String symbol) {
    var upper = symbol.toUpperCase().trim();
    // `USDC.e` / `USDT.e` → `USDC` / `USDT`
    upper = upper.split('.').first;
    upper = upper.replaceAll(RegExp(r'[^A-Z0-9]'), '');

    const alias = {
      'WSUI': 'SUI',
      'SUIUSDT': 'SUI',
      'STSUI': 'SUI',
      'HASUI': 'SUI',
      // 封装 BTC：1:1 锚定，用 WBTC 的行情是唯一诚实的近似。
      'XBTC': 'WBTC',
      'HBTC': 'WBTC',
      'TBTC': 'WBTC',
      // Sui 上的原生 USDe 与以太坊 USDe 同一资产，Binance 有 USDEUSDT。
      'SUIUSDE': 'USDE',
    };
    return alias[upper] ?? upper;
  }

  /// 反向交易对：给 `base` 一个「1 base = 多少 USDT」的曲线。
  ///
  /// 只用于 USDT 这种没有自指交易对的计价货币（用 `USDCUSDT` 取倒数）。
  static Future<PriceSeries?> _binanceInverse(String base, ChartRange range) async {
    final forward = await _binance(base, range);
    final inverted = _invert(forward);
    return inverted;
  }

  static Future<PriceSeries?> _gateInverse(String base, ChartRange range) async {
    final forward = await _gate(base, range);
    return _invert(forward);
  }

  static PriceSeries? _invert(PriceSeries? series) {
    if (series == null) return null;
    final points = <PricePoint>[];
    for (final p in series.points) {
      if (p.value <= 0) continue;
      // 成交额按「原计价货币」口径，取倒数后量纲变化很大，这里不再展示，
      // 避免把 USDC 的成交额直接当成 USDT 的。
      points.add(PricePoint(p.time, 1 / p.value));
    }
    if (points.length < 2) return null;
    return PriceSeries(points: points, range: series.range, source: '${series.source} (USDC 倒算)');
  }

  static Future<PriceSeries?> _binance(String base, ChartRange range) async {
    final url =
        'https://data-api.binance.vision/api/v3/klines?symbol=${base}USDT&interval=${range.binanceInterval}&limit=${range.limit}';
    final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 7));
    if (response.statusCode != 200) return null;
    final data = jsonDecode(response.body);
    if (data is! List || data.isEmpty) return null;
    final points = <PricePoint>[];
    for (final row in data) {
      if (row is! List || row.length < 6) continue;
      final openTime = int.tryParse(row[0].toString());
      final close = double.tryParse(row[4].toString());
      final volume = double.tryParse(row[5].toString()) ?? 0;
      if (openTime == null || close == null || close <= 0 || !close.isFinite) continue;
      points.add(PricePoint(DateTime.fromMillisecondsSinceEpoch(openTime), close, volume: volume));
    }
    if (points.length < 2) return null;
    return PriceSeries(points: points, range: range, source: 'Binance');
  }

  /// Gate 现货 K 线：[时间戳(秒), 计价成交量, 收盘, 最高, 最低, 开盘, ...]
  static Future<PriceSeries?> _gate(String base, ChartRange range) async {
    const interval = {
      '1m': '1m',
      '15m': '15m',
      '1h': '1h',
      '4h': '4h',
      '1d': '1d',
    };
    final url =
        'https://api.gateio.ws/api/v4/spot/candlesticks?currency_pair=${base}_USDT&interval=${interval[range.binanceInterval] ?? '1h'}&limit=${range.limit}';
    final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 7));
    if (response.statusCode != 200) return null;
    final data = jsonDecode(response.body);
    if (data is! List || data.isEmpty) return null;
    final points = <PricePoint>[];
    for (final row in data) {
      if (row is! List || row.length < 6) continue;
      final seconds = int.tryParse(row[0].toString());
      final close = double.tryParse(row[2].toString());
      final volume = double.tryParse(row[1].toString()) ?? 0;
      if (seconds == null || close == null || close <= 0 || !close.isFinite) continue;
      points.add(PricePoint(DateTime.fromMillisecondsSinceEpoch(seconds * 1000), close, volume: volume));
    }
    if (points.length < 2) return null;
    points.sort((a, b) => a.time.compareTo(b.time));
    return PriceSeries(points: points, range: range, source: 'Gate');
  }

  static Future<PriceSeries?> _coingecko(String id, ChartRange range) async {
    final days = range.coingeckoDays;
    final url =
        'https://api.coingecko.com/api/v3/coins/$id/market_chart?vs_currency=usd&days=$days&interval=${range == ChartRange.h1 || range == ChartRange.d1 ? 'hourly' : 'daily'}';
    final response = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 7));
    if (response.statusCode != 200) return null;
    final data = jsonDecode(response.body);
    if (data is! Map) return null;
    final prices = (data['prices'] as List?) ?? const [];
    final volumes = (data['total_volumes'] as List?) ?? const [];
    final points = <PricePoint>[];
    for (var i = 0; i < prices.length; i++) {
      final row = prices[i];
      if (row is! List || row.length < 2) continue;
      final ms = (row[0] as num?)?.toInt();
      final value = (row[1] as num?)?.toDouble();
      if (ms == null || value == null || value <= 0 || !value.isFinite) continue;
      var volume = 0.0;
      if (i < volumes.length && volumes[i] is List) {
        volume = ((volumes[i] as List).elementAtOrNull(1) as num?)?.toDouble() ?? 0;
      }
      points.add(PricePoint(DateTime.fromMillisecondsSinceEpoch(ms), value, volume: volume));
    }
    if (points.length < 2) return null;
    return PriceSeries(points: points, range: range, source: 'CoinGecko');
  }

  /// 从整段序列里抽样到最多 [max] 个点，降低绘制开销（365 天不必画 365 个点）。
  static List<PricePoint> downsample(List<PricePoint> points, {int max = 120}) {
    if (points.length <= max) return points;
    final step = points.length / max;
    final result = <PricePoint>[];
    for (var i = 0; i < max; i++) {
      result.add(points[(i * step).floor().clamp(0, points.length - 1)]);
    }
    if (result.last != points.last) result.add(points.last);
    return result;
  }

  /// 供其他模块按 coinType 推测交易所符号。
  static String symbolOf(String coinType) {
    final normalized = normalizeCoinType(coinType);
    if (normalized == suiCoinType) return 'SUI';
    final parts = normalized.split('<').first.split('::');
    if (parts.length >= 2) return parts.last.toUpperCase();
    return normalized.toUpperCase();
  }
}

class _CacheEntry {
  const _CacheEntry(this.series, this.time);
  final PriceSeries series;
  final DateTime time;
}

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../l10n/app_localizations.dart';
import 'models.dart';
import 'onchain_price.dart';

class PriceQuote {
  const PriceQuote({required this.usd, required this.change24h, this.source});
  final double usd;
  final double change24h;
  final String? source;
  static const zero = PriceQuote(usd: 0, change24h: 0);
}

class MarketChart {
  const MarketChart({required this.points});
  final List<double> points; // usd 价格序列，时间升序
}

/// 单个交易对的行情快照（内部使用，不对外暴露）。
class _Ticker {
  const _Ticker({required this.usd, required this.change24h, required this.source});
  final double usd;
  final double change24h;
  final String source;
}

/// 全市场行情表。key 统一为 `BASE|QUOTE`（如 `SUI|USDT`），
/// 这样 Binance 的 `SUIUSDT` 和 Gate 的 `SUI_USDT` 能落到同一张表，
/// 也方便按计价货币反查汇率（BTC/ETH 折算成美元时要用）。
class _TickerBook {
  final Map<String, _Ticker> pairs = {};
  bool get isEmpty => pairs.isEmpty;
  _Ticker? pair(String base, String quote) => pairs['$base|$quote'];
}

/// 多源 USD 价格（批量建表 + 失败保留旧值）：
/// 1) Binance 全量 ticker（data-api.binance.vision，无需 key）
/// 2) Gate.io 全量 ticker（国内可达性好）
/// 3) CoinGecko 仅作补充（国内经常不可达，所以只给很短预算）
/// 4) 稳定币锚定 1.0
///
/// 关键变化：不再逐币请求，而是一次拉整张行情表再本地匹配。
/// 逐币打几十个请求既慢又只能覆盖硬编码的币种，用户自建代币永远没价格；
/// 全量接口一次就能覆盖几千个交易对。
class PriceService {
  static final Map<String, PriceQuote> _cache = {}; // coinType -> quote
  static DateTime? _cacheTime; // 上一次「成功」拉取的时间
  static DateTime? _attemptTime; // 上一次尝试（含失败），失败后的短冷却用

  /// **进行中**的拉取任务（同一时刻只允许一个）。
  ///
  /// 用户反馈：「我下拉刷新的时候，k线跳了3次」——
  /// 根因是首页、交易页、代币页会**同时**调 `fetchAll`，
  /// 三个请求各自去打交易所全量 ticker，谁先回来谁覆盖缓存，
  /// 缓存时间戳被反复刷新，K 线跟着反复重算 → 肉眼可见地「跳」。
  ///
  /// 这里把并发调用**合并成同一个 Future**：后来者直接等前一个的结果，
  /// 不再发第二个请求。这是最省事的去重，且语义完全正确
  /// （同一时刻的行情本来就该是同一份）。
  static Future<Map<String, PriceQuote>>? _inflight;

  /// 已经尝试过但确认「拿不到价」的 coinType。
  ///
  /// 之前用 `_cache.containsKey` 判断"是否有新代币"，
  /// 但**没价格的币永远不在缓存里** → `uncovered` 永远为 true →
  /// 每次 `fetchAll` 都完整重拉一遍全市场 ticker。
  /// 改成记录"已尝试集合"后，没价的币只试一次。
  static final Set<String> _attempted = {};

  static final _TickerBook _tickerCache = _TickerBook();
  static DateTime? _tickerTime;

  static const _stableSymbols = {
    'USDT',
    'USDC',
    'DAI',
    'FDUSD',
    'AUSD',
    'USDY',
    'BUSD',
    'TUSD',
    // Sui 生态稳定币：交易所没有交易对，但产品定义就是 1:1 锚定美元。
    // 不列进来就会一直显示「暂无报价」，用户以为钱包算不出钱。
    // 注意 USDe / suiUSDe 不在此列 —— Binance 有真实 USDEUSDT，
    // 用真实价才能反映它偶发的脱锚。
    'USDSUI',
  };

  /// 交易所里常见、且能折算成 USD 的计价货币。
  static const _knownQuotes = {'USDT', 'USDC', 'USD', 'BTC', 'ETH', 'FDUSD', 'TUSD', 'BUSD'};

  /// 返回 coinType -> 报价，覆盖 TokenRegistry 全部币种（含用户自定义）。
  /// 所有源并行；任一源可达即可出价，失败时沿用上一次成功的缓存。
  /// [extra] 用来补「链上出现但没登记进注册表」的代币（用户直接收到的空投币、
  /// 或还没加进自定义列表的持仓币）。传 `(coinType, symbol)` 即可，价格照查，
  /// 否则这些币在资产列表里永远是「暂无报价」。
  static Future<Map<String, PriceQuote>> fetchAll({
    List<(String, String)> extra = const [],
  }) {
    // 已有请求在跑 → 直接复用，不再发第二个。
    final running = _inflight;
    if (running != null) return running;
    final future = _fetchAllInner(extra: extra);
    _inflight = future;
    return future.whenComplete(() {
      if (identical(_inflight, future)) _inflight = null;
    });
  }

  static Future<Map<String, PriceQuote>> _fetchAllInner({
    List<(String, String)> extra = const [],
  }) async {
    final now = DateTime.now();
    // 有**没试过**的代币时不能直接命中缓存，否则新代币永远没价。
    //
    // ⚠️ 判据是「有没有尝试过」而不是「缓存里有没有」：
    // 一个查不到价格的野币永远不会进 `_cache`，
    // 用 `containsKey` 判断会让 `uncovered` 永远为 true，
    // 于是每次刷新都重拉一遍全市场 ticker（实测就是用户说的「k线跳了3次」）。
    final uncovered = extra.any(
      (item) => !_attempted.contains(normalizeCoinType(item.$1)),
    );
    if (!uncovered && _cache.isNotEmpty && _cacheTime != null && now.difference(_cacheTime!).inSeconds < 60) {
      return Map.of(_cache);
    }
    // 失败后 10 秒内不再重试：多个页面会同时刷新，避免反复打不可达的源。
    if (!uncovered && _cache.isNotEmpty && _attemptTime != null && now.difference(_attemptTime!).inSeconds < 10) {
      return Map.of(_cache);
    }
    _attemptTime = now;

    final entries = TokenRegistry.allEntries.toList();
    if (extra.isNotEmpty) {
      final seen = entries.map((e) => normalizeCoinType(e.$1)).toSet();
      for (final item in extra) {
        final coinType = normalizeCoinType(item.$1);
        if (coinType.isEmpty || item.$2.isEmpty || !seen.add(coinType)) continue;
        entries.add((coinType, TokenMeta(symbol: item.$2.toUpperCase())));
      }
    }

    // 三个源同时启动。CoinGecko 只是补充，后面只给它很短的等待窗口，
    // 不能让它（国内基本超时）拖慢主路径。
    final bookFuture = _loadTickers();
    final cgFuture = _coingeckoBatch(entries);

    final book = await bookFuture;

    final result = <String, PriceQuote>{};
    // 分成两拨处理：
    //
    // **已认证代币**（注册表里 verified=true）：symbol 与地址的绑定可信，
    //   直接用 symbol 匹配交易所行情 —— 快、准、还带 24h 涨跌。
    //
    // **未认证代币**（用户自定义、链上野币）：symbol 可能是冒名的，
    //   用 symbol 匹配会让假币显示真币价格（真实攻击面）。
    //   所以先走**链上 DEX**（按地址查池子，不会串币），
    //   链上没有再用 symbol 兜底，并标注来源提醒用户。
    final trustedEntries = <(String, TokenMeta)>[];
    final untrustedEntries = <(String, TokenMeta)>[];
    for (final entry in entries) {
      final type = normalizeCoinType(entry.$1);
      if (TokenRegistry.metaOf(type)?.verified == true) {
        trustedEntries.add((type, entry.$2));
      } else {
        untrustedEntries.add((type, entry.$2));
      }
    }

    for (final entry in trustedEntries) {
      final quote = _quoteForSymbol(entry.$2.symbol, book);
      if (quote == null) continue;
      result.putIfAbsent(entry.$1, () => quote);
    }

    // 最多多等 800ms 拿 CoinGecko 的 24h 涨跌/缺价补充；超时直接放弃。
    final cg = await cgFuture.timeout(
      const Duration(milliseconds: 800),
      onTimeout: () => const <String, PriceQuote>{},
    );
    for (final entry in cg.entries) {
      final existing = result[entry.key];
      if (existing == null) {
        result[entry.key] = entry.value;
      } else if (existing.usd <= 0 && entry.value.usd > 0) {
        result[entry.key] = entry.value;
      } else if (existing.change24h == 0 && entry.value.change24h != 0) {
        // 交易所偶尔不给涨跌幅；补上，但价格仍以交易所为准。
        result[entry.key] = PriceQuote(
          usd: existing.usd,
          change24h: entry.value.change24h,
          source: existing.source,
        );
      }
    }

    // ── 链上 DEX 价格 ──
    //
    // 用户反馈「很多代币还没有报价，极度严重」。
    //
    // 根因一：Sui 生态绝大多数长尾币**根本没上交易所**，
    // 交易所行情表（Binance / Gate 全量 ticker）结构性地覆盖不到它们。
    // 但这些币在 Cetus 等 DEX 上有流动性，链上池子的 `current_sqrt_price`
    // 就是权威价格源。
    //
    // 根因二：未认证代币的 symbol 可能与主流币撞车，
    // 直接用 symbol 匹配交易所行情会让**假币显示真币价格**。
    // 链上 DEX 是按**代币地址**查池子的，天然不会串币。
    //
    // 所以顺序是：
    // 1) 未认证代币 → 链上 DEX（准确、不会串币）；
    // 2) 已认证代币但交易所没报价 → 也用链上 DEX 补；
    // 3) 链上也没有 → 用 symbol 兜底（标注「按符号匹配」，提醒可能是冒名币）。
    final missing = <String>[];
    for (final entry in untrustedEntries) {
      final quote = result[entry.$1];
      if (quote == null || quote.usd <= 0) missing.add(entry.$1);
    }
    for (final entry in trustedEntries) {
      final quote = result[entry.$1];
      if (quote == null || quote.usd <= 0) missing.add(entry.$1);
    }
    if (missing.isNotEmpty) {
      try {
        final onChainPrices = await OnChainPriceService.fetchMissing(missing).timeout(
          const Duration(seconds: 15),
        );
        for (final entry in onChainPrices.entries) {
          final existing = result[entry.key];
          if (existing != null && existing.usd > 0) continue;
          result[entry.key] = PriceQuote(
            usd: entry.value,
            change24h: existing?.change24h ?? 0,
            source: AppLocalizations.tOf('price.source.onchainDex'),
          );
        }
      } catch (_) {
        // 链上价格拿不到就算了，用户会看到「暂无报价」而不是错误。
      }
    }

    // 链上也没有的未认证代币 → 最后才用 symbol 兜底。
    //
    // ⚠️ 必须明确标注来源：这是「按符号猜的价」，
    // 如果这个代币其实是冒名币，价格是错的。
    for (final entry in untrustedEntries) {
      final quote = result[entry.$1];
      if (quote != null && quote.usd > 0) continue;
      final fallback = _quoteForSymbol(entry.$2.symbol, book);
      if (fallback == null) continue;
      result[entry.$1] = PriceQuote(
        usd: fallback.usd,
        change24h: fallback.change24h,
        source: AppLocalizations.tOf('price.source.bySymbol'),
      );
    }

    // 本次没匹配到的币种沿用上次成功的报价。
    // 行情源全挂时宁可展示旧价，也不要让用户看到「行情不可用」。
    for (final entry in _cache.entries) {
      result.putIfAbsent(entry.key, () => entry.value);
    }

    // 记录「这些币已经查过了」，让下一轮的 `uncovered` 判据成立。
    //
    // ⚠️ 只在**行情源确实可用**时才记：如果这一轮交易所和链上全挂了，
    // 说明是网络问题，不是「这个币没价」，下次还得重试。
    // 否则一旦网络抖动一次，这些币就永远不会再被尝试查价，
    // 用户看到的会是永久性的「暂无报价」。
    //
    // 同理，查到了价当然要记（下次直接用缓存）。
    if (!book.isEmpty || cg.isNotEmpty) {
      for (final entry in entries) {
        _attempted.add(normalizeCoinType(entry.$1));
      }
    }

    // 始终把结果写回缓存（含稳定币锚定和旧值），但只有外部源成功才刷新
    // _cacheTime；失败时仅靠 _attemptTime 做短冷却，之后还能继续重试。
    if (result.isNotEmpty) {
      _cache
        ..clear()
        ..addAll(result);
      if (!book.isEmpty || cg.isNotEmpty) _cacheTime = DateTime.now();
    }
    return Map.of(_cache);
  }

  /// 同步读取上一次成功报价（不触发网络）：转账、确认弹窗这类
  /// 「已经知道币种、只差一个换算」的地方直接用它。
  static PriceQuote? cachedQuote(String coinType) => _cache[normalizeCoinType(coinType)];

  /// 拉取/复用全市场行情表，缓存 60 秒。
  static Future<_TickerBook> _loadTickers() async {
    final now = DateTime.now();
    if (!_tickerCache.isEmpty &&
        _tickerTime != null &&
        now.difference(_tickerTime!).inSeconds < 60) {
      return _tickerCache;
    }

    // 两个全量源并行：任一成功就能覆盖几乎全部币种。
    final books = await Future.wait([_fetchBinanceAll(), _fetchGateAll()]);

    final merged = _TickerBook();
    merged.pairs.addAll(books[1].pairs); // Gate 打底
    merged.pairs.addAll(books[0].pairs); // Binance 优先覆盖

    if (merged.isEmpty) return _tickerCache; // 两个源都挂：继续用旧表，不清空

    _tickerCache.pairs
      ..clear()
      ..addAll(merged.pairs);
    _tickerTime = now;
    return _tickerCache;
  }

  /// Binance 全量 24h ticker。响应约 2MB，所以超时放宽到 10 秒。
  static Future<_TickerBook> _fetchBinanceAll() async {
    final book = _TickerBook();
    try {
      final response = await http
          .get(Uri.parse('https://data-api.binance.vision/api/v3/ticker/24hr'))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return book;
      final data = jsonDecode(response.body);
      if (data is! List) return book;
      for (final item in data) {
        if (item is! Map) continue;
        final symbol = item['symbol']?.toString().toUpperCase() ?? '';
        final quote = _quoteSuffixOf(symbol);
        if (quote == null) continue;
        final base = symbol.substring(0, symbol.length - quote.length);
        if (base.isEmpty) continue;
        final price = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
        if (price <= 0 || !price.isFinite) continue;
        book.pairs['$base|$quote'] = _Ticker(
          usd: price,
          change24h: double.tryParse(item['priceChangePercent']?.toString() ?? '') ?? 0.0,
          source: 'Binance',
        );
      }
    } catch (_) {
      // 国内网络常见超时/连接失败：静默降级到 Gate 或上一次缓存。
    }
    return book;
  }

  /// Gate.io 全量 spot ticker。
  static Future<_TickerBook> _fetchGateAll() async {
    final book = _TickerBook();
    try {
      final response = await http
          .get(Uri.parse('https://api.gateio.ws/api/v4/spot/tickers'))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return book;
      final data = jsonDecode(response.body);
      if (data is! List) return book;
      for (final item in data) {
        if (item is! Map) continue;
        final pair = item['currency_pair']?.toString().toUpperCase() ?? '';
        final index = pair.indexOf('_');
        // 只认 `BASE_QUOTE` 形式；base 里带下划线的杠杆/组合对直接跳过。
        if (index <= 0 || index != pair.lastIndexOf('_')) continue;
        final base = pair.substring(0, index);
        final quote = pair.substring(index + 1);
        if (base.isEmpty || !_knownQuotes.contains(quote)) continue;
        final price = double.tryParse(item['last']?.toString() ?? '') ?? 0.0;
        if (price <= 0 || !price.isFinite) continue;
        book.pairs['$base|$quote'] = _Ticker(
          usd: price,
          change24h: double.tryParse(item['change_percentage']?.toString() ?? '') ?? 0.0,
          source: 'Gate',
        );
      }
    } catch (_) {
      // 同 Binance：失败静默，交给另一个源兜底。
    }
    return book;
  }

  /// CoinGecko 批量报价：只作补充，4 秒超时，失败返回空表。
  static Future<Map<String, PriceQuote>> _coingeckoBatch(List<(String, TokenMeta)> entries) async {
    final result = <String, PriceQuote>{};
    final ids = <String, String>{}; // coingeckoId -> coinType
    for (final entry in entries) {
      final id = entry.$2.coingeckoId;
      if (id == null || id.isEmpty) continue;
      ids.putIfAbsent(id, () => entry.$1);
    }
    if (ids.isEmpty) return result;
    try {
      final uri = Uri.parse(
        'https://api.coingecko.com/api/v3/simple/price?ids=${ids.keys.join(',')}&vs_currencies=usd&include_24hr_change=true',
      );
      final response = await http.get(uri).timeout(const Duration(seconds: 4));
      if (response.statusCode != 200) return result;
      final data = jsonDecode(response.body);
      if (data is! Map) return result;
      for (final entry in ids.entries) {
        final item = data[entry.key];
        if (item is! Map) continue;
        final usd = (item['usd'] as num?)?.toDouble() ?? 0.0;
        if (usd <= 0 || !usd.isFinite) continue;
        result[entry.value] = PriceQuote(
          usd: usd,
          change24h: (item['usd_24h_change'] as num?)?.toDouble() ?? 0.0,
          source: 'CoinGecko',
        );
      }
    } catch (_) {}
    return result;
  }

  /// 任意 symbol 的美元报价：
  /// 1) 稳定币锚定 1.0；
  /// 2) 直接 `SYMBOL|USDT`；
  /// 3) 依次尝试 USD/USDC/BTC/ETH 计价对并按实时汇率折算。
  ///
  /// ⚠️ 调用方必须自己判断可信度：
  /// 未验证代币**不应**直接用 symbol 匹配交易所行情 ——
  /// 一个自称 `DEEP` 的假币会显示真 DEEP 的价格，
  /// 用户按这个价下单就亏了。链上发一个同 symbol 的 Coin 只要几毛钱。
  /// 未验证代币应先走链上 DEX（`OnChainPriceService`），那是按地址查的。
  static PriceQuote? _quoteForSymbol(String rawSymbol, _TickerBook book) {
    final resolved = _resolveSymbol(rawSymbol);
    final quote = _matchSymbol(resolved.symbol, book);
    if (quote == null) return null;
    // 用别的币的行情折算时，来源必须写清楚，不能冒充本币自己的交易对。
    if (resolved.via == null) return quote;
    return PriceQuote(
      usd: quote.usd,
      change24h: quote.change24h,
      source: '${quote.source} · ${resolved.via}',
    );
  }

  /// 展示符号 → 交易所真正在用的符号。
  ///
  /// 三个真实缺口（每一条都会让钱包显示「暂无报价」）：
  /// - Wormhole 版稳定币在注册表里叫 `USDC.e` / `USDT.e`，交易所只认 `USDC` / `USDT`；
  /// - `xBTC` / `hBTC` 是 1:1 锚定 BTC 的封装资产，没有自己的交易对；
  /// - Sui 上的 `suiUSDe` 与以太坊 USDe 同一资产，交易对叫 `USDE`。
  static ({String symbol, String? via}) _resolveSymbol(String rawSymbol) {
    var symbol = rawSymbol.toUpperCase().trim();
    // 跨链后缀：`USDC.e` → `USDC`。
    final dot = symbol.indexOf('.');
    if (dot > 0) symbol = symbol.substring(0, dot);
    symbol = symbol.replaceAll(RegExp(r'[^A-Z0-9]'), '');

    const alias = {
      'XBTC': 'WBTC',
      'HBTC': 'WBTC',
      'TBTC': 'WBTC',
      'SUIUSDE': 'USDE',
      'WSUI': 'SUI',
      'STSUI': 'SUI',
      'HASUI': 'SUI',
    };
    final target = alias[symbol];
    if (target == null) return (symbol: symbol, via: null);
    return (symbol: target, via: '按 $target 折算');
  }

  static PriceQuote? _matchSymbol(String symbol, _TickerBook book) {
    if (symbol.isEmpty) return null;

    // SUI 绝不是稳定币（历史上曾因此把 SUI 显示成 $1）。
    if (symbol != 'SUI' && _stableSymbols.contains(symbol)) {
      return PriceQuote(usd: 1, change24h: 0, source: AppLocalizations.tOf('price.source.pegged'));
    }

    final direct = book.pair(symbol, 'USDT');
    if (direct != null) {
      return PriceQuote(usd: direct.usd, change24h: direct.change24h, source: direct.source);
    }

    // 没有 USDT 对时，用其他计价货币，并按行情表里的汇率折算成美元。
    for (final quoteCurrency in const ['USD', 'USDC', 'BTC', 'ETH']) {
      final ticker = book.pair(symbol, quoteCurrency);
      if (ticker == null) continue;
      final rate = _usdRate(quoteCurrency, book);
      if (rate == null || rate <= 0 || !rate.isFinite) continue;
      final usd = ticker.usd * rate;
      if (usd <= 0 || !usd.isFinite) continue;
      return PriceQuote(usd: usd, change24h: ticker.change24h, source: ticker.source);
    }
    return null;
  }

  /// 计价货币 -> USD 汇率。BTC/ETH 用行情表里现价折算，不写死数字。
  static double? _usdRate(String quote, _TickerBook book) {
    switch (quote) {
      case 'USD':
        return 1.0;
      case 'USDC':
        // USDC 视为 ≈ 1 美元；能拿到 USDC/USDT 时用真实价，避免稳定币轻微脱锚。
        return book.pair('USDC', 'USDT')?.usd ?? 1.0;
      case 'BTC':
        return book.pair('BTC', 'USDT')?.usd ?? book.pair('BTC', 'USDC')?.usd;
      case 'ETH':
        return book.pair('ETH', 'USDT')?.usd ?? book.pair('ETH', 'USDC')?.usd;
      default:
        return null;
    }
  }

  /// 识别 Binance 交易对结尾的计价货币（长后缀优先，避免 FDUSD 被当成 USD）。
  static String? _quoteSuffixOf(String symbol) {
    for (final quote in const ['FDUSD', 'TUSD', 'BUSD', 'USDT', 'USDC', 'USD', 'BTC', 'ETH']) {
      if (symbol.length > quote.length && symbol.endsWith(quote)) return quote;
    }
    return null;
  }

  static String? _typeOfId(String coingeckoId) {
    for (final entry in TokenRegistry.allEntries) {
      if (entry.$2.coingeckoId == coingeckoId) return entry.$1;
    }
    return null;
  }

  /// 价格曲线（CoinGecko market_chart）。失败返回 null 而不抛异常；
  /// CoinGecko 不可达时退化成「昨价 → 当前价」两点平线，走势图不空白。
  static Future<MarketChart?> fetchChart(String coingeckoId, {int days = 7}) async {
    try {
      final uri = Uri.parse(
        'https://api.coingecko.com/api/v3/coins/$coingeckoId/market_chart?vs_currency=usd&days=$days&interval=${days <= 1 ? 'hourly' : 'daily'}',
      );
      final response = await http.get(uri).timeout(const Duration(seconds: 6));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map) {
          final prices = (data['prices'] as List?) ?? const [];
          final points = <double>[];
          for (final point in prices) {
            if (point is! List || point.length < 2) continue;
            final raw = point[1];
            final value = raw is num ? raw.toDouble() : double.tryParse(raw?.toString() ?? '') ?? 0.0;
            if (value > 0 && value.isFinite) points.add(value);
          }
          if (points.length >= 2) return MarketChart(points: points);
        }
      }
    } catch (_) {
      // 超时/不可达：走下面的退化逻辑。
    }

    final coinType = _typeOfId(coingeckoId);
    if (coinType == null) return null;
    if (_cache[coinType] == null) {
      // 详情页可能先于钱包页打开：短暂尝试一次批量行情，最多等 3 秒。
      try {
        await fetchAll().timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    final quote = _cache[coinType];
    if (quote == null || quote.usd <= 0) return null;
    // 用 24h 涨跌反推昨价，构造两个点，保证有曲线可画。
    final ratio = 1 + quote.change24h / 100;
    final previous = ratio > 0 ? quote.usd / ratio : quote.usd;
    return MarketChart(
      points: [previous.isFinite && previous > 0 ? previous : quote.usd, quote.usd],
    );
  }
}

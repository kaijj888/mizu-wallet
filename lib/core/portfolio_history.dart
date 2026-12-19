import 'dart:math' as math;

import '../l10n/app_localizations.dart';
import 'models.dart';
import 'price_history.dart';
import 'sui_api.dart';

/// 用户**总资产历史**。
///
/// ## 为什么需要这个
///
/// 钱包首页那个迷你曲线之前画的是 **SUI 代币的价格走势**——
/// 也就是说，你没做任何交易，曲线也在动；你把 SUI 全换成别的币，曲线照样按 SUI 价格走。
/// 它反映的是「SUI 涨没涨」，不是「我的钱涨没涨」。
///
/// 用户诉求原文：
/// 「总资产右边的 k线，我不知道你是参照 sui 的代币价格呢还是用户的历史总资产价格，
///   难道不能改成用户总资产历史的价格来吗？用户可以选 1天7天30天1年，
///   甚至还可以选择全部」
///
/// ## 怎么算
///
/// 1. 拉用户交易历史（分页取到足够覆盖所选周期）；
/// 2. 每笔交易取它对**本地址**的净变化（转出为负、转入为正）——
///    注意必须按 `owner == 本人地址` 过滤，链上 `balanceChanges`
///    同时包含对手方的余额变化，不过滤会把「我转给他人」算成净流入；
/// 3. 从**当前余额**往前倒推，得到每个时刻每个币种的余额：
///    `余额(t) = 当前余额 − Σ(该时刻之后的净变化)`；
/// 4. 拉各币种对应时间段的价格序列（已有的 `PriceHistory`）；
/// 5. `总资产价值(t) = Σ_币种 余额_币种(t) × 价格_币种(t)`，按时间排序成序列。
///
/// 注意第 3 步用「当前余额倒推」而不是「从 0 累加」：
/// 用户可能在本 App 之前就已经持有资产，从 0 累加会算错基准。
///
/// ## 单位
///
/// 本模块内部**一律 USD 计价**，与 `PriceSeries` / `PriceQuote` 保持一致。
/// 显示层再由 `Money.format` / `Money.price` 按用户所选法币换算，
/// 因此切换计价货币不需要重新拉链上数据。
class PortfolioPoint {
  const PortfolioPoint(this.time, this.value);

  final DateTime time;

  /// 该时刻的总资产价值（USD）。
  final double value;
}

class PortfolioSeries {
  PortfolioSeries({
    required this.points,
    required this.range,
    this.source = 'chain',
  });

  final List<PortfolioPoint> points;
  final PortfolioRange range;

  /// 数据来源说明。
  final String source;

  bool get isEmpty => points.length < 2;
  double get first => points.first.value;
  double get last => points.last.value;

  /// 区间涨跌幅（%）。
  double get changePercent {
    if (points.length < 2 || first <= 0) return 0;
    return (last - first) / first * 100;
  }

  double get high => points.map((p) => p.value).reduce(math.max);
  double get low => points.map((p) => p.value).reduce(math.min);

  /// 判断两条序列是否**实质等价**。
  ///
  /// 用途：刷新后拿到的新序列，如果和旧序列数据一样，
  /// 就**继续用旧的实例** —— 这样 `PriceChart.didUpdateWidget` 里的
  /// `identical(oldWidget.series, widget.series)` 判定为「没变」，
  /// 入场动画不会重播，曲线也就不会「跳」。
  ///
  /// 用户反馈：「我下拉刷新的时候，k线跳了3次」——
  /// 数据其实一模一样，只是被重新算了一遍。
  bool isEquivalentTo(PortfolioSeries other) {
    if (other.range != range) return false;
    if (other.points.length != points.length) return false;
    for (var i = 0; i < points.length; i++) {
      final a = points[i];
      final b = other.points[i];
      // 时间戳差 1 秒以内视为同一时刻。
      if (a.time.difference(b.time).abs() > const Duration(seconds: 1)) {
        return false;
      }
      // 数值差小于总资产的 0.05% 视为没变。
      final scale = a.value.abs() > 1 ? a.value.abs() : 1.0;
      if ((a.value - b.value).abs() > scale * 0.0005) return false;
    }
    return true;
  }

  /// 转成通用的 `PriceSeries`，直接复用现成的图表绘制逻辑
  /// （`PriceChart` / `MiniSparkline`），不用再写一套画线算法。
  ///
  /// ⚠️ **结果必须缓存**。
  ///
  /// `PriceChart.didUpdateWidget` 用 `identical(oldWidget.series, widget.series)`
  /// 判断「序列是否换了」，换了就 `_reveal.forward(from: 0)` **重播入场动画**。
  /// 如果每次 build 都新建一个 `PriceSeries`，那么任何一次 `setState`
  /// （价格更新、loading 状态切换、滚动）都会让曲线**从零重画一遍**——
  /// 这正是用户看到的「K 线在切换页面的时候老是跳几下」。
  ///
  /// 所以这里做懒加载缓存：同一个 `PortfolioSeries` 永远返回同一个对象。
  PriceSeries? _cachedPriceSeries;

  PriceSeries toPriceSeries() {
    final cached = _cachedPriceSeries;
    if (cached != null) return cached;
    final series = PriceSeries(
      points: [
        for (final p in points) PricePoint(p.time, p.value),
      ],
      range: range.priceRange,
      source: source,
    );
    _cachedPriceSeries = series;
    return series;
  }
}

/// 资产历史周期。
///
/// 比 `ChartRange` 多一个「全部」—— 用户明确要求「甚至还可以选择全部」。
enum PortfolioRange {
  d1('chart.range.d1', Duration(days: 1), 96),
  w1('chart.range.w1', Duration(days: 7), 168),
  m1('chart.range.m1', Duration(days: 30), 180),
  y1('chart.range.y1', Duration(days: 365), 365),
  all('chart.range.all', Duration(days: 365 * 5), 720);

  const PortfolioRange(this.labelKey, this.span, this.points);

  final String labelKey;
  final Duration span;

  /// 目标采样点数。
  final int points;

  /// 标签（按当前语言渲染）。
  String get label => AppLocalizations.tOf(labelKey);

  /// 对应的价格历史区间（用于拉价格序列）。
  ChartRange get priceRange => switch (this) {
        PortfolioRange.d1 => ChartRange.d1,
        PortfolioRange.w1 => ChartRange.w1,
        PortfolioRange.m1 => ChartRange.m1,
        PortfolioRange.y1 => ChartRange.y1,
        PortfolioRange.all => ChartRange.y1,
      };

  /// 翻多少页交易历史（每页 50 笔）。
  ///
  /// 「全部」需要尽量往回翻，但 GraphQL 有查询频次上限，
  /// 翻太多页既慢又容易被限流，这里封顶 15 页（750 笔）。
  int get maxPages => this == PortfolioRange.all ? 15 : 10;
}

/// 单个币种的历史余额时间线。
///
/// 从**当前余额**往前倒推每个时刻的余额：
/// `余额(t) = 当前余额 − Σ(变更时刻 > t 的净变化)`。
///
/// 为什么要倒推而不是从 0 累加：用户可能在本 App 之前就已经持有资产，
/// 从 0 累加会算错基准（凭空多出一段「从零到有」）。
///
/// 全程 BigInt 精确运算：USDC 是 6 位小数、SUI 是 9 位，
/// 用 double 累加会累积舍入误差。
class BalanceTimeline {
  BalanceTimeline({
    required this.currentRaw,
    required List<BalanceChange> changes,
  }) : changes = List<BalanceChange>.unmodifiable(changes..sort((a, b) => a.time.compareTo(b.time)));

  /// 当前余额（原始最小单位）。
  final BigInt currentRaw;

  /// 历史净变化（按时间升序）。
  final List<BalanceChange> changes;

  /// 该时刻的余额（原始最小单位），不会为负。
  BigInt balanceAt(DateTime time) {
    var balance = currentRaw;
    // changes 已按时间升序 → 从后往前找第一个 > time 的即可开始累计。
    for (var i = changes.length - 1; i >= 0; i--) {
      final change = changes[i];
      if (!change.time.isAfter(time)) break;
      balance -= change.rawAmount;
    }
    return balance < BigInt.zero ? BigInt.zero : balance;
  }

  /// 最早一次变更的时刻。
  DateTime? get firstChangeTime => changes.isEmpty ? null : changes.first.time;
}

/// 一笔余额净变化。
class BalanceChange {
  const BalanceChange(this.time, this.rawAmount);

  final DateTime time;

  /// 变化量（原始最小单位，BigInt 精确值）。
  final BigInt rawAmount;
}

/// 用户总资产历史计算器。
class PortfolioHistory {
  PortfolioHistory._();
  static final instance = PortfolioHistory._();

  static final Map<String, _CacheEntry> _cache = {};

  /// **进行中**的请求（key → Future）。
  ///
  /// 用户反馈：「这个 k线在我切换页面的时候怎么老是跳几下？……
  /// 我下拉刷新的时候，k线跳了3次」。
  ///
  /// 根因是**并发重复计算**：首页的 25 秒定时刷新、手动下拉刷新、
  /// 页面重新可见时的 `load()` 会同时触发 `_loadPortfolioHistory()`，
  /// 三个 `fetch` 各自翻 10 页交易历史、各自拉一遍价格序列，
  /// 谁先回来谁覆盖 → K 线连跳三次。
  ///
  /// 这里把同一个（地址 + 周期）的并发调用**合并成同一个 Future**。
  static final Map<String, Future<PortfolioSeries?>> _inflight = {};

  /// 交易历史短期缓存（key → 交易列表 + 拉取时间）。
  ///
  /// 翻页拉交易历史是最重的网络操作（10~15 次 GraphQL），
  /// 而交易数据在短时间内不会变，所以按「地址 + 周期 + 网络」缓存 2 分钟。
  static final Map<String, _ActivityCache> _activityCache = {};

  /// 交易历史缓存有效期。
  static const _activityTtl = Duration(minutes: 2);

  /// 缓存有效期：价格和余额都是分钟级数据，5 分钟足够。
  static const _cacheTtl = Duration(minutes: 5);

  /// 缓存按「地址 + 周期」分。
  ///
  /// **不含计价货币**：内部一律 USD 存储，显示时再换算，
  /// 所以用户切换法币不需要重新拉链上数据。
  static String _key(String address, PortfolioRange range) => '$address|${range.name}';

  /// 余额指纹：用来判断缓存里的序列是不是还对应「当前这一份余额」。
  ///
  /// 余额变了（收到币 / 花了钱）→ 历史曲线的倒推基准变了 → 必须重算；
  /// 余额没变 → 直接用缓存，**不要**因为「时间过了 5 分钟」就重算，
  /// 那正是 K 线无意义跳动的最大来源。
  ///
  /// 隐藏代币的集合也要进指纹：把一个币隐藏起来会改变计价口径，
  /// 即使它的余额是 0（不在 `currentBalances` 里）。
  static String _fingerprint(
    Map<String, BigInt> balances,
    Set<String> excluded,
  ) {
    final keys = balances.keys.toList()..sort();
    final buffer = StringBuffer();
    for (final key in keys) {
      buffer
        ..write(key)
        ..write(':')
        ..write(balances[key])
        ..write(';');
    }
    final excludedKeys = excluded.toList()..sort();
    if (excludedKeys.isNotEmpty) {
      buffer
        ..write('|x:')
        ..write(excludedKeys.join(','));
    }
    return buffer.toString();
  }

  /// 同步读缓存（切周期时先画旧数据，避免闪白）。
  ///
  /// [fingerprint] 传当前余额指纹时，只有指纹一致的缓存才算命中。
  static PortfolioSeries? cached(
    String address,
    PortfolioRange range, {
    String? fingerprint,
  }) {
    final entry = _cache[_key(address, range)];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.time) > _cacheTtl) return null;
    if (fingerprint != null && entry.fingerprint != fingerprint) return null;
    return entry.series;
  }

  /// 计算用户总资产历史。
  ///
  /// [currentBalances] 是**当前**各币种的原始余额（最小单位字符串 → BigInt），
  /// 用来倒推历史余额的基准。
  ///
  /// [currentUsdPrices] 是各币种当前 USD 单价；拿不到历史价格的币种用它平铺。
  ///
  /// [excludedCoinTypes] 是**要排除的币种**（用户隐藏的代币）。
  /// 它们既不进总值，也不进曲线的任何一个点 ——
  /// 否则「总资产数字」和「K 线末点」会对不上。
  ///
  /// 返回 null 表示拿不到数据（网络失败 / 没有余额），
  /// 由 UI 决定显示什么。
  Future<PortfolioSeries?> fetch({
    required String address,
    required Map<String, BigInt> currentBalances,
    required Map<String, double> currentUsdPrices,
    required PortfolioRange range,
    Set<String> excludedCoinTypes = const {},
    String network = 'mainnet',
  }) {
    // 同一个（地址 + 周期）的并发调用合并成一次计算。
    final key = _key(address, range);
    final running = _inflight[key];
    if (running != null) return running;

    final future = _fetchInner(
      address: address,
      currentBalances: currentBalances,
      currentUsdPrices: currentUsdPrices,
      range: range,
      excludedCoinTypes: excludedCoinTypes,
      network: network,
    );
    _inflight[key] = future;
    return future.whenComplete(() {
      if (identical(_inflight[key], future)) _inflight.remove(key);
    });
  }

  Future<PortfolioSeries?> _fetchInner({
    required String address,
    required Map<String, BigInt> currentBalances,
    required Map<String, double> currentUsdPrices,
    required PortfolioRange range,
    required Set<String> excludedCoinTypes,
    required String network,
  }) async {
    final fingerprint = _fingerprint(currentBalances, excludedCoinTypes);
    final cachedSeries = cached(address, range, fingerprint: fingerprint);
    if (cachedSeries != null) return cachedSeries;

    try {
      // ── 1. 拉交易历史 ──
      //
      // ⚠️ 这一步是**最重的网络请求**：要分页往回翻最多 10~15 页
      // （每页 50 笔），光这一步就是 10~15 次 GraphQL。
      //
      // 而交易历史在短时间内**不会变**（除非用户刚转了账）。
      // 所以这里加一层「按地址 + 周期」的短期缓存（2 分钟）：
      // 切换页面、下拉刷新、定时刷新都复用同一批交易数据，
      // 只有余额指纹变了（说明确实有新的交易）才重新翻页。
      //
      // 用户反馈：「我下拉刷新的时候，k线跳了3次」——
      // 重复请求是根因之一，翻 15 页重复 3 次就是 45 次请求。
      final activityCacheKey = '$address|${range.name}|$network';
      final cachedActivities = _activityCache[activityCacheKey];
      List<ActivityItem> activities;
      if (cachedActivities != null &&
          DateTime.now().difference(cachedActivities.time) <= _activityTtl) {
        activities = cachedActivities.items;
      } else {
        // 分页往回翻，直到覆盖所选周期或没有更多了。
        final cutoff = range == PortfolioRange.all
            ? null
            : DateTime.now().subtract(range.span);
        activities = <ActivityItem>[];
        String? before;
        for (var page = 0; page < range.maxPages; page++) {
          final result = await SuiApi.instance.transactions(
            address: address,
            before: before,
            count: 50,
            network: network,
          );
          if (result.items.isEmpty) break;
          activities.addAll(result.items);
          if (!result.hasMore) break;
          before = result.items.last.digest;
          // 已经翻到所选周期之前 → 够了。
          final oldest = result.items.last.timestamp;
          if (oldest != null && cutoff != null) {
            final ts = DateTime.tryParse(oldest);
            if (ts != null && ts.isBefore(cutoff)) break;
          }
        }
        _activityCache[activityCacheKey] =
            _ActivityCache(List<ActivityItem>.unmodifiable(activities), DateTime.now());
      }

      // ── 2. 提取净变化（按币种分组，按时间升序） ──
      //
      // 关键点：**必须过滤 owner**。链上 balanceChanges 同时记录了
      // 转账双方地址的余额变化；不过滤的话，「我转出 1 SUI」会被算成
      // 「−1（我）+1（他）」= 净 0，历史余额就完全错了。
      final changesByCoin = <String, List<BalanceChange>>{};
      for (final activity in activities) {
        final timestamp = activity.timestamp;
        if (timestamp == null) continue;
        final time = DateTime.tryParse(timestamp);
        if (time == null) continue;
        for (final change in activity.changes) {
          if (change.owner.isEmpty) continue;
          if (!_sameAddress(change.owner, address)) continue;
          final coinType = normalizeCoinType(change.coinType);
          if (change.amount == BigInt.zero) continue;
          (changesByCoin[coinType] ??= <BalanceChange>[]).add(BalanceChange(time, change.amount));
        }
      }

      // ── 3. 组装资产集合 ──
      //
      // = 当前持有的币 ∪ 周期内动过的币。
      // 后者不能漏：用户上周买入、今天已全部卖出，
      // 那段时间他是持有这个币的，历史总资产必须算进去。
      //
      // ⚠️ 减掉用户**隐藏**的代币：它们不参与计价口径，
      // 否则曲线的末点会和「总资产」数字对不上。
      final coinTypes = <String>{
        ...currentBalances.keys,
        ...changesByCoin.keys,
      }.where((t) => t.isNotEmpty && !excludedCoinTypes.contains(t)).toList();

      final assets = <_Asset>[];
      for (final coinType in coinTypes) {
        final changes = changesByCoin[coinType] ?? const <BalanceChange>[];
        final currentRaw = currentBalances[coinType] ?? BigInt.zero;

        // 周期内和当前都没有任何价值的币种不必算（省一次价格请求）。
        if (currentRaw == BigInt.zero && changes.isEmpty) continue;

        final meta = TokenRegistry.metaOf(coinType);
        final symbol = meta?.symbol ?? coinSymbol(coinType);
        final currentPrice = currentUsdPrices[coinType] ?? 0;

        assets.add(_Asset(
          coinType: coinType,
          symbol: symbol,
          coingeckoId: meta?.coingeckoId,
          currentPrice: currentPrice,
          timeline: BalanceTimeline(currentRaw: currentRaw, changes: changes),
        ));
      }

      if (assets.isEmpty) {
        final series = PortfolioSeries(
          points: [
            PortfolioPoint(DateTime.now().subtract(const Duration(days: 1)), 0),
            PortfolioPoint(DateTime.now(), 0),
          ],
          range: range,
          source: 'empty',
        );
        _cache[_key(address, range)] = _CacheEntry(series, DateTime.now(), fingerprint);
        return series;
      }

      // ── 4. 拉各币种的价格序列 ──
      //
      // 并行拉，取不到的币种用「当前价平铺」——
      // 未登记的小币种没有历史行情，但至少不要让它从总资产里凭空消失。
      final priceSeries = await Future.wait([
        for (final asset in assets)
          PriceHistory.fetch(
            symbol: asset.symbol,
            coingeckoId: asset.coingeckoId,
            range: range.priceRange,
          ),
      ]);

      // ── 5. 统一时间网格上求总资产 ──
      final now = DateTime.now();
      final start = range == PortfolioRange.all
          ? _earliestChange(changesByCoin, fallback: now.subtract(const Duration(days: 30)))
          : now.subtract(range.span);
      final stepMs = math.max(
        1000,
        now.difference(start).inMilliseconds ~/ math.max(1, range.points),
      );

      final points = <PortfolioPoint>[];
      for (var i = 0; i <= range.points; i++) {
        final time = start.add(Duration(milliseconds: stepMs * i));
        if (time.isAfter(now)) break;

        var total = 0.0;
        for (var a = 0; a < assets.length; a++) {
          final asset = assets[a];
          final raw = asset.timeline.balanceAt(time);
          if (raw <= BigInt.zero) continue;
          final balance = mistToDouble(raw.toString(), coinType: asset.coinType);
          if (balance <= 0) continue;
          final price = _priceAt(priceSeries[a], time, fallback: asset.currentPrice);
          if (price <= 0) continue;
          total += balance * price;
        }
        points.add(PortfolioPoint(time, total));
      }

      if (points.length < 2) {
        // 兜底：拿不到历史价格时，至少画一条平线，
        // 总比空白强（用户看到的是「我的资产没变过」而不是「加载不出来」）。
        final series = PortfolioSeries(
          points: [
            PortfolioPoint(now.subtract(const Duration(days: 1)), 0),
            PortfolioPoint(now, 0),
          ],
          range: range,
          source: 'fallback',
        );
        _cache[_key(address, range)] = _CacheEntry(series, DateTime.now(), fingerprint);
        return series;
      }

      final series = PortfolioSeries(points: points, range: range);
      _cache[_key(address, range)] = _CacheEntry(series, DateTime.now(), fingerprint);
      return series;
    } catch (_) {
      return null;
    }
  }

  /// 取离 `time` 最近的价格点（价格序列按时间升序，用二分）。
  static double _priceAt(PriceSeries? series, DateTime time, {required double fallback}) {
    final points = series?.points;
    if (points == null || points.isEmpty) return fallback;
    var lo = 0;
    var hi = points.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (points[mid].time.isBefore(time)) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    // lo 是第一个 >= time 的点；比较 lo 与 lo-1，取更近的。
    if (lo == 0) return points[0].value;
    final before = points[lo - 1];
    final after = points[lo];
    final dBefore = time.difference(before.time).abs();
    final dAfter = after.time.difference(time).abs();
    return (dBefore <= dAfter ? before : after).value;
  }

  /// 全部变更里最早的时间。
  static DateTime _earliestChange(
    Map<String, List<BalanceChange>> changesByCoin, {
    required DateTime fallback,
  }) {
    var earliest = fallback;
    for (final list in changesByCoin.values) {
      if (list.isEmpty) continue;
      final first = list.first.time;
      if (first.isBefore(earliest)) earliest = first;
    }
    return earliest;
  }

  /// 地址比较：链上返回的是 64 位完整地址，本地可能是短格式，
  /// 必须去掉前导零再比，否则永远不相等。
  static bool _sameAddress(String a, String b) {
    final x = _normalizeAddress(a);
    final y = _normalizeAddress(b);
    return x == y;
  }

  static String _normalizeAddress(String address) {
    final lower = address.toLowerCase().trim();
    final match = RegExp(r'^0x([0-9a-f]*)').firstMatch(lower);
    if (match == null) return lower;
    final body = match.group(1) ?? '';
    final trimmed = body.replaceFirst(RegExp(r'^0+(?=.)'), '');
    return '0x$trimmed';
  }
}

/// 参与计算的一种资产。
class _Asset {
  const _Asset({
    required this.coinType,
    required this.symbol,
    required this.coingeckoId,
    required this.currentPrice,
    required this.timeline,
  });

  final String coinType;
  final String symbol;
  final String? coingeckoId;

  /// 当前 USD 单价（无行情时为 0）。
  final double currentPrice;

  /// 该币种的历史余额时间线。
  final BalanceTimeline timeline;
}

class _CacheEntry {
  const _CacheEntry(this.series, this.time, this.fingerprint);
  final PortfolioSeries series;
  final DateTime time;

  /// 计算这条序列时的余额指纹。
  ///
  /// 余额变了 → 倒推基准变了 → 这条序列已经过期，必须重算。
  /// 余额没变 → 序列仍然有效，**不要**仅仅因为「超过 5 分钟」就重算：
  /// 那正是用户看到的「K 线无故跳动」。
  final String fingerprint;
}

/// 交易历史缓存条目。
class _ActivityCache {
  const _ActivityCache(this.items, this.time);
  final List<ActivityItem> items;
  final DateTime time;
}

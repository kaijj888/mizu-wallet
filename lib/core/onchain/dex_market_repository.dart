/// 用**真实链上行情**实现 [LaunchpadRepository]。
///
/// 与 `DemoLaunchpadRepository` 的区别不是「数据更漂亮」，而是每个数字都有
/// 出处：价格来自池子的 `current_sqrt_price`，K 线来自逐笔 `SwapEvent`，
/// 成交量是事件里 `amount_in/out` 的累加，活跃地址是 sender 去重后的数量。
///
/// 明确不做什么：
/// - **仓库自身不下单**。`canTrade == false`：这里没有报价、没有签名、
///   没有 PTB。下单由详情页「买入/卖出」转到兑换页完成（走
///   `CetusPoolRegistry` → `CetusSwapBuilder` → 本地签名 → 主网广播），
///   并钉死用户正在看的那个池子。
/// - **不编曲线进度**。DEX 池子没有 bonding curve，`progress` 恒为 1 表示
///   「已在 DEX 交易」，UI 据此隐藏募集/毕业类字段。
/// - **不编持有人**。Sui 没有低成本的持有人聚合接口，`holders` 返回空，
///   UI 显示「链上未索引」，而不是拿交易地址数冒充持有人。
library;

import '../launchpad_models.dart';
import '../launchpad_repository.dart';
import 'market_snapshot.dart';

/// 真实 DEX 行情仓库（只读）。
class DexMarketRepository implements LaunchpadRepository {
  DexMarketRepository(this.snapshot);

  final DexMarketSnapshot snapshot;

  /// 从打包资源加载。
  static Future<DexMarketRepository> load() async =>
      DexMarketRepository(await DexMarketSnapshot.load());

  @override
  LaunchpadSourceKind get kind => LaunchpadSourceKind.dexSnapshot;

  @override
  bool get isLive => true;

  /// 仓库只提供行情；下单走兑换页，不在这里伪造一个能买的按钮。
  @override
  bool get canTrade => false;

  @override
  String get sourceLabel {
    final t = snapshot.markets.isEmpty ? snapshot.fetchedAt : _latestWindowEnd;
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return 'Sui 主网 · Cetus 池子成交 · 抓取于 $hh:$mm';
  }

  DateTime get _latestWindowEnd => snapshot.markets
      .map((m) => m.windowEnd)
      .reduce((a, b) => a.isAfter(b) ? a : b);

  @override
  int get droppedEvents => 0;

  @override
  int get rejectedEvents => 0;

  @override
  Future<List<LaunchCoin>> fetchCoins({String network = 'mainnet'}) async =>
      [for (final m in snapshot.markets) _toCoin(m)];

  @override
  Future<LaunchCoin?> fetchCoin(String coinType,
      {String network = 'mainnet'}) async {
    for (final m in snapshot.markets) {
      if (m.coinType == coinType) return _toCoin(m);
    }
    return null;
  }

  /// 组合持仓需要按币查链上余额，这里没有该数据源，如实返回空。
  @override
  Future<Map<String, LaunchPosition>> fetchPositions(
          {String network = 'mainnet'}) async =>
      const <String, LaunchPosition>{};

  LaunchCoin _toCoin(DexMarket m) {
    final supply = BigInt.tryParse(m.supply) ?? BigInt.zero;
    return LaunchCoin(
      coinType: m.coinType,
      name: m.name,
      symbol: m.symbol,
      description: 'Cetus 池子实盘 · 数据窗口 ${m.windowLabel}',
      // 池子的部署者查不到（Pool object 里没有 creator 字段）。
      // 留空串，UI 据此不显示「创建者」而不是编一个地址。
      creator: '',
      // 用快照窗口起点占位。DEX 池子的真实创建时间拿不到，
      // UI 对 dexPool 不显示「创建时长」，改显示「数据窗口」。
      createdAt: m.windowStart,
      // 已上 DEX = 「毕业」，这不是估算，是池子存在这个事实本身。
      progress: 1,
      raisedMist: BigInt.zero,
      graduationMist: BigInt.zero,
      priceSui: m.priceSui,
      // DEX 池子的「市值」口径不可靠（供应量常含未流通部分），
      // 用池子双边深度，这是池子里真有多少钱，可链上核对。
      marketCapSui: m.depthSui,
      // `priceChange` 存的是小数（0.594 = +59.4%），而全站 `change24h`
      // 约定是百分数 —— 不乘 100 的话详情页顶部会显示成 `+0.6%`，
      // 和同一张图里从 0.0₅79 涨到 0.0₄126 完全对不上。
      change24h: m.priceChange * 100,
      volume24hMist: BigInt.from((m.volumeSui * 1e9).round()),
      totalSupply: supply,
      curveSellable: BigInt.zero,
      holders: const <LaunchHolder>[],
      trades: [
        for (final t in m.trades)
          LaunchTrade(
            time: t.time,
            trader: t.trader,
            isBuy: t.isBuy,
            amountMist: BigInt.from((t.sui * 1e9).round()),
            tokenAmount:
                BigInt.from((t.tokens * _pow10(m.decimals)).round()),
            priceSui: t.price,
          )
      ],
      dev: DevInfo(
        address: '',
        firstBuyMist: BigInt.zero,
        holdingAmount: BigInt.zero,
        totalSupply: supply,
        soldAmount: BigInt.zero,
        createdAt: m.windowStart,
      ),
      socials: const LaunchSocials(),
      pairAsset: '0x2::sui::SUI',
      creatorFeeBps: m.feeBps,
      poolId: m.poolId,
      candles: _candles(m),
      decimals: m.decimals,
      origin: CoinOrigin.dexPool,
      activeAddresses: m.activeAddresses,
      windowLabel: m.windowLabel,
      // 快照里带了窗口内的真实成交笔数；trades 只是截断后的最近 N 条明细。
      chainTradeCount: m.tradeCount,
      stageOverride: LaunchStage.migrated,
    );
  }

  Map<LaunchChartRange, List<LaunchCandle>> _candles(DexMarket m) {
    const map = {
      '1m': LaunchChartRange.m1,
      '5m': LaunchChartRange.m5,
      '15m': LaunchChartRange.m15,
      '1h': LaunchChartRange.h1,
    };
    final out = <LaunchChartRange, List<LaunchCandle>>{};
    map.forEach((key, range) {
      final rows = m.candles[key];
      if (rows == null || rows.isEmpty) return;
      out[range] = [
        for (final r in rows)
          if (r.length >= 6)
            LaunchCandle(
              time: DateTime.fromMillisecondsSinceEpoch((r[0] * 1000).round()),
              open: r[1],
              high: r[2],
              low: r[3],
              close: r[4],
              volume: r[5],
            )
      ];
    });
    return out;
  }

  static double _pow10(int e) {
    var v = 1.0;
    for (var i = 0; i < e; i++) {
      v *= 10;
    }
    return v;
  }
}

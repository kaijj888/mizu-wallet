/// Sui 主网 DEX 池子的**真实行情快照**。
///
/// 数据链路：
/// `Cetus SwapEvent`（每条都带 `after_sqrt_price`）
/// → `tool/onchain/fetch_sui_swap.py` 抓取原始事件
/// → `tool/onchain/build_market_json.py` 按 1m/5m/15m/1h 聚合成 OHLCV
/// → `assets/onchain/markets.json`
/// → 本文件解析。
///
/// 为什么不是「演示数据换了个名字」：
/// - 每条成交的 `price` 由链上 `after_sqrt_price` 还原，不是随机数；
/// - 成交量是 `amount_in/out` 的真实累加；
/// - `activeAddresses` 是成交事件里去重后的 sender 数量，不是估的；
/// - `windowStart / windowEnd` 是这个快照真实覆盖的时间段，UI 必须如实标出。
library;

import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// 一个池子的行情快照。
class DexMarket {
  const DexMarket({
    required this.poolId,
    required this.coinType,
    required this.symbol,
    required this.name,
    required this.decimals,
    required this.suiDecimals,
    required this.supply,
    required this.feeBps,
    required this.reserveSui,
    required this.priceSui,
    required this.priceChange,
    required this.volumeSui,
    required this.tradeCount,
    required this.activeAddresses,
    required this.windowStart,
    required this.windowEnd,
    required this.candles,
    required this.trades,
  });

  final String poolId;
  final String coinType;
  final String symbol;
  final String name;
  final int decimals;
  final int suiDecimals;

  /// 总供应（raw u64 字符串）。链上 `CoinMetadata.supply`。
  final String supply;

  /// 池子手续费，基点（100 = 1%）。
  final int feeBps;

  /// 池子里 SUI 一侧的余额（人类可读单位）。这是**可验证的深度**，
  /// 比「市值」诚实：市值依赖供应量口径，深度就是池子里真有多少钱。
  final double reserveSui;

  final double priceSui;

  /// 快照窗口内的涨跌幅（不是 24h，调用方必须按 [windowLabel] 标注）。
  final double priceChange;

  final double volumeSui;
  final int tradeCount;
  final int activeAddresses;
  final DateTime windowStart;
  final DateTime windowEnd;

  /// `LaunchChartRange.name` → OHLCV 行 `[tsSec, open, high, low, close, volume]`。
  final Map<String, List<List<double>>> candles;

  final List<DexTrade> trades;

  /// 真实覆盖时长，用于 UI 文案（例如「最近 3 小时」）。
  Duration get window => windowEnd.difference(windowStart);

  String get windowLabel {
    final m = window.inMinutes;
    if (m >= 90) return '${(m / 60).round()} 小时';
    return '$m 分钟';
  }

  /// 池子双边深度（SUI 计价）。DEX 池子用这个替代「市值」。
  double get depthSui => reserveSui * 2;

  static DexMarket fromJson(Map<String, dynamic> j) {
    final rawCandles = (j['candles'] as Map?) ?? const {};
    final candles = <String, List<List<double>>>{};
    rawCandles.forEach((k, v) {
      candles['$k'] = [
        for (final row in (v as List))
          [for (final x in (row as List)) (x as num).toDouble()]
      ];
    });
    return DexMarket(
      poolId: j['poolId'] as String,
      coinType: j['coinType'] as String,
      symbol: j['symbol'] as String,
      name: (j['name'] ?? j['symbol']) as String,
      decimals: (j['decimals'] as num?)?.toInt() ?? 9,
      suiDecimals: (j['suiDecimals'] as num?)?.toInt() ?? 9,
      supply: '${j['supply'] ?? '0'}',
      // `feeRate` 在 markets.json 里已经是**基点**（25 = 0.25%），
      // 早先这里又除了 100，把 0.25% 抹成 0.00% —— 池费率那一栏永远显示 0。
      feeBps: (j['feeRate'] as num?)?.toInt() ?? 0,
      reserveSui: (j['reserveSui'] as num?)?.toDouble() ?? 0,
      priceSui: (j['priceSui'] as num?)?.toDouble() ?? 0,
      priceChange: (j['priceChange'] as num?)?.toDouble() ?? 0,
      volumeSui: (j['volumeSui'] as num?)?.toDouble() ?? 0,
      tradeCount: (j['tradeCount'] as num?)?.toInt() ?? 0,
      activeAddresses: (j['activeAddresses'] as num?)?.toInt() ?? 0,
      windowStart: DateTime.parse(j['windowStart'] as String).toLocal(),
      windowEnd: DateTime.parse(j['windowEnd'] as String).toLocal(),
      candles: candles,
      trades: [
        for (final t in (j['trades'] as List? ?? const []))
          DexTrade.fromJson(t as Map<String, dynamic>)
      ],
    );
  }
}

/// 一笔真实成交。
class DexTrade {
  const DexTrade({
    required this.time,
    required this.isBuy,
    required this.sui,
    required this.tokens,
    required this.price,
    required this.trader,
  });

  final DateTime time;

  /// true = 用 SUI 买币（`atob == false`），false = 卖币换 SUI。
  final bool isBuy;

  final double sui;
  final double tokens;
  final double price;
  final String trader;

  static DexTrade fromJson(Map<String, dynamic> j) => DexTrade(
        time: DateTime.parse(j['ts'] as String).toLocal(),
        isBuy: (j['side'] as String?) == 'buy',
        sui: (j['sui'] as num?)?.toDouble() ?? 0,
        tokens: (j['tokens'] as num?)?.toDouble() ?? 0,
        price: (j['price'] as num?)?.toDouble() ?? 0,
        trader: '${j['trader'] ?? ''}',
      );
}

/// 整份快照。
class DexMarketSnapshot {
  const DexMarketSnapshot({
    required this.source,
    required this.fetchedAt,
    required this.markets,
  });

  final String source;
  final DateTime fetchedAt;
  final List<DexMarket> markets;

  static const String assetPath = 'assets/onchain/markets.json';

  static Future<DexMarketSnapshot> load({
    AssetBundle? bundle,
  }) async {
    final raw = await (bundle ?? rootBundle).loadString(assetPath);
    final j = json.decode(raw) as Map<String, dynamic>;
    return DexMarketSnapshot(
      source: '${j['source'] ?? ''}',
      fetchedAt: DateTime.parse(j['fetchedAt'] as String).toLocal(),
      markets: [
        for (final m in (j['markets'] as List))
          DexMarket.fromJson(m as Map<String, dynamic>)
      ],
    );
  }
}

/// 进程内单例：App 启动时加载一次，全站共用。
///
/// 不用 `FutureBuilder` 包页面，是因为打狗页是首屏之一，等待会让列表闪一下
/// 空态再跳出来；启动时 `await` 一次代价很小（文件 ~60KB）。
abstract final class DexMarkets {
  static DexMarketSnapshot? snapshot;
}

/// 发射台 K 线技术指标（纯函数，输入真实收盘价序列，不造数）。
///
/// 需求：MA 整组(5/10/30)、EMA 整组(12/26/50)、BOLL(20,2)、VOL、MACD，
/// 全部由真实 K 线计算。旧版图表里的「指标」是几根手画折线、与蜡烛不匹配，
/// 这里把口径固定下来，图表只负责画，不再自己算。
///
/// 所有函数返回与输入**等长**的列表；数据不足周期的位置为 `null`，
/// 由图表跳过，绝不补 0 / 补首值来「凑一条好看的线」。
library;

import 'dart:math' as math;

import 'launchpad_models.dart' show LaunchTrade;

/// 盈利地址统计（§三.14 / §八.8）。
///
/// 口径（真实、可验证、不依赖链上不存在的「成本基准」字段）：
/// 对每个交易地址，用其**真实买入成交**按数量加权算出买入均价；
/// 当前价高于该均价的，记为「浮盈地址」。只买没卖的按持仓浮盈口径，
/// 数据来自 [LaunchTrade]（链上成交事件投影），不编造。
///
/// 返回 `盈利地址数 / 有买入记录的地址总数`。总数 0 时返回 `(0, 0)`，
/// UI 应显示「—」而不是 0/0 的假比例。
({int profitable, int total}) profitableAddresses(
  List<LaunchTrade> trades,
  double currentPriceSui,
) {
  // address -> (加权买入成本, 买入 token 数量)
  final costSum = <String, double>{};
  final amountSum = <String, double>{};
  for (final t in trades) {
    if (!t.isBuy) continue;
    final tokens = t.tokenAmount.toDouble();
    if (tokens <= 0) continue;
    final cost = tokens * t.priceSui;
    costSum[t.trader] = (costSum[t.trader] ?? 0) + cost;
    amountSum[t.trader] = (amountSum[t.trader] ?? 0) + tokens;
  }
  if (costSum.isEmpty || currentPriceSui <= 0) return (profitable: 0, total: 0);
  var profitable = 0;
  for (final addr in costSum.keys) {
    final amt = amountSum[addr] ?? 0;
    if (amt <= 0) continue;
    final avg = costSum[addr]! / amt;
    if (currentPriceSui > avg) profitable++;
  }
  return (profitable: profitable, total: costSum.length);
}

/// 持币地址展示上限（§三.13）：只展示前 100，超过显示 `100+`。
const int kMaxDisplayedHolders = 100;

String displayHolderCount(int count) =>
    count > kMaxDisplayedHolders ? '100+' : '$count';

/// 简单移动平均 SMA(period)。
List<double?> sma(List<double> values, int period) {
  if (period <= 0) return List<double?>.filled(values.length, null);
  final out = List<double?>.filled(values.length, null);
  double sum = 0;
  for (var i = 0; i < values.length; i++) {
    sum += values[i];
    if (i >= period) sum -= values[i - period];
    if (i >= period - 1) out[i] = sum / period;
  }
  return out;
}

/// 指数移动平均 EMA(period)。
///
/// 采用通用口径：首值用第 1 根收盘价作种子，之后
/// `ema = close * k + prev * (1 - k)`，其中 `k = 2 / (period + 1)`。
/// 前 `period - 1` 根仍返回 `null`，避免种子期画出误导性的线。
List<double?> ema(List<double> values, int period) {
  if (period <= 0 || values.isEmpty) {
    return List<double?>.filled(values.length, null);
  }
  final out = List<double?>.filled(values.length, null);
  final k = 2.0 / (period + 1);
  double prev = values.first;
  for (var i = 0; i < values.length; i++) {
    prev = i == 0 ? values[i] : values[i] * k + prev * (1 - k);
    if (i >= period - 1) out[i] = prev;
  }
  return out;
}

/// 布林带 BOLL(period, k)：中轨 = SMA，上下轨 = 中轨 ± k×总体标准差。
class BollingerBands {
  const BollingerBands(this.upper, this.middle, this.lower);
  final List<double?> upper;
  final List<double?> middle;
  final List<double?> lower;
}

BollingerBands bollinger(List<double> values, {int period = 20, double k = 2}) {
  final upper = List<double?>.filled(values.length, null);
  final lower = List<double?>.filled(values.length, null);
  final middle = sma(values, period);
  if (period <= 0) return BollingerBands(upper, middle, lower);
  for (var i = period - 1; i < values.length; i++) {
    final mean = middle[i];
    if (mean == null) continue;
    double sq = 0;
    for (var j = i - period + 1; j <= i; j++) {
      final d = values[j] - mean;
      sq += d * d;
    }
    final sd = math.sqrt(sq / period);
    upper[i] = mean + k * sd;
    lower[i] = mean - k * sd;
  }
  return BollingerBands(upper, middle, lower);
}

/// MACD(fast=12, slow=26, signal=9)。
///
/// DIF = EMA(fast) - EMA(slow)，DEA = EMA(DIF, signal)，
/// 柱 = DIF - DEA（正柱/负柱由图表按红涨绿跌着色）。
class MacdResult {
  const MacdResult(this.dif, this.dea, this.histogram);
  final List<double?> dif;
  final List<double?> dea;
  final List<double?> histogram;
}

MacdResult macd(
  List<double> values, {
  int fast = 12,
  int slow = 26,
  int signal = 9,
}) {
  final n = values.length;
  final fastE = _emaSeeded(values, fast);
  final slowE = _emaSeeded(values, slow);
  final dif = List<double?>.filled(n, null);
  for (var i = slow - 1; i < n; i++) {
    final f = fastE[i];
    final s = slowE[i];
    if (f == null || s == null) continue;
    dif[i] = f - s;
  }
  // DEA 需要对 DIF 的**有效段**再算 EMA；前面 null 不参与。
  final difValues = <double>[];
  final difIndex = <int>[];
  for (var i = 0; i < n; i++) {
    if (dif[i] != null) {
      difIndex.add(i);
      difValues.add(dif[i]!);
    }
  }
  final deaSeeded = _emaSeeded(difValues, signal);
  final dea = List<double?>.filled(n, null);
  final hist = List<double?>.filled(n, null);
  for (var j = 0; j < difValues.length; j++) {
    final d = deaSeeded[j];
    if (d == null) continue;
    final idx = difIndex[j];
    dea[idx] = d;
    hist[idx] = dif[idx]! - d;
  }
  return MacdResult(dif, dea, hist);
}

/// 内部 EMA：首值种子、前 period-1 个为 null，供 MACD 复用。
List<double?> _emaSeeded(List<double> values, int period) {
  if (period <= 0 || values.isEmpty) {
    return List<double?>.filled(values.length, null);
  }
  final out = List<double?>.filled(values.length, null);
  final k = 2.0 / (period + 1);
  double prev = values.first;
  for (var i = 0; i < values.length; i++) {
    prev = i == 0 ? values[i] : values[i] * k + prev * (1 - k);
    if (i >= period - 1) out[i] = prev;
  }
  return out;
}

/// 指标组开关状态：主图叠加组 + 副图互斥组。
enum IndicatorOverlay { ma, ema, boll }

/// 副图只有 VOL / MACD 两档且互斥；null 表示关闭副图，主图占满。
enum IndicatorSubChart { vol, macd }

class IndicatorConfig {
  const IndicatorConfig({
    this.ma = true,
    this.ema = false,
    this.boll = false,
    this.subChart = IndicatorSubChart.vol,
  });

  final bool ma;
  final bool ema;
  final bool boll;
  final IndicatorSubChart? subChart;

  IndicatorConfig copyWith({
    bool? ma,
    bool? ema,
    bool? boll,
    IndicatorSubChart? subChart,
    bool clearSubChart = false,
  }) =>
      IndicatorConfig(
        ma: ma ?? this.ma,
        ema: ema ?? this.ema,
        boll: boll ?? this.boll,
        subChart: clearSubChart ? null : (subChart ?? this.subChart),
      );

  /// 主图是否至少有一条叠加线。
  bool get hasOverlay => ma || ema || boll;
}

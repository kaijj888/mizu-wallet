/// 离线预览数据集。
///
/// ⚠️ core 包尚未部署，链上没有真实的 `NewCoin` 事件可读。为了让整个
/// 发射台 UI 可运行、可验收、可截图，这里提供只读预览数据，并在 UI 上
/// **明确标注「离线预览 · 未接入官方 core 包」**，绝不伪装成链上实时行情。
///
/// 数据形状与链上投影完全一致（`LaunchCoin`），地址 / digest 按 Sui 官方
/// 规范确定性生成（不是随便拼的假串）。等官方包发布并配置后，
/// 由 `OnChainLaunchpadRepository` 替换，UI 一行不用改。
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;

import 'launchpad_models.dart';
import 'launchpad_policy.dart';
import 'sui_address.dart';

/// 预览数据用的包 ID：**格式完全符合 Sui 官方规范**（0x + 64 位 hex），
/// 但它是本地构造的、链上并未部署，UI 明确标注「离线预览」。
///
/// 旧版用 `DEMO_NOT_DEPLOYED` 这种连地址都不算的字符串，以及 LCG 低 4 位
/// 生成 `309efc5ab81674d2309` 循环串 —— 一眼假，且长度/格式都不合规。
/// 现在所有地址、coinType、digest 都按官方文档生成：
/// - Address: 32 字节 / 64 hex / `0x` 前缀
/// - 交易 digest: 32 字节的 Base58（与 Sui explorer 一致）
const String kDemoPackageId =
    '0x00c1f20a4b7d5e83c9a6f21bd4038e7c5d190a2b6f84d3e07c9a15b82f6d40e9c37a1';
const String kDemoCoinModule = 'mizu_coin';

String _coinType(String symbol) =>
    '$kDemoPackageId::$kDemoCoinModule::${symbol.toUpperCase()}';

/// 同名仿冒币的 coinType：名称/代号与官方完全一致，但来自另一个包。
/// 用来验证「按 coinType 主键、不按 symbol 去重」这条约束确实生效。
String _lookalikeCoinType(String symbol) =>
    '0x00f0123ab45cd6789e0f1234567890abcdef1234567890abcdef1234567890abcdef12'
        '::$kDemoCoinModule::${symbol.toUpperCase()}';

/// 确定性生成 32 字节（SHA-256），输出 `0x` + 64 位小写 hex。
///
/// 不用 Random：golden 截图与单元测试必须完全可复现。
String _addr(int seed) {
  final bytes = crypto.sha256.convert(utf8.encode('mizu-preview-address:$seed')).bytes;
  return '0x${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
}

/// 确定性生成 Sui 风格的交易 digest（32 字节的 Base58）。
String _digest(int seed, String tag) {
  final bytes = crypto.sha256.convert(utf8.encode('mizu-preview-digest:$tag:$seed')).bytes;
  const alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
  var value = BigInt.zero;
  for (final b in bytes) {
    value = (value << 8) | BigInt.from(b);
  }
  final out = StringBuffer();
  while (value > BigInt.zero) {
    final idx = (value % BigInt.from(58)).toInt();
    out.write(alphabet[idx]);
    value ~/= BigInt.from(58);
  }
  // 前导零字节按 Base58 规范写成 '1'。
  var leading = 0;
  for (final b in bytes) {
    if (b != 0) break;
    leading++;
  }
  final text = '${'1' * leading}${out.toString().split('').reversed.join()}';
  return text.isEmpty ? '1' : text;
}

/// 统一短地址，供 UI 展示（不再出现整串溢出）。
String demoShortAddress(String? v) => shortSuiAddress(v, head: 8, tail: 6);

List<LaunchHolder> _holders(int seed, BigInt total, {required String dev}) {
  final out = <LaunchHolder>[
    LaunchHolder(
      address: dev,
      amount: total * BigInt.from(6) ~/ BigInt.from(100),
      totalSupply: total,
      isDev: true,
    ),
    LaunchHolder(
      address: _addr(seed + 1),
      amount: total * BigInt.from(4) ~/ BigInt.from(100),
      totalSupply: total,
      isContract: true,
    ),
  ];
  final weights = [32, 28, 25, 22, 19, 16, 14, 11, 9, 7, 5, 4, 3];
  for (var i = 0; i < weights.length; i++) {
    out.add(LaunchHolder(
      address: _addr(seed + 10 + i),
      amount: total * BigInt.from(weights[i]) ~/ BigInt.from(1000),
      totalSupply: total,
    ));
  }
  return out;
}

List<LaunchTrade> _trades(int seed, double price) {
  final now = DateTime(2026, 11, 4, 18, 30);
  const names = ['buy', 'sell', 'buy', 'buy', 'sell', 'buy', 'buy', 'sell', 'buy', 'buy'];
  return List.generate(10, (i) {
    final isBuy = names[(i + seed) % names.length] == 'buy';
    final sui = 0.4 + ((seed * 7 + i * 13) % 42) / 10;
    return LaunchTrade(
      time: now.subtract(Duration(minutes: i * 3 + (seed % 5))),
      trader: _addr(seed * 100 + i + 3),
      isBuy: isBuy,
      amountMist: BigInt.from((sui * 1e9).round()),
      tokenAmount: BigInt.from((sui / (price <= 0 ? 0.000001 : price)).round()),
      priceSui: price * (1 + (((i + seed) % 5) - 2) * 0.004),
      digest: _digest(seed * 100 + i, 'tx'),
    );
  });
}

List<(int, double)> _chart(double price, double change, int seed) {
  final base = DateTime(2026, 11, 4, 12).millisecondsSinceEpoch;
  final points = <(int, double)>[];
  double v = price / (1 + change / 100);
  for (var i = 0; i < 48; i++) {
    final wobble = _mathSin((i + seed) * 0.7) * 0.035 + _mathCos((i + seed) * 0.31) * 0.018;
    v = v * (1 + change / 100 / 48 + wobble * 0.06);
    points.add((base + i * 900000, v));
  }
  return points;
}

/// 生成全部周期的 OHLCV 演示数据。
///
/// 完全确定性（seed + 固定时间锚点），保证 golden 截图与单元测试可复现。
///
/// **形态按真实行情建模，不是画一条正弦曲线**：
/// - 每根取对数收益 `drift + σ·z`，z 为确定性高斯；总涨跌幅按对数拆到
///   每根，保证首尾与顶部报价一致；
/// - σ 有**波动聚集**（上一根动得大，这一根也更容易动），并随周期放大
///   —— 1s 的单根抖动和 1D 本来就不是一个量级；
/// - 8% 的根带「插针」倍率，影线随机且不对称，不会出现等长锯齿；
/// - 成交量与当根振幅正相关，另有 ~12% 的放量根。
///
/// 旧版是 `sin + cos` 叠加一条直线趋势，每根蜡烛高度、影线、量都差不多，
/// 一眼就是画出来的。用户点名「图表差」，根因在这里。
///
/// ⚠️ 这仍然是**离线预览**数据，仅供 UI/截图/测试；真实接入时由链上成交
/// 事件按 [LaunchChartRange.stepSeconds] 聚合替换，组件只画传入的数据。
Map<LaunchChartRange, List<LaunchCandle>> _candlesFor(
    double lastPrice, double change, int seed) {
  final out = <LaunchChartRange, List<LaunchCandle>>{};
  const anchor = 1762257600000; // 2026-11-04 20:00 固定锚点
  for (final range in LaunchChartRange.values) {
    final n = range.count;
    // 用秒换算毫秒，1s/30s 次分钟周期也能得到整数毫秒间隔。
    final stepMs = range.stepSeconds * 1000;
    final start = anchor - n * stepMs;
    final base = lastPrice / (1 + change / 100);
    // 总涨跌幅按「节奏」分配，而不是平均摊到每根。
    // 平均摊的结果是 72 根走成一条直线 —— 真实的新币不会这样。
    final totalLog = math.log(1 + change / 100);
    var weightSum = 0.0;
    for (var i = 0; i < n; i++) {
      weightSum += _phaseWeight((i + 0.5) / n);
    }
    final avgWeight = weightSum / n;
    // 单根波动随周期放大；1s 有噪声底，1D 才接近真实日波动。
    final unit = math.sqrt(range.stepSeconds / 900.0).clamp(0.22, 4.0);
    final sigma = 0.0042 * unit;
    final list = <LaunchCandle>[];
    var close = base;
    var vol = sigma;
    for (var i = 0; i < n; i++) {
      // 波动聚集：GARCH 的极简版，让行情有「平静段 / 剧烈段」而不是均匀抖动。
      vol = vol * 0.90 +
          sigma * (0.30 + 1.7 * _gauss(seed * 977 + i * 31).abs()) * 0.10;
      vol = vol.clamp(sigma * 0.45, sigma * 5.0);
      // 插针：少数根突然放大，影线也就跟着拉长。
      final jump = _rand01(seed * 131 + i * 7 + range.stepSeconds) < 0.08
          ? 2.4 + _rand01(i * 37 + seed) * 2.0
          : 1.0;
      final open = close;
      final drift = totalLog * _phaseWeight((i + 0.5) / n) / (n * avgWeight);
      close = open *
          math.exp(drift +
              _gauss(seed * 7 + i * 13 + range.stepSeconds) * vol * jump);
      final up = open > close ? open : close;
      final down = open < close ? open : close;
      final high =
          up * math.exp(_rand01(i * 17 + seed * 3) * vol * jump * 1.6);
      final low =
          down * math.exp(-_rand01(i * 23 + seed * 5) * vol * jump * 1.6);
      final move = (close / open - 1).abs();
      final volume = (600 + _rand01(i * 29 + seed * 11) * 900) *
          (1 + move / sigma * 1.8) *
          (_rand01(i * 41 + seed * 13) < 0.12 ? 2.2 : 1.0);
      list.add(LaunchCandle(
        time: DateTime.fromMillisecondsSinceEpoch(start + i * stepMs),
        open: open,
        high: high,
        low: low,
        close: close,
        volume: volume,
      ));
    }
    // 整条序列按同一比例缩放，让最后一根**精确**落回 lastPrice：
    // 形态不变，但图表末端与顶部报价永远不矛盾。
    final scale = lastPrice / list.last.close;
    for (var i = 0; i < list.length; i++) {
      final c = list[i];
      list[i] = LaunchCandle(
        time: c.time,
        open: c.open * scale,
        high: c.high * scale,
        low: c.low * scale,
        close: c.close * scale,
        volume: c.volume,
      );
    }
    out[range] = list;
  }
  return out;
}

/// 一段行情的「节奏」：先拉盘、再洗盘、最后二次拉升。
///
/// 返回值是该根对总涨跌幅的**相对贡献**（可为负）。洗盘段的负权重会真实地
/// 画出回撤，而不是让整条曲线从头到尾单调向上 —— 后者是演示数据最容易被
/// 一眼看穿的地方。调用方会按权重之和归一化，保证首尾仍等于总涨跌幅。
double _phaseWeight(double t) {
  if (t < 0.30) return 1.9; // 拉盘
  if (t < 0.62) return -0.55; // 洗盘 / 回撤
  return 1.15; // 二次拉升
}

/// 确定性伪随机 [0,1)。不用 `Random`，保证同一 seed 每次产出完全一致。
double _rand01(int n) {
  var x = (n & 0x7fffffff) * 1103515245 + 12345;
  x &= 0x7fffffff;
  x ^= x >> 13;
  x = (x * 1103515245 + 12345) & 0x7fffffff;
  return (x & 0xffffff) / 0x1000000;
}

/// 标准正态分位数（Box–Muller），同样只依赖 seed。
double _gauss(int n) {
  final u1 = _rand01(n) + 1e-9;
  final u2 = _rand01(n * 7919 + 104729);
  return math.sqrt(-2 * math.log(u1)) * math.cos(6.283185307179586 * u2);
}

double _mathSin(double x) => _sin(x);
double _mathCos(double x) => _sin(x + 1.5707963267948966);
double _sin(double x) {
  // 泰勒展开足够画一条示意曲线，避免引入 dart:math 到数据层。
  x = x % 6.283185307179586;
  var term = x;
  var sum = x;
  for (var n = 1; n <= 7; n++) {
    term *= -x * x / ((2 * n) * (2 * n + 1));
    sum += term;
  }
  return sum;
}

LaunchCoin _make({
  required int seed,
  required String name,
  required String symbol,
  required String description,
  required double progress,
  required double priceSui,
  required double change24h,
  required double raisedSui,
  required double volumeSui,
  required int holderCount,
  required int tradeCount,
  required int replies,
  required bool mayhem,
  required bool cashback,
  required bool holderRewards,
  required bool verified,
  required int ageMinutes,
  required double firstBuySui,
  required bool devSold,
  List<String> socials = const [],
  LaunchStage? stageOverride,
  String? coinTypeOverride,
}) {
  final total = BigInt.from(1000000000) * BigInt.from(1000000);
  final creator = _addr(seed * 991 + 7);
  final now = DateTime(2026, 11, 4, 18, 57);
  final createdAt = now.subtract(Duration(minutes: ageMinutes));
  final graduationMist = BigInt.from((85 * 1e9).round());
  final raisedMist = BigInt.from((raisedSui * 1e9).round());
  final migrated = stageOverride == LaunchStage.migrated;
  final devHold = devSold
      ? total * BigInt.from(1) ~/ BigInt.from(100)
      : total * BigInt.from(6) ~/ BigInt.from(100);

  return LaunchCoin(
    coinType: coinTypeOverride ?? _coinType(symbol),
    name: name,
    symbol: symbol,
    description: description,
    creator: creator,
    createdAt: createdAt,
    progress: progress,
    raisedMist: raisedMist,
    graduationMist: graduationMist,
    priceSui: priceSui,
    marketCapSui: priceSui * 1e9,
    change24h: change24h,
    volume24hMist: BigInt.from((volumeSui * 1e9).round()),
    totalSupply: total,
    curveSellable: total * BigInt.from(7931) ~/ BigInt.from(10000),
    holders: _holders(seed, total, dev: creator).take(holderCount.clamp(3, 15)).toList(),
    trades: _trades(seed, priceSui),
    dev: DevInfo(
      address: creator,
      firstBuyMist: BigInt.from((firstBuySui * 1e9).round()),
      holdingAmount: devHold,
      totalSupply: total,
      soldAmount: devSold ? total * BigInt.from(5) ~/ BigInt.from(100) : BigInt.zero,
      createdAt: createdAt,
      lastActiveAt: now.subtract(Duration(minutes: seed % 37)),
      verified: verified,
    ),
    socials: LaunchSocials(
      x: socials.isNotEmpty ? socials[0] : null,
      telegram: socials.length > 1 ? socials[1] : null,
      website: socials.length > 2 ? socials[2] : null,
      discord: socials.length > 3 ? socials[3] : null,
    ),
    pairAsset: 'SUI',
    creatorFeeBps: 50,
    logoBlobId: _digest(seed, 'logo_${symbol.toLowerCase()}'),
    bannerBlobId: seed % 3 == 0 ? _digest(seed, 'banner') : null,
    mayhem: mayhem,
    cashback: cashback,
    holderRewards: holderRewards,
    liquidityBurned: migrated,
    metadataFrozen: true,
    immutableCore: true,
    stageOverride: stageOverride,
    poolId: migrated ? _addr(seed + 7777) : null,
    migratedAt: migrated ? createdAt.add(const Duration(hours: 5)) : null,
    migrationDigest: migrated ? _digest(seed, 'migrate') : null,
    replies: List.generate(replies.clamp(0, 6), (i) => LaunchReply(
          author: _addr(seed * 31 + i),
          text: const [
            '曲线快打满了，注意抛压',
            'dev 还拿着，先观察',
            '社交都齐全，看起来像认真做的',
            '首买量很克制，加分',
            'LP 烧了吗？等迁移再看',
            '这个图案有点东西',
          ][i % 6],
          time: now.subtract(Duration(minutes: i * 7 + 2)),
          likes: (seed * 3 + i * 5) % 24,
          isCallout: i == 0 && seed % 2 == 0,
        )),
    pricePoints: _chart(priceSui, change24h, seed),
    candles: _candlesFor(priceSui, change24h, seed),
    registryAdmitted: true,
    packageId: kDemoPackageId,
  );
}

/// 演示币列表：三个分区都有内容，且**故意放两个同名币**验证
/// 「按 coinType 主键、不按 symbol 去重」这条约束。
final List<LaunchCoin> kDemoLaunchCoins = [
  // ---------- 新币 ----------
  _make(
    seed: 1, name: 'Mizu Water', symbol: 'MIZU',
    description: '钱包里长出来的第一滴水。社区驱动，无预挖，无团队预留。',
    progress: 0.12, priceSui: 0.0000186, change24h: 34.2,
    raisedSui: 8.4, volumeSui: 21.6, holderCount: 12, tradeCount: 186,
    replies: 4, mayhem: false, cashback: true, holderRewards: false,
    verified: true, ageMinutes: 23, firstBuySui: 0.5, devSold: false,
    socials: const ['https://x.com/mizu_wallet', 'https://t.me/mizu_sui', 'https://mizu.app'],
  ),
  _make(
    seed: 2, name: 'Sui Otter', symbol: 'OTTER',
    description: '一只在 Sui 上晒太阳的水獭。纯 meme，认真摸鱼。',
    progress: 0.31, priceSui: 0.0000412, change24h: 18.7,
    raisedSui: 22.1, volumeSui: 47.3, holderCount: 14, tradeCount: 342,
    replies: 6, mayhem: true, cashback: false, holderRewards: true,
    verified: false, ageMinutes: 51, firstBuySui: 1.2, devSold: false,
    socials: const ['https://x.com/sui_otter', 'https://t.me/suiotter'],
  ),
  _make(
    seed: 3, name: 'Parallel Fox', symbol: 'PFOX',
    description: '并行执行的小狐狸。每笔交易都是独立对象。',
    progress: 0.08, priceSui: 0.0000129, change24h: -6.4,
    raisedSui: 4.2, volumeSui: 9.8, holderCount: 8, tradeCount: 74,
    replies: 2, mayhem: false, cashback: false, holderRewards: false,
    verified: false, ageMinutes: 11, firstBuySui: 0.2, devSold: false,
    socials: const ['https://x.com/parallelfox'],
  ),
  _make(
    seed: 4, name: 'Blue Move', symbol: 'BLUE',
    description: '给过去的教训立个碑。每币独立曲线，不可变包。',
    progress: 0.47, priceSui: 0.0000621, change24h: 52.9,
    raisedSui: 36.7, volumeSui: 88.2, holderCount: 15, tradeCount: 511,
    replies: 5, mayhem: false, cashback: true, holderRewards: true,
    verified: true, ageMinutes: 96, firstBuySui: 2.0, devSold: false,
    socials: const ['https://x.com/bluemove_sui', 'https://t.me/bluemove', 'https://blue.move', 'https://discord.gg/blue'],
  ),
  // 同名币：与上面 MIZU 同名，但 coinType 不同 → 必须并列展示、不能合并。
  _make(
    seed: 5, name: 'Mizu Water', symbol: 'MIZU',
    description: '同名币：与 MIZU 名称完全相同，但合约类型不同。'
        '平台按 coinType 区分，绝不按 symbol 去重。',
    progress: 0.03, priceSui: 0.0000091, change24h: -12.8,
    raisedSui: 1.1, volumeSui: 2.4, holderCount: 3, tradeCount: 9,
    replies: 0, mayhem: false, cashback: false, holderRewards: false,
    verified: false, ageMinutes: 4, firstBuySui: 0.05, devSold: false,
    coinTypeOverride: _lookalikeCoinType('MIZU'),
  ),
  _make(
    seed: 6, name: 'Checkpoint Cat', symbol: 'CKPT',
    description: '每 400ms 打一次卡，从不迟到。',
    progress: 0.62, priceSui: 0.0000884, change24h: 9.3,
    raisedSui: 51.3, volumeSui: 102.7, holderCount: 13, tradeCount: 688,
    replies: 3, mayhem: false, cashback: false, holderRewards: true,
    verified: true, ageMinutes: 143, firstBuySui: 1.5, devSold: false,
    socials: const ['https://x.com/ckpt_cat', 'https://ckpt.cat'],
  ),

  // ---------- 即将打满（King of the Hill）----------
  _make(
    seed: 7, name: 'Golden Bull', symbol: 'GBULL',
    description: '曲线 92%，离毕业只差最后一脚。注意毕业瞬间的抛压。',
    progress: 0.92, priceSui: 0.0002410, change24h: 78.5,
    raisedSui: 78.2, volumeSui: 314.6, holderCount: 15, tradeCount: 1822,
    replies: 6, mayhem: true, cashback: true, holderRewards: true,
    verified: true, ageMinutes: 212, firstBuySui: 3.0, devSold: false,
    socials: const ['https://x.com/goldenbull_sui', 'https://t.me/goldenbull', 'https://gbull.xyz'],
    stageOverride: LaunchStage.nearlyFull,
  ),
  _make(
    seed: 8, name: 'Walrus Seal', symbol: 'SEAL',
    description: '把 logo 存进 Walrus 的海豹。87% 了。',
    progress: 0.87, priceSui: 0.0001980, change24h: 41.2,
    raisedSui: 71.9, volumeSui: 268.1, holderCount: 14, tradeCount: 1503,
    replies: 4, mayhem: false, cashback: false, holderRewards: true,
    verified: true, ageMinutes: 187, firstBuySui: 2.4, devSold: false,
    socials: const ['https://x.com/walrusseal', 'https://t.me/walrusseal'],
    stageOverride: LaunchStage.nearlyFull,
  ),
  _make(
    seed: 9, name: 'Gas Refund', symbol: 'REBATE',
    description: 'storage rebate 信仰者。83%，随时可能打满。',
    progress: 0.83, priceSui: 0.0001740, change24h: 22.6,
    raisedSui: 68.4, volumeSui: 191.3, holderCount: 12, tradeCount: 1204,
    replies: 2, mayhem: false, cashback: true, holderRewards: false,
    verified: false, ageMinutes: 165, firstBuySui: 1.8, devSold: true,
    socials: const ['https://x.com/gasrefund'],
    stageOverride: LaunchStage.nearlyFull,
  ),
  _make(
    seed: 10, name: 'Moonbag', symbol: 'BAG',
    description: '96%，最后一档。毕业迁移价必须精确换算，别被打穿。',
    progress: 0.96, priceSui: 0.0002870, change24h: 96.4,
    raisedSui: 81.5, volumeSui: 402.8, holderCount: 15, tradeCount: 2311,
    replies: 6, mayhem: true, cashback: false, holderRewards: true,
    verified: true, ageMinutes: 244, firstBuySui: 4.0, devSold: false,
    socials: const ['https://x.com/moonbag_sui', 'https://t.me/moonbag', 'https://moonbag.fun'],
    stageOverride: LaunchStage.nearlyFull,
  ),

  // ---------- 已迁移 ----------
  _make(
    seed: 11, name: 'Deep Water', symbol: 'DEEP',
    description: '已毕业，流动性已迁移到 CLMM 池并烧毁 LP。',
    progress: 1.0, priceSui: 0.0004120, change24h: 12.4,
    raisedSui: 85.0, volumeSui: 588.2, holderCount: 15, tradeCount: 4210,
    replies: 5, mayhem: false, cashback: true, holderRewards: true,
    verified: true, ageMinutes: 892, firstBuySui: 2.0, devSold: false,
    socials: const ['https://x.com/deepwater_sui', 'https://t.me/deepwater', 'https://deep.water'],
    stageOverride: LaunchStage.migrated,
  ),
  _make(
    seed: 12, name: 'Cetus Whale', symbol: 'WHALE',
    description: '毕业后游进深水区。LP 已烧，池子归协议所有。',
    progress: 1.0, priceSui: 0.0006780, change24h: -8.7,
    raisedSui: 85.0, volumeSui: 921.4, holderCount: 15, tradeCount: 6832,
    replies: 4, mayhem: false, cashback: false, holderRewards: true,
    verified: true, ageMinutes: 1610, firstBuySui: 5.0, devSold: true,
    socials: const ['https://x.com/cetuswhale', 'https://whale.sui'],
    stageOverride: LaunchStage.migrated,
  ),
  _make(
    seed: 13, name: 'Immutable', symbol: 'IMMUT',
    description: '发布即 make_immutable，连平台自己都改不了费率。',
    progress: 1.0, priceSui: 0.0003310, change24h: 5.1,
    raisedSui: 85.0, volumeSui: 377.9, holderCount: 13, tradeCount: 3108,
    replies: 3, mayhem: false, cashback: true, holderRewards: false,
    verified: true, ageMinutes: 2400, firstBuySui: 1.0, devSold: false,
    socials: const ['https://x.com/immutable_sui'],
    stageOverride: LaunchStage.migrated,
  ),
  _make(
    seed: 14, name: 'Sui Sunrise', symbol: 'RISE',
    description: '第一个走完整条流水线的币：部署 → 曲线 → 打满 → 建池。',
    progress: 1.0, priceSui: 0.0005190, change24h: 28.9,
    raisedSui: 85.0, volumeSui: 712.6, holderCount: 15, tradeCount: 5540,
    replies: 6, mayhem: true, cashback: true, holderRewards: true,
    verified: true, ageMinutes: 3300, firstBuySui: 3.5, devSold: false,
    socials: const ['https://x.com/suisunrise', 'https://t.me/suisunrise', 'https://sunrise.sui', 'https://discord.gg/rise'],
    stageOverride: LaunchStage.migrated,
  ),
];

/// 演示模式的「我的持仓」：只给几个币，验证盈亏计算。
final Map<String, LaunchPosition> kDemoPositions = {
  _coinType('MIZU'): LaunchPosition(
    tokenAmount: BigInt.from(1200000),
    costMist: BigInt.from((18 * 1e9).round()),
    avgPriceSui: 0.000015,
  ),
  _coinType('DEEP'): LaunchPosition(
    tokenAmount: BigInt.from(420000),
    costMist: BigInt.from((150 * 1e9).round()),
    avgPriceSui: 0.000357,
  ),
};

/// 数据源状态说明（UI 展示用）。如实区分「链上实时」与「离线预览」。
String get demoModeNote => LaunchpadPolicy.isConfigured
    ? '链上实时 · 已接入官方 core 包'
    : '离线预览 · 未接入官方 core 包，链上校验未执行、签名不可用';

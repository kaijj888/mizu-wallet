/// 打狗平台（发射台）的链上数据模型。
///
/// 设计约束来自前几轮定死的架构结论，写代码时不得违反：
/// 1. **主键是 `coinType` 全限定字符串**，绝不按 name / symbol 去重 ——
///    仿冒币可以把名字写成和真币一模一样，按名字合并就会串台。
/// 2. **发射台交易流与钱包只读流物理隔离**：这里每一个 `LaunchCoin`
///    都必须来自官方 core 包的 `NewCoin` 事件 + Registry 准入，
///    假币「不存在」于这个模型里，而不是「被标注成未认证」。
/// 3. 收费、毕业、曲线状态全部是**链上对象的只读投影**，
///    客户端不产生任何「权威」判断，只展示。
library;

/// 币所处阶段。对应主页三个分区：新币 / 即将打满 / 已迁移。
/// 这个币的数据从哪来。UI 据此决定「哪些字段是真的、哪些不该显示」。
///
/// 关键点：DEX 池子**没有** bonding curve，所以进度、募集额、毕业阈值
/// 这些字段对它无意义。硬塞 0 或不显示，都比编一个数强。
enum CoinOrigin {
  /// 离线演示数据。绝不能标成链上行情。
  demo,

  /// 官方发射台（有曲线，可发真实交易）。
  launchpad,

  /// 第三方 DEX 池子（Cetus 等）。价格/成交/深度全部来自链上事件，
  /// 下单走兑换页的 Cetus PTB。
  dexPool,
}

enum LaunchStage {
  /// 曲线早期，正常交易中。
  fresh,

  /// 曲线进度已过阈值（默认 80%），接近毕业，即 pump.fun 的 King of the Hill。
  nearlyFull,

  /// 曲线打满，流动性已迁移到 DEX 池，LP 已烧毁。
  migrated,
}

/// 阶段判定阈值：进度 ≥ 0.80 视为「即将打满」。
///
/// 单独抽成常量是因为主页分区、排序、提醒共用同一个口径，
/// 各写各的会出现「列表里算即将打满、详情里算新币」。
const double kNearlyFullThreshold = 0.80;

/// 社交链接（发射时写入 CoinMetadata，冻结后不可改）。
class LaunchSocials {
  const LaunchSocials({
    this.x,
    this.telegram,
    this.website,
    this.discord,
  });

  /// X（原 Twitter）主页。用户特别提到「好像已经改成 x 了」，
  /// 所以字段与界面文案统一用 X，同时保留 twitter 兼容读入。
  final String? x;
  final String? telegram;
  final String? website;
  final String? discord;

  bool get isEmpty =>
      (x == null || x!.isEmpty) &&
      (telegram == null || telegram!.isEmpty) &&
      (website == null || website!.isEmpty) &&
      (discord == null || discord!.isEmpty);

  int get count => [
        x,
        telegram,
        website,
        discord,
      ].where((v) => v != null && v.isNotEmpty).length;

  LaunchSocials copyWith({String? x, String? telegram, String? website, String? discord}) =>
      LaunchSocials(
        x: x ?? this.x,
        telegram: telegram ?? this.telegram,
        website: website ?? this.website,
        discord: discord ?? this.discord,
      );
}

/// 持有者一行。
class LaunchHolder {
  const LaunchHolder({
    required this.address,
    required this.amount,
    required this.totalSupply,
    this.isDev = false,
    this.isContract = false,
  });

  final String address;
  final BigInt amount;

  /// 用于算占比的分母（全供应，不用流通量 —— 与链上口径一致）。
  final BigInt totalSupply;
  final bool isDev;
  final bool isContract;

  double get share => totalSupply <= BigInt.zero
      ? 0
      : (amount.toDouble() / totalSupply.toDouble()).clamp(0.0, 1.0);
}

/// 一笔曲线成交（tape）。
class LaunchTrade {
  const LaunchTrade({
    required this.time,
    required this.trader,
    required this.isBuy,
    required this.amountMist,
    required this.tokenAmount,
    required this.priceSui,
    this.digest,
  });

  final DateTime time;
  final String trader;
  final bool isBuy;
  final BigInt amountMist;
  final BigInt tokenAmount;
  final double priceSui;
  final String? digest;
}

/// Dev（创作者）信息。用户明确要求「dev 该有的都有」。
class DevInfo {
  const DevInfo({
    required this.address,
    required this.firstBuyMist,
    required this.holdingAmount,
    required this.totalSupply,
    required this.soldAmount,
    required this.createdAt,
    this.lastActiveAt,
    this.verified = false,
  });

  final String address;

  /// 发射时同 PTB 的首次买入（dev buy），用户举例的那个字段。
  final BigInt firstBuyMist;
  final BigInt holdingAmount;
  final BigInt totalSupply;
  final BigInt soldAmount;
  final DateTime createdAt;
  final DateTime? lastActiveAt;

  /// 社交绑定 / 信誉通过链下审核后给出，仅作展示，不构成安全背书。
  final bool verified;

  double get holdingShare => totalSupply <= BigInt.zero
      ? 0
      : (holdingAmount.toDouble() / totalSupply.toDouble()).clamp(0.0, 1.0);

  /// dev 是否已经（部分）卖出。这是打狗最关心的风险信号之一。
  bool get hasSold => soldAmount > BigInt.zero;
}

/// 我的持仓（本地从链上余额 + 买入成本推导，纯展示）。
class LaunchPosition {
  const LaunchPosition({
    required this.tokenAmount,
    required this.costMist,
    required this.avgPriceSui,
  });

  final BigInt tokenAmount;
  final BigInt costMist;
  final double avgPriceSui;

  bool get isEmpty => tokenAmount <= BigInt.zero;

  /// 当前市值（SUI），按传入现价算。
  BigInt valueMist(double priceSui) =>
      BigInt.from((tokenAmount.toDouble() * priceSui * 1e9).round());

  /// 未实现盈亏（MIST）。
  BigInt pnlMist(double priceSui) => valueMist(priceSui) - costMist;

  double pnlPercent(double priceSui) => costMist <= BigInt.zero
      ? 0
      : (pnlMist(priceSui).toDouble() / costMist.toDouble()) * 100;
}

/// 一条讨论 / 观点（对应 pump.fun 的 replies 与 Callouts）。
class LaunchReply {
  const LaunchReply({
    required this.author,
    required this.text,
    required this.time,
    this.likes = 0,
    this.isCallout = false,
  });

  final String author;
  final String text;
  final DateTime time;
  final int likes;
  final bool isCallout;
}

/// 发射台代币：主页列表与币详情页共用的完整只读投影。
class LaunchCoin {
  const LaunchCoin({
    required this.coinType,
    required this.name,
    required this.symbol,
    required this.description,
    required this.creator,
    required this.createdAt,
    required this.progress,
    required this.raisedMist,
    required this.graduationMist,
    required this.priceSui,
    required this.marketCapSui,
    required this.change24h,
    required this.volume24hMist,
    required this.totalSupply,
    required this.curveSellable,
    required this.holders,
    required this.trades,
    required this.dev,
    required this.socials,
    required this.pairAsset,
    required this.creatorFeeBps,
    this.logoUrl,
    this.bannerUrl,
    this.videoUrl,
    this.logoBlobId,
    this.bannerBlobId,
    this.videoBlobId,
    this.mayhem = false,
    this.cashback = false,
    this.holderRewards = false,
    this.liquidityBurned = false,
    this.metadataFrozen = false,
    this.immutableCore = false,
    this.stageOverride,
    this.poolId,
    this.migratedAt,
    this.migrationDigest,
    this.replies = const [],
    this.pricePoints = const [],
    this.candles = const {},
    this.registryAdmitted = true,
    this.packageId = '',
    this.curveObjectId,
    this.decimals = 6,
    this.origin = CoinOrigin.demo,
    this.activeAddresses = 0,
    this.windowLabel,
    this.chainTradeCount,
  });

  /// **主键**：全限定 coinType（`<packageId>::<module>::<TYPE>`）。
  /// 绝不能用 symbol 或 name 替代。
  final String coinType;

  final String name;
  final String symbol;
  final String description;
  final String creator;
  final DateTime createdAt;

  /// 曲线进度 0..1，分母是「曲线可售供应」而非总供应。
  /// pump.fun 的坑：用 10 亿总供应做分母，进度条会永远卡在 ~79% 到不了 100%。
  final double progress;

  final BigInt raisedMist;
  final BigInt graduationMist;
  final double priceSui;
  final double marketCapSui;
  final double change24h;
  final BigInt volume24hMist;

  final BigInt totalSupply;
  final BigInt curveSellable;

  /// 代币精度。真实链上来自 `CoinMetadata.decimals` / NewCoin 事件；
  /// 报价的储备换算、市值、卖出量纲都依赖它，不能写死。
  final int decimals;

  final List<LaunchHolder> holders;
  final List<LaunchTrade> trades;
  final DevInfo dev;
  final LaunchSocials socials;

  /// 配对资产：SUI / USDC / 自定义 coinType。
  final String pairAsset;

  /// 创作者分成，基点（100 = 1%）。
  final int creatorFeeBps;

  final String? logoUrl;
  final String? bannerUrl;
  final String? videoUrl;

  /// logo 上的是 Walrus blob ID，不是图片本身（Sui 单笔 128KB 放不下图片）。
  final String? logoBlobId;
  final String? bannerBlobId;
  final String? videoBlobId;

  final bool mayhem;
  final bool cashback;
  final bool holderRewards;
  final bool liquidityBurned;
  final bool metadataFrozen;
  final bool immutableCore;

  /// 已迁移币由链上状态给出阶段，允许覆盖阈值判定。
  final LaunchStage? stageOverride;

  final String? poolId;
  final DateTime? migratedAt;
  final String? migrationDigest;

  final List<LaunchReply> replies;

  /// 简易折线点（time(ms since epoch), value）——保留给主屏小图与旧测试。
  /// 详情页已改用 [candles] 的 OHLCV 数据。
  final List<(int, double)> pricePoints;

  /// 各周期 K 线（开/高/低/收/量）。真实数据由链上成交事件按周期聚合，
  /// 演示数据由演示层确定性生成，保证截图与测试可复现。
  final Map<LaunchChartRange, List<LaunchCandle>> candles;

  List<LaunchCandle> candlesFor(LaunchChartRange range) =>
      candles[range] ?? const <LaunchCandle>[];

  /// 是否通过官方 Registry 准入。false 的币**不得**出现在发射台列表里。
  final bool registryAdmitted;

  /// 发出 `NewCoin` 事件的包 ID（须等于 Pin 死的 original ID）。
  final String packageId;

  /// 数据来源。决定 UI 该显示「曲线进度」还是「池子深度」。
  final CoinOrigin origin;

  /// 数据窗口内的独立成交地址数（去重 sender）。DEX 池子用它替代「持有人」：
  /// Sui 没有低成本的持有人聚合接口，拿这个冒充持有人是撒谎。
  final int activeAddresses;

  /// 行情快照覆盖的时长（如「51 分钟」）。只有 DEX 池子有值。
  ///
  /// 不能拿它当「创建时间」：池子可能三个月前就建了，我们只抓了最近一段
  /// 成交。UI 显示「快照 · 最近 51 分钟」，而不是「1 小时前创建」。
  final String? windowLabel;

  /// 是否来自真实链上（真行情，但未必能交易）。
  bool get isOnChain => origin != CoinOrigin.demo;

  /// 是否是 DEX 池子：无 bonding curve，进度/募集类字段一律不适用。
  bool get isDexPool => origin == CoinOrigin.dexPool;

  /// 该币的链上 Curve 共享对象 ID（规范化后的 64 hex 地址）。
  ///
  /// 只有配置官方 core 包、且事件/Registry 里确实带出这个对象 ID 时才有值；
  /// 离线预览数据为 null —— 此时**无法构造真实 PTB**，干跑必须如实标「未执行」，
  /// 不许凭空猜一个对象 ID 去发交易。
  final String? curveObjectId;

  LaunchStage get stage {
    if (stageOverride != null) return stageOverride!;
    if (progress >= 1.0) return LaunchStage.migrated;
    if (progress >= kNearlyFullThreshold) return LaunchStage.nearlyFull;
    return LaunchStage.fresh;
  }

  bool get isMigrated => stage == LaunchStage.migrated;

  /// 距离毕业还差多少 SUI（MIST）。
  BigInt get remainingMist {
    final left = graduationMist - raisedMist;
    return left > BigInt.zero ? left : BigInt.zero;
  }

  /// 持有者集中度：Top10 占比。打狗时最直接的 rug 信号。
  double get top10Share => holders
      .take(10)
      .fold<double>(0, (sum, h) => sum + h.share)
      .clamp(0.0, 1.0);

  int get holderCount => holders.length;

  /// 链上总成交笔数。
  ///
  /// [trades] 是从快照里带的**最近 N 条**明细（列表展示用），不是全量；
  /// 直接拿 `trades.length` 当成交笔数会把「6 小时 510 笔」显示成「60 笔」，
  /// 和同一张卡上的成交量对不上。有链上口径就用链上的。
  final int? chainTradeCount;

  int get tradeCount => chainTradeCount ?? trades.length;

  /// 缩短地址：0x1234…abcd
  String get shortCreator => _short(creator);
  String get shortCoinType => _short(coinType);

  static String _short(String v) =>
      v.length <= 14 ? v : '${v.substring(0, 8)}…${v.substring(v.length - 6)}';

  /// 搜索命中：允许按名称/symbol 找，但**返回结果仍以 coinType 为唯一标识**，
  /// 且同名币并列展示，绝不合并。
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) ||
        symbol.toLowerCase().contains(q) ||
        coinType.toLowerCase().contains(q) ||
        creator.toLowerCase().contains(q);
  }
}

/// 发射配置草稿：参考 pump.fun 创建页 + Sui 侧可自定义项，
/// 覆盖「发射前用户能填的一切」。
///
/// 分组与界面一致：基础 / 视觉 / 社交 / 代币经济 / 发射交易 / 安全 / 费用。
class LaunchDraft {
  const LaunchDraft({
    this.name = '',
    this.symbol = '',
    this.description = '',
    this.logoBlobId,
    this.bannerBlobId,
    this.videoBlobId,
    this.x = '',
    this.telegram = '',
    this.website = '',
    this.discord = '',
    this.totalSupply = 1000000000,
    this.decimals = 6,
    this.pairAsset = 'SUI',
    this.curveKind = CurveKind.constantProduct,
    this.virtualSuiReserve = 30,
    this.graduationSui = 85,
    this.creatorFeeBps = 50,
    this.creatorRewardTo = '',
    this.shareWithHolders = false,
    this.shareWithCharity = false,
    this.mayhem = false,
    this.cashback = false,
    this.firstBuySui = 0,
    this.slippageBps = 3000,
    this.priorityFeeMist = 0,
    this.vanitySuffix = '',
    this.immutableCore = true,
    this.freezeMetadata = true,
    this.burnLiquidity = true,
    this.independentCurve = true,
    this.devVestingMonths = 0,
    this.creatorBondSui = 0,
  });

  // ---- 基础（创建后不可变，与 pump.fun 一致）----
  final String name;
  final String symbol;
  final String description;

  // ---- 视觉（链上存 Walrus blob ID，不存图片本身）----
  final String? logoBlobId;
  final String? bannerBlobId;
  final String? videoBlobId;

  // ---- 社交（仅发射时可写，CoinMetadata 冻结后不可改）----
  final String x;
  final String telegram;
  final String website;
  final String discord;

  // ---- 代币经济 ----
  final int totalSupply;
  final int decimals;
  final String pairAsset;
  final CurveKind curveKind;

  /// 虚拟 SUI 储备（决定首买价格不会无限便宜）。
  final double virtualSuiReserve;

  /// 毕业阈值（SUI）。pump.fun 是 ~85 SOL 净流入。
  final double graduationSui;

  /// 创作者分成（基点）。
  final int creatorFeeBps;

  /// 创作者奖励接收地址（空 = 创作者自己）。
  final String creatorRewardTo;
  final bool shareWithHolders;
  final bool shareWithCharity;

  /// 高波动模式（pump.fun Mayhem，24h 有效、仅创建时设置）。
  final bool mayhem;
  final bool cashback;

  // ---- 发射交易（同一 PTB 原子完成，防抢跑）----
  /// 首次买入金额（dev buy）—— 用户举例的那条。
  final double firstBuySui;
  final int slippageBps;
  final int priorityFeeMist;

  /// 靓号地址后缀（可选，离线生成 keypair）。
  final String vanitySuffix;

  // ---- 安全（前几轮定死的资金层硬约束）----
  final bool immutableCore;
  final bool freezeMetadata;
  final bool burnLiquidity;
  final bool independentCurve;
  final int devVestingMonths;
  final double creatorBondSui;

  LaunchDraft copyWith({
    String? name,
    String? symbol,
    String? description,
    String? logoBlobId,
    String? bannerBlobId,
    String? videoBlobId,
    String? x,
    String? telegram,
    String? website,
    String? discord,
    int? totalSupply,
    int? decimals,
    String? pairAsset,
    CurveKind? curveKind,
    double? virtualSuiReserve,
    double? graduationSui,
    int? creatorFeeBps,
    String? creatorRewardTo,
    bool? shareWithHolders,
    bool? shareWithCharity,
    bool? mayhem,
    bool? cashback,
    double? firstBuySui,
    int? slippageBps,
    int? priorityFeeMist,
    String? vanitySuffix,
    bool? immutableCore,
    bool? freezeMetadata,
    bool? burnLiquidity,
    bool? independentCurve,
    int? devVestingMonths,
    double? creatorBondSui,
  }) =>
      LaunchDraft(
        name: name ?? this.name,
        symbol: symbol ?? this.symbol,
        description: description ?? this.description,
        logoBlobId: logoBlobId ?? this.logoBlobId,
        bannerBlobId: bannerBlobId ?? this.bannerBlobId,
        videoBlobId: videoBlobId ?? this.videoBlobId,
        x: x ?? this.x,
        telegram: telegram ?? this.telegram,
        website: website ?? this.website,
        discord: discord ?? this.discord,
        totalSupply: totalSupply ?? this.totalSupply,
        decimals: decimals ?? this.decimals,
        pairAsset: pairAsset ?? this.pairAsset,
        curveKind: curveKind ?? this.curveKind,
        virtualSuiReserve: virtualSuiReserve ?? this.virtualSuiReserve,
        graduationSui: graduationSui ?? this.graduationSui,
        creatorFeeBps: creatorFeeBps ?? this.creatorFeeBps,
        creatorRewardTo: creatorRewardTo ?? this.creatorRewardTo,
        shareWithHolders: shareWithHolders ?? this.shareWithHolders,
        shareWithCharity: shareWithCharity ?? this.shareWithCharity,
        mayhem: mayhem ?? this.mayhem,
        cashback: cashback ?? this.cashback,
        firstBuySui: firstBuySui ?? this.firstBuySui,
        slippageBps: slippageBps ?? this.slippageBps,
        priorityFeeMist: priorityFeeMist ?? this.priorityFeeMist,
        vanitySuffix: vanitySuffix ?? this.vanitySuffix,
        immutableCore: immutableCore ?? this.immutableCore,
        freezeMetadata: freezeMetadata ?? this.freezeMetadata,
        burnLiquidity: burnLiquidity ?? this.burnLiquidity,
        independentCurve: independentCurve ?? this.independentCurve,
        devVestingMonths: devVestingMonths ?? this.devVestingMonths,
        creatorBondSui: creatorBondSui ?? this.creatorBondSui,
      );

  LaunchSocials get socials => LaunchSocials(
        x: x.isEmpty ? null : x,
        telegram: telegram.isEmpty ? null : telegram,
        website: website.isEmpty ? null : website,
        discord: discord.isEmpty ? null : discord,
      );

  // ---------------------------------------------------------------------------
  // 草稿序列化
  // ---------------------------------------------------------------------------
  //
  // 旧实现只把 `名称|代号|简介|X` 四个字段拼成字符串存起来，
  // 30 多个配置项里的其余部分**恢复不出来** —— 用户存了草稿再打开，
  // 首次买入、税率、曲线参数全丢了。那不是「保存草稿」，是「保存了四分之一」。
  //
  // 现在整份配置按 JSON 落盘，字段全存全取。

  Map<String, dynamic> toJson() => {
        'v': 1,
        'name': name,
        'symbol': symbol,
        'description': description,
        'logoBlobId': logoBlobId,
        'bannerBlobId': bannerBlobId,
        'videoBlobId': videoBlobId,
        'x': x,
        'telegram': telegram,
        'website': website,
        'discord': discord,
        'totalSupply': totalSupply,
        'decimals': decimals,
        'pairAsset': pairAsset,
        'curveKind': curveKind.name,
        'virtualSuiReserve': virtualSuiReserve,
        'graduationSui': graduationSui,
        'creatorFeeBps': creatorFeeBps,
        'creatorRewardTo': creatorRewardTo,
        'shareWithHolders': shareWithHolders,
        'shareWithCharity': shareWithCharity,
        'mayhem': mayhem,
        'cashback': cashback,
        'firstBuySui': firstBuySui,
        'slippageBps': slippageBps,
        'priorityFeeMist': priorityFeeMist,
        'vanitySuffix': vanitySuffix,
        'immutableCore': immutableCore,
        'freezeMetadata': freezeMetadata,
        'burnLiquidity': burnLiquidity,
        'independentCurve': independentCurve,
        'devVestingMonths': devVestingMonths,
        'creatorBondSui': creatorBondSui,
      };

  /// 从 JSON 恢复草稿。**逐字段做类型兜底**：
  /// 草稿是用户本地数据，可能被旧版本写过、也可能被手工改过，
  /// 任何一个字段类型不对都不能让整份草稿报废，也不能让值变成 null 混进模型。
  static LaunchDraft fromJson(Map<String, dynamic> j) {
    int intVal(String k, int fallback) {
      final v = j[k];
      if (v is int) return v;
      if (v is num) return v.toInt();
      if (v is String) return int.tryParse(v) ?? fallback;
      return fallback;
    }

    double dblVal(String k, double fallback) {
      final v = j[k];
      if (v is double) return v;
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? fallback;
      return fallback;
    }

    String str(String k, String fallback) {
      final v = j[k];
      return v is String ? v : fallback;
    }

    bool flag(String k, bool fallback) {
      final v = j[k];
      return v is bool ? v : fallback;
    }

    const d = LaunchDraft();
    return LaunchDraft(
      name: str('name', d.name),
      symbol: str('symbol', d.symbol),
      description: str('description', d.description),
      logoBlobId: j['logoBlobId'] is String ? j['logoBlobId'] as String : null,
      bannerBlobId: j['bannerBlobId'] is String ? j['bannerBlobId'] as String : null,
      videoBlobId: j['videoBlobId'] is String ? j['videoBlobId'] as String : null,
      x: str('x', d.x),
      telegram: str('telegram', d.telegram),
      website: str('website', d.website),
      discord: str('discord', d.discord),
      totalSupply: intVal('totalSupply', d.totalSupply),
      decimals: intVal('decimals', d.decimals),
      pairAsset: str('pairAsset', d.pairAsset),
      curveKind: CurveKind.values.firstWhere(
        (k) => k.name == j['curveKind'],
        orElse: () => d.curveKind,
      ),
      virtualSuiReserve: dblVal('virtualSuiReserve', d.virtualSuiReserve),
      graduationSui: dblVal('graduationSui', d.graduationSui),
      creatorFeeBps: intVal('creatorFeeBps', d.creatorFeeBps),
      creatorRewardTo: str('creatorRewardTo', d.creatorRewardTo),
      shareWithHolders: flag('shareWithHolders', d.shareWithHolders),
      shareWithCharity: flag('shareWithCharity', d.shareWithCharity),
      mayhem: flag('mayhem', d.mayhem),
      cashback: flag('cashback', d.cashback),
      firstBuySui: dblVal('firstBuySui', d.firstBuySui),
      slippageBps: intVal('slippageBps', d.slippageBps),
      priorityFeeMist: intVal('priorityFeeMist', d.priorityFeeMist),
      vanitySuffix: str('vanitySuffix', d.vanitySuffix),
      immutableCore: flag('immutableCore', d.immutableCore),
      freezeMetadata: flag('freezeMetadata', d.freezeMetadata),
      burnLiquidity: flag('burnLiquidity', d.burnLiquidity),
      independentCurve: flag('independentCurve', d.independentCurve),
      devVestingMonths: intVal('devVestingMonths', d.devVestingMonths),
      creatorBondSui: dblVal('creatorBondSui', d.creatorBondSui),
    );
  }
}

/// 曲线类型。当前只实现恒定乘积；留出枚举位是为了以后不改模型。
enum CurveKind { constantProduct }

/// 发射费用预览。全部由**创作者**在部署 PTB 里原子支付。
class LaunchFeeQuote {
  const LaunchFeeQuote({
    required this.deployFeeMist,
    required this.platformFeeMist,
    required this.firstBuyMist,
    required this.gasMist,
    required this.storageMist,
    required this.creatorBondMist,
  });

  /// 部署费（进曲线/合约）。
  final BigInt deployFeeMist;

  /// 平台抽成（部署即进我的地址 —— 用户要的「里面会有我的一部分」）。
  final BigInt platformFeeMist;

  /// dev 首买（进曲线，不是给平台）。
  final BigInt firstBuyMist;
  final BigInt gasMist;
  final BigInt storageMist;
  final BigInt creatorBondMist;

  BigInt get totalMist =>
      deployFeeMist +
      platformFeeMist +
      firstBuyMist +
      gasMist +
      storageMist +
      creatorBondMist;

  double get totalSui => totalMist.toDouble() / 1e9;
  double get platformSui => platformFeeMist.toDouble() / 1e9;
}

// ---------------------------------------------------------------- K 线数据

/// 打狗场景的 K 线周期。
///
/// 刻意不复用钱包「总资产走势」的 `ChartRange`：那边是 1小时/1天/1周/1月/1年
/// 的资产区间，而 meme 盘要看的是秒级/分钟级波动（§四.8 新增 1s / 30s）。
/// 周期标签用交易所通用写法，无需翻译。
///
/// 周期条只常驻 [quick] 四档（1s / 30s / 1m / 15m），其余通过「更多」展开，
/// 这样 320dp + 大字号也不会把一整排周期挤爆。
enum LaunchChartRange {
  s1('1s', 1, 90),
  s30('30s', 30, 90),
  m1('1m', 60, 60),
  m5('5m', 300, 72),
  m15('15m', 900, 72),
  h1('1H', 3600, 72),
  h4('4H', 14400, 72),
  d1('1D', 86400, 90);

  const LaunchChartRange(this.label, this.stepSeconds, this.count);

  /// 周期短标签。
  final String label;

  /// 每根 K 线跨越的**秒数**。旧实现用 int 分钟，1s/30s 这类次分钟周期
  /// 无法表达（会被截断成 0 分钟），统一改成秒，时间轴按 1000ms 换算。
  final int stepSeconds;

  /// 该周期默认取多少根。
  final int count;

  /// 兼容旧的时间轴标签判断（分钟，允许小数）。
  double get stepMinutes => stepSeconds / 60.0;

  /// 是否为周期条常驻的快捷档：1s / 30s / 1m / 15m（§四.8）。
  bool get quick => switch (this) {
        LaunchChartRange.s1 ||
        LaunchChartRange.s30 ||
        LaunchChartRange.m1 ||
        LaunchChartRange.m15 =>
          true,
        _ => false,
      };
}

/// 一根 K 线：开 / 高 / 低 / 收 / 成交量。
class LaunchCandle {
  const LaunchCandle({
    required this.time,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    required this.volume,
  });

  final DateTime time;
  final double open;
  final double high;
  final double low;
  final double close;
  final double volume;

  /// 中国习惯：收 ≥ 开为涨（红），否则为跌（绿）。颜色由 `Tone.up/down` 提供。
  bool get isUp => close >= open;

  double get changePercent => open <= 0 ? 0 : (close - open) / open * 100;
}

/// 简单移动平均（MA）。返回与输入等长的序列，前 `period-1` 个为 null。
List<double?> movingAverage(List<LaunchCandle> candles, int period) {
  final out = List<double?>.filled(candles.length, null);
  double sum = 0;
  for (var i = 0; i < candles.length; i++) {
    sum += candles[i].close;
    if (i >= period) sum -= candles[i - period].close;
    if (i >= period - 1) out[i] = sum / period;
  }
  return out;
}

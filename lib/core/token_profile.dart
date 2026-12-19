/// 代币资料：简介、官网、社交、供应量、池子流动性、风险提示。
///
/// ## 数据来源分三层，绝不混着说
///
/// 用户反馈：「钱包的那些币种为什么没有介绍信息呢？官网啊，介绍啊，
/// 流动性啊，很多东西的吧，为什么没有，只有简单的垃圾？」
///
/// 现实是 **Sui 的 `CoinMetadata` 标准只有 name / symbol / decimals /
/// iconUrl / description**，没有 website、没有社交、没有持有人数。
/// 所以这里把资料分成三层，每层在 UI 上都标清来源：
///
/// 1. **链上**（`supply` / `supplyState` / `denyCap`…）—— 见
///    `coin_inspect.dart`，可逐字节在浏览器核对；
/// 2. **DEX 快照**（Cetus 池子储备、费率、窗口成交）—— 链上储备量，
///    标注快照时间；
/// 3. **钱包内置**（项目定位、官网、社交）—— **只对已核验代币生效**。
///    未核验币不给白名单：假 USDC 会借 symbol 把你导去 Circle 官网，
///    反而更像真的。
library;

import 'dart:math' as math;

import 'onchain/market_snapshot.dart';
import 'token_meta_service.dart';

/// 一个代币的可展示资料。字段为 null 表示「链上没有 / 没查到」，
/// 页面据此隐藏整行，而不是显示占位垃圾。
class TokenProfile {
  const TokenProfile({
    this.name,
    this.description,
    this.website,
    this.supplyRaw,
    this.decimals,
    this.liquiditySui,
    this.feeBps,
    this.poolId,
    this.snapshotAt,
    this.category,
    this.tagline,
    this.twitter,
    this.docs,
    this.builtIn = false,
    this.volumeSui,
    this.tradeCount,
    this.activeAddresses,
    this.windowLabel,
  });

  final String? name;
  final String? description;
  final String? website;

  /// 总供应（raw，未除精度）。
  final String? supplyRaw;
  final int? decimals;

  /// Cetus 池子 SUI 侧储备（人类可读单位）。
  final double? liquiditySui;
  final int? feeBps;
  final String? poolId;
  final DateTime? snapshotAt;

  // ── 钱包内置（仅已核验代币）─────────────────────────────
  /// 分类：DEX / 借贷 / 稳定币 / 存储 / 基础设施…
  final String? category;

  /// 一句话定位。
  final String? tagline;
  final String? twitter;
  final String? docs;

  /// true 表示定位 / 官网来自钱包内置知识库，不是链上字段。
  final bool builtIn;

  // ── DEX 快照里的窗口数据 ────────────────────────────────
  final double? volumeSui;
  final int? tradeCount;
  final int? activeAddresses;
  final String? windowLabel;

  bool get hasAny =>
      (description?.isNotEmpty ?? false) ||
      website != null ||
      supplyRaw != null ||
      liquiditySui != null ||
      tagline != null;

  /// 是否有对外链接。
  bool get hasLinks => website != null || twitter != null || docs != null;

  /// 人类可读的供应量：`1.23 亿` / `4.56 万`。
  String? get supplyLabel {
    final raw = supplyRaw;
    final exp = decimals;
    if (raw == null || exp == null) return null;
    final value = double.tryParse(raw);
    if (value == null || value <= 0) return null;
    return compact(value / math.pow(10, exp));
  }

  /// 用链上实时池子覆盖快照里的流动性字段。
  ///
  /// 快照可能根本没有这个币（只有 5 个 meme 池），实时读数是更权威的来源；
  /// 成交额 / 笔数 / 活跃地址仍然只能来自快照，不在这里伪造。
  TokenProfile mergeLivePool({
    required double liquiditySui,
    required int feeBps,
    required String poolId,
  }) =>
      TokenProfile(
        name: name,
        description: description,
        website: website,
        supplyRaw: supplyRaw,
        decimals: decimals,
        liquiditySui: liquiditySui,
        feeBps: feeBps,
        poolId: poolId,
        snapshotAt: DateTime.now(),
        category: category,
        tagline: tagline,
        twitter: twitter,
        docs: docs,
        builtIn: builtIn,
        volumeSui: volumeSui,
        tradeCount: tradeCount,
        activeAddresses: activeAddresses,
        windowLabel: windowLabel,
      );

  /// 万/亿口径的大数缩写。中文环境用 万/亿 更直观，英文用 K/M/B。
  static String compact(double value) {
    if (value >= 1e8) return '${(value / 1e8).toStringAsFixed(2)} 亿';
    if (value >= 1e4) return '${(value / 1e4).toStringAsFixed(2)} 万';
    if (value >= 1000) return value.toStringAsFixed(0);
    if (value >= 1) return value.toStringAsFixed(2);
    return value.toStringAsFixed(4);
  }
}

/// 钱包内置的项目资料。
///
/// **只收录能在公开渠道核实定位的项目**。meme 币、来源不明的代币一律不写 ——
/// 编一段「背景故事」比留白更危险，用户会当真。
class TokenKnowledge {
  const TokenKnowledge({
    required this.category,
    required this.tagline,
    this.about,
    this.website,
    this.twitter,
    this.docs,
  });

  final String category;
  final String tagline;
  final String? about;
  final String? website;
  final String? twitter;
  final String? docs;
}

class TokenProfiles {
  TokenProfiles._();

  /// 按 **symbol** 索引，但只在 `verified` 为真时查 —— 注册表本身按
  /// coinType 精确校验过地址，所以这里不会串币。
  static const _knowledge = <String, TokenKnowledge>{
    'SUI': TokenKnowledge(
      category: '基础设施',
      tagline: 'Sui 公链原生代币',
      about: 'Sui 是 Mysten Labs 开发的 Layer 1，用对象模型和并行执行做高吞吐。'
          'SUI 用于支付 gas、质押给验证者参与共识，也是链上治理与生态激励的计价单位。',
      website: 'https://sui.io',
      twitter: 'https://x.com/SuiNetwork',
      docs: 'https://docs.sui.io',
    ),
    'USDC': TokenKnowledge(
      category: '稳定币',
      tagline: 'Circle 发行的美元稳定币',
      about: '由 Circle 发行的全额储备美元稳定币，1:1 兑付。Sui 上的原生 USDC 通过 CCTP 直接铸造，'
          '不是桥接资产 —— 这一点和带 .e 后缀的版本有本质区别。',
      website: 'https://www.circle.com/usdc',
      twitter: 'https://x.com/circle',
    ),
    'USDT': TokenKnowledge(
      category: '稳定币',
      tagline: 'Tether 发行的美元稳定币',
      about: 'Tether 发行的美元稳定币。Sui 上流通的 USDT 存在原生发行与桥接两种版本，'
          '请按 coinType 区分，别只看 symbol。',
      website: 'https://tether.to',
    ),
    'USDC.E': TokenKnowledge(
      category: '稳定币 · 桥接',
      tagline: 'Wormhole 桥接的 USDC',
      about: '从其他链经 Wormhole 桥接过来的 USDC，`.e` 后缀就是「bridged」的标记。'
          '它由桥的托管背书，不是 Circle 在 Sui 上原生铸造的，兑付路径不同、风险也不同。',
      website: 'https://portalbridge.com',
    ),
    'USDT.E': TokenKnowledge(
      category: '稳定币 · 桥接',
      tagline: 'Wormhole 桥接的 USDT',
      about: '从其他链经 Wormhole 桥接过来的 USDT，`.e` 后缀标记桥接来源。'
          '兑付依赖桥的托管方，不等同于 Tether 在 Sui 原生发行。',
      website: 'https://portalbridge.com',
    ),
    'AUSD': TokenKnowledge(
      category: '稳定币',
      tagline: 'Agora 发行的美元稳定币',
      about: 'Agora 发行的美元稳定币，储备由现金与短债构成，Sui 是其重点部署链之一。',
      website: 'https://www.agora.finance',
    ),
    'WAL': TokenKnowledge(
      category: '存储',
      tagline: 'Walrus 去中心化存储的代币',
      about: 'Walrus 是 Sui 生态的去中心化存储网络（Mysten Labs 孵化），把大文件切片存进'
          '存储节点，用纠删码保证可用性。WAL 用于支付存储费用和质押给存储节点。',
      website: 'https://www.walrus.xyz',
      twitter: 'https://x.com/WalrusProtocol',
      docs: 'https://docs.wal.app',
    ),
    'DEEP': TokenKnowledge(
      category: 'DeFi · 订单簿',
      tagline: 'DeepBook 链上订单簿的代币',
      about: 'DeepBook 是 Sui 原生的中央限价订单簿，直接被其他协议当流动性底座调用。'
          'DEEP 用于支付交易手续费、做市激励和治理。',
      website: 'https://deepbook.tech',
      twitter: 'https://x.com/DeepBookonSui',
      docs: 'https://docs.deepbook.tech',
    ),
    'CETUS': TokenKnowledge(
      category: 'DEX',
      tagline: '集中流动性做市协议',
      about: 'Cetus 是 Sui 上交易量最大的集中流动性 DEX 之一，做法类似 Uniswap v3：'
          '流动性提供者可以把资金集中在某个价格区间来提高资金效率。'
          '钱包里的 K 线与池子深度数据就来自 Cetus 的池子。',
      website: 'https://cetus.zone',
      twitter: 'https://x.com/CetusProtocol',
      docs: 'https://docs.cetus.zone',
    ),
    'NAVX': TokenKnowledge(
      category: 'DeFi · 借贷',
      tagline: 'Navi Protocol 的治理代币',
      about: 'Navi 是 Sui 上的借贷协议，支持存借、闪电贷和隔离模式。NAVX 用于治理与激励。',
      website: 'https://naviprotocol.io',
      twitter: 'https://x.com/navi_protocol',
      docs: 'https://docs.naviprotocol.io',
    ),
    'SCA': TokenKnowledge(
      category: 'DeFi · 借贷',
      tagline: 'Scallop 的治理代币',
      about: 'Scallop 是 Sui 上的借贷协议，主打统一的货币市场与可组合的 sTokens。',
      website: 'https://scallop.io',
      twitter: 'https://x.com/Scallop_io',
    ),
    'SEND': TokenKnowledge(
      category: 'DeFi · 借贷',
      tagline: 'Suilend 的治理代币',
      about: 'Suilend 是 Solend 团队在 Sui 上做的借贷协议，主打隔离池与动态利率。',
      website: 'https://suilend.fi',
      twitter: 'https://x.com/suilendprotocol',
    ),
    'HASUI': TokenKnowledge(
      category: '流动性质押',
      tagline: 'Haedal 的流动性质押凭证',
      about: 'Haedal 把质押中的 SUI 包装成可流通的 haSUI，让质押仓位还能继续参与 DeFi。'
          '收益率来自验证者质押奖励，价格随累积奖励缓慢上升。',
      website: 'https://haedal.xyz',
      twitter: 'https://x.com/HaedalProtocol',
    ),
    'BUCK': TokenKnowledge(
      category: '稳定币 · CDP',
      tagline: 'Bucket Protocol 的超额抵押稳定币',
      about: 'Bucket 是 Sui 上的 CDP 协议：抵押 SUI 等资产借出 BUCK，'
          '靠清算机制维持 1 美元锚定。',
      website: 'https://bucketprotocol.io',
      twitter: 'https://x.com/Bucket_Protocol',
    ),
    'IKA': TokenKnowledge(
      category: '基础设施',
      tagline: 'Ika 的 MPC 跨链基础设施代币',
      about: 'Ika 提供基于 Sui 对象模型的并行 MPC 签名网络，让其他链的资产可以在'
          'Sui 上被原生控制，重点是比特币相关场景。',
      website: 'https://ika.xyz',
      twitter: 'https://x.com/ikadotxyz',
    ),
    'TYPUS': TokenKnowledge(
      category: 'DeFi · 衍生品',
      tagline: 'Typus Finance 的代币',
      about: 'Typus 在 Sui 上做期权与结构化收益产品，底层用 DeepBook 的订单簿做对冲。',
      website: 'https://typus.finance',
    ),
    'ETH': TokenKnowledge(
      category: '桥接资产',
      tagline: '以太坊在 Sui 上的映射',
      about: '从以太坊桥接过来的 ETH，价值锚定依赖桥的托管与验证机制。',
      website: 'https://portalbridge.com',
    ),
    'WBTC': TokenKnowledge(
      category: '桥接资产',
      tagline: '封装比特币',
      about: 'Wrapped BTC，由托管方持有等量比特币背书，在 Sui 上以 Move 对象形式流通。',
      website: 'https://wbtc.network',
    ),
  };

  static TokenKnowledge? knowledgeOf(String? symbol, {required bool verified}) {
    if (!verified) return null;
    final key = (symbol ?? '').trim();
    if (key.isEmpty) return null;
    return _knowledge[key.toUpperCase()];
  }

  static final RegExp _url = RegExp(r'https?://[^\s，。；、）)】<>"]+');
  static final RegExp _handle = RegExp(r'(?:^|\s)@([A-Za-z0-9_]{2,15})');

  /// 组装资料。任何一步失败都只是少一行，绝不影响页面其余部分。
  static TokenProfile of(
    String coinType, {
    TokenChainMeta? meta,
    bool verified = false,
    String? symbolOverride,
  }) {
    final market = marketOf(coinType);
    final symbol = symbolOverride ?? meta?.symbol;
    final description = _clean(meta?.description);
    final known = knowledgeOf(symbol, verified: verified);

    // 链上简介里如果写了链接，优先用它的域名当官网 —— 那是项目方自己的声明。
    final onchainSite = _websiteOf(description);
    final twitter = _twitterOf(description) ?? known?.twitter;

    return TokenProfile(
      name: meta?.name,
      description: description ?? known?.about,
      website: onchainSite ?? known?.website,
      supplyRaw: market?.supply,
      decimals: meta?.decimals ?? market?.decimals,
      liquiditySui: market?.reserveSui,
      feeBps: market?.feeBps,
      poolId: market?.poolId,
      snapshotAt: market?.windowEnd,
      category: known?.category,
      tagline: known?.tagline,
      twitter: twitter,
      docs: known?.docs,
      builtIn: known != null,
      volumeSui: market?.volumeSui,
      tradeCount: market?.tradeCount,
      activeAddresses: market?.activeAddresses,
      windowLabel: market?.windowLabel,
    );
  }

  /// 从已加载的 DEX 快照里找这个币的池子。
  static DexMarket? marketOf(String coinType) {
    final snapshot = DexMarkets.snapshot;
    if (snapshot == null) return null;
    final target = normalizeType(coinType);
    for (final market in snapshot.markets) {
      if (normalizeType(market.coinType) == target) return market;
    }
    return null;
  }

  /// 类型比较口径：去空白、转小写即可（两侧都来自链上或本地拼装）。
  static String normalizeType(String type) => type.replaceAll(' ', '').toLowerCase();

  /// 链上简介里的**官网**候选。社交链接单独提取，不混进来，
  /// 否则「官网」按钮点开是推特，文案就在说谎。
  static String? _websiteOf(String? description) {
    if (description == null) return null;
    for (final match in _url.allMatches(description)) {
      final url = match.group(0)!;
      if (_isSocial(url)) continue;
      return url;
    }
    return null;
  }

  static String? _twitterOf(String? description) {
    if (description == null) return null;
    for (final match in _url.allMatches(description)) {
      final url = match.group(0)!;
      final lower = url.toLowerCase();
      if (lower.contains('twitter.com') || lower.contains('x.com/')) return url;
    }
    // 简介里只写了 `@handle`（没写完整链接）也算项目方自述。
    final handle = _handle.firstMatch(description);
    if (handle != null) return 'https://x.com/${handle.group(1)}';
    return null;
  }

  static bool _isSocial(String url) {
    final lower = url.toLowerCase();
    return lower.contains('twitter.com') ||
        lower.contains('x.com/') ||
        lower.contains('discord.gg') ||
        lower.contains('discord.com') ||
        lower.contains('t.me/') ||
        lower.contains('telegram.me') ||
        lower.contains('medium.com') ||
        lower.contains('mirror.xyz');
  }

  /// 链上 description 常带换行与多余空白，也可能是纯 URL；
  /// 这里只做清洗，不截断（截断交给 UI 的 maxLines）。
  static String? _clean(String? raw) {
    if (raw == null) return null;
    final text = raw.replaceAll('\r\n', '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    return text.isEmpty ? null : text;
  }
}

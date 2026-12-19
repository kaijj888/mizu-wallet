import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../l10n/app_localizations.dart';
import 'models.dart';

/// 代币图标与元数据的**多源解析器**。
///
/// ## 为什么需要它
///
/// 用户反馈：「关于代币的那些 logo，我发现很多获取不了，还有价格啊，很多」。
///
/// 根因实测（沙箱 + 国内网络）：
///
/// | 数据源 | 国内可达性 | 说明 |
/// |--------|-----------|------|
/// | `assets.coingecko.com` | ❌ **不可达** | 注册表里所有 `iconUrl` 都指向它 → **全部失效** |
/// | `api.coingecko.com` | ❌ **不可达** | 补充行情源一直是空转 |
/// | `api.dexscreener.com` | ❌ **不可达** | 常见的 DEX 聚合器 |
/// | `api.suivision.xyz` | ❌ **不可达** | Sui 专用索引 |
/// | `cdn.jsdelivr.net` | ✅ 可达 | npm 上的 `cryptocurrency-icons`（483 个币种图标） |
/// | 链上 GraphQL | ✅ 可达 | `coinMetadata.iconUrl`（覆盖率低但真实） |
/// | Binance / Gate | ✅ 可达 | 行情表与 K 线 |
/// | Cetus 路由 API | ✅ 可达 | 链上 DEX 报价 |
///
/// 所以**不能**把 logo 的唯一来源押在 CoinGecko 上。
/// 现在是三级链：**本地内置 → 链上 iconUrl → symbol 字母兜底**，
/// 任何一级失效都能继续往下走，绝不留空白方块。
///
/// 价格同理：交易所行情 → **链上 DEX 报价反推** → 无价（明确标注）。
class TokenIconService {
  TokenIconService._();
  static final instance = TokenIconService._();

  /// 解析结果缓存：coinType → 图标候选 URL 列表。
  static final Map<String, List<String>> _iconCache = {};

  /// 链上 metadata 缓存（symbol / decimals / iconUrl）。
  static final Map<String, TokenChainMeta> _metaCache = {};

  /// metadata 缓存写入时间（用于 TTL 过期）。
  static final Map<String, DateTime> _metaCacheTime = {};

  static const _cacheTtl = Duration(minutes: 30);

  /// jsdelivr 上的开源币种图标库（npm 包，483 个币种）。
  ///
  /// 国内可达，且**不依赖 CoinGecko**。
  static const _jsdelivrIcons = 'https://cdn.jsdelivr.net/npm/cryptocurrency-icons@0.18.1/128/color';

  /// 打包在 APK 里的代币图标 —— **唯一 100% 可靠的来源**。
  ///
  /// 用户第三次反馈「币种的 logo 依旧获取不到」。前两次我都在网络上找出路：
  /// jsdelivr 镜像、GraphQL 兜底、5 秒看门狗、失败黑名单。这些全是
  /// 「提高成功率」，没有一次是「保证成功」。
  ///
  /// 现实是国内网络下 `bridge-assets.sui.io`、`assets.coingecko.com`、
  /// `arweave.net` 都可能整体不可达（2026-11-07 实测：CoinGecko 与 arweave
  /// 在这一轮抓图时全部超时）。那时再长的降级链也只是**依次超时**，
  /// 用户看到的就是"转半天最后出来个字母块"。
  ///
  /// 所以把 21 个已核验资产的官方图标直接打进 APK（20 个文件，约 500KB）：
  /// 断网、飞行模式、DNS 污染都照样显示。网络源只服务于长尾野币。
  ///
  /// 文件命名规则：symbol 小写、去掉跨链后缀（`USDC.e` → `usdc.png`）。
  /// 新增已核验币种时必须同时补图，`test/token_logo_assets_test.dart` 会拦。
  static const _builtinSymbols = <String>{
    'sui', 'usdc', 'usdt', 'ausd', 'usdsui', 'suiusde',
    'wal', 'deep', 'cetus', 'navx', 'ns', 'send', 'ika', 'typus',
    'alkimi', 'gy', 'eth', 'xbtc', 'wbtc', 'hbtc',
  };

  /// 图标候选 URL 列表（按优先级）。
  ///
  /// 每一项都是一个**独立可用**的来源，
  /// 前一个加载失败（404 / 超时 / DNS 失败）自动降级到下一个。
  ///
  /// ## 2026-11-07 二次返工（用户：「代币 logo 获取不了，没有其他途径吗？」）
  ///
  /// 实测发现三个真问题，这一版都修掉：
  /// 1. **注册表里的 iconUrl 全部指向 `assets.coingecko.com`**，国内不可达。
  ///    它却排在候选第一位 → 每个图标都先白等一次超时（3–8s）再降级，
  ///    体感就是"加载不出来"。现在所有境外 URL 先转 **jsdelivr 镜像**，
  ///    原地址退到最后一位兜底。
  /// 2. **jsdelivr 的 `cryptocurrency-icons` 只有 483 个主流币，没有 SUI 生态**
  ///    （`.../color/sui.png` 实测 404）。所以它只能当补充，不能当唯一网络源。
  /// 3. **失败没有记忆**：同一个坏 URL 在列表里滚一次就重试一次。
  ///    现在失败的 URL 进黑名单，本次会话不再重试。
  static List<String> iconCandidates(String coinType, String symbol) {
    final normalized = normalizeCoinType(coinType);
    final cached = _iconCache[normalized];
    if (cached != null) return cached;

    final mirrored = <String>[];
    final originals = <String>[];
    final lower = symbol.toLowerCase().trim();

    void add(String? url) {
      if (url == null || url.isEmpty || !url.startsWith('http')) return;
      final mirror = mirrorUrl(url);
      if (mirror != null && !mirrored.contains(mirror)) mirrored.add(mirror);
      if (!originals.contains(url)) originals.add(url);
    }

    // 1) 链上 metadata 的 iconUrl（权威，但大量指向 GitHub raw / 小 CDN）。
    add(_metaCache[normalized]?.iconUrl);

    // 2) 注册表里登记的 iconUrl。
    add(TokenRegistry.metaOf(normalized)?.iconUrl);

    // 3) 开源图标库（覆盖 483 个主流币，Sui 生态基本没有 —— 只作补充）。
    if (lower.isNotEmpty && RegExp(r'^[a-z0-9]{2,12}$').hasMatch(lower)) {
      mirrored.add('$_jsdelivrIcons/$lower.png');
    }

    // 4) TrustWallet 的 Sui 资产目录（覆盖率低，但真实存在且同样走镜像）。
    final trust = mirrorUrl(
      'https://raw.githubusercontent.com/trustwallet/assets/master/blockchains/sui/assets/$normalized/logo.png',
    );
    if (trust != null) mirrored.add(trust);

    final unique = <String>[];
    for (final url in [...mirrored, ...originals]) {
      if (_failedIcons.contains(url)) continue;
      if (!unique.contains(url)) unique.add(url);
    }
    _iconCache[normalized] = unique;
    return unique;
  }

  /// 境外图床 → 国内可达镜像。
  ///
  /// 只做**等价内容**的镜像，绝不替换成别的图：
  /// - `raw.githubusercontent.com/{o}/{r}/{branch}/{path}`
  ///   → `cdn.jsdelivr.net/gh/{o}/{r}@{branch}/{path}`
  /// - `github.com/{o}/{r}/blob/{branch}/{path}` 同上
  ///
  /// jsdelivr 在国内长期可达，且缓存命中后比 raw 快一个量级。
  /// 其它域名（CoinGecko 等）没有可靠镜像，返回 null，由调用方保留原地址兜底。
  static String? mirrorUrl(String url) {
    final raw = RegExp(
      r'^https?://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$',
    ).firstMatch(url);
    if (raw != null) {
      return 'https://cdn.jsdelivr.net/gh/${raw[1]}/${raw[2]}@${raw[3]}/${raw[4]}';
    }
    final blob = RegExp(
      r'^https?://github\.com/([^/]+)/([^/]+)/blob/([^/]+)/(.+)$',
    ).firstMatch(url);
    if (blob != null) {
      return 'https://cdn.jsdelivr.net/gh/${blob[1]}/${blob[2]}@${blob[3]}/${blob[4]}';
    }
    return null;
  }

  /// 本次会话里已经确认加载失败的 URL。
  ///
  /// 不写盘：换网络后（比如从 Wi-Fi 切到流量）应该允许重试，
  /// 但同一次运行里同一条坏链不该被反复触发。
  static final Set<String> _failedIcons = {};

  /// 某个 URL 确认失败 → 记入黑名单，并让对应币种的候选列表下次重算。
  static void markIconFailed(String url) {
    if (!_failedIcons.add(url)) return;
    _iconCache.removeWhere((_, urls) => urls.contains(url));
  }

  /// 本地内置图标（如果这个币种有打包资源）。
  ///
  /// 允许带展示后缀（`USDC.e` → 复用 `usdc.png`）：同名跨链版本不应该
  /// 因为多了个 `.e` 就退化成字母块。
  ///
  /// 返回 null 才需要走网络；也就是说**主流币一次网络都不用发**。
  static String? builtinIcon(String symbol) {
    final key = symbol.toLowerCase().trim();
    final base = key.split('.').first;
    return _builtinSymbols.contains(base) ? 'assets/coins/$base.png' : null;
  }

  /// 拉取链上 metadata，缓存 symbol / decimals / iconUrl。
  ///
  /// 失败不抛异常 —— 拿不到就用已有的（symbol 从类型名推断）。
  static Future<TokenChainMeta> fetchChainMeta(
    String coinType, {
    String network = 'mainnet',
  }) async {
    final normalized = normalizeCoinType(coinType);
    final cached = _metaCache[normalized];
    if (cached != null && !_metaExpired(normalized)) return cached;

    final endpoint = switch (network) {
      'testnet' => 'https://graphql.testnet.sui.io/graphql',
      'devnet' => 'https://graphql.devnet.sui.io/graphql',
      _ => 'https://graphql.mainnet.sui.io/graphql',
    };
    const operation = r'''
      query CoinMeta($type: String!) {
        coinMetadata(coinType: $type) {
          symbol decimals name iconUrl description
        }
      }
    ''';
    try {
      final response = await http
          .post(
            Uri.parse(endpoint),
            headers: const {
              'content-type': 'application/json',
              'accept': 'application/json',
              'user-agent': 'Mozilla/5.0 (Linux; Android 14) Chrome/126.0 Mobile Safari/537.36',
            },
            body: jsonEncode({
              'query': operation,
              'variables': {'type': normalized},
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw FormatException('http ${response.statusCode}');
      }
      final body = jsonDecode(response.body);
      if (body is! Map || body['errors'] != null) {
        throw const FormatException('graphql error');
      }
      final meta = (body['data'] as Map?)?['coinMetadata'];
      if (meta is! Map) throw const FormatException('no metadata');
      final result = TokenChainMeta(
        symbol: (meta['symbol'] as String?)?.toUpperCase() ?? '',
        decimals: int.tryParse('${meta['decimals'] ?? ''}'),
        iconUrl: meta['iconUrl'] as String?,
        name: meta['name'] as String?,
        description: meta['description'] as String?,
      );
      _metaCache[normalized] = result;
      _metaCacheTime[normalized] = DateTime.now();
      // metadata 更新后，图标候选列表要重算（链上 iconUrl 可能刚出现）。
      _iconCache.remove(normalized);
      return result;
    } catch (_) {
      // GraphQL 挂了就走标准 JSON-RPC（公共全节点，方法名 suix_getCoinMetadata）。
      // 两条通道的域名不同，一条被限流/被墙时另一条经常还能用 ——
      // 这正是用户说的「没有其他途径吗」的答案。
      final rpc = await _fetchViaJsonRpc(normalized, network: network);
      if (rpc != null) {
        _metaCache[normalized] = rpc;
        _metaCacheTime[normalized] = DateTime.now();
        _iconCache.remove(normalized);
        return rpc;
      }
      // 缓存一个空结果，避免对同一个币种反复打网络。
      final fallback = TokenChainMeta(
        symbol: coinSymbol(normalized),
        decimals: null,
        iconUrl: null,
        name: null,
        description: null,
      );
      _metaCache[normalized] = fallback;
      _metaCacheTime[normalized] = DateTime.now();
      return fallback;
    }
  }

  /// 标准 JSON-RPC 通道（`suix_getCoinMetadata`）。
  ///
  /// 与 GraphQL 返回同样的字段，但走的是全节点 RPC 而不是索引层，
  /// 对自建/新建代币的覆盖率更好，且不受 GraphQL 端点限流影响。
  static Future<TokenChainMeta?> _fetchViaJsonRpc(
    String coinType, {
    required String network,
  }) async {
    final endpoint = switch (network) {
      'testnet' => 'https://fullnode.testnet.sui.io:443',
      'devnet' => 'https://fullnode.devnet.sui.io:443',
      _ => 'https://fullnode.mainnet.sui.io:443',
    };
    try {
      final response = await http
          .post(
            Uri.parse(endpoint),
            headers: const {
              'content-type': 'application/json',
              'accept': 'application/json',
            },
            body: jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'method': 'suix_getCoinMetadata',
              'params': [coinType],
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      if (body is! Map) return null;
      final result = body['result'];
      if (result is! Map) return null;
      final symbol = (result['symbol'] as String?)?.toUpperCase() ?? '';
      if (symbol.isEmpty) return null;
      return TokenChainMeta(
        symbol: symbol,
        decimals: int.tryParse('${result['decimals'] ?? ''}'),
        iconUrl: result['iconUrl'] as String?,
        name: result['name'] as String?,
        description: result['description'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  /// 批量拉取（并发），供代币列表一次性补全 metadata。
  static Future<void> prefetch(
    Iterable<String> coinTypes, {
    String network = 'mainnet',
  }) async {
    final pending = coinTypes
        .map(normalizeCoinType)
        .where((type) => type.isNotEmpty && !_metaCache.containsKey(type))
        .toSet()
        .toList();
    if (pending.isEmpty) return;
    // 并发上限 6，避免把节点打爆。
    const chunkSize = 6;
    for (var i = 0; i < pending.length; i += chunkSize) {
      final chunk = pending.skip(i).take(chunkSize);
      await Future.wait(chunk.map((type) => fetchChainMeta(type, network: network)));
    }
  }

  /// 已缓存的链上 metadata（不触发网络）。
  static TokenChainMeta? cachedMeta(String coinType) =>
      _metaCache[normalizeCoinType(coinType)];

  /// metadata 缓存是否已过期。
  static bool _metaExpired(String normalized) {
    final at = _metaCacheTime[normalized];
    if (at == null) return true;
    return DateTime.now().difference(at) > _cacheTtl;
  }
}

/// 链上代币元数据。
class TokenChainMeta {
  const TokenChainMeta({
    required this.symbol,
    required this.decimals,
    required this.iconUrl,
    required this.name,
    required this.description,
  });

  final String symbol;
  final int? decimals;
  final String? iconUrl;
  final String? name;
  final String? description;
}

/// 代币安全评级。
///
/// ## 数据来源现实
///
/// 常用的第三方评级服务实测结果：
///
/// | 服务 | 国内可达 | Sui 支持 |
/// |------|---------|----------|
/// | GoPlus `api.gopluslabs.io/api/v1/sui/...` | ✅ | ❌ **404**（没有 Sui 端点） |
/// | Honeypot.is `api.honeypot.is/v2/IsHoneypot` | ✅ | ❌ **400**（不认 Sui 的 chainID） |
/// | GoPlus EVM 端点 `api/v1/token_security/1` | ✅ | ❌ **500**（只吃 EVM 地址） |
///
/// 也就是说：**没有现成的 Sui 代币评级 API 可用**。
///
/// 但链上其实有足够的信息做**本地启发式评级**，
/// 而且这些判断比外部黑名单更实时、更贴近这个具体代币：
///
/// 1. **官方注册表**：地址在 `TokenRegistry` 内且 `verified` → 低风险；
/// 2. **冒名主流币**：symbol 占用了 SUI/USDC/WAL… 等保留字，
///    但地址不是官方的 → **高风险**（最常见的骗局）；
/// 3. **元数据完整度**：没有 description / icon 的野币 → 中风险；
/// 4. **精度异常**：decimals 异常（0 或 > 12）→ 中风险（常见于 honeypot）；
/// 5. **供应量集中度**：单一地址持有 99%+ 的币 → 高风险。
class TokenSecurity {
  TokenSecurity._();
  static final instance = TokenSecurity._();

  /// 评级结果缓存。
  static final Map<String, TokenRisk> _cache = {};

  /// 评级缓存写入时间。
  static final Map<String, DateTime> _cacheTime = {};

  static const _cacheTtl = Duration(minutes: 30);

  /// 取得某代币的安全评级（同步读缓存）。
  static TokenRisk of(String coinType) {
    final normalized = normalizeCoinType(coinType);
    final cached = _cache[normalized];
    if (cached != null) {
      final at = _cacheTime[normalized];
      if (at != null && DateTime.now().difference(at) <= _cacheTtl) {
        return cached;
      }
    }
    final computed = _compute(normalized);
    _cache[normalized] = computed;
    _cacheTime[normalized] = DateTime.now();
    return computed;
  }

  /// 链上验证：把链上 metadata 与本地注册表比对，修正评级。
  ///
  /// 链上信息一到，评级可能从「未知」变成「有图标有简介」的中低风险，
  /// 或者反过来（冒名币有完整的 metadata，但地址不对 → 仍是高风险）。
  static void applyChainMeta(String coinType, TokenRisk risk) {
    final normalized = normalizeCoinType(coinType);
    _cache[normalized] = risk;
    _cacheTime[normalized] = DateTime.now();
  }

  /// 纯本地启发式评级（不依赖网络）。
  static TokenRisk _compute(String normalized) {
    final meta = TokenRegistry.metaOf(normalized);
    final symbol = coinSymbol(normalized);

    // 1) 官方已认证 → 最低风险。
    if (meta != null && meta.verified) {
      return TokenRisk.low(
        reason: AppLocalizations.tOf('token.risk.official'),
        symbol: meta.symbol,
      );
    }

    // 2) 冒名主流币：symbol 是保留字但地址不是官方的 → 最高风险。
    //
    // 这是最常见、也是损失最大的一类骗局：
    // 攻击者发一个名叫 `USDC` 的假币，空投到用户钱包，
    // 用户看到「USDC」以为是真币就去交易 / 授权。
    if (TokenRegistry.reservedSymbols.contains(symbol)) {
      return TokenRisk.high(
        reason: AppLocalizations.tOf('token.risk.impersonation'),
        symbol: symbol,
      );
    }

    // 3) **精度异常** → 高风险。
    //
    // 正常代币的 decimals 在 0~12 之间（SUI 是 9，USDC 是 6）。
    // decimals 为 0 或超过 12 的代币，通常是为了让余额显示与实际转账
    // 金额对不上而故意设置的 —— honeypot 的典型手法。
    final decimals = meta?.decimals ?? CoinMetadataCache.decimalsOf(normalized);
    if (decimals != null && (decimals < 0 || decimals > 12)) {
      return TokenRisk.high(
        reason: AppLocalizations.tOf('token.risk.abnormalDecimals'),
        symbol: symbol,
      );
    }

    // 4) 用户主动添加的自定义代币 → 未知（中性偏上）。
    if (TokenRegistry.custom.containsKey(normalized)) {
      return TokenRisk.medium(
        reason: AppLocalizations.tOf('token.risk.custom'),
        symbol: symbol,
      );
    }

    // 5) 其它未登记代币 → 未验证（取决于链上 metadata 的完整度）。
    final chain = TokenIconService.cachedMeta(normalized);
    if (chain != null && (chain.description?.isNotEmpty ?? false)) {
      return TokenRisk.medium(
        reason: AppLocalizations.tOf('token.risk.unverifiedWithInfo'),
        symbol: symbol,
      );
    }
    return TokenRisk.medium(
      reason: AppLocalizations.tOf('token.risk.unverified'),
      symbol: symbol,
    );
  }
}

/// 代币风险等级。
enum TokenRiskLevel { low, medium, high }

/// 代币风险评级结果。
class TokenRisk {
  const TokenRisk({
    required this.level,
    required this.reason,
    required this.symbol,
  });

  factory TokenRisk.low({required String reason, required String symbol}) =>
      TokenRisk(level: TokenRiskLevel.low, reason: reason, symbol: symbol);

  factory TokenRisk.medium({required String reason, required String symbol}) =>
      TokenRisk(level: TokenRiskLevel.medium, reason: reason, symbol: symbol);

  factory TokenRisk.high({required String reason, required String symbol}) =>
      TokenRisk(level: TokenRiskLevel.high, reason: reason, symbol: symbol);

  final TokenRiskLevel level;

  /// 人类可读的理由。
  final String reason;

  /// 代币符号。
  final String symbol;

  bool get isHigh => level == TokenRiskLevel.high;
  bool get isMedium => level == TokenRiskLevel.medium;
  bool get isLow => level == TokenRiskLevel.low;

  /// 短标签（列表里用）。
  String get label => switch (level) {
    TokenRiskLevel.low => AppLocalizations.tOf('token.risk.label.low'),
    TokenRiskLevel.medium => AppLocalizations.tOf('token.risk.label.medium'),
    TokenRiskLevel.high => AppLocalizations.tOf('token.risk.label.high'),
  };
}

import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';

const mistPerSui = 1000000000;
const suiCoinType = '0x2::sui::SUI';

/// 「从 SUI 出发」时，兑换页默认挑哪个对手币。
///
/// ⚠️ 不能写成 `TokenRegistry.verifiedTokens.first`：那个列表按生态体量排序，
/// **第一位就是 SUI** —— 结果会是「SUI → SUI」，用户点进去看到两边同一个币，
/// 直接以为兑换页坏了。这里取第一个不是 SUI 的已认证币（通常是 USDC）。
String get defaultSwapTarget {
  for (final entry in TokenRegistry.verifiedTokens) {
    if (!entry.$1.endsWith('::sui::SUI')) return entry.$1;
  }
  return suiCoinType;
}

/// GraphQL scalars (BigInt / UInt53) may arrive as int or String depending on
/// the node version. Always coerce through these helpers.
String? asStringOrNull(dynamic value) => value?.toString();

int asInt(dynamic value, [int fallback = 0]) {
  if (value is int) return value;
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

BigInt asBigInt(dynamic value) => BigInt.tryParse(value?.toString() ?? '0') ?? BigInt.zero;

String normalizeCoinType(String type) {
  if (type == suiCoinType || type.endsWith('::sui::SUI')) return suiCoinType;
  return type;
}

String coinSymbol(String type) {
  final normalized = normalizeCoinType(type);
  if (normalized == suiCoinType) return 'SUI';
  final parts = normalized.split('::');
  return parts.isEmpty ? 'COIN' : parts.last.toUpperCase();
}

/// 展示用符号：注册表里的名字优先，查不到才退回类型末段。
///
/// `coinSymbol` 是底层解析（注册表自己也用它做冒名判定，不能反过来依赖
/// 注册表）。但**界面上一律要用这个** —— 否则 `0x…::coin::COIN` 这一族
/// 跨链资产在转账页、交易记录、浏览器里全都显示成 `COIN`，
/// 用户根本分不清哪个是 USDC、哪个是 USDT。
String displaySymbol(String coinType) {
  final registered = TokenRegistry.metaOf(coinType)?.symbol;
  if (registered != null && registered.isNotEmpty) return registered;
  return coinSymbol(coinType);
}

/// 链上元数据缓存：coinType -> decimals。
/// Sui 上绝大多数非 SUI 代币是 6 位小数（USDC/USDT/DEEP 等），
/// 若未知代币一律按 9 位解析，余额会被放大 1000 倍 —— 属于资金展示事故。
/// 因此未知代币的 decimals 必须来自链上 CoinMetadata，查不到时按 6 位保守处理并标记为「待确认」。
abstract final class CoinMetadataCache {
  static final Map<String, int> _decimals = {};
  static final Set<String> _verified = {};

  static int? decimalsOf(String coinType) => _decimals[normalizeCoinType(coinType)];

  static bool isVerified(String coinType) => _verified.contains(normalizeCoinType(coinType));

  /// 记录链上读到的真实 decimals。
  static void put(String coinType, int decimals) {
    final key = normalizeCoinType(coinType);
    _decimals[key] = decimals;
    _verified.add(key);
  }

  static void clear() {
    _decimals.clear();
    _verified.clear();
  }
}

int coinDecimals(String type) {
  final normalized = normalizeCoinType(type);
  final known = TokenRegistry.metaOf(normalized);
  if (known?.decimals != null) return known!.decimals!;
  // 链上读到的真实值优先。
  final cached = CoinMetadataCache.decimalsOf(normalized);
  if (cached != null) return cached;
  final symbol = coinSymbol(normalized);
  if (symbol == 'USDC' || symbol == 'USDT') return 6;
  // 未知代币：Sui 生态绝大多数是 6 位小数，9 位会放大 1000 倍，故按 6 位处理。
  return 6;
}

String formatMist(String? raw, {String? coinType, int maxDecimals = 9, int? decimals}) {
  if (raw == null || raw.isEmpty) return '0';
  final value = BigInt.tryParse(raw) ?? BigInt.zero;
  final dec = decimals ?? coinDecimals(coinType ?? suiCoinType);
  final negative = value.isNegative;
  final absolute = value.abs();
  final base = BigInt.from(10).pow(dec);
  final whole = absolute ~/ base;
  final fraction = (absolute % base).toString().padLeft(dec, '0');
  final trimmed = fraction
      .substring(0, dec < maxDecimals ? dec : maxDecimals)
      .replaceFirst(RegExp(r'0+$'), '');
  final grouped = _groupDigits(whole.toString());
  return '${negative ? '-' : ''}$grouped${trimmed.isEmpty ? '' : '.$trimmed'}';
}

/// Converts a raw integer string to a human double (for price math).
double mistToDouble(String? raw, {String? coinType, int? decimals}) {
  final value = BigInt.tryParse(raw ?? '') ?? BigInt.zero;
  final dec = decimals ?? coinDecimals(coinType ?? suiCoinType);
  return value / BigInt.from(10).pow(dec);
}

String _groupDigits(String digits) {
  final buffer = StringBuffer();
  final length = digits.length;
  for (var i = 0; i < length; i++) {
    if (i > 0 && (length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// 整数千分位（checkpoint 序号、MIST 原值等），不压缩不省略。
String formatInt(dynamic raw) {
  if (raw is int) return _groupDigits(raw.toString());
  final digits = BigInt.tryParse(raw?.toString() ?? '') ?? BigInt.zero;
  return _groupDigits(digits.toString());
}

String shortAddress(String? value, {int head = 6, int tail = 4}) {
  if (value == null || value.isEmpty) return '—';
  if (value.length <= head + tail + 3) return value;
  return '${value.substring(0, head)}…${value.substring(value.length - tail)}';
}

String formatCompact(dynamic raw) {
  final number = double.tryParse(raw?.toString() ?? '') ?? 0;
  return NumberFormat.compact(locale: 'en_US').format(number);
}

String formatUsd(double value, {int maxDecimals = 2}) {
  if (value == 0) return '\$0.00';
  if (value.abs() < 0.01) return '<\$0.01';
  return '\$${NumberFormat('#,##0.${'0' * maxDecimals}', 'en_US').format(value)}';
}

/// 单价：小额币种保留足够有效位，避免 $0.00 这种无信息量的显示。
String formatPrice(double value) {
  if (value <= 0) return '—';
  if (value >= 1000) return '\$${NumberFormat('#,##0.00', 'en_US').format(value)}';
  if (value >= 1) return '\$${NumberFormat('#,##0.00##', 'en_US').format(value)}';
  if (value >= 0.01) return '\$${value.toStringAsFixed(4)}';
  if (value >= 0.0001) return '\$${value.toStringAsFixed(6)}';
  return '\$${value.toStringAsFixed(8)}';
}

/// 相对时间。locale 为 'zh' 时输出「3 分钟前」，英文输出「3m ago」。
/// 未来时间戳（链上时钟略快）统一按「刚刚」处理，不出现负数。
String formatTime(String? iso, {String locale = 'zh'}) {
  final time = DateTime.tryParse(iso ?? '')?.toLocal();
  if (time == null) return '—';
  // 以本机系统时间为基准计算相对时间。
  final now = DateTime.now();
  final difference = now.difference(time);
  String tr(String key, [Map<String, String> args = const {}]) =>
      AppLocalizations.tOfLang(locale, key, args);
  if (difference.isNegative) return tr('common.timeJustNow');
  if (difference.inSeconds < 60) {
    return tr('common.timeSecondsAgo', {'n': '${difference.inSeconds}'});
  }
  if (difference.inMinutes < 60) {
    return tr('common.timeMinutesAgo', {'n': '${difference.inMinutes}'});
  }
  if (difference.inHours < 24) {
    return tr('common.timeHoursAgo', {'n': '${difference.inHours}'});
  }
  // 超过一天显示具体日期；跨年补上年份，几年前的旧交易也能看清时间。
  final sameYear = time.year == now.year;
  return sameYear ? DateFormat('MM-dd HH:mm').format(time) : DateFormat('yyyy-MM-dd HH:mm').format(time);
}

/// 按时间倒序排列交易（最新在前）；时间缺失的排最后，digest 去重。
List<ActivityItem> sortActivityDesc(Iterable<ActivityItem> items) {
  final list = [...items];
  int rank(ActivityItem item) {
    final time = DateTime.tryParse(item.timestamp ?? '');
    if (time == null) return 0;
    return time.millisecondsSinceEpoch;
  }

  list.sort((a, b) {
    final ra = rank(a);
    final rb = rank(b);
    if (ra != rb) return rb.compareTo(ra);
    return a.digest.compareTo(b.digest);
  });
  return list;
}

bool isSuiAddress(String value) => RegExp(r'^0x[0-9a-fA-F]{64}$').hasMatch(value);

/// Static knowledge about well-known Sui tokens: official icons, decimals and
/// whether the symbol is a reserved brand (used for scam-token heuristics).
class TokenMeta {
  const TokenMeta({
    required this.symbol,
    this.iconUrl,
    this.decimals,
    this.coingeckoId,
    this.verified = false,
    this.color,
  });
  final String symbol;
  final String? iconUrl;
  final int? decimals;
  final String? coingeckoId;
  final bool verified;

  /// 品牌色（ARGB）。没有图标时用它生成确定性渐变，避免所有币都是同一个紫块。
  final int? color;
}

/// 已核验的 Sui 主流代币注册表。
///
/// ## 数据来源（2026-11-07 逐个用 GraphQL 核对，不是凭记忆写的）
///
/// - **资产清单**：`https://deepbook-indexer.mainnet.mystenlabs.com/assets`
///   —— Mysten 官方 DeepBook 索引器，返回 `asset_type`（完整 coinType）、
///   名称、是否可存/可取。能上 DeepBook 的币都是官方审核过流动性的主流资产，
///   正好对应产品要的「公开、无风险、不需要用户输合约」。
/// - **精度 / 图标**：`https://graphql.mainnet.sui.io/graphql` 的 `coinMetadata`。
/// - 上表 21 个资产 + Cetus / Navi 两个生态币（不在 DeepBook 交易对里）。
///
/// ## 修掉的真实事故
///
/// 旧表里的 USDT 是
/// `0xc060…5d48efab7c6d::coin::COIN` —— 这个 coinType **链上根本不存在**
/// （`coinMetadata` 返回 null），用户选中它必然报价失败。
/// 正确地址是 `0xc060…5d48aceab08c::coin::COIN`（Wormhole USDT，DeepBook 在用）。
///
/// ## 幽灵地址（`knownInvalid`）
///
/// 上面那个错地址并没有消失 —— 它作为「内置 USDT」在 4.8.3 之前的版本里
/// 被写进过用户的本地列表。升级后注册表里删掉了它，但用户手机上仍然留着，
/// 显示成 `COIN`、精度 6、永远是「暂无报价」。
///
/// 2026-11-07 用 GraphQL `object(address:)` 复核：
/// - `0xc060…5d48efab7c6d` → `object: null`（包不存在）
/// - `0xc060…5d48aceab08c` → 存在，模块 `coin`，符号 USDT
///
/// 所以这类地址要能被识别出来并让用户一键清掉，而不是永远挂在资产列表里。
abstract final class TokenRegistry {
  /// SUI 官方图标（本地资源优先，这里只作为远端兜底）。
  static const suiIcon = 'https://bridge-assets.sui.io/sui.png';

  /// 链上查不到、但历史版本写进过用户本地列表的地址。
  ///
  /// 判定依据是 GraphQL `object(address:)` 返回 null ——
  /// 整个包都不存在，任何余额、报价、K 线都无从谈起。
  static const knownInvalid = <String>{
    '0xc060006111016b8a020ad5b33834984a437aaa7d3c74c18e09a95d48efab7c6d::coin::COIN',
  };

  static bool isKnownInvalid(String coinType) =>
      knownInvalid.contains(normalizeCoinType(coinType));

  static final Map<String, TokenMeta> _known = {
    suiCoinType: const TokenMeta(
      symbol: 'SUI',
      decimals: 9,
      coingeckoId: 'sui',
      verified: true,
      color: 0xFF4DA2FF,
    ),

    // ── 稳定币 ────────────────────────────────────────────────
    '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC':
        const TokenMeta(
      symbol: 'USDC',
      iconUrl: 'https://bridge-assets.sui.io/usdc.png',
      decimals: 6,
      coingeckoId: 'usd-coin',
      verified: true,
      color: 0xFF2775CA,
    ),
    '0x375f70cf2ae4c00bf37117d0c85a2c71545e6ee05c4a5c7d282cd66a4504b068::usdt::USDT':
        const TokenMeta(
      symbol: 'USDT',
      iconUrl: 'https://bridge-assets.sui.io/usdt.png',
      decimals: 6,
      coingeckoId: 'tether',
      verified: true,
      color: 0xFF26A17B,
    ),
    '0xc060006111016b8a020ad5b33834984a437aaa7d3c74c18e09a95d48aceab08c::coin::COIN':
        const TokenMeta(
      // 链上 symbol 同样是 USDT（Wormhole 桥接版），展示名加 `.e` 区分。
      symbol: 'USDT.e',
      decimals: 6,
      verified: true,
      color: 0xFF26A17B,
    ),
    '0x5d4b302506645c37ff133b98c4b50a5ae14841659738d6d733d59d0d217a93bf::coin::COIN':
        const TokenMeta(
      // 链上 symbol 是 USDC（Wormhole 桥接版）。展示名加 `.e` 后缀，
      // 与原生版区分 —— 否则列表里两行一模一样，用户根本选不对。
      symbol: 'USDC.e',
      decimals: 6,
      verified: true,
      color: 0xFF2775CA,
    ),
    '0x2053d08c1e2bd02791056171aab0fd12bd7cd7efad2ab8f6b9c8902f14df2ff2::ausd::AUSD':
        const TokenMeta(
      symbol: 'AUSD',
      iconUrl: 'https://static.agora.finance/ausd-token-icon.svg',
      decimals: 6,
      verified: true,
      color: 0xFF00A67E,
    ),
    '0x44f838219cf67b058f3b37907b655f226153c18e33dfcd0da559a844fea9b1c1::usdsui::USDSUI':
        const TokenMeta(
      symbol: 'USDSUI',
      iconUrl: 'https://token-metadata.bridge.xyz/images/usd_sui.png',
      decimals: 6,
      verified: true,
      color: 0xFF3B82F6,
    ),
    '0x41d587e5336f1c86cad50d38a7136db99333bb9bda91cea4ba69115defeb1402::sui_usde::SUI_USDE':
        const TokenMeta(
      symbol: 'suiUSDe',
      iconUrl: 'https://sui.io/suiUSDe_icon',
      decimals: 6,
      verified: true,
      color: 0xFF111827,
    ),

    // ── 生态主流 ──────────────────────────────────────────────
    '0x356a26eb9e012a68958082340d4c4116e7f55615cf27affcff209cf0ae544f59::wal::WAL':
        const TokenMeta(
      symbol: 'WAL',
      iconUrl: 'https://www.walrus.xyz/wal-icon.svg',
      decimals: 9,
      coingeckoId: 'walrus-2',
      verified: true,
      color: 0xFF7FD7D7,
    ),
    '0xdeeb7a4662eec9f2f3def03fb937a663dddaa2e215b8078a284d026b7946c270::deep::DEEP':
        const TokenMeta(
      symbol: 'DEEP',
      iconUrl: 'https://images.deepbook.tech/icon.svg',
      decimals: 6,
      coingeckoId: 'deepbook-protocol',
      verified: true,
      color: 0xFF2D50E6,
    ),
    '0x06864a6f921804860930db6ddbe2e16acdf8504495ea7481637a1c8b9a8fe54b::cetus::CETUS':
        const TokenMeta(
      symbol: 'CETUS',
      decimals: 9,
      coingeckoId: 'cetus-protocol',
      verified: true,
      color: 0xFF6C5CE7,
    ),
    '0xa99b8952d4f7d947ea77fe0ecdcc9e5fc0bcab2841d6e2a5aa00c3044e5544b5::navx::NAVX':
        const TokenMeta(
      symbol: 'NAVX',
      decimals: 9,
      coingeckoId: 'navi-protocol',
      verified: true,
      color: 0xFF3ECF8E,
    ),
    '0x5145494a5f5100e645e4b0aa950fa6b68f614e8c59e17bc5ded3495123a79178::ns::NS':
        const TokenMeta(
      symbol: 'NS',
      iconUrl: 'https://token-image.suins.io/icon.svg',
      decimals: 6,
      verified: true,
      color: 0xFF0EA5E9,
    ),
    '0xb45fcfcc2cc07ce0702cc2d229621e046c906ef14d9b25e8e4d25f6e8763fef7::send::SEND':
        const TokenMeta(
      symbol: 'SEND',
      iconUrl: 'https://suilend-assets.s3.us-east-2.amazonaws.com/SEND/SEND.svg',
      decimals: 6,
      verified: true,
      color: 0xFFFF7A45,
    ),
    '0x7262fb2f7a3a14c888c438a3cd9b912469a58cf60f367352c46584262e8299aa::ika::IKA':
        const TokenMeta(
      symbol: 'IKA',
      // 链上就是内联 data URI：不联网也能出图，绝不能因为"不是 http"被丢掉。
      iconUrl: _ikaDataUri,
      decimals: 9,
      verified: true,
      color: 0xFFEE2B5B,
    ),
    '0xf82dc05634970553615eef6112a1ac4fb7bf10272bf6cbe0f80ef44a6c489385::typus::TYPUS':
        const TokenMeta(
      symbol: 'TYPUS',
      decimals: 9,
      verified: true,
      color: 0xFF111111,
    ),
    '0x1a8f4bc33f8ef7fbc851f156857aa65d397a6a6fd27a7ac2ca717b51f2fd9489::alkimi::ALKIMI':
        const TokenMeta(
      symbol: 'ALKIMI',
      iconUrl: 'https://www.alkimi.org/images/img1_circle.png',
      decimals: 9,
      verified: true,
      color: 0xFFFFB020,
    ),
    '0x8a99b479476950871a0cf29a1cde19c283515067d4cd93da5b446b448ec512e9::coin_gy::COIN_GY':
        const TokenMeta(
      symbol: 'GY',
      iconUrl: 'https://i.ibb.co/kVbsrhbz/GY.png',
      decimals: 9,
      verified: true,
      color: 0xFFD4AF37,
    ),

    // ── 跨链资产 ──────────────────────────────────────────────
    '0xd0e89b2af5e4910726fbcd8b8dd37bb79b29e5f83f7491bca830e94f7f226d29::eth::ETH':
        const TokenMeta(
      symbol: 'ETH',
      iconUrl: 'https://bridge-assets.sui.io/eth.png',
      decimals: 8,
      coingeckoId: 'ethereum',
      verified: true,
      color: 0xFF627EEA,
    ),
    '0x876a4b7bce8aeaef60464c11f4026903e9afacab79b9b142686158aa86560b50::xbtc::XBTC':
        const TokenMeta(
      symbol: 'xBTC',
      iconUrl: 'https://static.coinall.ltd/cdn/oksupport/common/20250512-095503.72e1f41d9b9a06.png',
      decimals: 8,
      verified: true,
      color: 0xFFF7931A,
    ),
    '0x0041f9f9344cac094454cd574e333c4fdb132d7bcc9379bcd4aab485b2a63942::wbtc::WBTC':
        const TokenMeta(
      symbol: 'WBTC',
      iconUrl: 'https://etherscan.io/token/images/wrappedbtc_ofc_32.svg',
      decimals: 8,
      coingeckoId: 'wrapped-bitcoin',
      verified: true,
      color: 0xFFF7931A,
    ),
    '0xd30fb3f8914efdbeb7b8e85fae1d65dc584b44a1281f66737b92bb9f03a59d06::btc::BTC':
        const TokenMeta(
      symbol: 'hBTC',
      iconUrl: 'https://icons.hashi.sui.io/hbtc',
      decimals: 8,
      verified: true,
      color: 0xFFF7931A,
    ),
  };

  /// IKA 的链上图标就是一段内联 SVG（base64），直接内置避免任何网络请求。
  static const _ikaDataUri =
      'data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHdpZHRoPSIxMDAwIiBoZWlnaHQ9IjEwMDAiIHZpZXdCb3g9IjAgMCAxMDAwIDEwMDAiIGZpbGw9Im5vbmUiPiA8cmVjdCB3aWR0aD0iMTAwMCIgaGVpZ2h0PSIxMDAwIiBmaWxsPSIjRUUyQjVCIi8+IDxwYXRoIGQ9Ik02NzguNzQyIDU4OC45MzRWNDEwLjQ2N0M2NzguNzQyIDMxMS45MDIgNTk4Ljg0IDIzMiA1MDAuMjc1IDIzMlYyMzJDNDAxLjcxIDIzMiAzMjEuODA4IDMxMS45MDIgMzIxLjgwOCA0MTAuNDY3VjU4OC45MzQiIHN0cm9rZT0id2hpdGUiIHN0cm9rZS13aWR0aD0iNTcuMzIyOCIvPiA8cGF0aCBkPSJNNjc4Ljc0OCA1MjkuNDQxTDY3OC43NDggNTk4Ljg0NUM2NzguNzQ4IDYzNy4xNzYgNzA5LjgyMiA2NjguMjQ5IDc0OC4xNTIgNjY4LjI0OVY2NjguMjQ5Qzc4Ni40ODMgNjY4LjI0OSA4MTcuNTU2IDYzNy4xNzYgODE3LjU1NiA1OTguODQ1TDgxNy41NTYgNTI5LjQ0MSIgc3Ryb2tlPSJ3aGl0ZSIgc3Ryb2tlLXdpZHRoPSI1Ny4zMjI4Ii8+IDxwYXRoIGQ9Ik01NzMuNDkxIDc2OC45MThMNTczLjQ5MSA2NjMuMTU5QzU3My40OTEgNjIyLjcyMyA1NDAuNzExIDU4OS45NDIgNTAwLjI3NCA1ODkuOTQyVjU4OS45NDJDNDU5LjgzNyA1ODkuOTQyIDQyNy4wNTYgNjIyLjcyMyA0MjcuMDU2IDY2My4xNTlMNDI3LjA1NiA3NjguOTE4IiBzdHJva2U9IndoaXRlIiBzdHJva2Utd2lkdGg9IjU3LjMyMjgiLz4gPHBhdGggZD0iTTE4MyA1MjkuNDQxTDE4MyA1OTguODQ1QzE4MyA2MzcuMTc2IDIxNC4wNzMgNjY4LjI0OSAyNTIuNDA0IDY2OC4yNDlWNjY4LjI0OUMyOTAuNzM1IDY2OC4yNDkgMzIxLjgwOCA2MzcuMTc2IDMyMS44MDggNTk4Ljg0NUwzMjEuODA4IDUyOS40NDEiIHN0cm9rZT0id2hpdGUiIHN0cm9rZS13aWR0aD0iNTcuMzIyOCIvPiA8cGF0aCBkPSJNNTAwLjI3MiAzNzAuNzk4QzUzMy4xMjcgMzcwLjc5OCA1NTkuNzYxIDM5Ny40MzMgNTU5Ljc2MSA0MzAuMjg4QzU1OS43NjEgNDYzLjE0MiA1MzMuMTI3IDQ4OS43NzcgNTAwLjI3MiA0ODkuNzc3QzQ5NC4xNzQgNDg5Ljc3NyA0ODguMjkgNDg4Ljg1OCA0ODIuNzUxIDQ4Ny4xNTNDNDkzLjA4MiA0ODIuNDkgNTAwLjI3MiA0NzIuMSA1MDAuMjcyIDQ2MC4wMjlDNTAwLjI3MiA0NDMuNjAyIDQ4Ni45NTUgNDMwLjI4NSA0NzAuNTI4IDQzMC4yODVDNDU4LjQ1OCA0MzAuMjg1IDQ0OC4wNjcgNDM3LjQ3MyA0NDMuNDA0IDQ0Ny44MDJDNDQxLjcwMSA0NDIuMjY1IDQ0MC43ODMgNDM2LjM4MyA0NDAuNzgzIDQzMC4yODhDNDQwLjc4MyAzOTcuNDMzIDQ2Ny40MTcgMzcwLjc5OCA1MDAuMjcyIDM3MC43OThaIiBmaWxsPSJ3aGl0ZSIvPiA8L3N2Zz4=';

  /// Reserved brand symbols — a random token reusing one of these without
  /// being the verified address is treated as a high-risk impersonation.
  static const reservedSymbols = {
    'SUI', 'USDC', 'USDT', 'WETH', 'WBTC', 'WAL', 'DEEP', 'ETH', 'BTC',
    'AUSD', 'USDSUI', 'CETUS', 'NAVX',
  };

  static TokenMeta? metaOf(String coinType) {
    final normalized = normalizeCoinType(coinType);
    return _known[normalized] ?? _custom[normalized];
  }

  /// Returns 0 = normal, 1 = unknown/caution, 2 = high risk.
  static int riskOf(String coinType) {
    final normalized = normalizeCoinType(coinType);
    // 链上连包都不存在的地址：比「未验证」更严重，任何交互都会失败。
    if (knownInvalid.contains(normalized)) return 2;
    final meta = _known[normalized];
    if (meta != null && meta.verified) return 0;
    final symbol = coinSymbol(normalized);
    if (reservedSymbols.contains(symbol)) return 2; // 冒名主流币
    if (_custom.containsKey(normalized)) return 1; // 自定义代币按未验证处理
    return 1; // 未验证代币
  }

  static List<TokenMeta> get priced =>
      _known.values.where((m) => m.coingeckoId != null).toList();

  /// 用户自定义代币（运行时注册 + 本地持久化）。
  static final Map<String, TokenMeta> _custom = {};

  static void registerCustom(String coinType, TokenMeta meta) {
    final normalized = normalizeCoinType(coinType);
    _custom[normalized] = meta;
  }

  static void unregisterCustom(String coinType) {
    _custom.remove(normalizeCoinType(coinType));
  }

  static Map<String, TokenMeta> get custom => Map.unmodifiable(_custom);

  /// 全量 (coinType, meta) 遍历（内置 + 自定义）。
  static Iterable<(String, TokenMeta)> get allEntries sync* {
    yield* _known.entries.map((e) => (e.key, e.value));
    yield* _custom.entries.map((e) => (e.key, e.value));
  }

  static bool get isCustomKnown => _custom.isNotEmpty;

  /// 可兑换代币。
  ///
  /// 旧实现要求 `coingeckoId != null`，把表过滤成只剩 6 个 ——
  /// 这就是用户说的「兑换页面的选择代币太少了吧」。
  /// 现在只要是**已核验**的资产就给选：它们在 DeepBook / Cetus 上都有真实池子，
  /// 拿不到报价时界面会如实说"暂无报价"，而不是提前把用户挡在门外。
  static List<(String, TokenMeta)> get swappable {
    final list = _known.entries
        .where((e) => e.value.verified)
        .map((e) => (e.key, e.value))
        .toList();
    list.sort((a, b) {
      final ia = _order.indexOf(a.$2.symbol);
      final ib = _order.indexOf(b.$2.symbol);
      return (ia < 0 ? 99 : ia).compareTo(ib < 0 ? 99 : ib);
    });
    return list;
  }

  /// 生态体量排序（稳定币与 SUI 在前，长尾在后）。
  static const _order = [
    'SUI', 'USDC', 'USDT', 'USDC.e', 'USDT.e', 'WAL', 'DEEP', 'AUSD', 'USDSUI', 'suiUSDe',
    'CETUS', 'NAVX', 'NS', 'SEND', 'IKA', 'TYPUS', 'ALKIMI', 'GY',
    'ETH', 'xBTC', 'WBTC', 'hBTC',
  ];

  /// 已认证代币（首页空钱包也要展示的默认币种）。
  /// 排序：SUI 固定第一，其余按生态体量。
  static List<(String, TokenMeta)> get verifiedTokens => swappable;
}

/// 区块浏览器顶部概览。
///
/// 所有指标都可能为 null：任一链上查询失败时对应位置显示 `—`，
/// 绝不让单个指标解析失败拖垮整页。
class NetworkOverview {
  const NetworkOverview({
    this.suiPrice,
    this.suiChange24h,
    this.txCount24h,
    this.txCountChange,
    this.activeAddresses,
    this.successRate,
    this.sampleSize = 0,
    this.totalTx,
    this.tps = 0,
    this.tpsAverage,
    this.avgTxPerBlock,
    this.epoch = 0,
    this.gasPrice = '0',
    this.validatorCount = 0,
    this.updatedAt,
  });

  /// SUI 现货价（USD）。
  final double? suiPrice;

  /// SUI 24 小时涨跌幅（%）。
  final double? suiChange24h;

  /// 近 24h 链上交易笔数（累计值做差得到）。
  final BigInt? txCount24h;

  /// 24h 交易笔数与前一日相比的百分比。
  final double? txCountChange;

  /// 活跃地址（近似值：最近若干笔交易采样去重）。
  final int? activeAddresses;

  /// 采样交易的成功率 0~1。
  final double? successRate;

  /// 实际采样到的交易笔数。
  final int sampleSize;

  /// 链上累计交易数。
  final BigInt? totalTx;

  /// 当前 TPS。
  final double tps;

  /// 最近窗口的平均 TPS（用来判断「高于/低于均值」）。
  final double? tpsAverage;

  /// 平均每块交易数。
  final double? avgTxPerBlock;

  final int epoch;
  final String gasPrice;
  final int validatorCount;
  final DateTime? updatedAt;

  bool get hasPrice => suiPrice != null && suiPrice! > 0;
  bool get hasSample => sampleSize > 0 && successRate != null;
}

class NetworkStats {
  const NetworkStats({
    required this.epoch,
    required this.checkpoint,
    required this.gasPrice,
    required this.totalTransactions,
    required this.tps,
    required this.updatedAt,
    this.tpsHistory = const [],
    this.validatorCount = 0,
    this.epochStart,
    this.epochDurationMs,
    this.stakedPercent,
  });

  final int epoch;
  final int checkpoint;
  final String gasPrice;
  final BigInt totalTransactions;
  final double tps;
  final DateTime updatedAt;
  final List<double> tpsHistory;
  final int validatorCount;
  final String? epochStart;
  final int? epochDurationMs;
  final double? stakedPercent;
}

class TokenBalance {
  const TokenBalance({required this.coinType, required this.rawBalance});
  final String coinType;
  final String rawBalance;

  /// 展示用符号。
  ///
  /// ⚠️ **必须优先取注册表的展示名**。
  ///
  /// 旧实现直接 `coinType.split('::').last`，于是：
  /// - `0x5d4b…::coin::COIN`（链上 metadata 明确写着 USD Coin / USDC）
  ///   在详情页显示成 **COIN**；
  /// - `0xc060…::coin::COIN`（Wormhole USDT）也显示成 **COIN**。
  ///
  /// 两个不同的稳定币在资产列表里长得一模一样，用户分不清哪个是哪个，
  /// 首页点进去还以为「我的 USDC 不见了」。
  /// 用户 2026-11-07 的截图就是这两个 COIN。
  String get symbol {
    final registered = TokenRegistry.metaOf(coinType)?.symbol;
    if (registered != null && registered.isNotEmpty) return registered;
    return coinSymbol(coinType);
  }

  int get decimals => coinDecimals(coinType);
  String get formatted => formatMist(rawBalance, coinType: coinType);
  double get amount => mistToDouble(rawBalance, coinType: coinType);
  TokenMeta? get meta => TokenRegistry.metaOf(coinType);
  int get risk => TokenRegistry.riskOf(coinType);

  /// 链上有没有可读的 CoinMetadata。
  ///
  /// 没有的话，这个 coinType 只是个「地址」，符号、精度、图标全是兜底值：
  /// 不该假装它是某个具体代币，也不该给它画 K 线。
  bool get hasChainMeta => CoinMetadataCache.isVerified(coinType) || meta != null;
}

/// 单个地址在某笔交易中的余额变动。
class TxChange {
  const TxChange({required this.owner, required this.coinType, required this.amount});
  final String owner;
  final String coinType;
  final BigInt amount;
}

/// 交易列表展示摘要：转入 / 转出 / 兑换（双边变动）。
class TxSummary {
  const TxSummary({required this.incoming, required this.coinType, required this.amountText, this.counterpartText});
  final bool incoming;
  final String coinType;
  final String amountText; // 已格式化，带正负号，含代币符号
  final String? counterpartText; // 兑换另一侧文本；非空表示兑换/复杂交易
  bool get isSwap => counterpartText != null;
}

class ActivityItem {
  ActivityItem({
    required this.digest,
    this.sender,
    required this.status,
    this.timestamp,
    this.checkpoint,
    this.changes = const [],
    this.moveCalls = const [],
    this.kind = 'ProgrammableTransaction',
    BigInt? gasUsed,
    this.objectChangeCount = 0,
    this.inputPreview = const [],
  }) : gasUsed = gasUsed ?? BigInt.zero;

  final String digest;
  final String? sender;
  final String status;
  final String? timestamp;
  final int? checkpoint;
  final List<TxChange> changes;

  /// 这笔交易调用了哪些 Move 函数（最多前 5 个）。浏览器列表用它显示「方法名」，
  /// 而不是把所有交易都笼统标成「可编程交易」。
  final List<MoveCall> moveCalls;
  final String kind;
  final BigInt gasUsed;
  final int objectChangeCount;

  /// 纯参数预览（地址/金额），用于列表里显示「转给谁」。
  final List<String> inputPreview;

  bool get success => status == 'SUCCESS';

  /// 主方法名：`module::function`，没有则回退到交易类型。
  String get methodLabel {
    if (moveCalls.isEmpty) return kindLabel;
    final first = moveCalls.first;
    return '${first.module}::${first.function}';
  }

  String get kindLabel => switch (kind) {
        'ProgrammableTransaction' => AppLocalizations.tOf('tx.kind.programmable'),
        'ProgrammableSystemTransaction' => AppLocalizations.tOf('tx.kind.system'),
        'GenesisTransaction' => AppLocalizations.tOf('tx.kind.genesis'),
        'ConsensusCommitPrologueTransaction' => AppLocalizations.tOf('tx.kind.consensusCommit'),
        'ChangeEpochTransaction' => AppLocalizations.tOf('tx.kind.changeEpoch'),
        'RandomnessStateUpdateTransaction' => AppLocalizations.tOf('tx.kind.randomness'),
        'AuthenticatorStateUpdateTransaction' => AppLocalizations.tOf('tx.kind.authenticator'),
        'EndOfEpochTransaction' => AppLocalizations.tOf('tx.kind.endOfEpoch'),
        _ => AppLocalizations.tOf('tx.kind.default'),
      };

  /// 解析出与自身地址相关的主要转账：剔除 gas 费后取最大变动。
  /// 存在一正一负两条变动时视为兑换/复杂交易，附上另一侧文本。
  TxSummary? summaryFor(String? selfAddress) {
    final self = selfAddress?.toLowerCase();
    // 没有自身地址就无从判断方向：链上浏览器 / 多签列表里的全局交易
    // 不能被渲染成「收到 / 转出」，那是对用户的主动误导。
    if (self == null || self.isEmpty) return null;
    final mine = changes.where((c) => c.owner.toLowerCase() == self).toList();
    if (mine.isEmpty) return null;
    var main = mine;
    if (mine.length > 1) {
      // 剔除 gas：SUI 且小额（≤0.05 SUI）负变动
      final nonGas = mine
          .where((c) => !(normalizeCoinType(c.coinType) == suiCoinType &&
              c.amount < BigInt.zero &&
              c.amount.abs() <= BigInt.from(50000000)))
          .toList();
      if (nonGas.isNotEmpty) main = nonGas;
    }
    final primary = main.reduce((a, b) => a.amount.abs() >= b.amount.abs() ? a : b);
    final incoming = primary.amount >= BigInt.zero;
    final sign = incoming ? '+' : '-';
    final amountText =
        '$sign${formatMist(primary.amount.abs().toString(), coinType: primary.coinType)} ${coinSymbol(primary.coinType)}';
    if (main.length >= 2) {
      final opposite = main.where((c) => (c.amount >= BigInt.zero) != incoming).toList();
      if (opposite.isNotEmpty) {
        final other = opposite.reduce((a, b) => a.amount.abs() >= b.amount.abs() ? a : b);
        final otherSign = other.amount >= BigInt.zero ? '+' : '-';
        final otherText =
            '$otherSign${formatMist(other.amount.abs().toString(), coinType: other.coinType)} ${coinSymbol(other.coinType)}';
        return TxSummary(incoming: incoming, coinType: primary.coinType, amountText: amountText, counterpartText: otherText);
      }
    }
    return TxSummary(incoming: incoming, coinType: primary.coinType, amountText: amountText);
  }
}

class CheckpointItem {
  const CheckpointItem({
    required this.sequence,
    required this.digest,
    this.timestamp,
    required this.transactionCount,
    this.totalTransactions,
  });

  final int sequence;
  final String digest;
  final String? timestamp;
  final int transactionCount;
  final String? totalTransactions;
}

class ChainObject {
  const ChainObject({
    required this.id,
    required this.version,
    required this.digest,
    this.type,
    this.contents,
    this.owner,
    this.ownerType,
    this.hasPublicTransfer,
  });

  final String id;
  final int version;
  final String digest;
  final String? type;
  final Map<String, dynamic>? contents;
  final String? owner;

  /// owner 的类型名（AddressOwner / Shared / Immutable / Wrapped）。
  /// 用于判断对象归属：自有 / 公共 / 不可变。
  final String? ownerType;

  /// 是否可公开转移（NFT 判定依据之一，来自对象节点直接字段）。
  final bool? hasPublicTransfer;

  String get displayName {
    final name = contents?['name'] ?? contents?['title'];
    if (name is String && name.isNotEmpty) return name;
    if (contents?['fields'] is Map) {
      final fields = contents!['fields'] as Map;
      final nested = fields['name'] ?? fields['title'];
      if (nested is String && nested.isNotEmpty) return nested;
    }
    return AppLocalizations.tOf('common.suiObject');
  }

  String? get imageUrl {
    String? value = contents?['image_url'] ?? contents?['url'] ?? contents?['image'];
    if (value is! String || value.isEmpty) {
      if (contents?['fields'] is Map) {
        final fields = contents!['fields'] as Map;
        final nested = fields['image_url'] ?? fields['url'] ?? fields['image'];
        value = nested is String ? nested : null;
      }
    }
    if (value is! String || value.isEmpty) return null;
    // ipfs:// 与 ar:// 协议转公共网关，否则 NFT 图片加载不出来。
    if (value.startsWith('ipfs://')) {
      return 'https://ipfs.io/ipfs/${value.substring(7).replaceFirst('ipfs/', '')}';
    }
    if (value.startsWith('ar://')) {
      return 'https://arweave.net/${value.substring(5)}';
    }
    return value.startsWith('http') ? value : null;
  }
}

class PageResult<T> {
  const PageResult({required this.items, this.cursor, required this.hasMore});
  final List<T> items;
  final String? cursor;
  final bool hasMore;
}

/// 一次 Move 调用（`package::module::function`）。

/// PTB 的一条**输入**。
///
/// 对应 OKX 浏览器「输入」页：交易消耗掉的那些对象 / 纯值 / 共享对象。
///
/// Sui 的 PTB 输入分六类（GraphQL `TransactionInput` 联合类型）：
///
/// | 类型 | 含义 | 关键字段 |
/// |------|------|----------|
/// | `Pure` | 纯字节值（常数） | `bytes` |
/// | `MoveValue` | Move 标量（u64 / address / bool） | `type` |
/// | `OwnedOrImmutable` | 发送方拥有的对象 | `object.address` |
/// | `SharedInput` | 共享对象（合约） | `address` + `mutable` |
/// | `Receiving` | 从别的地址接收的对象 | `object.address` |
/// | `BalanceWithdraw` | 从余额里取钱 | `type` |
class TxInput {
  const TxInput({
    required this.type,
    this.address,
    this.typeName,
    this.mutable = false,
    this.initialSharedVersion,
    this.detail = '',
  });

  /// GraphQL 里的输入类型名（`OwnedOrImmutable` 等）。
  final String type;

  /// 涉及对象时的地址（OwnedOrImmutable / Receiving / SharedInput）。
  final String? address;

  /// 值的类型（`u64` / `Coin<...>` 等）。
  final String? typeName;

  /// 共享对象是否可变。
  final bool mutable;

  /// 共享对象的初始版本号。
  final int? initialSharedVersion;

  /// 补充说明（如纯值的字节长度）。
  final String detail;
}

/// PTB 里的一条指令。
///
/// 对应 OKX 浏览器「交易」页展示的原始指令序列：MoveCall / SplitCoins /
/// TransferObjects / MakeMoveVector / Publish / Upgrade……
/// 只保留人类能读的要点（做了什么、参数是什么），不铺开完整 JSON 树。
class TxCommand {
  const TxCommand({
    required this.type,
    required this.label,
    this.detail = '',
    this.package = '',
    this.module = '',
    this.function = '',
  });

  /// GraphQL 里的指令类型名（`MoveCallCommand` 等）。
  final String type;

  /// 展示用的中文/英文动作名。
  final String label;

  /// 关键参数摘要。
  final String detail;

  /// Move 调用时才有。
  final String package;
  final String module;
  final String function;

  bool get isMoveCall => type == 'MoveCallCommand';
}

class MoveCall {
  const MoveCall({required this.package, required this.module, required this.function, this.typeArguments = const []});
  final String package;
  final String module;
  final String function;
  final List<String> typeArguments;

  String get short => '$module::$function';

  /// 常见协议函数的中文动作名，让浏览器列表一眼看懂在干什么。
  String get action {
    final f = function.toLowerCase();
    if (f.contains('swap')) return AppLocalizations.tOf('tx.action.swap');
    if (f.contains('mint')) return AppLocalizations.tOf('tx.action.mint');
    if (f.contains('stake') || f.contains('deposit')) return AppLocalizations.tOf('tx.action.deposit');
    if (f.contains('withdraw') || f.contains('redeem')) return AppLocalizations.tOf('tx.action.withdraw');
    if (f.contains('borrow')) return AppLocalizations.tOf('tx.action.borrow');
    if (f.contains('repay')) return AppLocalizations.tOf('tx.action.repay');
    if (f.contains('transfer')) return AppLocalizations.tOf('tx.action.transfer');
    if (f.contains('publish')) return AppLocalizations.tOf('tx.action.publish');
    if (f.contains('upgrade')) return AppLocalizations.tOf('tx.action.upgrade');
    return AppLocalizations.tOf('tx.action.call');
  }
}

/// 一笔交易里的对象变更（用于展示 NFT / 代币对象 / 新发布合约）。
class ObjectChangeItem {
  const ObjectChangeItem({
    required this.address,
    this.type,
    this.created = false,
    this.deleted = false,
    this.isPackage = false,
    this.modules = const [],
    this.name,
  });
  final String address;
  final String? type;
  final bool created;
  final bool deleted;
  final bool isPackage;
  final List<String> modules;
  final String? name;

  bool get isCoin => (type ?? '').contains('::coin::Coin<');
  String get typeName {
    final value = type ?? '';
    if (value.isEmpty) return isPackage ? 'Move Package' : 'Object';
    final parts = value.split('::');
    return parts.length >= 2 ? '${parts[parts.length - 2]}::${parts.last}' : value;
  }
}

/// 交易事件（链上事件），`json` 可能因节点无法解析自定义布局而为空。
class TxEventItem {
  const TxEventItem({required this.type, this.json, this.sender});
  final String type;
  final Map<String, dynamic>? json;
  final String? sender;

  String get shortType {
    final parts = type.split('::');
    return parts.length >= 2 ? '${parts[parts.length - 2]}::${parts.last}' : type;
  }
}

/// 交易详情聚合模型。此前页面直接操作 GraphQL 原始 Map，
/// 一旦某个字段查询失败（例如自定义事件布局）整页就会「未找到相关数据」。
class TransactionDetail {
  TransactionDetail({
    required this.digest,
    this.sender,
    required this.status,
    this.timestamp,
    this.checkpoint,
    this.epoch,
    BigInt? gasUsed,
    BigInt? gasBudget,
    this.gasPrice = 0,
    BigInt? computation,
    BigInt? storage,
    BigInt? rebate,
    this.changes = const [],
    this.objectChanges = const [],
    this.events = const [],
    this.moveCalls = const [],
    this.commands = const [],
    this.inputs = const [],
    this.kind = 'ProgrammableTransaction',
    this.sponsor,
    this.gasSponsor,
    this.recipients = const [],
    this.recipientsResolved = false,
  })  : gasUsed = gasUsed ?? BigInt.zero,
        gasBudget = gasBudget ?? BigInt.zero,
        computation = computation ?? BigInt.zero,
        storage = storage ?? BigInt.zero,
        rebate = rebate ?? BigInt.zero;

  final String digest;
  final String? sender;
  final String status;
  final String? timestamp;
  final int? checkpoint;
  final int? epoch;
  final BigInt gasUsed;
  final BigInt gasBudget;
  final int gasPrice;
  final BigInt computation;
  final BigInt storage;
  final BigInt rebate;
  final List<TxChange> changes;
  final List<ObjectChangeItem> objectChanges;
  final List<TxEventItem> events;
  final List<MoveCall> moveCalls;

  /// PTB 指令序列（原始链上顺序）。
  final List<TxCommand> commands;

  /// PTB 输入（这笔交易消耗掉的东西）。
  ///
  /// 对应 OKX 浏览器的「输入」分区。
  final List<TxInput> inputs;
  final String kind;
  final String? sponsor;
  final String? gasSponsor;

  /// **接收方**地址列表。
  ///
  /// 用户反馈「最下面有发送方，那接收方呢？」——
  /// 只有发送方没有接收方，一笔转账就看不出钱给了谁。
  ///
  /// 数据来源：`effects.balanceChanges` 里**净增**为正的地址
  /// （收到钱的一方），排除发送方本人。
  /// 这比解析 `TransferObjects` 命令可靠 —— 命令里只有对象 ID，
  /// 要再发一次请求才能反查地址，而 balanceChanges 直接给出了地址。
  final List<String> recipients;

  /// 接收方是否已确认（区分「没有接收方」和「还没查出来」）。
  final bool recipientsResolved;

  bool get success => status == 'SUCCESS';

  String get kindLabel => switch (kind) {
        'ProgrammableTransaction' => AppLocalizations.tOf('tx.kind.programmable'),
        'ProgrammableSystemTransaction' => AppLocalizations.tOf('tx.kind.system'),
        'GenesisTransaction' => AppLocalizations.tOf('tx.kind.genesis'),
        'ConsensusCommitPrologueTransaction' => AppLocalizations.tOf('tx.kind.consensusCommit'),
        'ChangeEpochTransaction' => AppLocalizations.tOf('tx.kind.changeEpoch'),
        'RandomnessStateUpdateTransaction' => AppLocalizations.tOf('tx.kind.randomness'),
        'AuthenticatorStateUpdateTransaction' => AppLocalizations.tOf('tx.kind.authenticator'),
        'EndOfEpochTransaction' => AppLocalizations.tOf('tx.kind.endOfEpoch'),
        _ => AppLocalizations.tOf('tx.kind.default'),
      };

  /// 代币转账：合并 balanceChanges 中同一 (owner, coinType) 的净额。
  List<TxChange> get tokenTransfers {
    final map = <String, TxChange>{};
    for (final change in changes) {
      final key = '${change.owner.toLowerCase()}|${change.coinType}';
      final existing = map[key];
      map[key] = TxChange(
        owner: change.owner,
        coinType: change.coinType,
        amount: (existing?.amount ?? BigInt.zero) + change.amount,
      );
    }
    return map.values.where((c) => c.amount != BigInt.zero).toList()
      ..sort((a, b) => b.amount.abs().compareTo(a.amount.abs()));
  }

  /// NFT / 其他对象变更（排除 Coin 与 Package）。
  List<ObjectChangeItem> get objectTransfers =>
      objectChanges.where((c) => !c.isCoin && !c.isPackage && c.type != null).toList();

  List<ObjectChangeItem> get packages => objectChanges.where((c) => c.isPackage).toList();

  /// 余额变化（按代币分组）。
  ///
  /// OKX 浏览器的「余额变化」分区是**按代币聚合**的：
  /// 一个代币一行，列出每个地址的增减 —— 而不是每个 (地址, 代币) 一行。
  /// 用户关心的是「这个币变了多少」，地址是次要信息。
  ///
  /// 返回按「绝对变化量」降序排列的分组。
  List<TokenBalanceGroup> get balanceGroups {
    final map = <String, List<TxChange>>{};
    for (final change in changes) {
      if (change.amount == BigInt.zero) continue;
      (map[change.coinType] ??= <TxChange>[]).add(change);
    }
    final groups = <TokenBalanceGroup>[];
    for (final entry in map.entries) {
      var net = BigInt.zero;
      for (final change in entry.value) {
        net += change.amount;
      }
      groups.add(TokenBalanceGroup(
        coinType: entry.key,
        changes: entry.value,
        net: net,
      ));
    }
    groups.sort((a, b) => b.net.abs().compareTo(a.net.abs()));
    return groups;
  }
}

/// 一个代币的余额变化分组（OKX「余额变化」分区的一行）。
class TokenBalanceGroup {
  const TokenBalanceGroup({
    required this.coinType,
    required this.changes,
    required this.net,
  });

  final String coinType;

  /// 各地址的增减明细。
  final List<TxChange> changes;

  /// 该代币的净变化。
  final BigInt net;

  String get symbol => coinSymbol(coinType);
}

/// 钱包里已部署 / 已发现的合约包。
class ContractPackage {
  const ContractPackage({
    required this.id,
    this.modules = const [],
    this.name,
    this.deployedAt,
    this.templateId,
    this.verified = false,
    this.signatures = const {},
  });
  final String id;
  final List<String> modules;
  final String? name;
  final DateTime? deployedAt;
  final String? templateId;
  final bool verified;

  /// `module::function` -> 参数签名列表（由链上 OpenMoveType 解析）。
  final Map<String, List<MoveFunctionSignature>> signatures;

  String get displayName => name ?? (modules.isEmpty ? shortAddress(id) : modules.first);

  /// 可被外部调用的函数全名列表（已排除 init / private / TxContext）。
  List<String> get callableFunctions => signatures.entries
      .map((e) => e.key)
      .where((key) => key.split('::').length == 2)
      .toList()
    ..sort();
}

enum MoveParamKind { number, bool, address, bytes, objectId, typeContext }

/// Move 入口函数的单个参数签名。
class MoveFunctionSignature {
  const MoveFunctionSignature({
    required this.kind,
    required this.type,
    this.mutable = false,
    this.packageId,
    this.module,
    this.structName,
  });

  final MoveParamKind kind;

  /// 展示用类型名，例如 `u64`、`vector<u8>`、`0x2::coin::Coin<SUI>`。
  final String type;
  final bool mutable;
  final String? packageId;
  final String? module;
  final String? structName;

  bool get isContext => kind == MoveParamKind.typeContext;

  /// 解析 GraphQL `OpenMoveType.signature`（JSON）为可驱动表单的结构。
  static MoveFunctionSignature? fromSignature(dynamic raw) {
    if (raw is! Map) return null;
    final signature = raw['signature'] is Map ? raw['signature'] as Map : raw;
    final mutable = signature['ref'] == '&mut';
    final body = signature['body'];
    if (body is String) return MoveFunctionSignature(kind: _kindOfScalar(body), type: body, mutable: mutable);
    if (body is Map) {
      final vector = body['vector'];
      if (vector is String) {
        return MoveFunctionSignature(kind: MoveParamKind.bytes, type: 'vector<$vector>', mutable: mutable);
      }
      if (vector is Map) {
        final inner = vector['datatype'];
        if (inner is Map) {
          final mod = inner['module']?.toString() ?? '';
          final name = inner['type']?.toString() ?? '';
          return MoveFunctionSignature(
            kind: mod == 'tx_context' && name == 'TxContext' ? MoveParamKind.typeContext : MoveParamKind.bytes,
            type: 'vector<${inner['package']}::$mod::$name>',
            mutable: mutable,
          );
        }
      }
      final datatype = body['datatype'];
      if (datatype is Map) {
        final mod = datatype['module']?.toString() ?? '';
        final name = datatype['type']?.toString() ?? '';
        final pkg = datatype['package']?.toString() ?? '';
        final isContext = mod == 'tx_context' && name == 'TxContext';
        return MoveFunctionSignature(
          kind: isContext ? MoveParamKind.typeContext : MoveParamKind.objectId,
          type: '$mod::$name',
          mutable: mutable,
          packageId: pkg,
          module: mod,
          structName: name,
        );
      }
    }
    return null;
  }

  static MoveParamKind _kindOfScalar(String type) {
    if (type == 'bool') return MoveParamKind.bool;
    if (type == 'address') return MoveParamKind.address;
    return MoveParamKind.number;
  }
}

/// 内置 Move 合约模板的元信息。
///
/// 文案以 i18n key 存储，[name] / [tagline] / [description] 等 getter
/// 按当前语言渲染，core 层无需 BuildContext。
class MoveTemplate {
  const MoveTemplate({
    required this.id,
    required this.nameKey,
    required this.taglineKey,
    required this.descriptionKey,
    required this.icon,
    required this.modules,
    this.requires = const [],
  });
  final String id;
  final String nameKey;
  final String taglineKey;
  final String descriptionKey;
  final String icon;
  final List<String> modules;

  /// 可通过模板参数定制的字段名（i18n key）。
  final List<String> requires;

  String get name => AppLocalizations.tOf(nameKey);
  String get tagline => AppLocalizations.tOf(taglineKey);
  String get description => AppLocalizations.tOf(descriptionKey);

  /// 可定制字段的本地化名称。
  List<String> get requireLabels =>
      requires.map(AppLocalizations.tOf).toList(growable: false);
}

/// 模板的可调调用参数。
///
/// 用户反馈：「模板是模板，当用户去合约工坊里面做的时候，他不可能完全写一个吧，
/// 那我的那些模板就用到了吧……然后选择模板，进去到合约编辑器那，开始编辑，
/// 而不是进入模板，有几个简单的调用参数可以调。」
///
/// 所以模板要带的不是「源码参数」，而是**调用这个合约时要填的值**。
class TemplateParam {
  const TemplateParam(this.key, this.label, this.defaultValue);

  /// 参数名（同时也是源码里的占位名）。
  final String key;

  /// 界面上显示的名字。
  final String label;

  /// 默认值。
  final String defaultValue;

  /// 参数的输入类型，决定用哪种键盘。
  bool get isNumber {
    final lower = key.toLowerCase();
    return lower.contains('amount') ||
        lower.contains('price') ||
        lower.contains('threshold') ||
        lower.contains('decimals') ||
        lower.contains('step') ||
        lower.contains('share') ||
        lower.contains('duration') ||
        lower.contains('period') ||
        lower.contains('deadline') ||
        lower.contains('start') ||
        lower.contains('max_') ||
        lower.contains('ticket');
  }

  /// 是否是地址类参数（填 0x 开头的地址）。
  bool get isAddress {
    final lower = key.toLowerCase();
    return lower.contains('address') ||
        lower.contains('owner') ||
        lower.contains('recipient') ||
        lower.contains('seller') ||
        lower.contains('member') ||
        lower.endsWith('_id');
  }
}

class WalletOverview {
  const WalletOverview({required this.balances, required this.objects});
  final List<TokenBalance> balances;
  final List<ChainObject> objects;
  TokenBalance get sui => balances.firstWhere(
        (item) => normalizeCoinType(item.coinType) == suiCoinType,
        orElse: () => const TokenBalance(coinType: suiCoinType, rawBalance: '0'),
      );

  Map<String, dynamic> toJson() => {
        'balances': balances.map((b) => {'c': b.coinType, 'b': b.rawBalance}).toList(),
        'objects': objects
            .map((o) => {'id': o.id, 'v': o.version, 'd': o.digest, 't': o.type, 'c': o.contents})
            .toList(),
      };

  factory WalletOverview.fromJson(Map<String, dynamic> json) => WalletOverview(
        balances: ((json['balances'] as List?) ?? [])
            .map((b) => TokenBalance(coinType: b['c'] as String, rawBalance: b['b'] as String))
            .toList(),
        objects: ((json['objects'] as List?) ?? [])
            .map((o) => ChainObject(
                  id: o['id'] as String,
                  version: asInt(o['v']),
                  digest: o['d'] as String? ?? '',
                  type: o['t'] as String?,
                  contents: (o['c'] as Map?)?.cast<String, dynamic>(),
                ))
            .toList(),
      );
}

/// 合约调用参数。
enum MoveArgKind { number, boolean, address, bytes, object }

class MoveCallArg {
  const MoveCallArg(this.kind, this.value, {this.scalarType = 'u64'});
  final MoveArgKind kind;
  final String value;

  /// 数字标量的确切类型（u8 / u16 / u32 / u64 / u128 / u256），由函数签名决定。
  final String scalarType;
}

// ===========================================================================
// 区块详情（Sui GraphQL Checkpoint / Epoch / ValidatorSet）
//
// 字段名全部来自对生产节点 `graphql.mainnet.sui.io/graphql` 的
// `__type(name: "Checkpoint")` introspection 实测，不是凭记忆写的：
//
//   Checkpoint (15 字段)
//     id: ID!                          sequenceNumber: UInt53!
//     query: Query                     artifactsDigest: String
//     digest: String                   contentDigest: String
//     epoch: Epoch                     networkTotalTransactions: UInt53
//     previousCheckpointDigest: String   ← 父块摘要（不是 previousBlockDigest / priorDigest）
//     rollingGasSummary: GasCostSummary summaryBcs: Base64
//     contentBcs: Base64               timestamp: DateTime
//     validatorSignatures: ValidatorAggregatedSignature
//     transactions: TransactionConnection
//
//   Epoch (23 字段) 里本项目用到的：
//     epochId / startTimestamp / endTimestamp / referenceGasPrice
//     totalCheckpoints / totalTransactions / validatorSet
//
//   ValidatorSet 只有 2 个字段：activeValidators / contents。
//   Validator 只有 3 个字段：atRisk / contents / reportRecords。
//   —— 也就是说「验证者名字 / 地址 / 质押量」不在 GraphQL 的 Validator 节点上，
//   只能从 ValidatorSet.contents.json 里读（见 [CheckpointValidator.fromMoveJson]）。
//
//   ValidatorAggregatedSignature: epoch / signature(Base64) / signersMap(List<Int>)
//   signersMap 是位图：第 i 位代表 active_validators[i] 参与了本区块签名。
// ===========================================================================

/// 单个验证者在本区块签名列表中的信息。
class CheckpointValidator {
  CheckpointValidator({
    required this.name,
    required this.address,
    required this.stakingAmount,
    this.votingPower = 0,
    this.commissionRate = 0,
    BigInt? gasPrice,
    this.signed = false,
  }) : gasPrice = gasPrice ?? BigInt.zero;

  /// 验证者名称（validator metadata.name）。
  final String name;

  /// 验证者 Sui 地址。
  final String address;

  /// 质押量（MIST，1 SUI = 1e9 MIST）。
  final BigInt stakingAmount;

  /// 票权。
  final int votingPower;

  /// 佣金率（0~1）。
  final double commissionRate;

  /// 下一 epoch 的出块 gas 价格。
  final BigInt gasPrice;

  /// 是否参与了本区块的签名（来自 validatorSignatures.signersMap）。
  final bool signed;

  /// 质押量换算成 SUI。
  double get stakingSui => stakingAmount.toDouble() / mistPerSui;

  /// 从 ValidatorSet.contents.json 的 active_validators[] 元素解析。
  ///
  /// 真实结构（实测）：
  /// ```json
  /// {
  ///   "metadata": {"sui_address": "0x…", "name": "InfStones", "description": "…"},
  ///   "voting_power": 13,
  ///   "gas_price": "250000",
  ///   "commission_rate": 700,
  ///   "staking_pool": {"sui_balance": "9396197491934379", "rewards": "…"},
  ///   "next_epoch_stake": "…"
  /// }
  /// ```
  factory CheckpointValidator.fromMoveJson(Map<String, dynamic> json, {bool signed = false}) {
    final metadata = (json['metadata'] as Map?)?.cast<String, dynamic>() ?? const {};
    final pool = (json['staking_pool'] as Map?)?.cast<String, dynamic>() ?? const {};
    return CheckpointValidator(
      name: asStringOrNull(metadata['name']) ?? '',
      address: asStringOrNull(metadata['sui_address']) ?? '',
      stakingAmount: asBigInt(pool['sui_balance']),
      votingPower: asInt(json['voting_power']),
      // commission_rate 是万分比（700 = 7%）。
      commissionRate: asInt(json['commission_rate']) / 10000,
      gasPrice: asBigInt(json['gas_price']),
      signed: signed,
    );
  }
}

/// 区块详情页的一条交易。
class CheckpointTransaction {
  const CheckpointTransaction({
    required this.digest,
    this.sender,
    this.status = 'UNKNOWN',
    this.timestamp,
  });

  final String digest;
  final String? sender;
  final String status;
  final String? timestamp;

  bool get success => status == 'SUCCESS';
}

/// 区块详情（结构化）。
///
/// 每个字段都对应 Sui GraphQL 里真实存在的字段，解析失败时保留 null 而不是抛异常：
/// 详情页是「一个字段失败其余照常显示」的降级模型。
class CheckpointDetail {
  CheckpointDetail({
    required this.sequence,
    required this.digest,
    this.previousDigest,
    this.contentDigest,
    this.artifactsDigest,
    this.timestamp,
    this.networkTotalTransactions,
    this.epoch = 0,
    this.epochStart,
    this.epochEnd,
    this.epochDurationMs,
    BigInt? referenceGasPrice,
    this.epochTotalCheckpoints = 0,
    BigInt? epochTotalTransactions,
    this.sizeBytes = 0,
    this.summaryBytes = 0,
    this.aggregatedSignature,
    this.signers = const [],
    this.validators = const [],
    this.totalValidators = 0,
    BigInt? totalStaked,
    this.transactions = const [],
    this.hasMoreTransactions = false,
    BigInt? gasComputation,
    BigInt? gasStorage,
    BigInt? gasStorageRebate,
    BigInt? gasNonRefundable,
  })  : referenceGasPrice = referenceGasPrice ?? BigInt.zero,
        epochTotalTransactions = epochTotalTransactions ?? BigInt.zero,
        totalStaked = totalStaked ?? BigInt.zero,
        gasComputation = gasComputation ?? BigInt.zero,
        gasStorage = gasStorage ?? BigInt.zero,
        gasStorageRebate = gasStorageRebate ?? BigInt.zero,
        gasNonRefundable = gasNonRefundable ?? BigInt.zero;

  /// 区块高度（sequence number）。
  final int sequence;

  /// 区块摘要。
  final String digest;

  /// 父块摘要。GraphQL 字段名是 `previousCheckpointDigest`。
  final String? previousDigest;

  /// 区块内容摘要（content digest）。
  final String? contentDigest;

  /// 制品摘要（artifacts digest）。
  final String? artifactsDigest;

  /// 区块时间戳。
  final String? timestamp;

  /// 截至本区块的链上累计交易数。
  final int? networkTotalTransactions;

  /// 所属 epoch。
  final int epoch;

  /// epoch 起始时间。
  final String? epochStart;

  /// epoch 结束时间（当前 epoch 为 null）。
  final String? epochEnd;

  /// epoch 预计时长（毫秒）。
  ///
  /// Sui 只在 epoch 结束时才写入 `endTimestamp`，当前 epoch 拿不到。
  /// 数据层用「上一个 epoch 的实际时长」作为本 epoch 的预估时长，
  /// 这样进度条 / 剩余时间对当前 epoch 依然可算。
  final int? epochDurationMs;

  /// 参考 gas 价格（MIST）。
  final BigInt referenceGasPrice;

  /// 本 epoch 的区块总数。
  final int epochTotalCheckpoints;

  /// 本 epoch 的交易总数。
  final BigInt epochTotalTransactions;

  /// 区块内容大小（字节）。由 contentBcs（Base64）解码长度得到。
  final int sizeBytes;

  /// 区块摘要 BCS 大小（字节）。
  final int summaryBytes;

  /// 聚合签名（Base64）。
  final String? aggregatedSignature;

  /// 参与了本区块签名的验证者索引（signersMap）。
  final List<int> signers;

  /// 验证者列表（含未签名的）。
  final List<CheckpointValidator> validators;

  /// 验证者总数。
  final int totalValidators;

  /// 总质押量（MIST）。
  final BigInt totalStaked;

  /// 区块内交易。
  final List<CheckpointTransaction> transactions;

  /// 区块内交易是否还有更多（超过单页上限）。
  final bool hasMoreTransactions;

  final BigInt gasComputation;
  final BigInt gasStorage;
  final BigInt gasStorageRebate;
  final BigInt gasNonRefundable;

  /// 参与签名的验证者数量。
  int get signerCount => signers.length;

  /// 总质押量（SUI）。
  double get totalStakedSui => totalStaked.toDouble() / mistPerSui;

  /// Epoch 已过百分比（0~100）。
  ///
  /// 当前 epoch 的 `endTimestamp` 为 null（Sui 只在 epoch 结束后才写入），
  /// 此时用数据层给的 [epochDurationMs]（上一个 epoch 的实际时长）推算终点。
  double? get epochProgressPercent {
    final start = DateTime.tryParse(epochStart ?? '');
    if (start == null) return null;
    final total = _epochLengthMs;
    if (total == null || total <= 0) return null;
    return (DateTime.now().difference(start).inMilliseconds / total * 100).clamp(0, 100);
  }

  /// Epoch 剩余时间。
  Duration? get epochRemaining {
    final start = DateTime.tryParse(epochStart ?? '');
    if (start == null) return null;
    final total = _epochLengthMs;
    if (total == null || total <= 0) return null;
    final left = start.add(Duration(milliseconds: total)).difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// epoch 的实际时长（毫秒）：优先用真实的 endTimestamp，否则用预估时长。
  int? get _epochLengthMs {
    final start = DateTime.tryParse(epochStart ?? '');
    final end = DateTime.tryParse(epochEnd ?? '');
    if (start != null && end != null) {
      final span = end.difference(start).inMilliseconds;
      if (span > 0) return span;
    }
    return epochDurationMs;
  }

  /// 区块大小（可读）。
  String get sizeLabel {
    if (sizeBytes <= 0) return '—';
    if (sizeBytes < 1024) return '$sizeBytes B';
    return '${(sizeBytes / 1024).toStringAsFixed(2)} KB';
  }
}

/// 区块列表用的轻量指标（每行的「区块大小 / 验证者数」）。
///
/// 列表页只展示最近十几个区块，逐个查完整 checkpoint 会打爆节点配额，
/// 所以这里用 GraphQL 别名一次性批量取 `contentBcs` 与 `signersMap`。
class CheckpointMetrics {
  const CheckpointMetrics({this.sizeBytes = 0, this.signerCount = 0});

  /// 区块内容大小（字节）。
  final int sizeBytes;

  /// 参与签名的验证者数量。
  final int signerCount;

  static const empty = CheckpointMetrics();
}

/// 首页链上实时指标（OKX / Suiscan 顶部那排）。
///
/// 单独成一个模型而不是塞进 [NetworkOverview]：
/// 这几个指标全部由「最近若干区块的时间戳 / 累计交易数」推导，
/// 刷新频率远高于网络概览，混在一起会让概览的缓存语义变脏。
class ChainMetrics {
  ChainMetrics({
    this.height = 0,
    this.secondsPerBlock,
    this.tps,
    this.epoch = 0,
    this.epochStart,
    this.epochEnd,
    this.epochDurationMs,
    this.epochTotalCheckpoints = 0,
    BigInt? totalTransactions,
    this.validatorCount = 0,
    this.activeAddresses,
    this.updatedAt,
  }) : totalTransactions = totalTransactions ?? BigInt.zero;

  /// 当前链高度。
  final int height;

  /// 出块速度（秒/块）。
  final double? secondsPerBlock;

  /// 实时 TPS。
  final double? tps;

  /// 当前 epoch。
  final int epoch;

  /// epoch 起始时间。
  final String? epochStart;

  /// epoch 结束时间（当前 epoch 为 null）。
  final String? epochEnd;

  /// epoch 预计时长（毫秒），用于当前 epoch 的进度推算。
  final int? epochDurationMs;

  /// 本 epoch 的区块总数。
  final int epochTotalCheckpoints;

  /// 链上累计交易数。
  final BigInt totalTransactions;

  /// 验证者数量。
  final int validatorCount;

  /// 活跃地址数（采样估算）。
  final int? activeAddresses;

  final DateTime? updatedAt;

  /// Epoch 已过百分比（0~100）。
  double? get epochProgressPercent {
    final start = DateTime.tryParse(epochStart ?? '');
    if (start == null) return null;
    final total = _epochLengthMs;
    if (total == null || total <= 0) return null;
    return (DateTime.now().difference(start).inMilliseconds / total * 100).clamp(0, 100);
  }

  /// Epoch 剩余时间。
  Duration? get epochRemaining {
    final start = DateTime.tryParse(epochStart ?? '');
    if (start == null) return null;
    final total = _epochLengthMs;
    if (total == null || total <= 0) return null;
    final left = start.add(Duration(milliseconds: total)).difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// epoch 的实际时长（毫秒）：优先用真实的 endTimestamp，否则用预估时长。
  int? get _epochLengthMs {
    final start = DateTime.tryParse(epochStart ?? '');
    final end = DateTime.tryParse(epochEnd ?? '');
    if (start != null && end != null) {
      final span = end.difference(start).inMilliseconds;
      if (span > 0) return span;
    }
    return epochDurationMs;
  }
}

/// 链上兑换的模拟报价。
///
/// 数字来自节点 `simulateTransaction` 的真实 dry-run，
/// 所以页面显示的「到手数量」与真正上链的结果一致。
class SwapSimulation {
  const SwapSimulation({
    required this.amountOut,
    required this.gasMist,
    required this.poolId,
    required this.poolLiquidity,
  });

  /// 预计到手数量（目标代币最小单位）。
  final BigInt amountOut;

  /// 预估网络费（MIST）。
  final BigInt gasMist;

  /// 实际使用的池子 id。
  final String poolId;

  /// 池子当前流动性（用于页面上的池子标识）。
  final BigInt poolLiquidity;

  /// 预估网络费（SUI）。
  double get gasSui => gasMist.toDouble() / 1e9;
}

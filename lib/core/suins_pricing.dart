/// SuiNS 注册前的链上核查：**这个名字现在还能不能注册、每年多少钱**。
///
/// ## 为什么不做「应用内一键注册」
///
/// 有人会问：既然域名 NFT 都能改了，注册为什么不行？因为 SuiNS 的注册
/// 不是一笔简单的 `register(name)`，而是一条**两阶段付款**流水：
///
/// ```
/// payment::init_registration(suins, name) -> PaymentIntent
/// payment::finalize_payment<Coin>(intent, suins, …, coin) -> Receipt
/// payment::register(receipt, suins, clock, ctx) -> SuinsRegistration
/// ```
///
/// 关键是 `Coin<SUI>` 的金额必须**在构造交易时精确**：链上没有
/// 「按报价自动扣款」的入口，`finalize_payment` 收到多少就按多少记账，
/// 少一个 MIST 直接 abort、多给的不会退。要拿到精确金额，只能先
/// `devInspect` 跑一遍 `init_registration` + `base_amount` 读返回值，
/// 再用同一份数据构造第二笔真实交易。
///
/// 这条链路任何一个环节对不上（折扣策略、续费折扣、CNY 计价、
/// 合约升级换代），用户看到的就是「交易失败但 gas 已扣」。
/// 所以这里的边界划在：**报价与核查在应用内做真（链上读数），
/// 付款那一步交给官方页面**——用户看到的价格和官方页面一致，
/// 不会出现「钱包说 0.01 SUI，实际扣 0.5 SUI」。
///
/// ## 价格从哪来（2026-11-14 实测）
///
/// SuiNS 共享对象 `0x6e0d…2871` 的 dynamic field 里挂着
/// `PricingConfig`，内容是一张「名字长度 → 每年价格（MIST）」的表：
///
/// | 长度 | 每年 |
/// |---|---|
/// | 3 | 0.5 SUI |
/// | 4 | 0.1 SUI |
/// | 5–63 | 0.01 SUI |
///
/// 这是合约 `pricing_config::calculate_base_price` 直接用的同一张表，
/// 不是二手抓取，也不是估算。
library;

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'sui_api.dart';
import 'suins.dart';
import 'suins_domain.dart';

/// 一档定价：`[minLen, maxLen]` 字符的域名，每年 `mistPerYear`。
class SuiNsPriceRule {
  const SuiNsPriceRule({required this.minLen, required this.maxLen, required this.mistPerYear});
  final int minLen;
  final int maxLen;
  final BigInt mistPerYear;

  bool covers(int length) => length >= minLen && length <= maxLen;

  String get label => minLen == maxLen ? '$minLen 位' : '$minLen–$maxLen 位';
}

/// 一次「能不能注册 + 多少钱」的核查结果。
class SuiNsQuote {
  const SuiNsQuote({
    required this.name,
    required this.status,
    required this.length,
    this.mistPerYear,
    this.years = 1,
    this.holder,
    this.expiresAt,
    this.note,
  });

  final String name;

  /// 输入是否合法、是否可注册、是否已被占用/已过期。
  final SuiNsQuoteStatus status;

  /// 名字标签长度（不含 `.sui`）。
  final int length;

  /// 每年价格（MIST）。查不到定价表时为 null。
  final BigInt? mistPerYear;

  final int years;

  /// 已被占用时的持有人地址。
  final String? holder;

  /// 已被占用时的到期时间。
  final DateTime? expiresAt;

  final String? note;

  bool get available => status == SuiNsQuoteStatus.available || status == SuiNsQuoteStatus.reclaimable;

  /// 总价（MIST）。
  BigInt? get totalMist => mistPerYear == null ? null : mistPerYear! * BigInt.from(years);

  double? get suiPerYear => mistPerYear == null ? null : mistPerYear!.toDouble() / 1e9;

  double? get totalSui => totalMist == null ? null : totalMist!.toDouble() / 1e9;
}

enum SuiNsQuoteStatus {
  /// 名字合法且当前无人持有。
  available,

  /// 名字合法，记录还在但已过期 —— 原持有人没有续费，可以重新注册
  /// （链上会先把旧记录 burn 掉）。
  reclaimable,

  /// 已被持有且未过期。
  taken,

  /// 多级域名（`a.b.sui`）：官方 GraphQL 不解析，SuiNS 也不支持在
  /// 主注册表里申请，只能在已持有的域名下面发子域名。
  unsupported,

  /// 格式不合法（大写、带 `@`、没有 `.sui` 后缀等）。
  invalid,

  /// 网络/接口失败，无法判断。
  unknown,
}

/// SuiNS 定价表 + 可用性核查。
class SuiNsPricing {
  SuiNsPricing._();

  static List<SuiNsPriceRule>? _rules;
  static DateTime? _rulesAt;
  static const _ttl = Duration(minutes: 10);

  /// 测试用：丢掉缓存的定价表。
  @visibleForTesting
  static void clearCache() {
    _rules = null;
    _rulesAt = null;
  }

  /// 读定价表（缓 10 分钟）。合约升级才会变，不需要频繁拉。
  static Future<List<SuiNsPriceRule>> rules({String network = 'mainnet', bool forceRefresh = false}) async {
    if (!forceRefresh && _rules != null && _rulesAt != null && DateTime.now().difference(_rulesAt!) < _ttl) {
      return _rules!;
    }
    final data = await SuiApi.instance.rawQuery(
      r'''
      query SuiNsPricing($suins: SuiAddress!) {
        object(address: $suins) {
          dynamicFields(first: 40) {
            nodes {
              contents {
                type { repr }
                json
              }
            }
          }
        }
      }
      ''',
      {'suins': SuiNsRegistry.registryId},
      network: network,
      timeout: const Duration(seconds: 15),
    );

    final nodes = ((data['object'] as Map?)?['dynamicFields'] as Map?)?['nodes'] as List? ?? const [];
    for (final raw in nodes) {
      final contents = (raw as Map)['contents'] as Map?;
      if (contents == null) continue;
      final type = ((contents['type'] as Map?)?['repr'] as String?) ?? '';
      if (!type.endsWith('::pricing_config::PricingConfig')) continue;
      final json = (contents['json'] as Map?)?.cast<String, dynamic>();
      final value = (json?['value'] as Map?)?.cast<String, dynamic>();
      final pricing = (value?['pricing'] as Map?)?.cast<String, dynamic>();
      final rows = (pricing?['contents'] as List?) ?? const [];
      final out = <SuiNsPriceRule>[];
      for (final row in rows) {
        final r = (row as Map).cast<String, dynamic>();
        final key = (r['key'] as Map?)?.cast<String, dynamic>();
        final minLen = int.tryParse('${key?['pos0'] ?? ''}');
        final maxLen = int.tryParse('${key?['pos1'] ?? ''}');
        final price = BigInt.tryParse('${r['value'] ?? ''}');
        if (minLen == null || maxLen == null || price == null) continue;
        out.add(SuiNsPriceRule(minLen: minLen, maxLen: maxLen, mistPerYear: price));
      }
      out.sort((a, b) => a.minLen.compareTo(b.minLen));
      if (out.isNotEmpty) {
        _rules = out;
        _rulesAt = DateTime.now();
        return out;
      }
    }
    throw const SuiApiException('SuiNS pricing config not found');
  }

  /// 核查一个名字：先本地校验格式，再查链上记录，最后套价格表。
  ///
  /// `forceRefresh` 用在确认页：可用性在用户付款前必须重新确认一次。
  static Future<SuiNsQuote> quote(
    String input, {
    int years = 1,
    String network = 'mainnet',
    bool forceRefresh = true,
  }) async {
    // 注册页的输入框后面常显着 `.sui`，用户只会敲 `alice`。
    // 所以这里对裸名字补后缀；`SuiNs.normalize` 在别处（转账解析）
    // 故意不接受裸名字（避免把普通单词误当域名），那套规则在这里不适用。
    var text = input.trim();
    if (text.isNotEmpty && !text.contains('.')) text = '$text${SuiNs.suffix}';

    // 多级名称要先判：normalize 会把 `a.b.sui` 当非法输入，但「不支持」和
    // 「格式错误」对用户是两件事 —— 前者是 SuiNS 的规则，后者是打错了。
    if (SuiNs.isSubName(text)) {
      return SuiNsQuote(name: text.toLowerCase(), status: SuiNsQuoteStatus.unsupported, length: 0, note: 'subdomain');
    }
    final normalized = SuiNs.normalize(text);
    if (normalized == null) {
      return SuiNsQuote(name: text, status: SuiNsQuoteStatus.invalid, length: 0, note: 'invalid');
    }
    final label = normalized.substring(0, normalized.length - SuiNs.suffix.length);

    BigInt? perYear;
    try {
      final table = await rules(network: network);
      for (final rule in table) {
        if (rule.covers(label.length)) {
          perYear = rule.mistPerYear;
          break;
        }
      }
    } catch (_) {
      perYear = null; // 价格拿不到不影响可用性判断
    }

    final resolved = await SuiNs.resolve(normalized, network: network, forceRefresh: forceRefresh);
    SuiNsQuote done(SuiNsQuoteStatus status, {String? holder, DateTime? expiresAt, String? note}) => SuiNsQuote(
          name: normalized,
          status: status,
          length: label.length,
          mistPerYear: perYear,
          years: years,
          holder: holder,
          expiresAt: expiresAt,
          note: note,
        );

    switch (resolved.status) {
      case SuiNameStatus.notFound:
        return done(SuiNsQuoteStatus.available);
      case SuiNameStatus.expired:
        return done(SuiNsQuoteStatus.reclaimable, expiresAt: resolved.expiresAt);
      case SuiNameStatus.ok:
      // 解析成功、或名字在链上但暂时查不到持有者 —— 两种都属于「已被占用」，
      // 因为名字的所有权不在你手上，注册一定失败。
      case SuiNameStatus.noAddress:
        return done(SuiNsQuoteStatus.taken, holder: resolved.address, expiresAt: resolved.expiresAt);
      case SuiNameStatus.unsupported:
        return done(SuiNsQuoteStatus.unsupported);
      case SuiNameStatus.invalid:
        return done(SuiNsQuoteStatus.invalid);
      case SuiNameStatus.network:
        return done(SuiNsQuoteStatus.unknown);
    }
  }
}

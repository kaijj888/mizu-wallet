/// SuiNS（Sui Name Service）解析：把 `alice.sui` 变成可转账的 0x 地址。
///
/// ## 为什么需要这一层
///
/// Sui 的交易只认 32 字节地址，链上**没有**「转给域名」这种交易类型：
/// 域名解析发生在客户端，签名前就要把 `alice.sui` 换成 `0x…`。
/// 所以钱包要做的三件事是：输入时解析、确认页把地址摊开给用户看、
/// 发送时只用解析后的地址（原文无论如何都不进交易）。
///
/// ## 数据来源（2026-11-14 在生产节点逐条实测）
///
/// `https://graphql.mainnet.sui.io/graphql` 原生带 SuiNS 字段，
/// 不需要 SuiNS 自己的 REST/SDK，也不需要额外依赖：
///
/// ```graphql
/// query {
///   nameRecord(name: "navi.sui") {
///     domain
///     target { address }          # target_address 已设置时非空
///     contents { json }           # nft_id / expiration_timestamp_ms / target_address
///   }
/// }
/// ```
///
/// 实测结论：
///
/// 1. `mysten.sui` → `target` 为 `null`，但 `contents.json.target_address`
///    同样为 `null`。按 SuiNS 规则，未设置目标地址的名字默认指向
///    **NFT 持有者**，因此这里补一次 `object(address: nft_id) { owner }`。
///    不补的话，链上明明存在的名字会被判成「解析不到」。
/// 2. 名称必须是**全小写、单标签**：`NAVI.sui` 报
///    「Only lowercase letters, numbers, and hyphens are allowed」，
///    `@navi.sui` 报「Domain must include only one separator」，
///    `navi` 报「Domain must contain at least one label」。
///    → 本地先按同一套规则校验，非法输入根本不发请求。
/// 3. 子域名 `sub.navi.sui` 官方 GraphQL 直接返回 `null`（不是报错）。
///    也就是说官方接口**只解析一级 `.sui`**，所以这里对多级名称
///    明确回「不支持」，而不是含糊地说「查不到」。
/// 4. `address(name: "…")` 也能直接拿到地址，但它不返回域名原文、
///    不返回到期时间，也不做 NFT 持有者回落，因此不走它。
library;

import 'dart:async';

import 'sui_address.dart';
import 'sui_api.dart';

/// 一次域名解析的结果状态。
enum SuiNameStatus {
  /// 解析成功，[SuiNameResult.address] 可直接用于转账。
  ok,

  /// 链上没有这个域名（未注册 / 已过期释放）。
  notFound,

  /// 域名已过期：记录可能还挂在链上，但已不归原主。
  expired,

  /// 域名存在，但既没设 target_address，NFT 也查不到持有者。
  noAddress,

  /// 输入格式不合法（大写 / 非法字符 / 少了 .sui …）。
  invalid,

  /// 官方接口不支持多级名称（`a.b.sui`）。
  unsupported,

  /// 网络或节点错误，稍后重试即可。
  network,
}

/// 域名解析结果。[status] 决定 UI 怎么展示，[address] 只在 [SuiNameStatus.ok] 时可信。
class SuiNameResult {
  const SuiNameResult(this.status, {this.domain, this.address, this.expiresAt, this.detail});

  const SuiNameResult.invalid(String input, String why)
      : status = SuiNameStatus.invalid,
        domain = input,
        address = null,
        expiresAt = null,
        detail = why;

  final SuiNameStatus status;

  /// 规范化后的完整域名（`alice.sui`）。
  final String? domain;

  /// 解析出的目标地址（已补零到 64 位）。
  final String? address;

  /// 到期时间（链上 `expiration_timestamp_ms`）。
  final DateTime? expiresAt;

  /// 附加说明（面向用户的 key，见 strings_extra）。
  final String? detail;

  bool get isOk => status == SuiNameStatus.ok && address != null;
}

class _CacheEntry {
  _CacheEntry(this.result, this.at);
  final SuiNameResult result;
  final DateTime at;
}

/// SuiNS 解析器。带内存缓存与并发去重，避免边打字边打爆节点。
class SuiNs {
  SuiNs._();

  /// 解析结果缓存时长。域名改指向不频繁，5 分钟足够新。
  static const cacheTtl = Duration(minutes: 5);

  static final Map<String, _CacheEntry> _cache = {};
  static final Map<String, Future<SuiNameResult>> _inflight = {};

  /// 后缀：Sui 域名固定 `.sui`。
  static const suffix = '.sui';

  /// 单个标签的最大长度（与官方 GraphQL 校验一致：`[1, 63]`）。
  static const maxLabelLength = 63;

  static final RegExp _label = RegExp(r'^[a-z0-9-]+$');

  /// 规范化用户输入；不是合法的一级 `.sui` 名称时返回 null。
  ///
  /// 接受：`alice.sui`、`Alice.SUI`（转小写）、`  alice.sui  `、`@alice`、`@alice.sui`。
  /// 拒绝：空、多级域名、非法字符、超长、缺后缀且带 `@` 也没有。
  static String? normalize(String input) {
    var text = input.trim().toLowerCase();
    if (text.isEmpty) return null;
    if (text.startsWith('@')) text = text.substring(1);
    if (!text.contains('.')) {
      // 裸名字只在带 @ 时补后缀，避免把普通单词误当域名。
      if (!input.trim().startsWith('@')) return null;
      text = '$text$suffix';
    } else if (text.startsWith('.')) {
      return null;
    }
    if (!text.endsWith(suffix)) return null;
    final label = text.substring(0, text.length - suffix.length);
    if (label.isEmpty || label.length > maxLabelLength) return null;
    if (!_label.hasMatch(label)) return null;
    if (label.startsWith('-') || label.endsWith('-')) return null;
    return text;
  }

  /// 看起来像域名（用于 UI 决定是否显示「解析中」而不是红字报错）。
  static bool looksLikeName(String input) {
    final text = input.trim().toLowerCase();
    return text.contains('.') || text.startsWith('@');
  }

  /// 是否是多级域名（官方 GraphQL 不支持）。
  static bool isSubName(String input) {
    final text = input.trim().toLowerCase();
    final body = text.startsWith('@') ? text.substring(1) : text;
    if (!body.endsWith(suffix)) return false;
    return body.substring(0, body.length - suffix.length).contains('.');
  }

  /// 清空缓存（切换网络 / 测试用）。
  static void clearCache() {
    _cache.clear();
    _inflight.clear();
  }

  /// 解析域名。同一域名并发调用只会发一次请求。
  ///
  /// [forceRefresh] 为 true 时跳过缓存：签名前复核「名字现在指向谁」必须拿
  /// 最新值，缓存里几分钟前的地址可能已经被改名了。
  static Future<SuiNameResult> resolve(String input, {String network = 'mainnet', bool forceRefresh = false}) {
    final domain = normalize(input);
    if (domain == null) {
      if (isSubName(input)) {
        return Future.value(SuiNameResult(SuiNameStatus.unsupported, domain: input.trim().toLowerCase()));
      }
      return Future.value(SuiNameResult.invalid(input.trim(), 'send.nameInvalid'));
    }
    final key = '$network|$domain';
    if (!forceRefresh) {
      final cached = _cache[key];
      if (cached != null && DateTime.now().difference(cached.at) < cacheTtl) {
        return Future.value(cached.result);
      }
    }
    final running = _inflight[key];
    if (running != null) return running;

    final future = _resolveRemote(domain, network);
    _inflight[key] = future;
    return future.whenComplete(() => _inflight.remove(key));
  }

  static Future<SuiNameResult> _resolveRemote(String domain, String network) async {
    try {
      final data = await SuiApi.instance.rawQuery(
        r'''
        query ResolveSuiName($name: String!) {
          nameRecord(name: $name) {
            domain
            target { address }
            contents { json }
          }
        }
      ''',
        {'name': domain},
        network: network,
        timeout: const Duration(seconds: 10),
      );
      final record = (data['nameRecord'] as Map?)?.cast<String, dynamic>();
      if (record == null) return _remember(domain, network, SuiNameResult(SuiNameStatus.notFound, domain: domain));

      final contents = ((record['contents'] as Map?)?['json'] as Map?)?.cast<String, dynamic>() ?? const {};
      final expiresMs = int.tryParse('${contents['expiration_timestamp_ms'] ?? ''}');
      final expiresAt = expiresMs == null || expiresMs <= 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiresMs, isUtc: true).toLocal();
      if (expiresAt != null && expiresAt.isBefore(DateTime.now())) {
        return _remember(domain, network, SuiNameResult(SuiNameStatus.expired, domain: domain, expiresAt: expiresAt));
      }

      var target = normalizeSuiAddress((record['target'] as Map?)?['address'] as String?);
      if (target == null || _isZero(target)) {
        // target_address 未设置 → 落到 NFT 持有者（SuiNS 的默认指向）。
        final nftId = contents['nft_id'] as String?;
        if (nftId != null && nftId.isNotEmpty) {
          target = await _ownerOf(nftId, network);
        }
      }
      if (target == null || _isZero(target)) {
        return _remember(domain, network, SuiNameResult(SuiNameStatus.noAddress, domain: domain, expiresAt: expiresAt));
      }
      return _remember(domain, network, SuiNameResult(SuiNameStatus.ok, domain: domain, address: target, expiresAt: expiresAt));
    } on SuiApiException {
      // 网络类失败不写缓存：下次输入或重试要能拿到新鲜结果。
      return SuiNameResult(SuiNameStatus.network, domain: domain);
    } catch (_) {
      return SuiNameResult(SuiNameStatus.network, domain: domain);
    }
  }

  static SuiNameResult _remember(String domain, String network, SuiNameResult result) {
    _cache['$network|$domain'] = _CacheEntry(result, DateTime.now());
    return result;
  }

  static bool _isZero(String address) => address.substring(2).replaceAll('0', '').isEmpty;

  /// 查对象持有者（SuiNS 未设 target 时的回落路径）。
  static Future<String?> _ownerOf(String objectId, String network) async {
    final id = normalizeSuiAddress(objectId);
    if (id == null) return null;
    final data = await SuiApi.instance.rawQuery(
      r'''
      query SuiNameOwner($id: SuiAddress!) {
        object(address: $id) {
          owner {
            __typename
            ... on AddressOwner { address { address } }
          }
        }
      }
    ''',
      {'id': id},
      network: network,
      timeout: const Duration(seconds: 10),
    );
    final owner = ((data['object'] as Map?)?['owner'] as Map?)?.cast<String, dynamic>();
    if (owner == null || owner['__typename'] != 'AddressOwner') return null;
    return normalizeSuiAddress((owner['address'] as Map?)?['address'] as String?);
  }

  /// 反向解析：地址 → 默认域名（用于收款页 / 确认页展示）。
  ///
  /// 失败一律返回 null：这只是锦上添花的展示，不能影响转账主流程。
  static final Map<String, String?> _reverse = {};

  static Future<String?> reverse(String address, {String network = 'mainnet'}) async {
    final id = normalizeSuiAddress(address);
    if (id == null) return null;
    final key = '$network|$id';
    if (_reverse.containsKey(key)) return _reverse[key];
    try {
      final data = await SuiApi.instance.rawQuery(
        r'''
        query ReverseSuiName($address: SuiAddress!) {
          address(address: $address) {
            defaultNameRecord { domain }
          }
        }
      ''',
        {'address': id},
        network: network,
        timeout: const Duration(seconds: 8),
      );
      final record = ((data['address'] as Map?)?['defaultNameRecord'] as Map?)?.cast<String, dynamic>();
      final domain = record?['domain'] as String?;
      _reverse[key] = domain;
      return domain;
    } catch (_) {
      return null;
    }
  }
}

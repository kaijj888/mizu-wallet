/// SuiNS 域名管理：列出我持有的域名、改解析地址、设主域名、把域名当 NFT 转走。
///
/// ## 链上事实（2026-11-14 用生产节点 + 合约源码核对）
///
/// 1. **域名本身就是一枚 NFT**，不是「另外还有一个 NFT 可以互转」。
///    类型：`0xd22b…::suins_registration::SuinsRegistration`，
///    `contents.json` 里直接带 `domain_name` 与 `expiration_timestamp_ms`。
///    注册、续费、转让，动的都是这枚 NFT。所以这里不发明「域名转 NFT」这种
///    不存在的操作，而是让同一个对象在「域名」和「NFT」两个入口都能被找到、
///    被管理。
///
/// 2. **改解析地址**（`controller::set_target_address`）：
///    ```
///    (suins: &mut SuiNS, nft: &SuinsRegistration, new_target: Option<address>, clock: &Clock)
///    ```
///    参数顺序来自 `MystenLabs/suins-contracts` 的 `controller.move`，
///    与官方 TS SDK `setTargetAddress` 一一对应。
///
/// 3. **设主域名**（`controller::set_reverse_lookup(suins, domain_name, ctx)`）
///    在合约里有硬校验（`registry.move`）：
///    ```
///    assert!(target.is_some(), ETargetNotSet);
///    assert!(some(address) == target, ERecordMismatch);
///    ```
///    也就是说，**域名当前的解析地址必须等于调用者本人**，否则直接 abort。
///    所以「设为主域名」必须在同一个 PTB 里先把自己写成解析地址，再设反向记录，
///    否则用户只会看到一笔莫名其妙的失败交易。
library;

import 'package:sui_dart/sui.dart' show Transaction;

import 'sui_address.dart';
import 'sui_api.dart';
import 'suins.dart';

/// 我持有的一个 SuiNS 域名（= 一枚 SuinsRegistration NFT + 它的解析记录）。
class SuiNsDomain {
  SuiNsDomain({
    required this.name,
    required this.nftId,
    this.expiresAt,
    this.imageUrl,
    this.target,
  });

  /// 完整域名，例如 `alice.sui`。
  final String name;

  /// NFT 对象 id（转让、改解析都作用于它）。
  final String nftId;

  /// 到期时间（链上毫秒）。
  final DateTime? expiresAt;

  /// 链上 `image_url`（IPFS CID）。国内多半取不到，仅作装饰候选。
  final String? imageUrl;

  /// 当前解析地址。null = 没设（按 SuiNS 规则会落到 NFT 持有者）。
  String? target;

  bool get isExpired => expiresAt != null && expiresAt!.isBefore(DateTime.now());

  /// 剩余天数，用于「快到期了」提示。
  int? get daysLeft {
    final exp = expiresAt;
    if (exp == null) return null;
    return exp.difference(DateTime.now()).inDays;
  }
}

/// SuiNS 合约常量与写操作构造器。
class SuiNsRegistry {
  SuiNsRegistry._();

  /// SuiNS 主包（`controller` / `suins` / `registry` 都在这里）。
  static const packageId = '0xd22b24490e0bae52676651b4f56660a5ff8022a2576e0089f79b3c88d44e08f0';

  /// 全局 `SuiNS` 共享对象（`registry` 字段在它里面）。
  static const registryId = '0x6e0ddefc0ad98889c04bab9639e512c21766c5e6366f89e696956d9be6952871';

  /// 系统 Clock 对象。
  static const clockId = '0x6';

  /// 域名 NFT 的完整类型。
  static const registrationType = '$packageId::suins_registration::SuinsRegistration';

  /// 列表缓存：切来切去（首页 tab / 详情返回）不该每次都打节点。
  static final Map<String, (DateTime, List<SuiNsDomain>)> _cache = {};
  static const _cacheTtl = Duration(seconds: 60);

  /// 某个地址持有的全部域名。
  ///
  /// 一次查询拿全：NFT 里已经有名字和到期时间，只有解析地址要逐条补
  /// （域名数量通常是几个到几十个，并发补齐比串行快得多）。
  static Future<List<SuiNsDomain>> ownedBy(
    String address, {
    String network = 'mainnet',
    bool forceRefresh = false,
  }) async {
    final owner = normalizeSuiAddress(address);
    if (owner == null) return const [];
    final cacheKey = '$network|$owner';
    if (!forceRefresh) {
      final hit = _cache[cacheKey];
      if (hit != null && DateTime.now().difference(hit.$1) < _cacheTtl) return hit.$2;
    }
    // 单页上限 50；持有域名很多的地址（做批量注册的）必须翻页，否则列表被截断。
    final domains = <SuiNsDomain>[];
    String? cursor;
    for (var page = 0; page < 3; page++) {
      final data = await SuiApi.instance.rawQuery(
        r'''
        query MySuiNsDomains($owner: SuiAddress!, $type: String!, $cursor: String) {
          address(address: $owner) {
            objects(first: 50, after: $cursor, filter: { type: $type }) {
              nodes {
                address
                contents { json }
              }
              pageInfo { hasNextPage endCursor }
            }
          }
        }
        ''',
        {'owner': owner, 'type': registrationType, 'cursor': cursor},
        network: network,
        timeout: const Duration(seconds: 15),
      );
      final connection = ((data['address'] as Map?)?['objects'] as Map?)?.cast<String, dynamic>();
      final nodes = (connection?['nodes'] as List?) ?? const [];
      for (final raw in nodes) {
        final node = (raw as Map).cast<String, dynamic>();
        final json = ((node['contents'] as Map?)?['json'] as Map?)?.cast<String, dynamic>() ?? const {};
        final name = (json['domain_name'] as String?)?.toLowerCase();
        final id = node['address'] as String?;
        if (name == null || name.isEmpty || id == null) continue;
        final ms = int.tryParse('${json['expiration_timestamp_ms'] ?? ''}');
        domains.add(SuiNsDomain(
          name: name,
          nftId: id,
          expiresAt: ms == null || ms <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal(),
          imageUrl: json['image_url'] as String?,
        ));
      }
      final info = (connection?['pageInfo'] as Map?)?.cast<String, dynamic>();
      final more = info?['hasNextPage'] == true;
      cursor = info?['endCursor'] as String?;
      if (!more || cursor == null) break;
    }
    // 解析地址逐条补；单条失败不影响列表展示。
    await Future.wait(domains.map((domain) async {
      try {
        final record = await SuiNs.resolve(domain.name, network: network);
        if (record.isOk) domain.target = record.address;
      } catch (_) {}
    }));
    domains.sort((a, b) => a.name.compareTo(b.name));
    _cache[cacheKey] = (DateTime.now(), domains);
    return domains;
  }

  /// 按 NFT 对象 id 反查域名。
  ///
  /// NFT 页里的 SuiNS 对象只有 object id，没有名字；点进去之前补这一查，
  /// 查不到就退回普通对象详情，不让用户卡在空白页。
  static Future<SuiNsDomain?> byNftId(String nftId, {String network = 'mainnet'}) async {
    final id = normalizeSuiAddress(nftId);
    if (id == null) return null;
    try {
      final data = await SuiApi.instance.rawQuery(
        r'''
        query SuiNsByNft($id: SuiAddress!) {
          object(address: $id) {
            address
            asMoveObject { contents { json } }
          }
        }
        ''',
        {'id': id},
        network: network,
        timeout: const Duration(seconds: 12),
      );
      final object = (data['object'] as Map?)?.cast<String, dynamic>();
      final json = ((object?['asMoveObject'] as Map?)?['contents'] as Map?)?['json'] as Map?;
      final name = (json?['domain_name'] as String?)?.toLowerCase();
      if (name == null || name.isEmpty) return null;
      final ms = int.tryParse('${json?['expiration_timestamp_ms'] ?? ''}');
      final domain = SuiNsDomain(
        name: name,
        nftId: id,
        expiresAt: ms == null || ms <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal(),
        imageUrl: json?['image_url'] as String?,
      );
      try {
        final record = await SuiNs.resolve(name, network: network);
        if (record.isOk) domain.target = record.address;
      } catch (_) {}
      return domain;
    } catch (_) {
      return null;
    }
  }

  /// 改解析地址。`target` 传 null 表示清空（NFT 持有者成为默认指向）。
  static Transaction setTargetAddress({required String nftId, required String? target}) {
    final tx = Transaction();
    final normalized = target == null ? null : normalizeSuiAddress(target);
    tx.moveCall(
      '$packageId::controller::set_target_address',
      arguments: [
        tx.object(registryId),
        tx.object(nftId),
        tx.pure.option('address', normalized),
        tx.object(clockId),
      ],
    );
    return tx;
  }

  /// 设为主域名（反向解析）。
  ///
  /// 合约要求「域名当前解析地址 == 调用者」，所以这里先把自己写成解析地址，
  /// 再设反向记录 —— 两步一个 PTB，要么都成，要么都不成。
  static Transaction claimPrimary({required String nftId, required String name, required String self}) {
    final tx = Transaction();
    final owner = normalizeSuiAddress(self);
    tx.moveCall(
      '$packageId::controller::set_target_address',
      arguments: [
        tx.object(registryId),
        tx.object(nftId),
        tx.pure.option('address', owner),
        tx.object(clockId),
      ],
    );
    tx.moveCall(
      '$packageId::controller::set_reverse_lookup',
      arguments: [
        tx.object(registryId),
        tx.pure.string(name),
      ],
    );
    return tx;
  }

  /// 取消主域名（反向记录）。
  static Transaction clearPrimary() {
    final tx = Transaction();
    tx.moveCall(
      '$packageId::controller::unset_reverse_lookup',
      arguments: [tx.object(registryId)],
    );
    return tx;
  }

  /// 把域名当 NFT 转给别人：转移 `SuinsRegistration` 对象本身。
  ///
  /// 转走后域名、解析记录、到期时间都跟着走 —— 这就是「域名 == NFT」的证据，
  /// 不需要另造一个「打包成 NFT」的操作。
  static Transaction transfer({required String nftId, required String recipient}) {
    final tx = Transaction();
    tx.transferObjects([tx.object(nftId)], normalizeSuiAddress(recipient) ?? recipient);
    return tx;
  }
}

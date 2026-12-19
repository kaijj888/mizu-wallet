/// 发射台数据源。
///
/// ## 两条数据流物理隔离
///
/// - **发射台交易流**：只读 `OnChainLaunchpadRepository`，按官方 core 包的
///   **完整事件类型**订阅 `NewCoin`，再以链上 Registry 对象为准做准入。
/// - **钱包只读流**：Mizu 原有的全链行情/代币列表，照旧，两者不合并。
///
/// ## 零服务器
///
/// 全部走 Sui GraphQL / gRPC 公共节点，客户端直连，无自建索引器、无常驻后端。
///
/// ## 2026-11-04 按官方文档 + 生产节点 introspection 复审
///
/// 旧实现的 `eventsQuery()` 用了 `type { repr }` 和
/// `sendingModule { package { digest } }` —— **这两个字段在 Sui GraphQL
/// `Event` 类型上根本不存在**，生产节点实测直接返回
/// `GRAPHQL_VALIDATION_FAILED`，整条链上路径从来没跑通过。
///
/// 实测（graphql.mainnet.sui.io）`Event` 的真实字段是：
/// `contents / eventBcs / sender / sequenceNumber / timestamp /
///  transaction / transactionModule`。
/// 事件类型在 `contents.type.repr`；发射包在
/// `transactionModule.package.address`（`digest` 是对象摘要，不是包 ID）。
///
/// ## 2026-11-06 生产节点实测纠正（graphql.mainnet.sui.io）
///
/// 旧注释/旧 schema 测试声称「`EventFilter.type` 支持省略包前缀的后缀写法
/// `::module::Event`」——**主网实测不成立**：
/// `filter: { type: "::module::Event" }` 直接返回
/// `Invalid filter format, expected: package[::module[::type[<type_params>]]]`。
/// 生产节点只接受 `package[::module[::type]]` 形式的**完整包前缀**。
/// 因此 [OnChainLaunchpadRepository.eventsQuery] 必须用完整事件类型，
/// 且升级包地址变化后要为每个血缘包各拼一个完整类型分别查。
///
/// 另：`EventFilter` 的 introspection 只有
/// `afterCheckpoint/atCheckpoint/beforeCheckpoint/sender/module/type`
/// ——**没有按发射包地址过滤的字段**，血缘只能靠多次查询 + 客户端复核。
/// 客户端仍用 [LaunchpadPolicy.isOfficialEvent] 严格核对，绝不单靠服务端过滤。
library;

import 'launchpad_config.dart';
import 'onchain/dex_market_repository.dart';
import 'onchain/market_snapshot.dart';
import 'launchpad_demo_data.dart';
import 'launchpad_models.dart';
import 'launchpad_policy.dart';
import 'sui_address.dart';
import 'sui_api.dart';

/// 数据源抽象。UI 只认这个接口，替换成链上实现时一行不改。
/// 数据源种类。UI 用它决定文案，**不能靠 `isLive` 猜**：
/// 「官方发射台实时」和「第三方 DEX 池子快照」都是 live，但说法完全不同。
enum LaunchpadSourceKind {
  /// 离线演示。
  demo,

  /// 本平台官方 core 包，实时事件流。
  official,

  /// 第三方 DEX（Cetus）池子成交快照，只读。
  dexSnapshot,
}

abstract class LaunchpadRepository {
  /// 数据源种类，见 [LaunchpadSourceKind]。
  LaunchpadSourceKind get kind => LaunchpadSourceKind.demo;

  /// 是否走真实链上数据。
  bool get isLive;

  /// 官方包是否已配置（决定能否发真实交易）。
  bool get canTrade;

  /// 数据源的展示标签（UI 如实标注，绝不把预览数据说成链上实时）。
  String get sourceLabel;

  /// 上一次拉取中**因链上字段缺失/不匹配而被丢弃**的事件数。
  ///
  /// 真实的数据源不能「少一条就当没事」——要么数据正常，要么 schema 对不上。
  /// UI 拿这个计数如实告诉用户「有 N 条链上事件读不懂」，
  /// 而不是悄悄少显示几个币让人以为链上就这几个。
  int get droppedEvents => 0;

  /// 上一次拉取中**因未通过链上 Registry 准入**而被拒的事件数。
  ///
  /// 与 [droppedEvents] 分开：一个是「读不懂」（schema 不匹配），
  /// 一个是「不认」（没进白名单）。两者对用户的含义完全不同。
  int get rejectedEvents => 0;

  Future<List<LaunchCoin>> fetchCoins({String network = 'mainnet'});

  /// 单币详情（按 coinType 主键查，不按 symbol）。
  Future<LaunchCoin?> fetchCoin(String coinType, {String network = 'mainnet'});

  /// 我的持仓（链上余额 + 成交成本推导）。
  Future<Map<String, LaunchPosition>> fetchPositions({String network = 'mainnet'});
}

/// 本地预览数据源：官方 core 包未配置时使用。
///
/// **如实标注为离线预览**，不伪装成链上实时行情；签名仍 fail-closed。
class DemoLaunchpadRepository implements LaunchpadRepository {
  const DemoLaunchpadRepository();

  @override
  LaunchpadSourceKind get kind => LaunchpadSourceKind.demo;

  @override
  bool get isLive => false;

  @override
  bool get canTrade => false;

  @override
  String get sourceLabel => '离线预览 · 未接入官方 core 包';

  @override
  int get droppedEvents => 0;

  @override
  int get rejectedEvents => 0;

  @override
  Future<List<LaunchCoin>> fetchCoins({String network = 'mainnet'}) async =>
      LaunchpadPolicy.filterOfficial(kDemoLaunchCoins);

  @override
  Future<LaunchCoin?> fetchCoin(String coinType, {String network = 'mainnet'}) async {
    for (final c in kDemoLaunchCoins) {
      if (c.coinType == coinType) return c;
    }
    return null;
  }

  @override
  Future<Map<String, LaunchPosition>> fetchPositions({String network = 'mainnet'}) async =>
      Map.unmodifiable(kDemoPositions);
}

/// 链上数据源：按官方 core 包的完整事件类型检索。
///
/// `LaunchpadConfig` 未配置时 `isLive == false`、查询直接返回空 —— **fail-closed**。
/// 配置合法 original ID 后这套解析逻辑立即生效。
class OnChainLaunchpadRepository implements LaunchpadRepository {
  OnChainLaunchpadRepository({SuiApi? api}) : _api = api ?? SuiApi.instance;

  final SuiApi _api;

  /// 上一次拉取的诊断计数（诊断用，UI 用来如实提示）。
  int _parseFailures = 0;
  int _admissionRejects = 0;

  @override
  LaunchpadSourceKind get kind => LaunchpadSourceKind.official;

  @override
  bool get isLive => LaunchpadPolicy.isConfigured;

  @override
  bool get canTrade => LaunchpadPolicy.isConfigured;

  @override
  String get sourceLabel => '链上实时 · GraphQL 直连';

  /// 因链上字段缺失/不匹配而**读不懂**的事件数。
  @override
  int get droppedEvents => _parseFailures;

  /// 因**未通过 Registry 准入**而被拒的事件数。
  @override
  int get rejectedEvents => _admissionRejects;

  /// 事件流查询：**字段名与分页方向全部来自生产节点实测**（2026-11-06）。
  ///
  /// - `contents { type { repr } json }`：事件类型与内容（Event 没有 `type` 字段）
  /// - `transactionModule { name package { address } }`：发射模块与包地址
  /// - `sender { address }`、`timestamp`、`transaction { digest }`、`sequenceNumber`
  ///
  /// ⚠️ **分页方向必须用 `last: + before:`，不能用 `first: + after:`**。
  /// 主网带 filter 实测：
  ///   `events(first: 3, filter)` → 2026-09-15（**最旧** 3 条），`hasNextPage: true`
  ///   `events(last: 3, filter)`  → 2026-11-06（**最新** 3 条），`hasPreviousPage: true`
  /// 发射台要的是刚发射的新币。旧写法 `first: + after:` 只翻 5 页，永远停在
  /// 最旧那 200 条，新币一条都进不来 —— 链上真实数据源因此形同虚设。
  /// 现在 `last: $last, before: $before` 取最新，靠 `hasPreviousPage +
  /// startCursor` 向更早翻页（实测第二页时间戳确实更早）。
  ///
  /// `filter: { type: $eventType }` 用**完整包前缀**：主网实测
  /// `::module::Type` 后缀写法报 `Invalid filter format`，只接受
  /// `package[::module[::type]]`。客户端仍用 [LaunchpadPolicy.isOfficialEvent]
  /// 严格复核，绝不单靠服务端过滤。
  static String eventsQuery() => r'''
    query LaunchpadNewCoins($eventType: String!, $last: Int!, $before: String) {
      events(last: $last, before: $before, filter: { type: $eventType }) {
        pageInfo { hasPreviousPage startCursor }
        nodes {
          contents { type { repr } json }
          transactionModule { name package { address } }
          transaction { digest }
          sender { address }
          timestamp
          sequenceNumber
        }
      }
    }
  ''';

  /// 需要检索的**完整**事件类型：官方血缘链上每个包地址各一个。
  ///
  /// 主网 introspection 实测 `EventFilter` 只有
  /// `afterCheckpoint/atCheckpoint/beforeCheckpoint/sender/module/type`，
  /// **没有「按发射包地址」过滤的字段**；且 `type` 只接受完整包前缀。
  /// 官方包升级后事件类型里的包地址会变成新地址，只查
  /// [LaunchpadPolicy.officialEventType]（original ID 拼的那个）会把升级包
  /// 发出的真币事件全部漏掉。因此对每个已核对血缘的包各拼一个完整类型分别查。
  ///
  /// 后缀从 [LaunchpadPolicy.officialEventType] 现取，避免模块名/结构名两处硬编码漂移。
  static List<String> officialEventTypes() {
    final primary = LaunchpadPolicy.officialEventType;
    if (primary.isEmpty) return const <String>[];
    final sep = primary.indexOf('::');
    // 理论上一定存在 `::`（`0x..::launchpad::NewCoin`）；防御性处理，
    // 万一 policy 改了格式，退回只查主类型，绝不拼出非法过滤器。
    if (sep < 0) return <String>[primary];
    final suffix = primary.substring(sep);
    final out = <String>{primary};
    for (final pkg in LaunchpadConfig.instance.lineage) {
      if (pkg.isEmpty) continue;
      out.add('$pkg$suffix');
    }
    return out.toList();
  }

  /// 官方 Registry 对象查询：准入以链上对象为准，事件只作实时通知。
  static String registryQuery() => r'''
    query LaunchpadRegistry($objectId: SuiAddress!) {
      object(address: $objectId) {
        asMoveObject {
          contents { type { repr } json }
        }
      }
    }
  ''';

  /// 包的 original ID 权威查询。
  ///
  /// 升级后 `package.address` 会变，但 `linkage.originalId` 与
  /// `typeOrigins[].definingId` 永远记录首次发布的 ID。
  /// 用它判断「这个发射包是不是官方 core 包的某个升级版本」，
  /// 避免第一次升级后把所有真币全部误杀。
  static String packageOriginsQuery() => r'''
    query LaunchpadPackageOrigins($packageId: SuiAddress!) {
      object(address: $packageId) {
        asMovePackage {
          address
          version
          linkage { originalId upgradedId version }
          typeOrigins { module struct definingId }
        }
      }
    }
  ''';

  /// 单页上限。官方 GraphQL serviceConfig 的 page 默认最大 50。
  static const int pageSize = 40;

  @override
  Future<List<LaunchCoin>> fetchCoins({String network = 'mainnet'}) async {
    if (!isLive) return const <LaunchCoin>[];

    // ① 事件流：对官方血缘链上**每个包地址**各查一遍完整类型（升级包不丢），
    //    每个包内部用 last:+before: 取最新事件并向更早翻页。
    //    主网实测 first:+after: 只返回最旧事件，旧实现永远读不到刚发射的新币。
    final rawEvents = <Map<String, dynamic>>[];
    final seenEvents = <String>{};
    for (final eventType in officialEventTypes()) {
      String? cursor;
      for (var page = 0; page < 5; page++) {
        final data = await _api.rawQuery(
          eventsQuery(),
          {
            'eventType': eventType,
            'last': pageSize,
            'before': cursor,
          },
          network: network,
        );
        final conn = data['events'] as Map?;
        if (conn == null) break;
        final nodes = (conn['nodes'] as List? ?? [])
            .whereType<Map>()
            .map((n) => n.cast<String, dynamic>())
            .toList();
        for (final n in nodes) {
          // 同一事件可能被多个血缘包的查询命中（泛型/依赖场景），按
          // digest+sequenceNumber 去重，避免重复计数与重复解析。
          final digest = (n['transaction'] as Map?)?['digest'] as String? ?? '';
          final seq = n['sequenceNumber']?.toString() ?? '';
          if (seenEvents.add('$digest#$seq')) rawEvents.add(n);
        }
        final info = conn['pageInfo'] as Map?;
        if (info == null || info['hasPreviousPage'] != true) break;
        cursor = info['startCursor'] as String?;
        if (cursor == null) break;
      }
    }

    // ② 双源核对：事件类型严格相等 + 发射包地址/original ID 权威判定。
    final verified = <Map<String, dynamic>>[];
    final packageIds = <String>{};
    for (final e in rawEvents) {
      final repr = _eventTypeRepr(e);
      final pkgAddress = _emittingPackageAddress(e);
      if (repr.isEmpty || pkgAddress.isEmpty) continue;
      if (!LaunchpadPolicy.isOfficialEvent(repr)) continue;
      // 直接命中 original 包：立刻采信。
      if (LaunchpadPolicy.isOfficialEventFrom(repr, pkgAddress)) {
        verified.add(e);
      } else {
        // 升级包：地址变了，需要查 typeOrigins / linkage 才能确认血缘。
        packageIds.add(pkgAddress);
      }
    }

    // ③ 对升级包做 original ID 血缘核对。
    if (packageIds.isNotEmpty) {
      final officialPackages = await _resolveOfficialUpgrades(packageIds, network);
      for (final e in rawEvents) {
        if (verified.contains(e)) continue;
        final repr = _eventTypeRepr(e);
        final pkgAddress = _emittingPackageAddress(e);
        if (repr.isEmpty || !LaunchpadPolicy.isOfficialEvent(repr)) continue;
        if (officialPackages.contains(normalizeSuiAddress(pkgAddress))) {
          verified.add(e);
        }
      }
    }

    // ④ 准入：以链上 Registry 对象为准。
    final registry = await _fetchRegistry(network);

    // ⑤ 组装。**不按 symbol 去重**，coinType 是唯一键。
    final out = <LaunchCoin>[];
    _parseFailures = 0;
    _admissionRejects = 0;
    for (final e in verified) {
      final coin = _parse(e, registry);
      if (coin == null) {
        _parseFailures++;
        continue;
      }
      if (!LaunchpadPolicy.isAdmitted(coin)) {
        _admissionRejects++;
        continue;
      }
      out.add(coin);
    }
    return out;
  }

  /// 包一层计数器：解析失败与准入拒绝分开统计，UI 要如实告诉用户差在哪。
  LaunchCoin? _parse(Map<String, dynamic> e, Set<String> registry) =>
      _parseEvent(e, registry);

  /// 从 `contents.type.repr` 取事件类型（旧代码误用 Event.type）。
  static String _eventTypeRepr(Map<String, dynamic> e) {
    final contents = e['contents'] as Map?;
    return (contents?['type'] as Map?)?['repr'] as String? ?? '';
  }

  /// 从 `transactionModule.package.address` 取发射包地址
  /// （旧代码误用 sendingModule.package.digest，字段不存在且语义错）。
  static String _emittingPackageAddress(Map<String, dynamic> e) {
    final module = e['transactionModule'] as Map?;
    return (module?['package'] as Map?)?['address'] as String? ?? '';
  }

  /// 判断哪些包是官方 core 包的升级版本。
  Future<Set<String>> _resolveOfficialUpgrades(Set<String> addresses, String network) async {
    final result = <String>{};
    for (final raw in addresses) {
      final id = normalizeSuiAddress(raw);
      if (id == null) continue;
      try {
        final data = await _api.rawQuery(
          packageOriginsQuery(),
          {'packageId': id},
          network: network,
        );
        final pkg = ((data['object'] as Map?)?['asMovePackage'] as Map?);
        if (pkg == null) continue;

        // ⚠️ 官方 schema：`MovePackage.linkage` 是 **[Linkage!] 列表**（传递依赖表），
        // 不是单个对象。旧代码 `pkg['linkage'] as Map?` 会直接抛 CastError，
        // 被 catch 吞掉后所有升级包都不采信 —— 第一次升级就把真币全误杀。
        // https://docs.sui.io/references/sui-api/sui-graphql/reference/types/objects/linkage
        final linkages = (pkg['linkage'] as List? ?? const <dynamic>[])
            .whereType<Map>()
            .toList();
        final definingIds = ((pkg['typeOrigins'] as List? ?? const <dynamic>[])
                .whereType<Map>()
                .map((t) => t['definingId'] as String? ?? '')
                .where((s) => s.isNotEmpty))
            .toList();

        bool official = LaunchpadPolicy.isOfficialEmittingPackage(
          packageAddress: id,
          definingIds: definingIds,
        );
        if (!official) {
          for (final l in linkages) {
            // Linkage.originalId = 首次发布的依赖 ID；
            // Linkage.upgradedId = 该依赖当前版本 ID。
            if (LaunchpadPolicy.isOfficialOriginalId(l['originalId'] as String?) ||
                LaunchpadPolicy.isOfficialOriginalId(l['upgradedId'] as String?)) {
              official = true;
              break;
            }
          }
        }
        if (official) {
          result.add(id);
          // 把核对过的升级包地址写进官方血缘集合并落盘。
          // 下次冷启动不必再查链上，coinType / packageId 的血缘校验也能通过。
          // ⚠️ 这里写进去的地址**只来自链上 linkage 核对**，不接受用户手填。
          await LaunchpadConfig.instance.addLineage([id]);
        }
      } catch (_) {
        // 查不到血缘 → 不采信（fail-closed）。
      }
    }
    return result;
  }

  Future<Set<String>> _fetchRegistry(String network) async {
    final id = LaunchpadPolicy.registryObjectId;
    if (id.isEmpty) return <String>{};
    try {
      final data = await _api.rawQuery(
        registryQuery(),
        {'objectId': id},
        network: network,
      );
      final contents = ((data['object'] as Map?)?['asMoveObject'] as Map?)?['contents'] as Map?;
      final inner = contents?['json'];
      if (inner is Map && inner['coins'] is List) {
        return (inner['coins'] as List)
            .whereType<String>()
            .map((c) => normalizeMoveType(c))
            .toSet();
      }
    } catch (_) {
      // Registry 读不到 → 返回空集 → 所有币都不准入（fail-closed）。
    }
    return <String>{};
  }

  /// 事件 JSON → LaunchCoin 投影。
  ///
  /// 字段缺失时返回 null（宁可少显示一个币，也不显示形状不对的数据）。
  static LaunchCoin? _parseEvent(Map<String, dynamic> e, Set<String> registry) {
    final contents = e['contents'] as Map?;
    final json = contents?['json'];
    if (json is! Map) return null;
    final m = json.cast<String, dynamic>();

    final coinType = normalizeMoveType(m['coin_type'] as String? ?? '');
    final name = m['name'] as String? ?? '';
    final symbol = m['symbol'] as String? ?? '';
    if (coinType.isEmpty || name.isEmpty || symbol.isEmpty) return null;
    if (!registry.contains(coinType)) return null;

    // 曲线状态由链上 Curve 对象补齐；这里给出可运行的最小投影。
    final now = DateTime.tryParse(e['timestamp'] as String? ?? '') ?? DateTime.now();

    // ⚠️ 关键字段缺失就**丢弃这条事件**，绝不用猜的值补。
    // 旧代码在这里写死 `BigInt.from(1000000000000000)` 当总供应量、
    // `price` 缺失就当 0 —— 那会让市值显示差 1e6 倍，
    // 而且用户完全看不出这个数是编的。
    //
    // 官方 core 包的 `launchpad::NewCoin` 事件字段约定（链上 schema）：
    //   coin_type / name / symbol / description
    //   creator / x / telegram / website / discord
    //   total_supply / decimals / price
    //   raised / graduation / progress
    //   creator_fee_bps / mayhem / cashback / holder_rewards
    //   logo_blob_id / banner_blob_id / pool_id / curve_object_id
    // 缺任何一个关键字段 → 无法构造可信投影 → 丢弃并计数。
    final total = BigInt.tryParse(m['total_supply']?.toString() ?? '');
    if (total == null) return null;

    final tokenDecimals = (m['decimals'] as num?)?.toInt();
    if (tokenDecimals == null || tokenDecimals < 0 || tokenDecimals > 18) {
      return null;
    }

    final price = (m['price'] as num?)?.toDouble();
    if (price == null || price <= 0) return null;

    final graduation = BigInt.tryParse(m['graduation']?.toString() ?? '');
    if (graduation == null || graduation <= BigInt.zero) return null;

    final progress = (m['progress'] as num?)?.toDouble().clamp(0.0, 1.0);
    if (progress == null) return null;

    final raised = BigInt.tryParse(m['raised']?.toString() ?? '0') ?? BigInt.zero;
    final creator = normalizeSuiAddress(m['creator'] as String?) ?? '';
    // 市值 = 现价 × 总供应（按 decimals 归一），不再写死 1e9。
    final supplyHuman = total.toDouble() / _pow10(tokenDecimals);

    return LaunchCoin(
      coinType: coinType,
      name: name,
      symbol: symbol,
      description: m['description'] as String? ?? '',
      creator: creator,
      createdAt: now,
      progress: progress,
      raisedMist: raised,
      graduationMist: graduation,
      priceSui: price,
      marketCapSui: price * supplyHuman,
      change24h: (m['change_24h'] as num?)?.toDouble() ?? 0,
      volume24hMist: BigInt.tryParse(m['volume_24h']?.toString() ?? '0') ?? BigInt.zero,
      totalSupply: total,
      curveSellable: total * BigInt.from(7931) ~/ BigInt.from(10000),
      holders: const [],
      trades: const [],
      dev: DevInfo(
        address: creator,
        firstBuyMist: BigInt.tryParse(m['dev_buy']?.toString() ?? '0') ?? BigInt.zero,
        holdingAmount: BigInt.zero,
        totalSupply: total,
        soldAmount: BigInt.zero,
        createdAt: now,
        verified: m['verified'] == true,
      ),
      socials: LaunchSocials(
        x: m['x'] as String?,
        telegram: m['telegram'] as String?,
        website: m['website'] as String?,
        discord: m['discord'] as String?,
      ),
      pairAsset: m['pair_asset'] as String? ?? 'SUI',
      creatorFeeBps: (m['creator_fee_bps'] as num?)?.toInt() ?? 50,
      logoBlobId: m['logo_blob_id'] as String?,
      bannerBlobId: m['banner_blob_id'] as String?,
      mayhem: m['mayhem'] == true,
      cashback: m['cashback'] == true,
      holderRewards: m['holder_rewards'] == true,
      metadataFrozen: true,
      immutableCore: true,
      stageOverride: m['migrated'] == true ? LaunchStage.migrated : null,
      poolId: normalizeSuiAddress(m['pool_id'] as String?),
      registryAdmitted: true,
      // ⚠️ 必须记**实际发射这个事件的包地址**，不是配置里的 original ID。
      // 官方包升级后地址会变，记 original 会让 `isAdmitted` 的血缘校验失配。
      packageId: normalizeSuiAddress(_emittingPackageAddress(e)) ??
          LaunchpadPolicy.officialPackageId,
      // 真实链上 Curve 对象 ID；缺失就留 null，干跑会如实标「未执行」。
      curveObjectId: normalizeSuiAddress(m['curve_object_id'] as String?),
      // decimals 来自链上事件 / CoinMetadata，报价量纲依赖它。
      decimals: tokenDecimals,
    );
  }

  static double _pow10(int n) {
    var v = 1.0;
    for (var i = 0; i < n; i++) {
      v *= 10;
    }
    return v;
  }

  @override
  Future<LaunchCoin?> fetchCoin(String coinType, {String network = 'mainnet'}) async {
    if (!LaunchpadPolicy.isOfficialCoinType(coinType)) return null;
    final wanted = normalizeMoveType(coinType);
    final all = await fetchCoins(network: network);
    for (final c in all) {
      if (normalizeMoveType(c.coinType) == wanted) return c;
    }
    return null;
  }

  @override
  Future<Map<String, LaunchPosition>> fetchPositions({String network = 'mainnet'}) async =>
      const <String, LaunchPosition>{};
}

/// 当前生效的数据源。
///
/// 官方包未配置 → 离线预览；配置后 → 链上源。切换点只有这一处，
/// 绝不在 UI 里散落 `if (isDemo)` 判断。
LaunchpadRepository launchpadRepository({SuiApi? api}) {
  if (LaunchpadPolicy.isConfigured) return OnChainLaunchpadRepository(api: api);
  // 官方 core 包没配置时，优先用打包进来的**真实链上行情**（Cetus 池子）。
  // 这不是演示数据：价格、K 线、成交都来自主网 SwapEvent。
  // 快照不存在（首次构建未抓取 / 资源损坏）才退回离线预览。
  final snapshot = DexMarkets.snapshot;
  if (snapshot != null && snapshot.markets.isNotEmpty) {
    return DexMarketRepository(snapshot);
  }
  return const DemoLaunchpadRepository();
}

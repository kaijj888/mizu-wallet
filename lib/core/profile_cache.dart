/// 代币资料（简介 / 链上体检 / 池子）的落盘缓存。
///
/// ## 为什么必须落盘
///
/// 这些数据全部来自链上查询，一次进详情页要打三四个往返：元数据、CoinMetadata、
/// Cetus 池子。`CoinInspect` / `CetusPools` 里那套 `Map` 缓存只活在内存里，
/// 进程一退（用户切走后被系统回收）就全没了 —— 于是每次点开都是「空白 → 转圈 →
/// 慢慢长出来」，用户看到的和「没有缓存」完全一样。
///
/// 这里把最近一次成功的结果按币种写进 SharedPreferences，下次进来**先渲染缓存**，
/// 再去链上取新值覆盖。TTL 只用来判断这份缓存还值不值得显示（超过 6 小时就
/// 不拿来垫首屏），而不是「到期才刷新」—— 每次都会照样刷新。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'cetus_pools.dart';
import 'coin_inspect.dart';
import 'token_meta_service.dart';

/// 一次成功抓取的资料快照。
class ProfileSnapshot {
  const ProfileSnapshot({
    this.meta,
    this.inspection,
    this.pools = const [],
    required this.savedAt,
  });

  final TokenChainMeta? meta;
  final CoinInspection? inspection;
  final List<CetusPoolInfo> pools;
  final DateTime savedAt;

  bool get hasAnything => meta != null || inspection != null || pools.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'at': savedAt.millisecondsSinceEpoch,
        if (meta != null)
          'meta': {
            'symbol': meta!.symbol,
            'decimals': meta!.decimals,
            'iconUrl': meta!.iconUrl,
            'name': meta!.name,
            'description': meta!.description,
          },
        if (inspection != null)
          'inspect': {
            'coinType': inspection!.coinType,
            'name': inspection!.name,
            'symbol': inspection!.symbol,
            'decimals': inspection!.decimals,
            'description': inspection!.description,
            'iconUrl': inspection!.iconUrl,
            'supplyRaw': inspection!.supplyRaw,
            'supplyState': inspection!.supplyState.name,
            'regulated': inspection!.regulated,
            'allowGlobalPause': inspection!.allowGlobalPause,
            'metaObjectId': inspection!.metaObjectId,
            'metaUpdatedAt': inspection!.metaUpdatedAt?.millisecondsSinceEpoch,
            'metaUpdatedBy': inspection!.metaUpdatedBy,
          },
        if (pools.isNotEmpty)
          'pools': [
            for (final pool in pools)
              {
                'id': pool.poolId,
                'coinType': pool.coinType,
                'reserveSui': pool.reserveSui,
                'reserveToken': pool.reserveToken,
                'feeRate': pool.feeRate,
                'liquidity': pool.liquidity.toString(),
                'tickSpacing': pool.tickSpacing,
              },
          ],
      };

  static ProfileSnapshot? fromJson(Map<String, dynamic> json) {
    final at = (json['at'] as num?)?.toInt();
    if (at == null) return null;

    final metaJson = (json['meta'] as Map?)?.cast<String, dynamic>();
    final inspectJson = (json['inspect'] as Map?)?.cast<String, dynamic>();
    final poolsJson = (json['pools'] as List?) ?? const [];

    return ProfileSnapshot(
      savedAt: DateTime.fromMillisecondsSinceEpoch(at),
      meta: metaJson == null
          ? null
          : TokenChainMeta(
              symbol: '${metaJson['symbol'] ?? ''}',
              decimals: (metaJson['decimals'] as num?)?.toInt(),
              iconUrl: metaJson['iconUrl'] as String?,
              name: metaJson['name'] as String?,
              description: metaJson['description'] as String?,
            ),
      inspection: inspectJson == null
          ? null
          : CoinInspection(
              coinType: '${inspectJson['coinType'] ?? ''}',
              name: inspectJson['name'] as String?,
              symbol: inspectJson['symbol'] as String?,
              decimals: (inspectJson['decimals'] as num?)?.toInt(),
              description: inspectJson['description'] as String?,
              iconUrl: inspectJson['iconUrl'] as String?,
              supplyRaw: inspectJson['supplyRaw'] as String?,
              supplyState: CoinSupplyState.values.firstWhere(
                (state) => state.name == inspectJson['supplyState'],
                orElse: () => CoinSupplyState.unknown,
              ),
              regulated: inspectJson['regulated'] == true,
              allowGlobalPause: inspectJson['allowGlobalPause'] == true,
              metaObjectId: inspectJson['metaObjectId'] as String?,
              metaUpdatedAt: switch ((inspectJson['metaUpdatedAt'] as num?)?.toInt()) {
                final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
                _ => null,
              },
              metaUpdatedBy: inspectJson['metaUpdatedBy'] as String?,
            ),
      pools: [
        for (final raw in poolsJson)
          if (raw is Map)
            CetusPoolInfo(
              poolId: '${raw['id'] ?? ''}',
              coinType: '${raw['coinType'] ?? ''}',
              reserveSui: (raw['reserveSui'] as num?)?.toDouble() ?? 0,
              reserveToken: (raw['reserveToken'] as num?)?.toDouble() ?? 0,
              feeRate: (raw['feeRate'] as num?)?.toDouble() ?? 0,
              liquidity: BigInt.tryParse('${raw['liquidity'] ?? ''}') ?? BigInt.zero,
              tickSpacing: (raw['tickSpacing'] as num?)?.toInt(),
            ),
      ],
    );
  }
}

abstract final class ProfileCache {
  /// 超过这个时间的缓存不再拿来垫首屏（仍然会被新数据覆盖）。
  static const ttl = Duration(hours: 6);

  static const _prefix = 'mizu.profile.v1.';
  static const _indexKey = '${_prefix}index';

  /// 最多保留多少条，避免长期使用后 prefs 无限膨胀。
  static const _maxEntries = 80;

  static Future<ProfileSnapshot?> read(String coinType, {bool allowStale = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_prefix$coinType');
      if (raw == null) return null;
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final snapshot = ProfileSnapshot.fromJson(json.cast<String, dynamic>());
      if (snapshot == null) return null;
      if (!allowStale && DateTime.now().difference(snapshot.savedAt) > ttl) return null;
      return snapshot;
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String coinType, ProfileSnapshot snapshot) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_prefix$coinType', jsonEncode(snapshot.toJson()));
      await _touchIndex(prefs, coinType, snapshot.savedAt);
    } catch (_) {
      // 缓存写失败不影响任何主流程。
    }
  }

  /// 维护一份「币种 → 最近保存时间」的索引，超量时淘汰最旧的。
  static Future<void> _touchIndex(SharedPreferences prefs, String coinType, DateTime at) async {
    final List<String> lines = prefs.getStringList(_indexKey) ?? const [];
    final map = <String, int>{};
    for (final line in lines) {
      final cut = line.lastIndexOf('|');
      if (cut <= 0) continue;
      map[line.substring(0, cut)] = int.tryParse(line.substring(cut + 1)) ?? 0;
    }
    map[coinType] = at.millisecondsSinceEpoch;
    if (map.length > _maxEntries) {
      final sorted = map.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
      for (final entry in sorted.take(map.length - _maxEntries)) {
        map.remove(entry.key);
        await prefs.remove('$_prefix${entry.key}');
      }
    }
    await prefs.setStringList(_indexKey, [for (final e in map.entries) '${e.key}|${e.value}']);
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lines = prefs.getStringList(_indexKey) ?? const [];
      for (final line in lines) {
        final cut = line.lastIndexOf('|');
        if (cut > 0) await prefs.remove('$_prefix${line.substring(0, cut)}');
      }
      await prefs.remove(_indexKey);
    } catch (_) {}
  }
}

/// 链上代币体检：把 `CoinMetadata` 里**真实存在但钱包没展示**的字段全部挖出来。
///
/// ## 为什么需要这个
///
/// 用户：「还有那些币种介绍啊，很多信息的」。上一版「关于」卡只有简介 +
/// 供应量 + 流动性，实际 Sui 的 `CoinMetadata` 对象还带一堆安全相关的硬字段：
///
/// | 字段 | 意义 |
/// |---|---|
/// | `supplyState` | `FIXED` = 铸币权已销毁；`BURN_ONLY` = 只能销毁；null = 未声明 |
/// | `regulatedState` | `REGULATED` = 存在 DenyCap，发行方**可以冻结**你的余额 |
/// | `allowGlobalPause` | true = 发行方**可以全局暂停**转账 |
/// | `previousTransaction` | 元数据最后一次变更的交易与签名者 |
///
/// 这三项是判断「貔貅盘 / 可冻结资产」最直接的链上证据，比任何第三方
/// 评分 API 都硬 —— 而 Sui 上根本没有可用的第三方安全评分接口
/// （GoPlus 的 Sui 端点 404、Honeypot.is 只吃 EVM）。
///
/// 所以这个文件只做一件事：**如实翻译链上字段**，一个都不推导。
library;

import 'models.dart';
import 'sui_api.dart';

/// 供应状态。链上 `SupplyState` 只有两个枚举值，null 表示老币未标记。
enum CoinSupplyState {
  /// 铸币权已销毁，总量再也变不了。
  fixed,

  /// 还能销毁，但不能再增发。
  burnOnly,

  /// 链上没有声明（老币 / 非标准实现），无法断言。
  unknown,
}

class CoinInspection {
  const CoinInspection({
    required this.coinType,
    this.name,
    this.symbol,
    this.decimals,
    this.description,
    this.iconUrl,
    this.supplyRaw,
    this.supplyState = CoinSupplyState.unknown,
    this.regulated = false,
    this.allowGlobalPause = false,
    this.metaObjectId,
    this.metaUpdatedAt,
    this.metaUpdatedBy,
  });

  final String coinType;
  final String? name;
  final String? symbol;
  final int? decimals;
  final String? description;
  final String? iconUrl;

  /// 总供应（raw，未除精度）。
  final String? supplyRaw;
  final CoinSupplyState supplyState;

  /// 存在 DenyCap → 发行方可以把任意地址加入黑名单，余额无法转出。
  final bool regulated;

  /// 发行方可以一键暂停全链转账。
  final bool allowGlobalPause;

  /// `CoinMetadata` 对象地址，可在浏览器直接核对。
  final String? metaObjectId;

  /// 元数据最后一次变更时间（**不是**上线时间 —— 链上没有按时间正序的
  /// 交易查询，拿不到首次部署时刻，不能编）。
  final DateTime? metaUpdatedAt;
  final String? metaUpdatedBy;

  bool get hasAny => name != null || supplyRaw != null || metaObjectId != null;

  /// 供应的**人类可读**数值（已按精度还原），用于算持仓占比。
  double? get supplyHuman {
    final raw = supplyRaw;
    final exp = decimals;
    if (raw == null || exp == null) return null;
    final value = double.tryParse(raw);
    if (value == null || value <= 0) return null;
    return value / _pow10(exp);
  }

  /// 人类可读供应量。
  String? get supplyLabel {
    final raw = supplyRaw;
    final exp = decimals;
    if (raw == null || exp == null) return null;
    final value = double.tryParse(raw);
    if (value == null || value <= 0) return null;
    final human = value / _pow10(exp);
    return compact(human);
  }

  /// 同一个缩写口径，跟 [TokenProfile.compact] 保持一致。
  static String compact(double value) {
    if (value >= 1e8) return '${(value / 1e8).toStringAsFixed(2)} 亿';
    if (value >= 1e4) return '${(value / 1e4).toStringAsFixed(2)} 万';
    if (value >= 1000) return value.toStringAsFixed(0);
    if (value >= 1) return value.toStringAsFixed(2);
    return value.toStringAsFixed(4);
  }

  static double _pow10(int exp) {
    var result = 1.0;
    for (var i = 0; i < exp; i++) {
      result *= 10;
    }
    return result;
  }
}

abstract final class CoinInspect {
  static final Map<String, (DateTime, CoinInspection)> _cache = {};
  static const _ttl = Duration(minutes: 20);

  /// 读一条链上体检结果（带 20 分钟缓存，失败不缓存）。
  static Future<CoinInspection?> fetch(
    String coinType, {
    String network = 'mainnet',
    bool forceRefresh = false,
  }) async {
    final type = normalizeCoinType(coinType);
    if (!forceRefresh) {
      final hit = _cache[type];
      if (hit != null && DateTime.now().difference(hit.$1) < _ttl) return hit.$2;
    }
    try {
      final data = await SuiApi.instance.rawQuery(
        r'''
        query CoinInspect($type: String!) {
          coinMetadata(coinType: $type) {
            name
            symbol
            decimals
            description
            iconUrl
            supply
            supplyState
            allowGlobalPause
            regulatedState
            address
            denyCap { address }
            previousTransaction {
              digest
              sender { address }
              effects { timestamp }
            }
          }
        }
        ''',
        {'type': type},
        network: network,
        timeout: const Duration(seconds: 12),
      );
      final meta = (data['coinMetadata'] as Map?)?.cast<String, dynamic>();
      if (meta == null) return null;
      final previous = (meta['previousTransaction'] as Map?)?.cast<String, dynamic>();
      final timestamp = ((previous?['effects'] as Map?)?['timestamp'] as String?)?.trim();
      final inspection = CoinInspection(
        coinType: type,
        name: (meta['name'] as String?)?.trim(),
        symbol: (meta['symbol'] as String?)?.trim().toUpperCase(),
        decimals: (meta['decimals'] as num?)?.toInt(),
        description: (meta['description'] as String?)?.trim(),
        iconUrl: (meta['iconUrl'] as String?)?.trim(),
        supplyRaw: meta['supply']?.toString(),
        supplyState: switch (meta['supplyState']) {
          'FIXED' => CoinSupplyState.fixed,
          'BURN_ONLY' => CoinSupplyState.burnOnly,
          _ => CoinSupplyState.unknown,
        },
        regulated: meta['regulatedState'] == 'REGULATED' || meta['denyCap'] != null,
        allowGlobalPause: meta['allowGlobalPause'] == true,
        metaObjectId: meta['address'] as String?,
        metaUpdatedAt: timestamp == null || timestamp.isEmpty ? null : DateTime.tryParse(timestamp)?.toLocal(),
        metaUpdatedBy: ((previous?['sender'] as Map?)?['address'] as String?),
      );
      _cache[type] = (DateTime.now(), inspection);
      return inspection;
    } catch (_) {
      return null;
    }
  }

  /// 同步读缓存（页面首帧直接能画，不用等网络）。
  static CoinInspection? cached(String coinType) => _cache[normalizeCoinType(coinType)]?.$2;

  static void clearCache() => _cache.clear();
}

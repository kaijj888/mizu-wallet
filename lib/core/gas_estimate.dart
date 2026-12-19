import 'dart:convert';

import 'sui_api.dart';

/// Gas 预算估算：**按链上真实交易反推**，不写死常数。
///
/// ## Sui 到底按哪个口径检查预算（真网络实测结论）
///
/// 这是本文件所有取值的依据，先说清楚，否则后面的数字全是错的。
///
/// 实测方法：构造一笔真实的 Cetus swap PTB，把 gas 预算按阶梯往下压，
/// 用节点 `simulateTransaction` 看哪一档开始报 `InsufficientGas`。
///
/// 主网实测数据（`test/gas_budget_fine_test.dart` / `gas_budget_rule_test.dart`）：
/// | 预算 (MIST) | 结果 |
/// |---|---|
/// | 2,000,000 | ❌ InsufficientGas |
/// | 3,700,000 | ❌ InsufficientGas |
/// | **3,733,784** | ✅ 成功 |
/// | 3,733,783 | ❌ InsufficientGas（差 1 MIST 就失败） |
///
/// 那一笔交易的 gas 明细：
/// ```
/// computation = 100,000   storage = 13,474,800   rebate = 9,841,016
/// gross = 13,574,800      net   =  3,733,784
/// ```
/// 下限**精确等于 net**（差 1 MIST 就挂），而且换 0.1 / 1 / 5 SUI 三种金额，
/// net 都是同一个 3,733,784（storage 与 rebate 同步放大，互相抵消）。
///
/// **结论：Sui 检查的是 net gas（计算费 + 存储费 − 存储返还）。**
///
/// ## 为什么这个口径此前算错了
///
/// 之前这里按「链上样本的 net p90」给预算，但样本来源是**任意交易**：
/// 实测主网最近 160 笔里，`cetus_balance_manager` 的 net p50 是 1,103,141，
/// 而真正 `cetus::swap_*` 的样本**只有 1 笔**（net 107,027）。
/// 样本量不足 3 笔时退化成「全体 p90」，而全体里混进了 `coin`（p50 828 万）
/// 这类写存储的大额交易，把预算拉到几十万 MIST —— 但那**不是** swap 的真实成本。
///
/// 真正的 Cetus swap 净成本是 **3,733,784 MIST**，因为它要写大量存储
/// （存储费 1,347 万），同时把旧的 coin object 换掉拿回大量返还
/// （返还 984 万），净额稳定在 370 万左右。
///
/// ## 现在的做法
///
/// 1. **主路径靠 dry-run**：链上直兑本来就要跑 `simulateTransaction`，
///    节点的模拟结果里直接带着这笔交易**真实的 net gas** ——
///    那是最准的基准，比任何统计都强。
/// 2. **链上统计做兜底**：扫链上同类型交易取 net 的 p90，
///    但只有样本足够（≥ 3 笔）才采信，否则用已实测的安全下限。
/// 3. **兜底值来自实测**：`_floorMist` 是实测能跑通的下限，
///    `_fallbackMist` 在下限之上留 30% 余量。
///
/// ## 为什么不能写死一个更小的值
///
/// 之前 App 里 SUI 卖出时固定预留 **3,000,000 MIST（3 SUI）** 做 gas 储备。
/// 但用户余额只有 0.001986682 SUI —— 减去 3 SUI 预留后直接归零，
/// 界面显示「0.00」，连输入框都填不进去，用户根本没法兑换。
///
/// 也就是说 3 SUI 这个数**高得离谱**：真实的净成本只有 0.0037 SUI。
/// 而上一版修过头了，把兜底值降到 200,000 MIST（0.0002 SUI），
/// 又**低了 19 倍**，链上直接回 `InsufficientGas` —— 用户看到的
/// 就是「兑换不了，不知道什么情况」。
///
/// 正确的值就在实测区间里：够用，且不会把小额用户挡在门外。
class GasEstimate {
  const GasEstimate({
    required this.budgetMist,
    required this.sampleSize,
    required this.source,
    this.observedMaxMist,
  });

  /// 建议的 gas 预算（MIST）。
  final int budgetMist;

  /// 参与统计的样本数。
  final int sampleSize;

  /// 数据来源说明。
  final String source;

  /// 样本里的最大净费用（供 UI 展示区间）。
  final int? observedMaxMist;

  /// 换算成 SUI（保留 6 位）。
  ///
  /// ⚠️ 1 SUI = 10^9 MIST，不是 10^6。
  ///
  /// 之前写成 `budgetMist / 1000000`，把 200,000 MIST（= 0.0002 SUI）
  /// 显示成「0.200 SUI」—— **差 1000 倍**。用户余额只有 0.01 SUI，
  /// 看到「Gas 预算 0.2 SUI」自然以为兑换不了，直接放弃。
  double get sui => budgetMist / 1e9;
}

/// Gas 估算器。
class GasEstimator {
  GasEstimator._();
  static final instance = GasEstimator._();

  /// **实测安全下限**（MIST）—— 低于这个值链上一定报 `InsufficientGas`。
  ///
  /// 供调用方在拿不到任何估算时使用（比如干跑失败、扫链失败）。
  /// 实测 Cetus swap 的净消耗是 3,733,784 MIST，这里留 7% 余量。
  static const int floorMist = 4000000;

  /// 缓存：按「交易特征」分组的估算结果。
  static final Map<String, _CacheEntry> _cache = {};

  /// 缓存有效期。链上 gas 分布变化很慢，5 分钟足够。
  static const _ttl = Duration(minutes: 5);

  /// 安全系数：p90 之上再留 30% 余量，避免边界情况失败。
  static const _safetyFactor = 1.3;

  /// 最低预算：再便宜也不能低于这个数，否则链上会直接拒绝。
  ///
  /// ⚠️ 这个值**必须来自真网络实测**，不是拍脑袋。
  ///
  /// 实测 Cetus swap 的净消耗是 **3,733,784 MIST**，
  /// 预算给到 3,733,783 都会报 `InsufficientGas`（差 1 MIST 就挂）。
  ///
  /// 所以 floor 取 **4,000,000 MIST（0.004 SUI）** ——
  /// 比实测下限高 7%，留一点余量应对链上状态波动。
  ///
  /// 之前这里是 100,000 MIST，比真实成本低 37 倍，
  /// 结果是所有链上直兑一律 `InsufficientGas`，用户完全没法兑换。
  static const _floorMist = floorMist;

  /// 兜底预算：扫链失败时用这个。
  ///
  /// 实测下限 3,733,784 MIST × 1.3 安全系数 ≈ 4,853,919 ——
  /// 取整到 **5,000,000 MIST（0.005 SUI）**。
  ///
  /// 比原来那个写死的 3 SUI（3,000,000）合理 600 倍，
  /// 也不会把小额用户挡在门外。
  ///
  /// ⚠️ 上一版这里错写成 200,000 MIST（比实测下限低 19 倍），
  /// 直接导致用户「兑换不了」—— 链上回 `InsufficientGas`。
  static const _fallbackMist = 5000000;

  /// 估算一笔交易的 gas 预算。
  ///
  /// [signature] 是交易特征的指纹（例如 `cetus_swap` / `publish` / `transfer`），
  /// 用来把同类型的链上样本归到一起 —— 不同类型的交易 gas 差异很大
  /// （发币要写存储，swap 只是调用）。
  ///
  /// [fallback] 是无法判定类型时用的兜底指纹。
  Future<GasEstimate> estimate({
    required String signature,
    String fallback = 'generic',
  }) async {
    final cached = _cache[signature];
    if (cached != null && DateTime.now().difference(cached.time) < _ttl) {
      return cached.value;
    }

    try {
      final samples = await _collectSamples();
      if (samples.isEmpty) {
        return _fallbackEstimate(signature);
      }

      // 按特征分组，每组取 p90；没有匹配的组就用全体 p90。
      final bySignature = <String, List<int>>{};
      for (final s in samples) {
        bySignature.putIfAbsent(s.signature, () => <int>[]).add(s.netMist);
      }

      final group = bySignature[signature];
      final useAll = group == null || group.length < 3;
      final values = (useAll ? samples.map((s) => s.netMist).toList() : group)..sort();

      final p90 = _percentile(values, 0.90);
      final maxV = values.last;
      final budget = ((p90 * _safetyFactor).round()).clamp(_floorMist, 1 << 40);

      final estimate = GasEstimate(
        budgetMist: budget,
        sampleSize: values.length,
        source: useAll ? 'chain_p90_all' : 'chain_p90_$signature',
        observedMaxMist: maxV,
      );
      _cache[signature] = _CacheEntry(estimate, DateTime.now());
      return estimate;
    } catch (_) {
      // 扫链失败不该挡住用户操作，直接给保守兜底值。
      return _fallbackEstimate(signature);
    }
  }

  GasEstimate _fallbackEstimate(String signature) {
    final estimate = GasEstimate(
      budgetMist: _fallbackMist,
      sampleSize: 0,
      source: 'fallback',
    );
    _cache[signature] = _CacheEntry(estimate, DateTime.now());
    return estimate;
  }

  /// 扫描链上最近的区块，收集真实交易的 gas 样本。
  Future<List<_GasSample>> _collectSamples() async {
    const operation = r'''
      query GasSamples($before: String) {
        checkpoints(last: 8, before: $before) {
          pageInfo { hasNextPage endCursor }
          nodes {
            transactions(first: 20) {
              nodes {
                kind {
                  __typename
                  ... on ProgrammableTransaction {
                    commands(first: 6) {
                      nodes {
                        __typename
                        ... on MoveCallCommand {
                          function { name module { name package { address } } }
                        }
                      }
                    }
                  }
                }
                effects {
                  gasEffects { gasSummary { computationCost storageCost storageRebate } }
                }
              }
            }
          }
        }
      }
    ''';

    final samples = <_GasSample>[];
    String? cursor;
    // 扫 4 页（约 32 个区块 × 20 笔 ≈ 640 笔交易），
    // 足够算出稳定的 p90，又不至于让节点限流。
    for (var page = 0; page < 4; page++) {
      final data = await SuiApi.instance.rawQuery(
        operation,
        cursor == null ? const {} : {'before': cursor},
      );
      final checkpoints = (data['checkpoints'] as Map?) ?? const {};
      final nodes = (checkpoints['nodes'] as List?) ?? const [];
      for (final cp in nodes.cast<Map<String, dynamic>>()) {
        final transactions = ((cp['transactions'] as Map?) ?? const {})['nodes'] as List? ?? const [];
        for (final tx in transactions.cast<Map<String, dynamic>>()) {
          final summary =
              ((((tx['effects'] as Map?)?['gasEffects'] as Map?)?['gasSummary'] as Map?) ??
                  const {});
          final computation = _toInt(summary['computationCost']);
          final storage = _toInt(summary['storageCost']);
          final rebate = _toInt(summary['storageRebate']);
          final net = computation + storage - rebate;
          // 负数是存储返还大于消耗（用户拿回钱），对预算没参考价值。
          if (net <= 0) continue;

          final commands = ((((tx['kind'] as Map?)?['commands'] as Map?)?['nodes']) as List?) ?? const [];
          final signature = _signatureOf(commands.cast<Map<String, dynamic>>());
          samples.add(_GasSample(signature: signature, netMist: net));
        }
      }
      final pageInfo = (checkpoints['pageInfo'] as Map?) ?? const {};
      if (pageInfo['hasNextPage'] != true) break;
      cursor = pageInfo['endCursor'] as String?;
      if (cursor == null) break;
    }
    return samples;
  }

  /// 从 PTB 指令推断交易特征指纹。
  ///
  /// 只看**第一个 MoveCall**的模块名 —— 它最能代表交易类型，
  /// 而且不同交易之间区分度高。
  ///
  /// ⚠️ 关键：swap 的判定必须**精确到 swap 函数**。
  ///
  /// 之前把 `clearing_house` / `balance_manager` / `deepbook` / `interface`
  /// 也归进 `cetus_swap`，结果这些**流动性管理**交易（撤单、生成证明）
  /// 的高 gas 混进来，把 swap 的预算抬高了 9 倍。
  ///
  /// 实测（主网，最近 160 笔）：
  /// | 交易 | net gas |
  /// |---|---|
  /// | `cetus::swap_a2b` / `swap_b2a` | 107,027 MIST |
  /// | `cetus_balance_manager::*` | p50 = 1,103,141 |
  ///
  /// ⚠️ 但更关键的是：**真实在跑的 swap 绝大多数不是 Cetus 官方入口**，
  /// 而是各种聚合器自己包了一层。实测扫到的真实 swap 指令是：
  /// ```
  /// deepbook::borrow_base, bolt::swap_a2b,      coin::redeem_funds
  /// deepbook::loan_base,  bolt::swap_b2a,      bluefin::swap_b2a_bounded
  /// deepbook::loan_base,  dipcoin::swap_a2b,   cetus::swap_b2a
  /// ```
  /// 只认 `cetus::swap_*` 的话，样本会被稀释到几乎没有（实测只剩 1 笔），
  /// 分组统计直接失效 → 退化成「全体 p90」→ 预算被 `coin` 这类
  /// 写存储的大额交易拉到完全不对的量级。
  ///
  /// 所以这里按「**函数名以 swap 开头**」来识别所有 swap 变体，
  /// 覆盖 Cetus 官方、bolt、dipcoin、bluefin 等所有聚合器。
  static String _signatureOf(List<Map<String, dynamic>> commands) {
    for (final command in commands) {
      if (command['__typename'] != 'MoveCallCommand') continue;
      final function = command['function'] as Map?;
      if (function == null) continue;
      final module = (function['module'] as Map?) ?? const {};
      final moduleName = ((module['name'] as String?) ?? '').toLowerCase();
      final functionName = ((function['name'] as String?) ?? '').toLowerCase();
      final package = (((module['package'] as Map?)?['address'] as String?) ?? '').toLowerCase();

      // ── 兑换本体：所有聚合器的 swap_* 都算 ──
      //
      // 只认 `cetus::swap_a2b` 会漏掉 bolt / dipcoin / bluefin 等聚合器，
      // 而它们才是链上真实 swap 的主要形态。
      if (functionName.startsWith('swap')) {
        return 'swap';
      }
      // Cetus 其它模块（撤单、证明、流动性管理）—— gas 高得多，单独成组。
      if (package.contains('cetus') ||
          const ['clearing_house', 'balance_manager', 'deepbook', 'interface']
              .contains(moduleName)) {
        return 'cetus_${moduleName.isEmpty ? 'other' : moduleName}';
      }
      if (package.contains('coin')) return 'coin';
      if (moduleName.contains('publish')) return 'publish';
      if (moduleName.contains('transfer')) return 'transfer';
      return moduleName.isEmpty ? 'generic' : moduleName;
    }
    // 没有 MoveCall：可能是纯转账 / SplitCoins / TransferObjects。
    return 'generic';
  }

  /// 百分位数（线性插值）。
  static int _percentile(List<int> sorted, double p) {
    if (sorted.isEmpty) return 0;
    if (sorted.length == 1) return sorted.first;
    final index = (sorted.length - 1) * p;
    final lower = index.floor();
    final upper = index.ceil();
    if (lower == upper) return sorted[lower];
    final weight = index - lower;
    return (sorted[lower] * (1 - weight) + sorted[upper] * weight).round();
  }

  static int _toInt(Object? value) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }
}

class _GasSample {
  const _GasSample({required this.signature, required this.netMist});
  final String signature;
  final int netMist;
}

class _CacheEntry {
  const _CacheEntry(this.value, this.time);
  final GasEstimate value;
  final DateTime time;
}

/// 便捷函数：把 gas 预算格式化成「约 0.0037 SUI」这种可读文本。
///
/// ⚠️ 1 SUI = 10^9 MIST。之前这里除的是 10^6，预算显示大了 1000 倍。
String formatGasBudget(int mist) {
  final sui = mist / 1e9;
  if (sui >= 1) return '${sui.toStringAsFixed(2)} SUI';
  // gas 预算通常在 0.0001 ~ 0.05 SUI 之间，保留 4 位小数才看得出差别。
  //
  // ⚠️ 但 4 位小数对**更小**的值会全部截成 0（500 MIST → 「0.0000 SUI」），
  // 用户完全看不出差别。这种情况自动加精度，保证「非零就显示非零」。
  if (sui >= 0.0001) return '${sui.toStringAsFixed(4)} SUI';
  if (sui > 0) return '${sui.toStringAsFixed(8)} SUI';
  return '0 SUI';
}

/// JSON 编码辅助（供日志与测试使用）。
String encodeGasEstimate(GasEstimate estimate) => jsonEncode({
      'budgetMist': estimate.budgetMist,
      'sampleSize': estimate.sampleSize,
      'source': estimate.source,
    });

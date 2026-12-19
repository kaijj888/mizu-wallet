/// 发射台签名前的**真实**链上干跑。
///
/// ## 为什么单独成文件
///
/// 旧详情页自己写 `simulatedNetMist: -mist` / `simulatedTargets: targets`，
/// 等于客户端自己证明自己「已经干跑过」——于是安全检查一堆绿勾，底部却挂
/// 一个「存在未通过项」红标，自相矛盾。那是假数据。
///
/// 现在：
/// - [LaunchSimulation] **只能**由节点 `simulateTransaction` 的真实结果构造；
/// - [moveCallTargetsOf] 从**将要签名的 PTB 命令快照**里独立读出全部 target，
///   而不是相信调用方自己传的列表（否则「签名内容与构造一致」是循环论证）；
/// - 没有真实干跑 → 返回 null → `SigningRequest.hasSimulation == false`
///   → 安全检查如实显示「未执行」，绝不画成通过。
///
/// ## 官方依据
///
/// - 净 gas = `computationCost + storageCost − storageRebate`
///   https://docs.sui.io/concepts/tokenomics/gas-pricing
/// - `simulateTransaction` 返回的 balanceChanges 是该 PTB 对地址余额的净影响，
///   用它做「意图比对」比信任客户端声明可靠。
library;

import 'package:sui_dart/grpc/sui_grpc_client.dart'
    show
        SuiGrpcClient,
        TransactionIncludeOptions,
        TransactionResponse,
        BalanceChange;
import 'package:sui_dart/sui.dart' show Transaction;

import 'sui_address.dart';

/// 干跑状态，供 UI 如实展示（不把「没跑」画成「通过」）。
enum LaunchSimulationState { notRun, running, succeeded, failed, unavailable }

/// 节点干跑的真实结果。**禁止客户端自己 new 一个填假数**。
class LaunchSimulation {
  const LaunchSimulation({
    required this.netMist,
    required this.rawNetMist,
    required this.gasUsedMist,
    required this.targets,
    required this.extraCommands,
    required this.executedAt,
  });

  /// 剔除 gas 后的**交易净额**（负数 = 付出），用于「意图与模拟一致」比对。
  ///
  /// 节点 balanceChanges 里的 SUI 变动含 gas 扣除，直接与声明金额比会被
  /// gas 干扰；所以按节点返回的真实 [gasUsedMist] 还原：
  /// `netMist = rawNetMist + gasUsedMist`（rawNetMist 为负）。
  final BigInt netMist;

  /// 节点原始 balanceChanges 净变动（含 gas），仅用于展示与审计。
  final BigInt rawNetMist;

  /// 节点返回的净 gas 消耗：computation + storage − rebate。
  final BigInt gasUsedMist;

  /// 从 PTB 命令快照独立读出的全部 moveCall target。
  final List<String> targets;

  /// 声明之外多出来的指令（drainer 特征）。
  final List<String> extraCommands;

  final DateTime executedAt;
}

/// 从 PTB 的**命令快照**读出全部 moveCall target。纯函数、可单测。
///
/// sui_dart 的 `Commands.moveCall` 把 target 拆成
/// `{'\$kind':'MoveCall', 'MoveCall': {package, module, function, ...}}`，
/// 这里按这个真实结构还原 `<pkg>::<module>::<fn>`。
List<String> moveCallTargetsOf(Transaction tx) {
  final commands = tx.getData().commands ?? const <Map<dynamic, dynamic>>[];
  final out = <String>[];
  for (final cmd in commands) {
    if (cmd[r'$kind'] != 'MoveCall') continue;
    final call = cmd['MoveCall'];
    if (call is! Map) continue;
    final pkg = call['package'] as String? ?? '';
    final mod = call['module'] as String? ?? '';
    final fn = call['function'] as String? ?? '';
    if (pkg.isEmpty || mod.isEmpty || fn.isEmpty) continue;
    out.add('$pkg::$mod::$fn');
  }
  return List.unmodifiable(out);
}

/// 把节点的 balanceChanges 汇总成指定 coinType 的净变动；没有该币种返回 null。
///
/// 地址段按 Sui 官方口径规范化（补零 / 大小写）后再比较，避免
/// `0x2::sui::SUI` 与 `0x000…0002::sui::SUI` 被当成两种币。
BigInt? netBalanceChangeOf(List<BalanceChange>? changes, String coinType) {
  if (changes == null || changes.isEmpty) return null;
  final target = normalizeMoveType(coinType).toLowerCase();
  var total = BigInt.zero;
  var found = false;
  for (final change in changes) {
    final ct = normalizeMoveType(change.coinType).toLowerCase();
    if (ct != target) continue;
    found = true;
    total += BigInt.tryParse(change.amount) ?? BigInt.zero;
  }
  return found ? total : null;
}

/// 净 gas：computation + storage − rebate（Sui 官方口径）。
BigInt netGasUsedOf(TransactionResponse result) {
  final used = result.effects?.gasUsed;
  final computation = BigInt.tryParse(used?.computationCost ?? '0') ?? BigInt.zero;
  final storage = BigInt.tryParse(used?.storageCost ?? '0') ?? BigInt.zero;
  final rebate = BigInt.tryParse(used?.storageRebate ?? '0') ?? BigInt.zero;
  final net = computation + storage - rebate;
  return net > BigInt.zero ? net : computation;
}

/// 真实干跑入口。
///
/// 失败 / 异常 / 节点不返回成功状态一律返回 null（**明确「未执行」**，
/// 绝不退化成客户端自己编一个结果）。
Future<LaunchSimulation?> runLaunchpadDryRun({
  required SuiGrpcClient client,
  required Transaction tx,
  required List<String> declaredTargets,
  String suiCoinType = '0x2::sui::SUI',
}) async {
  try {
    final result = await client.simulateTransaction(
      tx,
      include: const TransactionIncludeOptions(effects: true, balanceChanges: true),
    );
    if (!result.status.success) return null;

    // targets 读自交易命令快照，不是调用方声明的列表。
    final targets = moveCallTargetsOf(tx);
    if (targets.isEmpty) return null; // 没有可校验的指令 → 拒绝
    final declared = declaredTargets.toSet();
    final extra = targets.where((t) => !declared.contains(t)).toList();

    final rawNet = netBalanceChangeOf(result.balanceChanges, suiCoinType);
    if (rawNet == null) return null; // 拿不到余额变动就无法做意图比对
    final gas = netGasUsedOf(result);
    // balanceChanges 含 gas：把它按节点返回的真实值剔掉，得到交易本身的净额。
    final tradeNet = rawNet + gas;

    return LaunchSimulation(
      netMist: tradeNet,
      rawNetMist: rawNet,
      gasUsedMist: gas,
      targets: targets,
      extraCommands: List.unmodifiable(extra),
      executedAt: DateTime.now(),
    );
  } catch (_) {
    return null;
  }
}

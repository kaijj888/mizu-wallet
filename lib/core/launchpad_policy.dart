/// 打狗平台安全策略 —— 前八轮讨论的全部结论在这里落成代码。
///
/// 纯 Dart、无 UI、可单测；所有校验都在设备本地、签名之前完成。
///
/// ## 2026-11-04 按 Sui 官方文档复审后的修正
///
/// | 项 | 官方依据 | 修正 |
/// |---|---|---|
/// | 地址口径 | Address = 32 byte / 64 hex / `0x` 前缀，服务端一律补零 | 所有 ID 比较先 [normalizeSuiAddress] |
/// | 包的权威 ID | `linkage[].originalId` = 血缘起点；`typeOrigins[].definingId` = **类型定义者**（两者语义不同） | 见 [isOfficialPackageAddress] |
/// | 包升级 | 升级后 `package.address` 变，`linkage.originalId` 与旧 type tag 不变 | 引入官方血缘集合，升级包不再被误杀 |
/// | 事件字段 | GraphQL `Event` 只有 `contents`/`transactionModule`/`sender`…；**没有** `type`/`sendingModule` | 见 repository 的实测修正 |
/// | `MovePackage.digest` | 是对象摘要，**不是包 ID** | 双源核对改用 `package.address` |
/// | gas 预算下限 | 官方最小 2000 MIST | [chainMinGasBudgetMist] |
/// | gas 预算上限 | 官方最大 50 SUI = 50,000,000,000 MIST | [chainMaxGasBudgetMist]（App 保守上限另设） |
/// | 净 gas 口径 | `computation + storage − rebate` | 见 core/gas_estimate.dart |
///
/// ## fail-closed 不变
///
/// 未配置官方 original ID 时 `isConfigured == false`，`validateSigning` 一律拒绝，
/// **且不伪造干跑/校验结果**：未执行的检查显式标为 `skipped`（灰色），
/// 而不是画成绿勾再在底部挂一个「存在未通过项」红标。
library;

import 'launchpad_config.dart';
import 'launchpad_models.dart';
import 'sui_address.dart';

/// 单项检查状态。UI 用它区分「通过 / 不通过 / 未执行」。
enum CheckState { passed, failed, skipped }

/// 签名校验结果。
///
/// [checks] 保持 `(名称, 是否通过, 说明)` 三元组以兼容既有护栏与断言；
/// [states] 与它一一对应，补充「未执行」这一真实状态。
/// `skipped` 项在 [checks] 里 `是否通过 == false`（绝不伪装成通过）。
class SecurityVerdict {
  const SecurityVerdict({
    required this.allowed,
    required this.checks,
    required this.summary,
    this.states,
  });

  final bool allowed;

  final List<(String, bool, String)> checks;

  /// 与 [checks] 等长的状态；为 null 时全部按 `passed/failed` 推断。
  final List<CheckState>? states;

  final String summary;

  CheckState stateAt(int i) {
    final s = states;
    if (s != null && i < s.length) return s[i];
    return checks[i].$2 ? CheckState.passed : CheckState.failed;
  }

  int get passed => checks.where((c) => c.$2).length;
  int get total => checks.length;

  /// 真正执行过的检查数（不含 skipped）。
  int get applicable => List.generate(checks.length, stateAt)
      .where((s) => s != CheckState.skipped)
      .length;

  int get failedCount => List.generate(checks.length, stateAt)
      .where((s) => s == CheckState.failed)
      .length;

  int get skippedCount => List.generate(checks.length, stateAt)
      .where((s) => s == CheckState.skipped)
      .length;

  List<(String, bool, String)> get failures => [
        for (var i = 0; i < checks.length; i++)
          if (stateAt(i) == CheckState.failed) checks[i],
      ];

  List<(String, bool, String)> get skipped => [
        for (var i = 0; i < checks.length; i++)
          if (stateAt(i) == CheckState.skipped) checks[i],
      ];
}

/// 一次签名请求的可校验快照。
///
/// 由 PTB 构造层生成、经**真实的** `simulateTransaction` 回填模拟结果后传入。
/// 客户端不得自己编造 simulated* 字段 —— 那正是「一堆绿勾」的来源。
class SigningRequest {
  const SigningRequest({
    required this.coinType,
    required this.targets,
    required this.declaredAmountMist,
    required this.declaredMinReceive,
    required this.gasBudgetMist,
    required this.slippageBps,
    required this.isBuy,
    this.simulatedNetMist,
    this.simulatedTargets,
    this.simulatedExtraCommands = const [],
    this.coinAdmitted = false,
  });

  /// 目标币的全限定 coinType（主键）。
  final String coinType;

  /// PTB 里**所有** `moveCall` 的完整 target（`<pkg>::<module>::<fn>`）。
  final List<String> targets;

  final BigInt declaredAmountMist;
  final BigInt declaredMinReceive;
  final int gasBudgetMist;
  final int slippageBps;
  final bool isBuy;

  /// 真实干跑得到的净余额变动（负数=付出）。未干跑时为 null → 拒绝盲签。
  final BigInt? simulatedNetMist;

  /// 真实干跑解析出的 target 列表。
  final List<String>? simulatedTargets;

  /// 干跑里出现的、用户没声明的额外指令（drainer 特征）。
  final List<String> simulatedExtraCommands;

  /// 该币是否已通过链上 Registry 准入。
  final bool coinAdmitted;

  /// 是否真的跑过节点干跑（而不是客户端自己填的数）。
  bool get hasSimulation => simulatedNetMist != null && simulatedTargets != null;
}

abstract final class LaunchpadPolicy {
  /// 官方 core 包的 **original ID**（首次发布地址，已规范化）。
  ///
  /// 不再是编译期写死的空常量：从 [LaunchpadConfig] 读，配置后链上路径立即生效。
  /// 升级后 `address` 会变，但 type tag 永远保留首次发布的 original ID。
  static String get officialPackageId => LaunchpadConfig.instance.packageId;

  /// 官方 Registry 对象 ID（只有 core 包的 `create` 能写入）。
  static String get registryObjectId => LaunchpadConfig.instance.registryId;

  static bool get isConfigured => LaunchpadConfig.instance.isConfigured;

  /// 发射模块名。
  static const String launchModule = 'launchpad';
  static const String curveModule = 'curve';
  static const String graduationModule = 'graduation';

  /// 允许被调用的函数白名单。
  static const Set<String> allowedFunctions = {
    'create',
    'buy',
    'sell',
    'graduate',
    'claim_creator_reward',
    'claim_holder_reward',
  };

  static const Set<String> allowedModules = {
    launchModule,
    curveModule,
    graduationModule,
  };

  /// 完整事件类型。用规范化后的 original ID 拼，与链上 `contents.type.repr` 同口径。
  static String get officialEventType => officialPackageId.isEmpty
      ? ''
      : '$officialPackageId::$launchModule::NewCoin';

  /// **Sui 官方链上最小 gas budget：2000 MIST（0.000002 SUI）。**
  /// https://docs.sui.io/concepts/tokenomics/gas-pricing#gas-budgets
  static const int chainMinGasBudgetMist = 2000;

  /// **Sui 官方链上最大 gas budget：50 SUI = 50,000,000,000 MIST。**
  static const int chainMaxGasBudgetMist = 50000000000;

  /// App 自己的保守单笔上限（0.05 SUI），远低于链上限；
  /// 与 `executeSwap` 的升档上限一致。预算会锁定余额，锁太多小额用户发不出交易。
  static const int maxGasBudgetMist = 50000000;

  /// 单笔买入上限：50 SUI。防止误输入把整个钱包打进去。
  static const int maxTradeMist = 50000000000;

  /// 滑点上限 50%。
  static const int maxSlippageBps = 5000;

  /// 干跑净额允许偏差（0.5%）。
  static const double simulationTolerance = 0.005;

  static const String scopeNote =
      '平台保证：Mizu 内点不出一笔指向白名单外合约的签名。'
      '不在防护范围：私钥/助记词泄露、设备安装改包版 App、'
      '用户在 Mizu 之外自行买入的代币、以及 App 被 root 后的签名行为。';

  // ---------------------------------------------------------------------------
  // ① 事件与索引：只认自己的完整类型 + 官方 original ID
  // ---------------------------------------------------------------------------

  /// 事件类型是否来自官方包。
  ///
  /// ## 判据（两段都要严）
  ///
  /// 1. **模块::结构名精确相等** —— `launchpad::NewCoin`，一个字都不能差；
  /// 2. **包段 ∈ 官方血缘链** —— 见 [isOfficialPackageAddress]。
  ///
  /// ## 为什么不能「严格等于整个类型」
  ///
  /// 官方包升级后，事件类型标签会变成**新包地址**：
  /// `0x<upgraded>::launchpad::NewCoin`。若要求整串等于 original 拼的类型，
  /// 官方包第一次升级，全平台真币事件全部被误杀。
  ///
  /// ## 为什么也不能「只比后缀」
  ///
  /// 官方 GraphQL `EventFilter.type` 明确支持省略包前缀的后缀写法
  /// （文档示例 `filter: { type: "::swap::SwapEvent" }`），
  /// 所以**任何人**都能造一个同后缀的假事件类型。客户端必须自己核对包段，
  /// 不能依赖服务端过滤结果。无包前缀的写法一律不认。
  static bool isOfficialEvent(String eventType) {
    if (!isConfigured || eventType.isEmpty) return false;
    final normalized = normalizeMoveType(eventType);
    if (_typeSuffix(normalized) != _typeSuffix(normalizeMoveType(officialEventType))) {
      return false;
    }
    return isOfficialPackageAddress(_packagePart(normalized));
  }

  /// 双源核对：事件类型 + **发射模块的 package address**。
  ///
  /// 官方 GraphQL `EventFilter.type` 允许省略包前缀的后缀匹配
  /// （官方文档示例 `filter: { type: "::swap::SwapEvent" }`），
  /// 所以服务端过滤不能作为唯一依据，客户端必须再核对发射包地址。
  ///
  /// [emittingPackageAddress] 是 `transactionModule.package.address`，
  /// **不是** `MovePackage.digest`（那是对象摘要，不是包 ID）。
  ///
  /// ⚠️ 不能要求它**严格等于** original ID：官方包升级后事件由新包发出，
  /// 地址会变。判据是「属于官方血缘链」，见 [isOfficialPackageAddress]。
  static bool isOfficialEventFrom(String eventType, String emittingPackageAddress) {
    if (!isConfigured) return false;
    return isOfficialEvent(eventType) &&
        isOfficialPackageAddress(emittingPackageAddress);
  }

  /// 权威的 original ID 校验。
  ///
  /// 官方 schema：`MovePackage.typeOrigins[].definingId` 与
  /// `linkage.originalId` 记录**首次发布**包 ID；升级后 `package.address` 会变，
  /// 但 type tag 与 linkage.originalId 不变。只看 address 会在第一次升级后
  /// 把所有真币全部误杀。
  static bool isOfficialOriginalId(String? originalId) {
    if (!isConfigured || originalId == null) return false;
    return sameSuiAddress(originalId, officialPackageId);
  }

  /// 地址是否属于**官方血缘链**。
  ///
  /// 官方 core 包升级后，`package.address` 变成新地址，但：
  /// - `linkage[].originalId` 仍是首次发布的包 ID；
  /// - 旧类型的 type tag 里仍是 original ID；
  /// - 新类型的 type tag 用升级后的新地址。
  ///
  /// 所以「官方包」是一条链，不是一个地址。
  /// 本项目实测（主网 GraphQL）：`0x2` 包的 `linkage[0].originalId` 是
  /// `0x...0001`，而 `typeOrigins[].definingId` 全是 `0x...0002` ——
  /// 两者语义完全不同，不能混用。
  ///
  /// 血缘集合里的地址**只能由链上血缘核对写入**（见
  /// `OnChainLaunchpadRepository._resolveOfficialUpgrades`），用户无法手填。
  static bool isOfficialPackageAddress(String? address) {
    if (!isConfigured || address == null || address.isEmpty) return false;
    if (sameSuiAddress(address, officialPackageId)) return true;
    for (final a in LaunchpadConfig.instance.lineage) {
      if (sameSuiAddress(a, address)) return true;
    }
    return false;
  }

  /// 同时接受「当前就是 original 包」或「由官方 original 包升级而来」。
  ///
  /// [definingIds] 是 `typeOrigins[].definingId`：**类型定义者**地址。
  /// 升级包的 typeOrigins 里仍会带着 official original 定义的旧类型，
  /// 其 definingId 就是 official original —— 这是升级血缘的正确信号。
  /// （但它**不是**包的 original ID，不能与 `linkage.originalId` 混为一谈。）
  static bool isOfficialEmittingPackage({
    required String packageAddress,
    String? originalId,
    List<String> definingIds = const [],
  }) {
    if (!isConfigured) return false;
    if (isOfficialPackageAddress(packageAddress)) return true;
    if (isOfficialOriginalId(originalId)) return true;
    return definingIds.any(isOfficialOriginalId);
  }

  // ---------------------------------------------------------------------------
  // ② 币的身份：coinType 主键 + Registry 准入
  // ---------------------------------------------------------------------------

  /// coinType 的包段是否属于官方血缘。
  ///
  /// ⚠️ 不能只认 original ID：升级包新发的币，coinType 的包段是新地址。
  static bool isOfficialCoinType(String coinType) {
    if (!isConfigured) return false;
    final normalized = normalizeMoveType(coinType);
    return isOfficialPackageAddress(_packagePart(normalized));
  }

  static String? _packagePart(String coinType) {
    final i = coinType.indexOf('::');
    if (i <= 0) return null;
    return coinType.substring(0, i);
  }

  /// 类型标签的 `模块::结构` 部分（第一个 `::` 之后）。
  static String _typeSuffix(String type) {
    final i = type.indexOf('::');
    if (i < 0) return type;
    return type.substring(i + 2);
  }

  /// **假币不是「被标注」，是不进这个流**（物理隔离）。
  static bool isAdmitted(LaunchCoin coin) =>
      coin.registryAdmitted &&
      isConfigured &&
      isOfficialPackageAddress(coin.packageId) &&
      isOfficialCoinType(coin.coinType);

  static List<LaunchCoin> filterOfficial(Iterable<LaunchCoin> coins) {
    if (!isConfigured) {
      // 未配置时允许本地预览数据通过（UI 明确标注「离线预览」），
      // 但真实签名流仍 fail-closed。
      return coins.where((c) => c.registryAdmitted).toList(growable: false);
    }
    return coins.where(isAdmitted).toList(growable: false);
  }

  static List<LaunchCoin> findBySymbol(Iterable<LaunchCoin> coins, String symbol) =>
      coins
          .where((c) => c.symbol.toLowerCase() == symbol.toLowerCase())
          .toList(growable: false);

  // ---------------------------------------------------------------------------
  // ③ PTB 构造：模板化 + 白名单
  // ---------------------------------------------------------------------------

  static String target(String module, String function) {
    assert(allowedModules.contains(module), 'module 不在白名单: $module');
    assert(allowedFunctions.contains(function), 'function 不在白名单: $function');
    return '$officialPackageId::$module::$function';
  }

  /// PTB 里允许出现的 target 形态：`官方血缘包::白名单模块::白名单函数`。
  ///
  /// 包段走血缘判定而不是严格等于 original —— 官方包升级后，
  /// 链上产生的 PTB target 会带新包地址，误判等于官方自己的交易被判非法。
  ///
  /// 注意 [target] 构造时仍用 original ID：Sui 执行旧包地址的函数会自动
  /// 解析到最新版本实现，这是标准且安全的行为。
  static bool isAllowedTarget(String t) {
    if (!isConfigured) return false;
    final parts = t.split('::');
    if (parts.length != 3) return false;
    return isOfficialPackageAddress(parts[0]) &&
        allowedModules.contains(parts[1]) &&
        allowedFunctions.contains(parts[2]);
  }

  /// 校验整笔 PTB 的所有 target。空列表也拒绝。
  static SecurityVerdict validateTargets(List<String> targets) {
    final names = <String>[];
    final passes = <bool>[];
    final notes = <String>[];
    final states = <CheckState>[];

    void add(String name, bool pass, String note, CheckState state) {
      names.add(name);
      passes.add(pass);
      notes.add(note);
      states.add(state);
    }

    if (!isConfigured) {
      // 未配置：如实标注为「配置门失败 + 其余未执行」，不伪造绿勾。
      add('core 包已部署并配置', false, '未配置 → fail-closed，禁止真实签名', CheckState.failed);
      add('PTB 含有效指令', false, '未配置官方包，未构造 PTB', CheckState.skipped);
      add('所有 target 在白名单内', false, '未配置官方包，跳过白名单校验', CheckState.skipped);
      return _verdict(names, passes, notes, states, '未配置官方 core 包，签名不可用');
    }

    add('core 包已部署并配置', true, 'original ID 已 Pin', CheckState.passed);
    add('PTB 含有效指令', targets.isNotEmpty,
        targets.isEmpty ? '空 PTB' : '${targets.length} 条 moveCall',
        targets.isNotEmpty ? CheckState.passed : CheckState.failed);
    final bad = targets.where((t) => !isAllowedTarget(t)).toList();
    // 空集合不能算「全部合法」——那是把没做的事说成做对了。
    final allAllowed = targets.isNotEmpty && bad.isEmpty;
    add('所有 target 在白名单内', allAllowed,
        bad.isNotEmpty
            ? '越权 target: ${bad.join(", ")}'
            : (allAllowed ? '全部指向官方 original ID' : '没有可校验的 target'),
        allAllowed ? CheckState.passed : CheckState.failed);
    return _verdict(names, passes, notes, states,
        allAllowed && targets.isNotEmpty ? 'PTB 校验通过' : 'PTB 校验未通过');
  }

  static SecurityVerdict _verdict(
    List<String> names,
    List<bool> passes,
    List<String> notes,
    List<CheckState> states,
    String summary,
  ) {
    final checks = <(String, bool, String)>[
      for (var i = 0; i < names.length; i++) (names[i], passes[i], notes[i]),
    ];
    final allowed = states.every((s) => s == CheckState.passed);
    return SecurityVerdict(
      allowed: allowed,
      checks: List.unmodifiable(checks),
      states: List.unmodifiable(states),
      summary: summary,
    );
  }

  // ---------------------------------------------------------------------------
  // ④ 签名前总校验
  // ---------------------------------------------------------------------------

  /// 签名前最后一道本地闸门。
  ///
  /// **未配置官方包时，依赖链上的检查一律标 `skipped`（未执行）**，
  /// 只有「配置门」与纯粹本地可判定的限额项给出真实结论；
  /// 不再伪造「已完成链上干跑」这类绿勾。
  static SecurityVerdict validateSigning(SigningRequest r) {
    final names = <String>[];
    final passes = <bool>[];
    final notes = <String>[];
    final states = <CheckState>[];

    void add(String name, bool pass, String note, CheckState state) {
      names.add(name);
      passes.add(pass);
      notes.add(note);
      states.add(state);
    }

    final configured = isConfigured;

    if (!configured) {
      // ① 配置门：这是真实的「不通过」，不是未执行。
      add('core 包已部署', false, '未配置官方包 → 链上流程未执行，签名不可用', CheckState.failed);
      // ② 其余全部如实标 skipped（bool=false，绝不伪装成通过）。
      for (final name in const [
        '目标币为官方币',
        'PTB 含有效指令',
        '所有 target 在白名单内',
        '已完成链上干跑',
        '无额外隐藏指令',
        '签名内容与构造一致',
        '意图与模拟一致',
        '单笔金额在限额内',
        '滑点在允许范围',
        'Gas 预算在上限内',
        '最小到手已设置',
      ]) {
        add(name, false, '未配置官方包，未执行', CheckState.skipped);
      }
      return _verdict(names, passes, notes, states,
          '未配置官方 core 包 · 全部链上校验未执行');
    }

    // 2. 币的身份 + Registry 准入。
    final coinOk = isOfficialCoinType(r.coinType) && r.coinAdmitted;
    add('目标币为官方币', coinOk,
        coinOk ? 'coinType 与 Registry 均匹配' : '非官方币或被仿冒，拒绝',
        coinOk ? CheckState.passed : CheckState.failed);

    // 3. PTB 白名单。
    final targetVerdict = validateTargets(r.targets);
    for (var i = 0; i < targetVerdict.checks.length; i++) {
      final c = targetVerdict.checks[i];
      add(c.$1, c.$2, c.$3, targetVerdict.stateAt(i));
    }

    // 4. 必须真实干跑，且没有用户没声明的额外指令。
    final hasSim = r.hasSimulation;
    add('已完成链上干跑', hasSim,
        hasSim ? '节点 simulateTransaction 结果已回填' : '未干跑 → 拒绝盲签',
        hasSim ? CheckState.passed : CheckState.failed);
    final noExtra = r.simulatedExtraCommands.isEmpty;
    add('无额外隐藏指令', noExtra,
        noExtra ? '干跑中未发现额外 moveCall' : '发现额外指令: ${r.simulatedExtraCommands.join(", ")}',
        noExtra ? CheckState.passed : CheckState.failed);

    // 5. 干跑解析出的 target 必须与构造一致。
    final simTargets = r.simulatedTargets;
    final targetsMatch = simTargets != null &&
        simTargets.length == r.targets.length &&
        simTargets.every((t) => r.targets.contains(t) && isAllowedTarget(t));
    add('签名内容与构造一致', targetsMatch,
        targetsMatch ? '干跑 target 与 PTB 一致' : '签名内容与构造不符，可能被调包',
        targetsMatch ? CheckState.passed : CheckState.failed);

    // 6. 意图比对：净付出 vs 声明金额（容差内）。
    bool intentOk = false;
    String intentNote = '缺少干跑净额';
    if (hasSim) {
      final net = r.simulatedNetMist!;
      final declared = r.declaredAmountMist;
      final paid = net < BigInt.zero ? -net : net;
      final diff = (paid - declared).abs();
      final tolerance = BigInt.from((declared.toDouble() * simulationTolerance).ceil());
      intentOk = diff <= tolerance && paid > BigInt.zero;
      intentNote = intentOk
          ? '实际付出 ${_sui(paid)} SUI ≈ 声明 ${_sui(declared)} SUI'
          : '实际付出 ${_sui(paid)} SUI 与声明 ${_sui(declared)} SUI 不符';
    }
    add('意图与模拟一致', intentOk, intentNote, intentOk ? CheckState.passed : CheckState.failed);

    // 7. 限额 / 滑点 / gas（下限按官方 2000 MIST）。
    final amountOk = r.declaredAmountMist > BigInt.zero &&
        r.declaredAmountMist <= BigInt.from(maxTradeMist);
    add('单笔金额在限额内', amountOk, amountOk ? '≤ 50 SUI' : '超出单笔上限或金额为空',
        amountOk ? CheckState.passed : CheckState.failed);
    final slippageOk = r.slippageBps > 0 && r.slippageBps <= maxSlippageBps;
    add('滑点在允许范围', slippageOk,
        slippageOk ? '${(r.slippageBps / 100).toStringAsFixed(1)}% ≤ 50%' : '滑点越界',
        slippageOk ? CheckState.passed : CheckState.failed);
    final gasOk = r.gasBudgetMist >= chainMinGasBudgetMist &&
        r.gasBudgetMist <= maxGasBudgetMist;
    add('Gas 预算在上限内', gasOk,
        gasOk
            ? '${formatGasBudgetLabel(r.gasBudgetMist)} · ≥ 2000 MIST 且 ≤ 0.05 SUI'
            : 'Gas 越界（官方下限 2000 MIST / App 上限 0.05 SUI）',
        gasOk ? CheckState.passed : CheckState.failed);
    // 之前是 `>= 0`，恒为 true —— 等于没检查。滑点保护必须真的写进 PTB。
    final minRecvOk = r.declaredMinReceive > BigInt.zero;
    add('最小到手已设置', minRecvOk,
        minRecvOk ? '滑点保护已写入 PTB' : '缺少滑点保护，拒绝',
        minRecvOk ? CheckState.passed : CheckState.failed);

    final failed = states.where((s) => s == CheckState.failed).length;
    return _verdict(names, passes, notes, states,
        failed == 0 ? '全部校验通过，可签名' : '存在 $failed 项未通过，已阻止签名');
  }

  static String _sui(BigInt mist) => (mist.toDouble() / 1e9).toStringAsFixed(4);

  /// gas 预算可读文本（1 SUI = 1e9 MIST，数值很小时自动加精度）。
  static String formatGasBudgetLabel(int mist) {
    final sui = mist / 1e9;
    if (sui >= 1) return '${sui.toStringAsFixed(2)} SUI';
    if (sui >= 0.0001) return '${sui.toStringAsFixed(4)} SUI';
    if (sui > 0) return '${sui.toStringAsFixed(8)} SUI';
    return '0 SUI';
  }
}

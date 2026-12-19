/// 打狗平台**协议费率与曲线口径**的唯一出处。
///
/// ## 为什么集中
///
/// 旧代码把这些数字散落在三个地方：
/// - 发射配置页的 `_fee`（0.10 / 0.30 / 0.02 / 5_000_000）；
/// - 报价模块的 `feeBps: 125` 与 `graduationMist * 0.30` 虚拟储备；
/// - 校验模块的 gas 下限。
///
/// 同一个协议参数在三个地方各写一遍，改一处忘一处就会出现
/// 「界面显示的费用」和「实际报价扣的手续费」对不上 —— 而用户没有任何
/// 办法看出这个矛盾。集中到这里，改一次全链路同步。
///
/// ## 口径声明（必须如实告知用户）
///
/// 这些是**协议默认值**：创作者按这套费率付费，费用在部署 PTB 里原子支付。
/// 官方 core 包部署后，**真实费率以链上 core 包为准**；
/// 在那之前，界面展示的是本表口径，不能冒充链上实际扣费。
library;

/// 打狗平台协议常量。
class LaunchpadProtocol {
  const LaunchpadProtocol._();

  /// 部署费（进曲线 / 合约）：0.10 SUI。
  static const int deployFeeMist = 100000000;

  /// 平台抽成：0.30 SUI。**部署即到账**到平台地址
  /// （用户要的「里面会有我的一部分」—— 收费必须下沉到不可变 core 包）。
  static const int platformFeeMist = 300000000;

  /// Walrus 存储费：0.02 SUI。
  static const int storageFeeMist = 20000000;

  /// 发射 PTB 的 gas 预算：0.005 SUI = 5_000_000 MIST。
  ///
  /// 官方链上最小 gas budget 是 2000 MIST，最大 50 SUI；
  /// 这里取的是**发射一笔**的经验值，属于本表的协议默认。
  static const int deployGasBudgetMist = 5000000;

  /// 曲线手续费：1.25%（125 基点）。
  static const int curveFeeBps = 125;

  /// 初始虚拟 SUI 储备 = 毕业阈值 × 30%
  /// （pump.fun 的 30 SOL 虚拟储备口径）。
  static const double virtualReserveRatio = 0.30;

  /// 默认毕业阈值：85 SUI（pump.fun ~85 SOL 净流入）。
  static const int defaultGraduationMist = 85000000000;

  /// 费率的展示口径说明（UI 必须如实展示，不能让用户以为这就是链上实扣）。
  static const String feeBasisNote =
      '协议默认费率 · 官方 core 包部署后以链上实际扣费为准';
}

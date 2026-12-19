/// 按 Sui 官方文档逐条锁住链上查询 schema、gas 常量与安全检查三态。
///
/// 依据：
/// - Event: https://docs.sui.io/references/sui-api/sui-graphql/reference/types/objects/event
///   （只有 contents/eventBcs/sender/sequenceNumber/timestamp/transaction/transactionModule）
/// - EventFilter: .../inputs/event-filter（introspection 只有
///   afterCheckpoint/atCheckpoint/beforeCheckpoint/sender/module/type，**无发射包过滤字段**）
/// - MovePackage: .../objects/move-package（linkage 是 [Linkage!] 列表，digest 是内容摘要）
/// - Linkage: .../objects/linkage（originalId = 首次发布的依赖 ID）
/// - MoveModule: .../objects/move-module（name / package.address）
/// - Gas: https://docs.sui.io/concepts/tokenomics/gas-pricing
///
/// ⚠️ 2026-11-06 主网实测纠正两条旧结论（见 CHANGELOG §9.4）：
/// 1. `type` **不能**省略包前缀：`::module::Type` 报 `Invalid filter format`，
///    只接受 `package[::module[::type]]` 完整前缀；
/// 2. `events(first: N)` 返回**最旧** N 条，发射台必须用 `last: + before:` 取最新。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_policy.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => LaunchpadConfig.instance.configureForTest());

  group('GraphQL 查询字段必须符合生产 schema', () {
    test('eventsQuery 用 contents.type.repr 与 transactionModule.package.address', () {
      final q = OnChainLaunchpadRepository.eventsQuery();
      expect(q, contains('filter: { type: \$eventType }'));
      expect(q, contains('contents { type { repr } json }'));
      expect(q, contains('transactionModule { name package { address } }'));
      expect(q, contains('sender { address }'));
      expect(q, contains('transaction { digest }'));
      expect(q, contains('sequenceNumber'));
    });

    test('§9.4 分页用 last:+before: 取最新（first:+after: 只返回最旧事件）', () {
      final q = OnChainLaunchpadRepository.eventsQuery();
      expect(q, contains('events(last: \$last, before: \$before, filter: { type: \$eventType })'),
          reason: '主网实测 last: 返回最新事件、first: 返回最旧');
      expect(q, contains('pageInfo { hasPreviousPage startCursor }'));
      expect(q.contains('first:'), isFalse, reason: '不得再用 first: 分页');
      expect(q.contains('hasNextPage'), isFalse);
      expect(q.contains('endCursor'), isFalse);
      expect(q.contains('after:'), isFalse);
    });

    test('禁用 Event 上不存在的字段（旧实现的两个致命错误）', () {
      final q = OnChainLaunchpadRepository.eventsQuery();
      expect(q.contains('sendingModule'), isFalse,
          reason: 'Event 没有 sendingModule 字段，生产节点会 GRAPHQL_VALIDATION_FAILED');
      expect(q.contains('package { digest }'), isFalse,
          reason: 'MovePackage.digest 是对象摘要，不是包 ID');
    });

    test('不用后缀匹配把 fork 包放过（服务端 type 过滤可省略包前缀）', () {
      final q = OnChainLaunchpadRepository.eventsQuery();
      expect(q.contains('"::launchpad::NewCoin"'), isFalse);
      // 客户端二次核对由 policy 保证：见 launchpad_security_test.dart
      expect(LaunchpadPolicy.isOfficialEvent('::launchpad::NewCoin'), isFalse);
    });

    test('packageOriginsQuery 用 linkage / typeOrigins 判升级包血缘', () {
      final q = OnChainLaunchpadRepository.packageOriginsQuery();
      expect(q, contains('asMovePackage'));
      expect(q, contains('linkage { originalId upgradedId version }'));
      expect(q, contains('typeOrigins { module struct definingId }'));
    });

    test('registryQuery 以链上对象为准', () {
      final q = OnChainLaunchpadRepository.registryQuery();
      expect(q, contains('\$objectId'));
      expect(q, contains('asMoveObject'));
    });

    test('单页不超过官方 serviceConfig 上限', () {
      expect(OnChainLaunchpadRepository.pageSize, lessThanOrEqualTo(50));
    });
  });

  group('官方 gas 常量与预算格式', () {
    test('最小 2000 MIST / 最大 50 SUI / 1 SUI = 1e9 MIST', () {
      expect(LaunchpadPolicy.chainMinGasBudgetMist, 2000);
      expect(LaunchpadPolicy.chainMaxGasBudgetMist, 50000000000);
      expect(LaunchpadPolicy.maxGasBudgetMist, 50000000);
      expect(LaunchpadPolicy.maxTradeMist, 50000000000);
    });

    test('极小预算用 8 位小数，不显示成 0.0000', () {
      expect(LaunchpadPolicy.formatGasBudgetLabel(2000), '0.00000200 SUI');
      expect(LaunchpadPolicy.formatGasBudgetLabel(5000000), '0.0050 SUI');
      expect(LaunchpadPolicy.formatGasBudgetLabel(0), '0 SUI');
    });
  });

  group('安全检查三态：未执行的检查绝不画成绿勾', () {
    test('未配置 core 包：1 项不通过 + 其余全部标未执行', () {
      final v = LaunchpadPolicy.validateSigning(SigningRequest(
        coinType: '0xabc::coin::COIN',
        targets: const [],
        declaredAmountMist: BigInt.from(1000000000),
        declaredMinReceive: BigInt.zero,
        gasBudgetMist: 5000000,
        slippageBps: 500,
        isBuy: true,
      ));
      expect(v.allowed, isFalse);
      expect(v.passed, 0);
      expect(v.failedCount, 1);
      expect(v.skippedCount, greaterThan(0));
      expect(v.applicable, 1);
      expect(v.stateAt(0), CheckState.failed);
      expect(v.stateAt(1), CheckState.skipped);
      // checks 里的 bool 一律为 false，绝不把 skipped 伪装成通过。
      expect(v.checks.any((c) => c.$2), isFalse);
    });

    test('伪造干跑不通过：没有真实 simulateTransaction 就拒绝', () {
      final noSim = LaunchpadPolicy.validateSigning(SigningRequest(
        coinType: '0xabc::coin::COIN',
        targets: const [],
        declaredAmountMist: BigInt.from(1000000000),
        declaredMinReceive: BigInt.from(1),
        gasBudgetMist: 5000000,
        slippageBps: 500,
        isBuy: true,
      ));
      expect(noSim.checks.any((c) => c.$1 == '已完成链上干跑' && !c.$2), isTrue);
    });
  });

  group('包升级血缘：只看 address 会在第一次升级后误杀真币', () {
    const official =
        '0xabababababababababababababababababababababababababababababababab';
    const upgraded =
        '0xcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd';

    test('未配置时任何包都不认', () {
      expect(LaunchpadPolicy.isOfficialOriginalId(official), isFalse);
      expect(LaunchpadPolicy.isOfficialEmittingPackage(
          packageAddress: official), isFalse);
    });

    test('配置后：original 包 / 升级包血缘都认，fork 包不认', () {
      LaunchpadConfig.instance.configureForTest(
          packageId: official, registryId: upgraded);
      expect(LaunchpadPolicy.isOfficialEmittingPackage(
          packageAddress: official), isTrue);
      expect(LaunchpadPolicy.isOfficialEmittingPackage(
          packageAddress: upgraded, originalId: official), isTrue);
      expect(LaunchpadPolicy.isOfficialEmittingPackage(
          packageAddress: upgraded, definingIds: const [official]), isTrue);
      expect(LaunchpadPolicy.isOfficialEmittingPackage(
          packageAddress: '0x${'e' * 64}'), isFalse);
      expect(LaunchpadPolicy.isOfficialOriginalId(null), isFalse);
    });
  });
}

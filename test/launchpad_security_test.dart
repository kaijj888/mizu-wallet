/// 打狗平台安全策略回归测试。
///
/// 这些断言是前八轮讨论结论的「可执行版本」：任何一条挂了，
/// 说明有人把收费/身份/签名校验的架构改回去了。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_models.dart';
import 'package:mizu_wallet/core/launchpad_policy.dart';

void main() {
  group('fail-closed：core 包未部署时', () {
    test('isConfigured 为 false，官方事件类型为空', () {
      expect(LaunchpadPolicy.isConfigured, isFalse);
      expect(LaunchpadPolicy.officialEventType, isEmpty);
    });

    test('任何事件类型都不被认定为官方', () {
      expect(LaunchpadPolicy.isOfficialEvent('0xabc::launchpad::NewCoin'), isFalse);
      expect(LaunchpadPolicy.isOfficialEventFrom(
              '0xabc::launchpad::NewCoin', '0xabc'), isFalse);
    });

    test('任何 coinType 都不被认定为官方', () {
      expect(LaunchpadPolicy.isOfficialCoinType('0xabc::coin::COIN'), isFalse);
    });

    test('validateTargets 在空 target 时拒绝', () {
      final v = LaunchpadPolicy.validateTargets(const []);
      expect(v.allowed, isFalse);
      expect(v.failures.map((c) => c.$1), contains('core 包已部署并配置'));
    });

    test('validateSigning 在演示请求下必须拒绝（不会把钱签出去）', () {
      final v = LaunchpadPolicy.validateSigning(SigningRequest(
        coinType: 'DEMO::mizu_coin::MIZU',
        targets: const [],
        declaredAmountMist: BigInt.from(1000000000),
        declaredMinReceive: BigInt.zero,
        gasBudgetMist: 5000000,
        slippageBps: 500,
        isBuy: true,
        simulatedNetMist: BigInt.from(-1000000000),
        simulatedTargets: const [],
        simulatedExtraCommands: const [],
        coinAdmitted: false,
      ));
      expect(v.allowed, isFalse);
      expect(v.failures, isNotEmpty);
    });
  });

  group('索引与身份：只认自己的完整事件类型', () {
    test('完整类型与省略前缀的后缀匹配必须区别对待', () {
      // 未配置时两者都不认；关键是不能用 endsWith 那种宽松判断。
      // 这里验证：即使字符串里包含同名事件，也不会误判为官方。
      expect(
        LaunchpadPolicy.isOfficialEvent('::launchpad::NewCoin'),
        isFalse,
      );
      expect(
        LaunchpadPolicy.isOfficialEvent('0xfork::launchpad::NewCoin'),
        isFalse,
      );
    });

    test('filterOfficial 不按 symbol 去重：同名币并列保留', () {
      final coins = LaunchpadPolicy.filterOfficial(kDemoLaunchCoins);
      final mizu = coins.where((c) => c.symbol == 'MIZU').toList();
      expect(mizu.length, 2, reason: '演示集里故意放了两个同名 MIZU，绝不能合并');
      expect(mizu.map((c) => c.coinType).toSet().length, 2,
          reason: '两个同名币的 coinType 必须不同，且都保留');
    });

    test('findBySymbol 返回全部同名币，主键仍是 coinType', () {
      final found = LaunchpadPolicy.findBySymbol(kDemoLaunchCoins, 'mizu');
      expect(found.length, 2);
      expect(found.first.coinType, isNot(found.last.coinType));
    });

    test('非准入币被 filterOfficial 丢弃', () {
      final official = kDemoLaunchCoins.first;
      final fake = _notAdmitted(official);
      final result = LaunchpadPolicy.filterOfficial([official, fake]);
      expect(result.length, 1);
      expect(result.first.coinType, official.coinType);
    });
  });

  group('三态分区', () {
    test('进度阈值把币分到新币/即将打满/已迁移', () {
      final stages = kDemoLaunchCoins.map((c) => c.stage).toSet();
      expect(stages, containsAll(LaunchStage.values));
    });

    test('即将打满区间是 [0.80, 1.0)', () {
      expect(kNearlyFullThreshold, 0.80);
      for (final c in kDemoLaunchCoins.where((x) => x.stage == LaunchStage.nearlyFull)) {
        expect(c.progress, greaterThanOrEqualTo(0.80));
        expect(c.progress, lessThan(1.0));
      }
    });

    test('已迁移币的 remainingMist 为 0', () {
      for (final c in kDemoLaunchCoins.where((x) => x.isMigrated)) {
        expect(c.remainingMist, BigInt.zero);
        expect(c.poolId, isNotNull);
      }
    });

    test('三个阶段各自都有演示币，UI 不会空', () {
      for (final s in LaunchStage.values) {
        expect(kDemoLaunchCoins.where((c) => c.stage == s).length, greaterThanOrEqualTo(3));
      }
    });
  });

  group('限额与滑点护栏', () {
    test('常量口径与文档一致', () {
      expect(LaunchpadPolicy.maxGasBudgetMist, 50000000); // 0.05 SUI
      expect(LaunchpadPolicy.maxTradeMist, 50000000000); // 50 SUI
      expect(LaunchpadPolicy.maxSlippageBps, 5000); // 50%
    });

    test('超额滑点在校验里被拒绝', () {
      final v = LaunchpadPolicy.validateSigning(SigningRequest(
        coinType: '0xabc::coin::COIN',
        targets: const [],
        declaredAmountMist: BigInt.from(1000000000),
        declaredMinReceive: BigInt.zero,
        gasBudgetMist: 5000000,
        slippageBps: 9000,
        isBuy: true,
      ));
      expect(v.checks.any((c) => c.$1 == '滑点在允许范围' && !c.$2), isTrue);
    });

    test('超出单笔上限被拒绝', () {
      final v = LaunchpadPolicy.validateSigning(SigningRequest(
        coinType: '0xabc::coin::COIN',
        targets: const [],
        declaredAmountMist: BigInt.from(LaunchpadPolicy.maxTradeMist + 1),
        declaredMinReceive: BigInt.zero,
        gasBudgetMist: 5000000,
        slippageBps: 500,
        isBuy: true,
      ));
      expect(v.checks.any((c) => c.$1 == '单笔金额在限额内' && !c.$2), isTrue);
    });

    test('未干跑（simulatedNetMist == null）必须拒绝盲签', () {
      final v = LaunchpadPolicy.validateSigning(SigningRequest(
        coinType: '0xabc::coin::COIN',
        targets: const [],
        declaredAmountMist: BigInt.from(1000000000),
        declaredMinReceive: BigInt.zero,
        gasBudgetMist: 5000000,
        slippageBps: 500,
        isBuy: true,
      ));
      expect(v.checks.any((c) => c.$1 == '已完成链上干跑' && !c.$2), isTrue);
    });

    test('出现额外隐藏指令（drainer 特征）必须拒绝', () {
      final v = LaunchpadPolicy.validateSigning(SigningRequest(
        coinType: '0xabc::coin::COIN',
        targets: const [],
        declaredAmountMist: BigInt.from(1000000000),
        declaredMinReceive: BigInt.zero,
        gasBudgetMist: 5000000,
        slippageBps: 500,
        isBuy: true,
        simulatedNetMist: BigInt.from(-1000000000),
        simulatedTargets: const [],
        simulatedExtraCommands: const ['0xdrainer::steal::all'],
      ));
      expect(v.checks.any((c) => c.$1 == '无额外隐藏指令' && !c.$2), isTrue);
    });
  });

  group('模型与展示', () {
    test('coinType 全限定字符串是主键', () {
      final ids = kDemoLaunchCoins.map((c) => c.coinType).toList();
      // 两个同名币必须有不同 coinType（演示数据里靠 seed 区分不了，
      // 所以这里断言的是「同名但类型字符串不同」这一事实）。
      final mizu = kDemoLaunchCoins.where((c) => c.symbol == 'MIZU').toList();
      expect(mizu.length, 2);
      expect(mizu[0].coinType, isNot(mizu[1].coinType));
      expect(ids, isNotEmpty);
    });

    test('同名币的描述里明确提示不合并', () {
      final fake = kDemoLaunchCoins
          .where((c) => c.symbol == 'MIZU' && c.description.contains('同名'))
          .toList();
      expect(fake.length, 1);
    });

    test('top10 集中度在 0..1 之间', () {
      for (final c in kDemoLaunchCoins) {
        expect(c.top10Share, inInclusiveRange(0, 1));
      }
    });

    test('搜索命中名称/代号/合约类型，但不改变主键', () {
      final c = kDemoLaunchCoins.first;
      expect(c.matches('MIZU'), isTrue);
      expect(c.matches('mizu'), isTrue);
      expect(c.matches(c.coinType), isTrue);
      expect(c.matches('zzzz-not-exist'), isFalse);
      expect(c.coinType, isNotEmpty);
    });

    test('持仓盈亏计算方向正确', () {
      final p = LaunchPosition(
        tokenAmount: BigInt.from(1000000),
        costMist: BigInt.from(10000000000),
        avgPriceSui: 0.00001,
      );
      expect(p.pnlMist(0.00002), greaterThan(BigInt.zero));
      expect(p.pnlMist(0.000005), lessThan(BigInt.zero));
      expect(p.pnlPercent(0.00002), closeTo(100, 1));
    });
  });
}

LaunchCoin _notAdmitted(LaunchCoin c) => LaunchCoin(
      coinType: c.coinType,
      name: c.name,
      symbol: c.symbol,
      description: c.description,
      creator: c.creator,
      createdAt: c.createdAt,
      progress: c.progress,
      raisedMist: c.raisedMist,
      graduationMist: c.graduationMist,
      priceSui: c.priceSui,
      marketCapSui: c.marketCapSui,
      change24h: c.change24h,
      volume24hMist: c.volume24hMist,
      totalSupply: c.totalSupply,
      curveSellable: c.curveSellable,
      holders: c.holders,
      trades: c.trades,
      dev: c.dev,
      socials: c.socials,
      pairAsset: c.pairAsset,
      creatorFeeBps: c.creatorFeeBps,
      registryAdmitted: false,
      packageId: c.packageId,
    );

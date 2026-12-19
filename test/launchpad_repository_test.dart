/// 数据源隔离 + 导航改造 + 本地化的回归护栏。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_models.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/l10n/strings_launchpad.dart';
import 'package:mizu_wallet/screens/dapp_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/floating_nav.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('演示数据源（core 包未部署）', () {
    test('launchpadRepository 返回 Demo 源，canTrade 为 false', () {
      final repo = launchpadRepository();
      expect(repo, isA<DemoLaunchpadRepository>());
      expect(repo.isLive, isFalse);
      expect(repo.canTrade, isFalse, reason: 'fail-closed：未部署时绝不能发真实交易');
    });

    test('fetchCoins 返回三个分区齐全的币，且全部已准入', () async {
      final coins = await const DemoLaunchpadRepository().fetchCoins();
      expect(coins.length, greaterThanOrEqualTo(12));
      expect(coins.every((c) => c.registryAdmitted), isTrue);
      for (final s in LaunchStage.values) {
        expect(coins.where((c) => c.stage == s).isNotEmpty, isTrue);
      }
    });

    test('fetchCoin 按 coinType 主键精确返回', () async {
      final repo = const DemoLaunchpadRepository();
      final all = await repo.fetchCoins();
      final one = await repo.fetchCoin(all.first.coinType);
      expect(one?.coinType, all.first.coinType);
      expect(await repo.fetchCoin('0xnot::exist::X'), isNull);
    });

    test('两个同名币 coinType 不同，且都在列表里（不去重）', () async {
      final coins = await const DemoLaunchpadRepository().fetchCoins();
      final mizu = coins.where((c) => c.symbol == 'MIZU').toList();
      expect(mizu.length, 2);
      expect(mizu[0].coinType, isNot(mizu[1].coinType));
      expect(mizu.where((c) => c.description.contains('同名')).length, 1);
    });

    test('演示持仓可读', () async {
      final pos = await const DemoLaunchpadRepository().fetchPositions();
      expect(pos, isNotEmpty);
      expect(pos.values.every((p) => !p.isEmpty), isTrue);
    });
  });

  group('链上数据源 fail-closed', () {
    test('未配置时 isLive/canTrade 都为 false，查询返回空', () async {
      final repo = OnChainLaunchpadRepository();
      expect(repo.isLive, isFalse);
      expect(repo.canTrade, isFalse);
      expect(await repo.fetchCoins(), isEmpty);
      expect(await repo.fetchCoin('0xabc::coin::X'), isNull);
    });

    test('eventsQuery 用的是完整事件类型变量，不是省略前缀的后缀匹配', () {
      final q = OnChainLaunchpadRepository.eventsQuery();
      expect(q, contains(r'$eventType'));
      expect(q, contains(r'filter: { type: $eventType }'));
      // 主网实测 `::module::Type` 报 Invalid filter format，只接受完整包前缀，
      // 所以查询里绝不能出现写死的后缀过滤。
      expect(q.contains('"::launchpad::NewCoin"'), isFalse);
    });

    test('registryQuery 按官方 Registry 对象 ID 读取', () {
      expect(OnChainLaunchpadRepository.registryQuery(), contains(r'$objectId'));
      expect(OnChainLaunchpadRepository.registryQuery(), contains('asMoveObject'));
    });

    test('§9.4 血缘多包：升级包地址各拼一个完整事件类型，真币不被误杀', () {
      const original =
          '0xabababababababababababababababababababababababababababababababab';
      const upgraded =
          '0xcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd';
      LaunchpadConfig.instance.configureForTest(
        packageId: original,
        registryId: upgraded,
        lineage: const [original, upgraded],
      );
      final types = OnChainLaunchpadRepository.officialEventTypes();
      expect(types.length, 2, reason: 'original + 升级包各一个完整类型');
      expect(types, contains('$original::launchpad::NewCoin'));
      expect(types, contains('$upgraded::launchpad::NewCoin'));
      for (final t in types) {
        expect(t.startsWith('0x'), isTrue, reason: '必须是完整包前缀，不能是 ::module::Type');
      }
    });

    test('§9.4 未配置时 officialEventTypes 为空（fail-closed 不发查询）', () {
      LaunchpadConfig.instance.configureForTest();
      expect(OnChainLaunchpadRepository.officialEventTypes(), isEmpty);
    });
  });

  group('导航改造', () {
    test('第三个底栏入口是打狗平台，不再是区块浏览器', () {
      expect(FloatingNav.items.length, 5);
      expect(FloatingNav.items[2].labelKey, 'nav.launchpad');
      expect(FloatingNav.items[2].icon, Icons.rocket_launch_outlined);
      expect(FloatingNav.items.map((i) => i.labelKey), isNot(contains('nav.explorer')));
    });

    test('nav.launchpad 中英双语都可解析', () {
      final zh = AppLocalizations(const Locale('zh'));
      final en = AppLocalizations(const Locale('en'));
      expect(zh.t('nav.launchpad'), '打狗');
      expect(en.t('nav.launchpad'), 'Launch');
    });

    test('打狗平台文案表已挂进 t() 兜底链路', () {
      final zh = AppLocalizations(const Locale('zh'));
      for (final key in const [
        'launch.tab.fresh',
        'launch.tab.nearly',
        'launch.tab.migrated',
        'launch.create.title',
        'launch.detail.securityChecks',
        'dapp.selfExplorer.badge',
      ]) {
        final v = zh.t(key);
        expect(v, isNot(key), reason: '$key 未解析到中文文案');
      }
    });

    test('发射台全表 key 都有中英双语（新增文案不会漏翻）', () {
      final zh = AppLocalizations(const Locale('zh'));
      final en = AppLocalizations(const Locale('en'));
      for (final key in kLaunchpadStrings.keys) {
        expect(zh.t(key), isNot(key), reason: '$key 缺中文');
        expect(en.t(key), isNot(key), reason: '$key 缺英文');
      }
    });

    test('本轮新增的「真实化」文案 key 全部存在', () {
      final zh = AppLocalizations(const Locale('zh'));
      for (final key in const [
        'launch.detail.quickCustomize',
        'launch.detail.quickTitle',
        'launch.detail.quickHintCustomize',
        'launch.detail.quickAddHint',
        'launch.detail.quickInvalid',
        'launch.detail.quickReset',
        'launch.detail.slippageTitle',
        'launch.detail.slippageHint',
        'launch.detail.invalidAmount',
        'launch.detail.quoteFailed',
        'launch.detail.simulate',
        'launch.detail.txNotBroadcast',
        'launch.detail.check.skipped',
        'launch.source.offline',
        'launch.config.entry',
        'launch.config.title',
      ]) {
        expect(zh.t(key), isNot(key), reason: '$key 未定义');
      }
    });

    test('自建区块浏览器文案明确「非第三方 DApp」与「钱包原生」', () {
      final zh = AppLocalizations(const Locale('zh'));
      expect(zh.t('dapp.selfExplorer.sub'), contains('不是第三方 DApp'));
      expect(zh.t('dapp.selfExplorer.badge'), 'Mizu 自建');
      expect(zh.t('dapp.selfExplorer.section'), '钱包原生工具');
    });
  });

  group('应用页自建浏览器入口', () {
    testWidgets('应用页顶部渲染自建区块浏览器卡片与说明', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(body: DappScreen(controller: WalletController())),
      ));
      await tester.pump();

      expect(find.text('钱包原生工具', skipOffstage: false), findsOneWidget);
      expect(find.text('Mizu 自建', skipOffstage: false), findsWidgets);
      expect(find.textContaining('不是第三方 DApp', skipOffstage: false), findsWidgets);
    });
  });

  group('演示数据完整性（UI 不会空白）', () {
    test('每个币都有 K 线点、持有者、成交、dev、社交信息', () {
      for (final c in kDemoLaunchCoins) {
        expect(c.pricePoints.length, greaterThanOrEqualTo(2), reason: '${c.symbol} 缺 K 线');
        expect(c.holders, isNotEmpty, reason: '${c.symbol} 缺持有者');
        expect(c.trades, isNotEmpty, reason: '${c.symbol} 缺成交');
        expect(c.dev.address, isNotEmpty);
        expect(c.coinType, isNotEmpty);
      }
    });

    test('已迁移币都带池子 ID 与迁移交易', () {
      for (final c in kDemoLaunchCoins.where((x) => x.isMigrated)) {
        expect(c.poolId, isNotNull);
        expect(c.migrationDigest, isNotNull);
        expect(c.migratedAt, isNotNull);
      }
    });
  });
}

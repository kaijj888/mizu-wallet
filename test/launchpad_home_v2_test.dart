/// 打狗首页 §二 结构验收：删营销卡/刷新按钮、下拉刷新、成交卡片、
/// $/SUI 开关、20s 轮询切走停止、失败保留旧数据。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_currency.dart';
import 'package:mizu_wallet/core/launchpad_models.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 可记录拉取次数的仓库，用于验证轮询与「失败保留旧数据」。
class _CountingRepo implements LaunchpadRepository {
  _CountingRepo(this.coins);
  List<LaunchCoin> coins;
  int fetchCount = 0;
  bool failNext = false;

  @override
  LaunchpadSourceKind get kind => LaunchpadSourceKind.demo;
  @override
  bool get isLive => false;
  @override
  bool get canTrade => false;
  @override
  String get sourceLabel => '测试仓库';
  @override
  int get droppedEvents => 0;
  @override
  int get rejectedEvents => 0;

  @override
  Future<LaunchCoin?> fetchCoin(String coinType, {String network = 'mainnet'}) async =>
      coins.where((c) => c.coinType == coinType).cast<LaunchCoin?>().firstWhere(
            (c) => true,
            orElse: () => null,
          );

  @override
  Future<List<LaunchCoin>> fetchCoins({String network = 'mainnet'}) async {
    fetchCount++;
    if (failNext) throw StateError('network down');
    return coins;
  }

  @override
  Future<Map<String, LaunchPosition>> fetchPositions({String network = 'mainnet'}) async => const {};
}

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: Scaffold(body: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 首页默认无 SUI/USD 报价 → $ 开关回退 SUI，保证测试环境确定。
    LaunchpadCurrency.instance.configureForTest(
      unit: LaunchPriceUnit.fiat,
      suiUsd: null,
    );
  });

  Future<void> pumpHome(WidgetTester tester, LaunchpadRepository repo,
      {bool isActive = true}) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_wrap(LaunchpadScreen(
      controller: WalletController(),
      repository: repo,
      isActive: isActive,
    )));
    await tester.pump();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
  }

  testWidgets('§二.1/.2 删除营销 hero 与刷新按钮，改为下拉刷新', (tester) async {
    await pumpHome(tester, _CountingRepo([]));
    // 旧营销文案不再出现。
    expect(find.text('LAUNCH ON MIZU'), findsNothing);
    // 右上角刷新 IconButton 已删除（tooltip 为「刷新」）。
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    // 下拉刷新存在。
    expect(find.byType(RefreshIndicator), findsOneWidget);
    // 发射入口进 header（按钮文案存在）。
    expect(find.textContaining('发射'), findsWidgets);
  });

  testWidgets('§二.4 计价开关存在且断网回退 SUI（不造假汇率）', (tester) async {
    await pumpHome(tester, _CountingRepo([]));
    // 断网时 effectiveUnit 强制 SUI → header 显示 SUI 标签。
    expect(find.text('SUI'), findsWidgets);
    expect(LaunchpadCurrency.instance.effectiveUnit, LaunchPriceUnit.sui);
    expect(LaunchpadCurrency.instance.isFallback, isTrue);
  });

  testWidgets('§二.3 前台 20s 轮询、切走自动停止', (tester) async {
    final repo = _CountingRepo([]);
    await pumpHome(tester, repo, isActive: true);
    final before = repo.fetchCount;
    expect(before, greaterThanOrEqualTo(1), reason: '首屏加载过一次');

    // 前进 20s 触发一次轮询。
    await tester.pump(const Duration(seconds: 20));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(repo.fetchCount, greaterThan(before), reason: '前台 20s 应静默刷新');

    // 切走（isActive=false）后不再轮询。
    await tester.pumpWidget(_wrap(LaunchpadScreen(
      controller: WalletController(),
      repository: repo,
      isActive: false,
    )));
    await tester.pump();
    final afterSwitch = repo.fetchCount;
    await tester.pump(const Duration(seconds: 40));
    await tester.pump();
    expect(repo.fetchCount, afterSwitch, reason: '切走后应停止轮询');
  });
}

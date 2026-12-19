/// 滑点「手动 → 自动」切换后，上方数值必须真的按自动值变化。
///
/// 用户 2026-11-07 原话：「那个兑换页面的滑点，我在手动那边设置，切换自动，
/// 那上面的那些值怎么没有按自动的来变化？可能也涉及到打狗页面」。
///
/// 复现出的三个真实缺陷：
/// 1. 自动值只在**报价回包**时写一次，切模式不重算 → 摘要行停在旧值；
/// 2. 聚合器 `deviation_ratio` 常为 null → 回落 0.5%，恰好等于手动默认，
///    看起来像"没切换"；
/// 3. 打狗页把 `autoPercent` 传成 null → 自动档恒定等于硬编码 30%，
///    而且 `_applySlippage` 会清空报价，上面几行直接变空。
///
/// 这个文件锁死修复后的行为：自动值由「偏离 / 价格影响 / 流动性占比」推导，
/// 切换当场生效，切回手动时用户原来的值原样恢复。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/slippage.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/widgets/slippage_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('自动建议值：由真实报价输入推导，不是写死的 0.5', () {
    test('没有任何依据时落在地板值', () {
      expect(SlippageConfig.suggestAutoPercent(), 0.5);
      expect(
        SlippageConfig.suggestAutoPercent(floor: 3, autoCeilingPercent: 50),
        3.0,
        reason: '打狗页地板是 3%',
      );
    });

    test('聚合器偏离优先，直接影响 = 偏离 × 1.5', () {
      expect(SlippageConfig.suggestAutoPercent(deviationPercent: 1.2), 1.2);
      expect(
        SlippageConfig.suggestAutoPercent(impactPercent: 2.0),
        3.0,
        reason: '价格影响 2% → 需要 3% 容差（成交价还会沿曲线继续走）',
      );
    });

    test('流动性占比走平方根压缩，避免大单直接顶到上限', () {
      final v = SlippageConfig.suggestAutoPercent(liquiditySharePercent: 4);
      expect(v, closeTo(4.0, 0.001));
    });

    test('多项取最大，异常值被收敛到 [floor, ceiling]', () {
      final v = SlippageConfig.suggestAutoPercent(
        deviationPercent: 0.6,
        impactPercent: 3,
        liquiditySharePercent: 25,
      );
      expect(v, closeTo(10.0, 0.001), reason: 'sqrt(25)*2 = 10，比 4.5 大');
      expect(
        SlippageConfig.suggestAutoPercent(impactPercent: 999),
        20.0,
        reason: '兑换页自动上限 20%',
      );
      expect(
        SlippageConfig.suggestAutoPercent(
            impactPercent: 999, floor: 3, autoCeilingPercent: 50),
        50.0,
      );
    });

    test('NaN / 负数 / 无穷大不参与计算', () {
      expect(SlippageConfig.suggestAutoPercent(deviationPercent: double.nan), 0.5);
      expect(SlippageConfig.suggestAutoPercent(impactPercent: -3), 0.5);
      expect(
          SlippageConfig.suggestAutoPercent(deviationPercent: double.infinity), 0.5);
    });
  });

  group('config 层面：手动值不被自动覆盖', () {
    const manual30 = SlippageConfig(
      scope: SlippageScope.launchpad,
      mode: SlippageMode.manual,
      fixedPercent: 30,
    );

    test('同一份配置切到自动，生效值立刻变成自动值', () {
      expect(manual30.appliedPercent(1.4), 30.0);
      final auto = manual30.copyWith(mode: SlippageMode.auto);
      expect(auto.appliedPercent(1.4), 1.4);
    });

    test('切回手动恢复用户原来的 30%，不会被自动值污染', () {
      final auto = manual30.copyWith(mode: SlippageMode.auto);
      expect(auto.fixed, 30.0, reason: 'fixedPercent 原样保留');
      expect(auto.copyWith(mode: SlippageMode.manual).appliedPercent(1.4), 30.0);
    });

    test('自动值同样受保护上限约束（cap 真正参与）', () {
      const tight = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.auto,
        capPercent: 8,
      );
      expect(tight.appliedPercent(35), 8.0);
    });
  });

  group('组件：切自动后摘要行数字真的变了', () {
    Widget host(SlippageConfig initial, {required double autoPercent}) {
      var config = initial;
      return MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: SlippageSettings(
                config: config,
                autoPercent: autoPercent,
                onChanged: (next) => setState(() => config = next),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('手动 30% → 切自动 1.4% → 切回手动仍 30%', (tester) async {
      const initial = SlippageConfig(
        scope: SlippageScope.launchpad,
        mode: SlippageMode.manual,
        fixedPercent: 30,
      );
      await tester.pumpWidget(host(initial, autoPercent: 1.4));
      await tester.pumpAndSettle();

      // 收起态摘要行。
      expect(find.text('30%'), findsOneWidget);
      expect(find.text('1.4%'), findsNothing);

      // 展开 → 点「自动」卡。
      await tester.tap(find.text('30%'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自动'));
      await tester.pumpAndSettle();

      // 摘要行 + 展开区的自动值都必须变成 1.4%。
      expect(find.text('1.4%'), findsWidgets, reason: '切自动后上面的值要跟着变');
      expect(find.text('30%'), findsNothing, reason: '不能还停在手动的 30%');

      // 切回手动，用户原来的值原样恢复。
      await tester.tap(find.text('手动'));
      await tester.pumpAndSettle();
      expect(find.text('30%'), findsWidgets);
    });

    testWidgets('自动档写明了值从哪来（不是黑箱）', (tester) async {
      const initial = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.auto,
      );
      await tester.pumpWidget(host(initial, autoPercent: 2.5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2.5%'));
      await tester.pumpAndSettle();

      expect(find.textContaining('价格影响'), findsOneWidget);
      // 两处「已保留」：滑点（手动 50.8% 没丢）与优先费（手动 2 SUI 没丢）。
      // 2026-11-08 用户问的就是优先费这一句 —— 切自动后它必须归 0。
      expect(find.textContaining('已保留'), findsNWidgets(2),
          reason: '告诉用户手动值没丢，切回来还在（滑点 + 优先费各一行）');
      expect(find.textContaining('优先费 0 SUI'), findsOneWidget,
          reason: '自动档不收 Tip，必须明写 0 SUI 及原因');
    });

    testWidgets('英文界面不出现中文模式名', (tester) async {
      const initial = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.auto,
      );
      var config = initial;
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SlippageSettings(
              config: config,
              autoPercent: 1.0,
              onChanged: (next) => setState(() => config = next),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('Auto'), findsOneWidget);
      expect(find.textContaining('自动'), findsNothing);
    });
  });
}

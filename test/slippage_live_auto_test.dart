/// 滑点「手动改参数 → 切自动」必须当场刷新 —— 第二次返工的护栏。
///
/// ## 为什么会有这个文件
///
/// 2026-11-07 用户两次提出同一件事：
/// 「手动那边改参数，切换到自动，那个参数没有变，没有刷新」（第二次是骂着说的）。
///
/// 第一次的修法是在三条路径（切模式 / 报价回包 / 金额变化）上补赋值，
/// 但那仍然是**缓存字段**：只要有一条路径漏写，界面就停在旧值，
/// 而用户不会去分辨是缓存没刷新还是功能没做 —— 他只看数字有没有动。
///
/// 第二次改成 **getter**：`_autoSlippage` 每次读取都按当前报价重新推导，
/// 不存在"谁忘了赋值"这条路径。
///
/// 本文件用两种方式钉死这个结论：
/// 1. **结构断言**：两个页面的 `_autoSlippage` 必须是 getter，源码里不允许
///    出现对它赋值（谁改回字段，测试立刻红）；
/// 2. **行为断言**：组件在 `autoPercent` 变化时数字必须跟着变；
///    手动切自动时必须给出 from→to 的可见对比。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/slippage.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/widgets/slippage_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('结构：自动值不允许再变回缓存字段', () {
    /// 去掉注释行，避免文档里的 `_autoSlippage = xxx` 造成误判。
    List<String> codeLines(String path) => File(path)
        .readAsLinesSync()
        .where((l) {
          final t = l.trimLeft();
          return !t.startsWith('//');
        })
        .toList();

    void assertIsGetter(String path, String reason) {
      final lines = codeLines(path);
      final getterDecl = RegExp(r'double\s+get\s+_autoSlippage\s*=>');
      expect(lines.any(getterDecl.hasMatch), isTrue,
          reason: '$path 的 _autoSlippage 必须声明成 getter：$reason');

      // `=(?!=|>)` 同时排除 `=>`（声明）与 `==`（比较）。
      final assign = RegExp(r'_autoSlippage\s*=(?!=|>)');
      final offenders = lines.where(assign.hasMatch).toList();
      expect(offenders, isEmpty,
          reason: '$path 里出现了对 _autoSlippage 的赋值，'
              '这会把"实时推导"退回成"缓存字段"：\n${offenders.join('\n')}');
    }

    test('兑换页：自动值来自当前报价，不是缓存', () {
      assertIsGetter(
        'lib/screens/swap_screen.dart',
        '用户两次反馈切自动后数字不动，缓存字段已被证明会漏刷新',
      );
    });

    test('打狗页：同上', () {
      assertIsGetter(
        'lib/screens/launch_detail_screen.dart',
        '打狗页第一次是把 autoPercent 传 null（恒 30%），不能再退回硬编码',
      );
    });

    test('自动值确实随报价输入变化（推导函数本身无状态）', () {
      // 同一份配置、不同报价 → 必须得到不同结果。
      // 如果哪天有人把推导结果写回实例字段，这条会先红。
      const cfg = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.auto,
      );
      final small = SlippageConfig.suggestAutoPercent(impactPercent: 0.1);
      final big = SlippageConfig.suggestAutoPercent(impactPercent: 4.0);
      expect(cfg.appliedPercent(small), 0.5);
      expect(cfg.appliedPercent(big), 6.0);
      expect(cfg.appliedPercent(small), 0.5,
          reason: '读自动值不能改变任何状态：算过一次大单后，小单仍是小单的值');
    });
  });

  group('行为：数值随 autoPercent 刷新，切换有可见对比', () {
    Widget host({
      required SlippageConfig initial,
      required double autoPercent,
      void Function(SlippageConfig)? onEmit,
    }) {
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
                onChanged: (next) {
                  onEmit?.call(next);
                  setState(() => config = next);
                },
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('手动 50.8% → 切自动 0.7%：摘要行变、并写明 from→to', (tester) async {
      const initial = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.manual,
        fixedPercent: 50.8,
      );
      await tester.pumpWidget(host(initial: initial, autoPercent: 0.7));
      await tester.pumpAndSettle();

      expect(find.text('50.8%'), findsOneWidget);

      await tester.tap(find.text('50.8%'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自动'));
      await tester.pumpAndSettle();

      // 摘要行 + 大字都必须是 0.7%，不能还挂着手动的 50.8%。
      expect(find.text('0.7%'), findsWidgets,
          reason: '切自动后上方数值必须按自动值刷新');
      expect(find.text('50.8%'), findsNothing,
          reason: '不能还停在手动档的 50.8%');

      // 用户能直接看到「从多少变成多少」，而不是一个不知真假的数字。
      expect(find.textContaining('手动 50.8% → 自动 0.7%'), findsOneWidget,
          reason: '切换动作必须留下可见证据');
    });

    testWidgets('报价刷新时自动值跟着动（同一页面不重建也能更新）', (tester) async {
      const initial = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.auto,
      );
      var auto = 0.7;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  SlippageSettings(
                    config: initial,
                    autoPercent: auto,
                    onChanged: (_) {},
                  ),
                  TextButton(
                    onPressed: () => setState(() => auto = 3.4),
                    child: const Text('requote'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0.7%'), findsWidgets);

      await tester.tap(find.text('requote'));
      await tester.pumpAndSettle();

      expect(find.text('3.4%'), findsWidgets,
          reason: '新报价回包后自动值必须立刻反映，不用重进页面');
      expect(find.text('0.7%'), findsNothing);
    });

    testWidgets('切回手动恢复用户原值，且不再显示切换对比', (tester) async {
      const initial = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.manual,
        fixedPercent: 50.8,
      );
      await tester.pumpWidget(host(initial: initial, autoPercent: 0.7));
      await tester.pumpAndSettle();
      await tester.tap(find.text('50.8%'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('自动'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动'));
      await tester.pumpAndSettle();

      expect(find.text('50.8%'), findsWidgets, reason: '手动值原样恢复');
      expect(find.textContaining('→ 自动'), findsNothing,
          reason: '已经切回手动，不该再挂 auto 的对比行');
    });

    testWidgets('英文界面同样给出 from→to，且不出现中文', (tester) async {
      const initial = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.manual,
        fixedPercent: 50.8,
      );
      var config = initial;
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: SlippageSettings(
                config: config,
                autoPercent: 0.7,
                onChanged: (next) => setState(() => config = next),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('50.8%'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Auto'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Manual 50.8% → auto 0.7%'), findsOneWidget);
      expect(find.textContaining('手动'), findsNothing);
    });
  });
}

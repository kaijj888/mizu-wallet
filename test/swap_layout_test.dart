/// 兑换页布局重构验收（需求 §七.2 点名的 swap_layout_test）。
///
/// 本轮（2026-11-06 第三轮返工）锁住用户逐条点名的 7 件事：
/// 1. 折叠箭头**贴最右**，与下方汇率行「更多」右边缘像素级对齐；
/// 2. 收起态最右显示**优先费**（不是网络费）；100% 时补**破盾**图标；
/// 3. 滑条上限 **100%**（此前的 50% 是擅自收紧）；
/// 4. 滑点 / 优先费数字**只留输入框**，标题行右上角不再重复一个小数值；
/// 5. 优先费也能直接输入（0–2 SUI）；
/// 6. 手动档内同时两个滑条，不加第三个 tab；自动档没有滑条；
/// 7. 兑换页与打狗页同一套组件，只差默认值（0.5% / 30%）。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/slippage.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/common.dart';
import 'package:mizu_wallet/widgets/slippage_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget wrap(Widget child) => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      );

  Widget swapApp() => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData.dark(useMaterial3: true),
        home: SwapScreen(controller: WalletController()),
      );

  /// 带状态的最小宿主，配置随 onChanged 回写。
  Widget host({
    required SlippageConfig initial,
    double? autoPercent,
    String? feeFiatText,
    String? networkFeeText,
    ValueChanged<SlippageConfig>? onConfig,
  }) {
    var config = initial;
    return wrap(StatefulBuilder(
      builder: (context, setState) => SlippageSettings(
        config: config,
        autoPercent: autoPercent,
        feeFiatText: feeFiatText,
        networkFeeText: networkFeeText,
        flat: true,
        onChanged: (c) {
          setState(() => config = c);
          onConfig?.call(c);
        },
      ),
    ));
  }

  Future<void> expand(WidgetTester tester) async {
    await tester.tap(find.byType(InkWell).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
  }

  group('兑换页 §一 结构', () {
    testWidgets('预计到账默认折叠：显示「更多」且明细未展开', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(swapApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('更多'), findsWidgets);
      // 折叠态不显示滑条（只在展开的手动档里）。
      expect(find.byType(Slider), findsNothing);
      expect(find.textContaining('动态滑点'), findsNothing);
    });

    testWidgets('点「更多」展开预计到账明细（最少得到等）', (tester) async {
      tester.view.physicalSize = const Size(1080, 3000);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(swapApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('收起'), findsNothing);
      await tester.tap(find.text('更多').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('收起'), findsWidgets);
      expect(find.textContaining('预计到账'), findsWidgets);
    });

    testWidgets('兑换页滑点摘要的箭头与下方「更多」箭头右边缘对齐', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(swapApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final chevrons = find.byIcon(Icons.expand_more_rounded);
      expect(chevrons, findsNWidgets(2),
          reason: '一枚是滑点摘要，一枚是汇率「更多」');
      final a = tester.getTopRight(chevrons.at(0));
      final b = tester.getTopRight(chevrons.at(1));
      expect((a.dx - b.dx).abs(), lessThanOrEqualTo(0.5),
          reason: '用户："折叠收起没有跑到最右边，没有和下面那个对齐"');
    });
  });

  group('OKX 式摘要行（优先费置右 + 破盾 + 输入框唯一数值）', () {
    testWidgets('flat 摘要行：无卡片、蓝色角标、自绘图标、优先费在最右', (tester) async {
      await tester.pumpWidget(host(
        initial: const SlippageConfig(scope: SlippageScope.swap),
        autoPercent: 0.5,
        networkFeeText: '0.0037 SUI',
      ));
      await tester.pump();

      expect(find.text('手动'), findsWidgets);
      expect(find.text('0.5%'), findsWidgets);
      // 收起态最右是优先费（tip=0 → `0 SUI`），不是网络费。
      expect(find.text('0 SUI'), findsWidgets,
          reason: '用户：收起后最右边是优先费');
      expect(find.text('0.0037 SUI'), findsNothing,
          reason: '网络费只在展开态显示，不占收起摘要行');
      expect(find.byType(GlassCard), findsNothing,
          reason: 'flat 模式不应有卡片容器，否则与下方汇率行对不齐');
      expect(find.byType(CustomPaint), findsWidgets, reason: '图标由 CustomPaint 自绘');

      final chevron = tester.widget<Icon>(find.byIcon(Icons.expand_more_rounded));
      expect(chevron.color, Tone.dark.accent, reason: '展开角标应为品牌蓝');
      expect(chevron.size, 18, reason: '与汇率行「更多」箭头同尺寸才可能对齐');

      // 优先费文本必须在滑点文本右侧（用户："优先费最右边"）。
      final slippageX = tester.getCenter(find.text('0.5%')).dx;
      final tipX = tester.getCenter(find.text('0 SUI')).dx;
      expect(tipX, greaterThan(slippageX));
    });

    testWidgets('tip>0 时摘要显示法币估值（OKX 式），tip=0 显示 0 SUI', (tester) async {
      await tester.pumpWidget(host(
        initial: const SlippageConfig(
            scope: SlippageScope.swap, priorityFeeSui: 0.01),
        feeFiatText: '<\$0.01',
      ));
      await tester.pump();
      expect(find.text('<\$0.01'), findsWidgets);
    });

    testWidgets('100% 时收起摘要出现破盾警示', (tester) async {
      await tester.pumpWidget(host(
        initial: const SlippageConfig(
          scope: SlippageScope.swap,
          mode: SlippageMode.manual,
          fixedPercent: 100,
        ),
      ));
      await tester.pump();

      expect(find.text('100%'), findsWidgets);
      // 破盾 = 摘要行多一枚自绘 shieldBroken + 展开态警示标题。
      expect(find.byType(CustomPaint), findsAtLeastNWidgets(3),
          reason: '滑点图标 + 优先费图标 + 破盾图标');
      await expand(tester);
      expect(find.textContaining('没有滑点保护'), findsWidgets);
    });

    testWidgets('自动模式展开：无滑条 / 无输入框，两卡互斥高亮', (tester) async {
      await tester.pumpWidget(host(
        initial: const SlippageConfig(
            scope: SlippageScope.swap, mode: SlippageMode.auto),
        autoPercent: 0.5,
      ));
      await tester.pump();
      await expand(tester);

      expect(find.byType(Slider), findsNothing,
          reason: '自动档不暴露任何可调滑条');
      expect(find.byType(TextField), findsNothing);
      expect(find.text('自动'), findsWidgets);
      expect(find.text('手动'), findsWidgets);
      expect(find.text('固定'), findsNothing);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget,
          reason: '自动/手动互斥，同一时刻只有一张卡高亮');
      expect(find.textContaining('min_amount_out'), findsWidgets);
    });
  });

  group('手动档：双滑条 + 双输入框 + 上限 100%', () {
    testWidgets('滑点/优先费各一个滑条，上限分别 100% / 2 SUI', (tester) async {
      await tester.pumpWidget(host(
        initial: const SlippageConfig(
          scope: SlippageScope.swap,
          mode: SlippageMode.manual,
          fixedPercent: 30,
        ),
      ));
      await tester.pump();
      await expand(tester);

      final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
      expect(sliders.length, 2,
          reason: '手动档内同时放滑点 + 优先费两个滑条，不加第三个 tab');
      expect(sliders[0].min, 0.1);
      expect(sliders[0].max, 100.0,
          reason: '用户："最高是 100" —— 此前擅自收到 50');
      expect(sliders[1].min, 0.0, reason: '优先费默认按最小 0');
      expect(sliders[1].max, 2.0, reason: '用户拍板：优先费最大 2 SUI');
    });

    testWidgets('数字只在输入框里：标题行没有重复的右上角小数值', (tester) async {
      await tester.pumpWidget(host(
        initial: const SlippageConfig(
          scope: SlippageScope.swap,
          mode: SlippageMode.manual,
          fixedPercent: 30,
          priorityFeeSui: 0.05,
        ),
      ));
      await tester.pump();
      await expand(tester);

      // 两个输入框：滑点 + 优先费（用户："优先费也可以改的"）。
      expect(find.byType(TextField), findsNWidgets(2));
      // 旧实现会在**标题行右上角**再挂一个 `30%` / `0.05 SUI` 的 Text，
      // 于是同一数值出现两次。现在只允许摘要行那一次（输入框文本不是 Text）。
      expect(find.text('30%'), findsOneWidget,
          reason: '数值只留输入框，标题行不再重复');
      expect(find.text('0.05 SUI'), findsOneWidget,
          reason: '优先费数值只留输入框');
      // 输入框本身仍在（30 和 0.05 作为输入内容存在）。
      expect(find.text('30'), findsWidgets);
      expect(find.text('0.05'), findsWidgets);
    });

    testWidgets('输入框可改优先费，0–2 SUI 自动收敛', (tester) async {
      SlippageConfig? latest;
      await tester.pumpWidget(host(
        initial: const SlippageConfig(
          scope: SlippageScope.swap,
          mode: SlippageMode.manual,
          fixedPercent: 0.5,
        ),
        onConfig: (c) => latest = c,
      ));
      await tester.pump();
      await expand(tester);

      await tester.enterText(find.byType(TextField).at(1), '1.5');
      await tester.pump();
      expect(latest?.tipSui, 1.5);

      await tester.enterText(find.byType(TextField).at(1), '9');
      await tester.pump();
      expect(latest?.tipSui, 2.0, reason: '越界收敛到 2 SUI');
    });

    testWidgets('滑点输入框写满 100% 不被 cap 压回（滑条与链上一致）', (tester) async {
      SlippageConfig? latest;
      await tester.pumpWidget(host(
        initial: const SlippageConfig(
          scope: SlippageScope.swap,
          mode: SlippageMode.manual,
          fixedPercent: 0.5,
        ),
        onConfig: (c) => latest = c,
      ));
      await tester.pump();
      await expand(tester);

      await tester.enterText(find.byType(TextField).first, '100');
      await tester.pump();
      expect(latest?.fixed, 100.0, reason: '用户要 100 就是 100，不再被 cap 偷偷收紧');
      expect(latest?.appliedPercent(null), 100.0);
      expect(SlippageConfig.isUnprotected(latest!.appliedPercent(null)), isTrue);
    });

    test('滑条拖动不触发整树 setState（用户："滑条不跟手，有延迟，慢"）', () {
      final s = File('lib/widgets/slippage_settings.dart').readAsStringSync();
      String body(String from, String to) =>
          s.substring(s.indexOf(from), s.indexOf(to));
      for (final pair in [
        ['void _onFixedChanged', 'void _onFixedEnd'],
        ['void _onTipChanged', 'void _onTipEnd'],
      ]) {
        final fn = body(pair[0], pair[1]);
        expect(fn.contains('setState'), isFalse,
            reason: '${pair[0]} 在拖动帧里 setState 会重建 GlassCard/模式卡，导致掉帧');
        expect(fn.contains('_fixedVN.value') || fn.contains('_tipVN.value'), isTrue,
            reason: '拖动必须写 ValueNotifier，由 Slider 局部重建');
      }
      expect(s.contains('ValueListenableBuilder<double>'), isTrue,
          reason: 'Slider 必须包在 ValueListenableBuilder 里才谈得上跟手');
    });

    testWidgets('320dp 窄屏 + 1.3x 字号：收起与展开（破盾态）都不溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      tester.view.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(host(
        initial: const SlippageConfig(
          scope: SlippageScope.swap,
          mode: SlippageMode.manual,
          fixedPercent: 100,
          priorityFeeSui: 2,
        ),
        feeFiatText: '<\$0.01',
      ));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '收起态：优先费 + 破盾 + 箭头');

      await expand(tester);
      expect(tester.takeException(), isNull, reason: '展开态：双滑条 + 双输入框 + 警示块');
    });
  });

  group('链上保护不是装饰（逻辑层）', () {
    test('100% 容差允许，但被标记为无保护', () {
      expect(SlippageConfig.isValid(100), isTrue);
      expect(SlippageConfig.maxPercent, 100.0);
      expect(SlippageConfig.isUnprotected(100), isTrue);
    });

    test('0.5% 的最少到手量是 99.5%，不是旧实现的 0.5%', () {
      expect(SlippageConfig.minAmountOut(BigInt.from(10000), 0.5),
          BigInt.from(9950));
    });

    test('100% 的最少到手量是 0（破盾揭示的风险）', () {
      expect(SlippageConfig.minAmountOut(BigInt.from(10000), 100), BigInt.zero);
    });

    test('兑换页配置：tip 默认 0，随 copyWith 传入交易', () {
      const c = SlippageConfig(scope: SlippageScope.swap);
      expect(c.tipSui, 0.0);
      expect(c.copyWith(priorityFeeSui: 0.8).tipSui, 0.8);
    });
  });

  // ── 2026-11-06 第四轮：模式卡内容居中（用户："文字跟符号应该对齐，
  //    整体偏左了；同打狗页面"）。两张卡共用同一组件，改这里两页同时生效。
  group('自动 / 手动两卡：内容水平居中且互相一致', () {
    /// 取某个元素最近的 Pressable 祖先里的 AnimatedContainer —— 也就是卡片本身。
    /// 注意折叠摘要行里也有「自动 / 手动」字样，所以标题一律用 `.last`。
    Rect cardOf(WidgetTester tester, Finder anchor) {
      final pressable = find
          .ancestor(of: anchor, matching: find.byType(Pressable))
          .first;
      final el = find
          .descendant(of: pressable, matching: find.byType(AnimatedContainer))
          .first
          .evaluate()
          .first;
      final rb = el.renderObject as RenderBox;
      return rb.localToGlobal(Offset.zero) & rb.size;
    }

    Rect rect(WidgetTester tester, Finder f) {
      final rb = f.evaluate().first.renderObject as RenderBox;
      return rb.localToGlobal(Offset.zero) & rb.size;
    }

    testWidgets('图标+标题的组中心 = 卡片中心，副标题也居中', (tester) async {
      await tester.pumpWidget(host(
        initial: const SlippageConfig(
            scope: SlippageScope.swap, mode: SlippageMode.auto),
        autoPercent: 0.5,
      ));
      await tester.pump();
      await expand(tester);

      final autoCard = cardOf(tester, find.text('跟随报价 · 无需设定'));
      final autoTitle = rect(tester, find.text('自动').last);
      final autoSub = rect(tester, find.text('跟随报价 · 无需设定').last);

      // 旧版左对齐时标题中心会偏左 40dp 以上；居中后误差不超过 14dp
      //（图标 15 + 间距 5 让「文字」本身比整组偏右 10dp，这是正常量）。
      expect((autoTitle.center.dx - autoCard.center.dx).abs(), lessThan(14),
          reason: '自动卡标题没居中（旧版整体偏左）');
      expect((autoSub.center.dx - autoCard.center.dx).abs(), lessThan(2),
          reason: '自动卡副标题没居中，和标题不在一条中轴上');

      // 两张卡的元素中心必须落在各自卡片的中轴上，不能一张居中一张偏左。
      final manualCard = cardOf(tester, find.text('滑点 + 优先费双滑条'));
      final manualTitle = rect(tester, find.text('手动').last);
      expect((manualTitle.center.dx - manualCard.center.dx).abs(), lessThan(14),
          reason: '手动卡标题没居中');

      // 图标与文字同一行：垂直中心差不超过 2dp（"文字跟符号对齐"）。
      final iconRect = rect(tester, find.byIcon(Icons.tune_rounded));
      expect((iconRect.center.dy - manualTitle.center.dy).abs(), lessThan(2.0),
          reason: '图标和标题不在同一水平线上');
    });

    testWidgets('手动档选中：勾选图标不把标题挤离中心', (tester) async {
      await tester.pumpWidget(host(
        initial: const SlippageConfig(
            scope: SlippageScope.swap, mode: SlippageMode.manual),
        autoPercent: 0.5,
      ));
      await tester.pump();
      await expand(tester);

      final card = cardOf(tester, find.text('滑点 + 优先费双滑条'));
      final title = rect(tester, find.text('手动').last);
      final check = rect(tester, find.byIcon(Icons.check_circle_rounded));

      // 勾选图标浮在右上角（Positioned），不参与 Row 宽度分配。
      expect((title.center.dx - card.center.dx).abs(), lessThan(14),
          reason: '选中卡的标题被勾选图标挤离中心');
      expect(check.right, lessThanOrEqualTo(card.right));
      expect(check.top, greaterThanOrEqualTo(card.top - 1));
    });
  });
}

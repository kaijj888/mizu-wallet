/// 币详情页「交易活动」计价开关（v4.8.2，用户 2026-11-06 要求）。
///
/// 用户原话：「交易活动那里的那个计价开关，改成那种在一个框里的，
/// 像 okx 一样，一个 $ 一个是 sui 的那种」。
///
/// 旧实现是两个各自带边框的胶囊（`全局计价` / `SUI`）并排，看着像两个独立
/// 按钮；现在是**一个容器内两段等宽**的分段控件。这里锁死四件事：
/// 1. 两段被同一个容器包住，且都在容器内（不是两个浮着的 chip）；
/// 2. 两段等宽、等高（`$` 和 `SUI` 字数不同，靠 minWidth 会不等宽）；
/// 3. 容器右边缘与下方成交流卡片右边缘对齐；
/// 4. 点哪段哪段变蓝，且互斥；切到 SUI 后成交金额带 `SUI` 单位。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_prefs.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LaunchpadConfig.instance.configureForTest();
    LaunchpadPrefs.instance.configureForTest(
      quickAmounts: LaunchpadPrefs.defaultQuickAmounts,
      slippageBps: 500,
    );
  });

  Future<void> openTrades(WidgetTester tester,
      {Size size = const Size(390, 1500), double scale = 1.0}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: LaunchDetailScreen(
        controller: WalletController(),
        coin: kDemoLaunchCoins.first,
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -420));
    await tester.pumpAndSettle();
    // 窄屏下二级 Tab 横向可滚，第 4 个默认在视口外，先滚进可视区。
    final trades = find.byKey(const ValueKey('launch-subtab-3'));
    await tester.ensureVisible(trades);
    await tester.pumpAndSettle();
    await tester.tap(trades);
    await tester.pumpAndSettle();
  }

  Rect rect(WidgetTester tester, Finder f) {
    final rb = f.evaluate().first.renderObject as RenderBox;
    return rb.localToGlobal(Offset.zero) & rb.size;
  }

  /// 段内的 AnimatedContainer 就是那一段的底色块。
  Color? segmentColor(WidgetTester tester, String key) {
    final c = tester.widget<AnimatedContainer>(find
        .descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(AnimatedContainer),
        )
        .first);
    return (c.decoration as BoxDecoration?)?.color;
  }

  testWidgets('一个框两段：都在容器内、等宽等高、右边缘与成交流卡片对齐',
      (tester) async {
    await openTrades(tester);

    final box = rect(tester, find.byKey(const ValueKey('trade-unit-segmented')));
    final fiat = rect(tester, find.byKey(const ValueKey('trade-unit-fiat')));
    final sui = rect(tester, find.byKey(const ValueKey('trade-unit-sui')));

    // 1. 两段真的在同一容器里（旧版是两颗各自带边框的胶囊，没有共同容器）。
    expect(box.contains(fiat.topLeft) && box.contains(fiat.bottomRight), isTrue,
        reason: '美元段跑出容器了');
    expect(box.contains(sui.topLeft) && box.contains(sui.bottomRight), isTrue,
        reason: 'SUI 段跑出容器了');

    // 2. 等宽等高：`$` 一个字、`SUI` 三个字，不能一段宽一段窄。
    expect((fiat.width - sui.width).abs(), lessThan(0.01),
        reason: '两段宽度不一致（看着就像没对齐）');
    expect(fiat.height, sui.height);
    expect(sui.left, greaterThan(fiat.right));

    // 3. 右边缘与成交流卡片的右边缘对齐（页面右内边距一致）。
    final cards = tester
        .widgetList<GlassCard>(find.byType(GlassCard, skipOffstage: false))
        .toList();
    expect(cards, isNotEmpty);
    final cardRight = rect(
      tester,
      find.byType(GlassCard, skipOffstage: false).last,
    ).right;
    expect((box.right - cardRight).abs(), lessThan(0.5),
        reason: '分段控件没和下方卡片右对齐');

    // 4. 默认是美元段选中（跟随全局计价）：$ 段有底色，SUI 段没有。
    expect(segmentColor(tester, 'trade-unit-fiat'), isNot(Colors.transparent));
    expect(segmentColor(tester, 'trade-unit-sui'), Colors.transparent);
  });

  testWidgets('点 SUI 段：高亮互斥切换，成交金额改带 SUI 单位', (tester) async {
    await openTrades(tester);

    final accent = segmentColor(tester, 'trade-unit-fiat');
    expect(segmentColor(tester, 'trade-unit-sui'), isNot(accent),
        reason: '默认应只有美元段高亮');

    await tester.tap(find.byKey(const ValueKey('trade-unit-sui')));
    await tester.pumpAndSettle();

    expect(segmentColor(tester, 'trade-unit-sui'), accent,
        reason: '点 SUI 后该段应变主题蓝');
    expect(segmentColor(tester, 'trade-unit-fiat'), isNot(accent),
        reason: '美元段应变灰（互斥）');

    // 成交金额走 SUI 口径：列表里出现 "SUI" 后缀。
    expect(find.textContaining(' SUI', skipOffstage: false), findsWidgets,
        reason: '切到 SUI 后成交金额没改单位');
  });

  testWidgets('320dp + 1.3x：分段控件不溢出、不裁切', (tester) async {
    await openTrades(tester, size: const Size(320, 1500), scale: 1.3);
    final box = rect(tester, find.byKey(const ValueKey('trade-unit-segmented')));
    final fiat = rect(tester, find.byKey(const ValueKey('trade-unit-fiat')));
    final sui = rect(tester, find.byKey(const ValueKey('trade-unit-sui')));

    expect(tester.takeException(), isNull, reason: '320dp + 1.3x 下溢出了');
    expect((fiat.width - sui.width).abs(), lessThan(0.01));
    expect(box.right, lessThanOrEqualTo(320));
    expect(sui.right, lessThanOrEqualTo(box.right));
  });
}

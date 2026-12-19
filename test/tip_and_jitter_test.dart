/// 优先费（Tip）在「手动 → 自动」时必须归零，且切换过程不能抖。
///
/// 用户 2026-11-08 原话：
/// 「我手动改的优先费，切换到自动为什么没有刷新调整？
///   然后，为什么我切换的时候会抖动？」
///
/// 两个独立缺陷：
///
/// 1. **优先费没跟着档位走**。旧实现切档只改 `mode`，`priorityFeeSui`
///    原样留着：摘要行还挂着 `$1.72`（=2 SUI），签名也照付 2 SUI。
///    而自动档的卡片写的是「跟随报价 · 无需设定」——自相矛盾。
///    修法不是「切档时清零字段」，而是加派生 getter `effectiveTipSui`
///    （自动档恒 0），让「忘了清」在结构上不存在；手动值仍保留，切回即恢复。
///
/// 2. **抖**。两档内容高度差两个滑条，直接 if/else 换控件会让整块高度
///    瞬跳、下方按钮被顶一下。现在 AnimatedSwitcher（内容淡化）
///    + AnimatedSize（高度平滑），settle 后隐藏档真的从树里移除。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/priority_fee.dart';
import 'package:mizu_wallet/core/slippage.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/widgets/slippage_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('config：自动档不收 Tip，手动值保留', () {
    test('手动 2 SUI → 切自动后实际提交 0', () {
      const manual = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.manual,
        priorityFeeSui: 2,
      );
      expect(manual.tipSui, 2.0, reason: '手动档就是用户设的值');
      expect(manual.effectiveTipSui, 2.0, reason: '手动档真实提交');

      final auto = manual.copyWith(mode: SlippageMode.auto);
      expect(auto.tipSui, 2.0, reason: '字段本身保留，切回手动要能恢复');
      expect(auto.effectiveTipSui, 0.0,
          reason: '自动档 = 按参考价提交，Tip 必须是 0（这就是用户要的"刷新调整"）');

      expect(auto.copyWith(mode: SlippageMode.manual).effectiveTipSui, 2.0,
          reason: '切回手动立刻恢复 2 SUI');
    });

    test('自动档的 gas_price 等于参考价，不做任何加价', () {
      const auto = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.auto,
        priorityFeeSui: 2,
      );
      final rgp = 750;
      expect(
        gasPriceForConfig(
          config: auto,
          rgpMist: rgp,
          budgetMist: BigInt.from(50000000),
        ),
        BigInt.from(rgp),
        reason: 'Tip=0 时 gasPrice 必须原样等于参考价',
      );

      const manual = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.manual,
        priorityFeeSui: 2,
      );
      expect(
        gasPriceForConfig(
          config: manual,
          rgpMist: rgp,
          budgetMist: BigInt.from(50000000),
        ),
        greaterThan(BigInt.from(rgp)),
        reason: '手动加价必须真的加进 gasPrice',
      );
    });
  });

  group('组件：摘要行与说明都跟着档位变', () {
    Widget host(SlippageConfig initial, {double autoPercent = 1.0}) {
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

    testWidgets('手动 2 SUI → 切自动：摘要变 0 SUI，并写明 from→to', (tester) async {
      const initial = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.manual,
        fixedPercent: 15.3,
        priorityFeeSui: 2,
      );
      await tester.pumpWidget(host(initial));
      await tester.pumpAndSettle();

      // 收起态：优先费显示 2 SUI。
      expect(find.text('2 SUI'), findsOneWidget, reason: '手动档摘要行显示用户设的 tip');

      await tester.tap(find.text('15.3%'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('自动'));
      await tester.pumpAndSettle();

      expect(find.text('2 SUI'), findsNothing, reason: '自动档不能再挂着 2 SUI');
      expect(find.text('0 SUI'), findsOneWidget, reason: '自动档摘要行必须是 0 SUI');
      expect(find.textContaining('优先费 2 SUI → 0 SUI'), findsOneWidget,
          reason: '要直接告诉用户"你设的 2 SUI 被自动档归零了"');

      // 切回手动：手动值原样回来。
      await tester.tap(find.text('手动'));
      await tester.pumpAndSettle();
      expect(find.text('2 SUI'), findsOneWidget, reason: '切回手动必须恢复 2 SUI');
      expect(find.text('0 SUI'), findsNothing);
    });
  });

  group('切换不抖：高度是渐变，不是瞬跳', () {
    testWidgets('切到自动后的第一帧，下方内容还没跳到终点', (tester) async {
      const initial = SlippageConfig(
        scope: SlippageScope.swap,
        mode: SlippageMode.manual,
        fixedPercent: 50.8,
        priorityFeeSui: 2,
      );
      var config = initial;
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh'),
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

      // 用「滑点保护生效」这行当标尺：它在两档内容之后，会被高度变化推动。
      final ruler = find.textContaining('当前生效容差');
      final y0 = tester.getTopLeft(ruler).dy;

      await tester.tap(find.text('自动'));
      await tester.pump(); // 触发重建
      await tester.pump(const Duration(milliseconds: 16));
      final y1 = tester.getTopLeft(ruler).dy;

      await tester.pumpAndSettle();
      final y2 = tester.getTopLeft(ruler).dy;

      final total = (y2 - y0).abs();
      // 实测两档高度差 69dp（自动档少两个滑条，但补了优先费说明行）。
      if (total < 4) return; // 两档几乎等高，本来就不会抖。

      expect((y1 - y0).abs(), lessThan(total * 0.92),
          reason: '第一帧就跳到终点说明高度是瞬变的（用户感知为"抖"）；'
              '应该由 AnimatedSize 在 180ms 内平滑过渡');
      expect((y2 - y0).abs(), greaterThan(0), reason: '最终位置确实变了');
    });
  });
}

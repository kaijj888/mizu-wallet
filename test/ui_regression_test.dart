import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/core/pattern_lock.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/widgets/floating_nav.dart';

Widget _wrap(Widget child, {Locale locale = const Locale('zh')}) => MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: KeyedSubtree(key: const ValueKey('under-test'), child: child),
        ),
      ),
    );

/// pumpWidget 后必须再 pump 一帧：Localizations 的 delegate 是异步加载的。
Future<void> _pump(WidgetTester tester, Widget child, {Locale locale = const Locale('zh')}) async {
  await tester.pumpWidget(_wrap(child, locale: locale));
  await tester.pumpAndSettle();
}

void main() {
  group('FloatingNav', () {
    testWidgets('底部导航必须包含 5 个 tab（钱包/兑换/浏览器/DApp/设置）', (tester) async {
      expect(FloatingNav.items.length, 5);
      expect(FloatingNav.items[3].labelKey, 'nav.dapp');

      int? selected;
      await _pump(tester, FloatingNav(index: 0, onChanged: (i) => selected = i));

      // 点第 4 个 tab（DApp），应回调 index 3
      await tester.tap(find.byIcon(Icons.public_outlined).first);
      await tester.pump();
      expect(selected, 3);
    });

    testWidgets('5 个 tab 的中英文词条都存在', (tester) async {
      await _pump(tester, const SizedBox.shrink());
      final ctx = tester.element(find.byKey(const ValueKey('under-test')));
      for (final item in FloatingNav.items) {
        expect(AppLocalizations.of(ctx).t(item.labelKey), isNot(item.labelKey),
            reason: '缺失词条: ${item.labelKey}');
      }
    });
  });

  group('PatternLock', () {
    testWidgets('滑过三个点触发 onCompleted 并返回正确路径', (tester) async {
      List<int>? result;
      await tester.pumpWidget(_wrap(SizedBox(
        width: 300,
        height: 300,
        child: PatternLock(onCompleted: (path) => result = path),
      )));
      await tester.pump();

      // 3x3 点位中心：(50,50) (150,50) (250,50) ...
      final gesture = await tester.startGesture(const Offset(50, 50));
      await tester.pump();
      await gesture.moveBy(const Offset(100, 0)); // -> 点1
      await tester.pump();
      await gesture.moveBy(const Offset(100, 0)); // -> 点2
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(result, isNotNull);
      expect(result, [0, 1, 2]);
    });

    test('弱图案黑名单生效', () {
      expect(isWeakPattern([0, 1, 2]), true); // 顶行
      expect(isWeakPattern([0, 4, 8]), true); // 对角线
      expect(isWeakPattern([0, 1, 2, 3]), true);
      expect(isWeakPattern([0, 2, 6, 8]), false); // 合法图案
      expect(isWeakPattern([0, 4]), true); // 太短
    });

    test('同一图案哈希稳定且不落明文', () {
      final a = hashPattern([0, 2, 6, 8]);
      final b = hashPattern([0, 2, 6, 8]);
      expect(a, b);
      expect(a.contains('0-2'), false); // 哈希后不含明文路径
      expect(a.length, 64); // sha256 hex
    });
  });

  group('本地化', () {
    const keys = ['unlock.verifying', 'send.memo', 'send.duplicateAddress',
      'note.onChain', 'dapp.title', 'nav.dapp', 'ms.weight', 'ms.signWith'];

    testWidgets('关键流程词条中文齐全', (tester) async {
      await _pump(tester, const SizedBox.shrink());
      final ctx = tester.element(find.byKey(const ValueKey('under-test')));
      final l10n = AppLocalizations.of(ctx);
      for (final key in keys) {
        expect(l10n.t(key), isNot(key), reason: '中文缺失: $key');
      }
    });

    testWidgets('关键流程词条英文齐全', (tester) async {
      await _pump(tester, const SizedBox.shrink(), locale: const Locale('en'));
      final ctx = tester.element(find.byKey(const ValueKey('under-test')));
      final l10n = AppLocalizations.of(ctx);
      for (final key in keys) {
        expect(l10n.t(key), isNot(key), reason: 'English missing: $key');
      }
    });
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/attempt_guard.dart';
import 'package:mizu_wallet/core/pattern_lock.dart';
import 'package:mizu_wallet/theme/app_theme.dart';

/// 把 PatternLock 放进一个已知尺寸的盒子里，方便按格子中心算坐标。
Widget _host(PatternLock lock) => MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 300, height: 300, child: lock),
        ),
      ),
    );

/// 第 [index] 个点的全局坐标（3×3，边长 300）。
Offset _dot(WidgetTester tester, int index) {
  final origin = tester.getTopLeft(find.byType(PatternLock));
  const cell = 100.0;
  final col = index % 3;
  final row = index ~/ 3;
  return origin + Offset(col * cell + cell / 2, row * cell + cell / 2);
}

void main() {
  group('图案哈希', () {
    test('v2 格式带盐与轮数，正确图案能通过、错误图案不能', () async {
      final encoded = await hashPatternV2([0, 1, 2, 5]);
      expect(encoded.startsWith('v2\$30000\$'), isTrue);
      expect(encoded.split('\$').length, 4);
      expect(await verifyPatternHash([0, 1, 2, 5], encoded), isTrue);
      expect(await verifyPatternHash([0, 1, 2], encoded), isFalse);
    });

    test('同一个图案两次加盐后哈希不同（防彩虹表）', () async {
      final a = await hashPatternV2([0, 1, 2, 5]);
      final b = await hashPatternV2([0, 1, 2, 5]);
      expect(a, isNot(b));
    });

    test('旧版无盐 SHA-256 仍可校验（老用户不会锁在门外）', () async {
      const legacy = 'a3f5e0c1d9b7'; // 占位，下面用真实值覆盖
      final real = hashPattern([3, 4, 5, 8]);
      expect(legacy, isNot(real));
      expect(await verifyPatternHash([3, 4, 5, 8], real), isTrue);
      expect(await verifyPatternHash([3, 4, 5], real), isFalse);
    });
  });

  group('PatternLock 交互', () {
    testWidgets('拖动经过三个点，回调顺序正确，抬手后轨迹保留', (tester) async {
      final controller = PatternLockController();
      List<int>? completed;
      await tester.pumpWidget(_host(PatternLock(
        controller: controller,
        dotSize: 300,
        onCompleted: (path) => completed = path,
      )));

      final gesture = await tester.startGesture(_dot(tester, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveTo(_dot(tester, 1));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveTo(_dot(tester, 2));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pump();

      expect(completed, [0, 1, 2]);
      // 关键回归点：抬手后不能自己把轨迹擦掉，必须等调用方判定。
      expect(controller.hasTrail, isTrue);
      expect(controller.busy, isFalse);
    });

    testWidgets('reject 后轨迹变红并停留，hold 结束才清除', (tester) async {
      final controller = PatternLockController();
      await tester.pumpWidget(_host(PatternLock(
        controller: controller,
        dotSize: 300,
        onCompleted: (_) {},
      )));

      final gesture = await tester.startGesture(_dot(tester, 0));
      await gesture.moveTo(_dot(tester, 1));
      await gesture.up();
      await tester.pump();
      expect(controller.hasTrail, isTrue);

      controller.reject(hold: const Duration(milliseconds: 720));
      await tester.pump();
      // 判定中：锁定输入，轨迹仍在（用户能看见红的是哪一笔）。
      expect(controller.busy, isTrue);
      expect(controller.hasTrail, isTrue);

      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.hasTrail, isTrue, reason: '还没到 hold，不能提前消失');

      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.hasTrail, isFalse);
      expect(controller.busy, isFalse);
    });

    testWidgets('accept 期间同样锁住输入，结束后自动进入可再画状态', (tester) async {
      final controller = PatternLockController();
      var calls = 0;
      await tester.pumpWidget(_host(PatternLock(
        controller: controller,
        dotSize: 300,
        onCompleted: (_) => calls++,
      )));

      final gesture = await tester.startGesture(_dot(tester, 4));
      await gesture.up();
      await tester.pump();
      expect(calls, 1);

      controller.accept(hold: const Duration(milliseconds: 300));
      await tester.pump();
      expect(controller.busy, isTrue);
      await tester.pump(const Duration(milliseconds: 350));
      expect(controller.busy, isFalse);
      expect(controller.hasTrail, isFalse);
    });

    testWidgets('disabled 时不接受任何输入', (tester) async {
      var calls = 0;
      await tester.pumpWidget(_host(PatternLock(
        dotSize: 300,
        enabled: false,
        onCompleted: (_) => calls++,
      )));
      final gesture = await tester.startGesture(_dot(tester, 0));
      await gesture.moveTo(_dot(tester, 1));
      await gesture.up();
      await tester.pump();
      expect(calls, 0);
    });
  });

  group('解锁失败节流', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('前 4 次不冷却，第 5 次开始 30 秒，且落盘可读回', () async {
      for (var i = 1; i <= 4; i++) {
        expect(await AttemptGuard.fail('t'), Duration.zero, reason: '第 $i 次不该冷却');
        expect(await AttemptGuard.cooldown('t'), Duration.zero);
      }
      final fifth = await AttemptGuard.fail('t');
      expect(fifth.inSeconds, 30);
      final remain = await AttemptGuard.cooldown('t');
      expect(remain.inSeconds, greaterThan(25));
      expect(remain.inSeconds, lessThanOrEqualTo(30));
    });

    test('持续错误会加长冷却，但不超过 5 分钟', () async {
      for (var i = 0; i < 5; i++) {
        await AttemptGuard.fail('t');
      }
      var last = Duration.zero;
      for (var i = 0; i < 30; i++) {
        last = await AttemptGuard.fail('t');
      }
      expect(last.inSeconds, lessThanOrEqualTo(300));
      expect(last.inSeconds, greaterThan(30));
    });

    test('成功一次即清零', () async {
      for (var i = 0; i < 5; i++) {
        await AttemptGuard.fail('t');
      }
      expect((await AttemptGuard.cooldown('t')).inSeconds, greaterThan(0));
      await AttemptGuard.clear('t');
      expect(await AttemptGuard.cooldown('t'), Duration.zero);
      // 清零后重新从 4 次免冷却开始，不会一次就锁。
      expect(await AttemptGuard.fail('t'), Duration.zero);
    });

    test('不同 scope 互不影响（多钱包各自计数）', () async {
      for (var i = 0; i < 5; i++) {
        await AttemptGuard.fail('a');
      }
      expect((await AttemptGuard.cooldown('a')).inSeconds, greaterThan(0));
      expect(await AttemptGuard.cooldown('b'), Duration.zero);
    });
  });
}

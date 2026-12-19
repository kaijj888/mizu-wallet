import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/liquid_tabs.dart';

/// 分段滑条的行为约束。
///
/// 这些断言存在的意义：滑条最容易在「优化」时被改回 `AnimatedContainer` 换底色 ——
/// 那样点击后立刻到位、拖动没反应，功能上「能切」，但用户说的「拉扯」「跟手」
/// 就全没了。所以把「连续位置」「跟手」「甩动」都写成断言锁住。
void main() {
  Widget host({required ValueChanged<int> onChanged, int value = 0}) => MaterialApp(
    theme: AppTheme.dark(),
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 360,
          child: LiquidTabs<int>(
            value: value,
            height: 42,
            onChanged: onChanged,
            tabs: const [
              LiquidTab(value: 0, label: '代币', icon: Icons.token_rounded, badge: '21'),
              LiquidTab(value: 1, label: 'NFT', icon: Icons.grid_view_rounded, badge: '0'),
            ],
          ),
        ),
      ),
    ),
  );

  testWidgets('点击右边一段会切换', (tester) async {
    int? picked;
    await tester.pumpWidget(host(onChanged: (v) => picked = v));
    await tester.pumpAndSettle();

    final rect = tester.getRect(find.byType(LiquidTabs<int>));
    await tester.tapAt(Offset(rect.right - 30, rect.center.dy));
    await tester.pumpAndSettle();

    expect(picked, 1);
  });

  testWidgets('拖动经过中线就吸附到另一段', (tester) async {
    int? picked;
    await tester.pumpWidget(host(onChanged: (v) => picked = v));
    await tester.pumpAndSettle();

    final rect = tester.getRect(find.byType(LiquidTabs<int>));
    // 分两段移动、段间 pump：单次大位移不会进 drag 识别器（Flutter 需要
    // 至少两个 move 事件来确认方向），这也是 tester.dragFrom 内部的做法。
    final g = await tester.startGesture(Offset(rect.left + 30, rect.center.dy));
    await tester.pump(const Duration(milliseconds: 16));
    await g.moveBy(const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 16));
    // 再往右拉，总位移约六成宽：位置从 0 走到 0.6 附近（已过中线）。
    await g.moveBy(Offset(rect.width * 0.28, 0));
    await tester.pump(const Duration(milliseconds: 16));

    // 拖动中途滑块必须处在两段之间，而不是已经贴到某一边 ——
    // 这一条就是「跟手」的机器证据。二值实现不可能通过。
    final txs = tester
        .widgetList<Transform>(find.descendant(of: find.byType(LiquidTabs<int>), matching: find.byType(Transform)))
        .map((t) => t.transform.getTranslation().x)
        .toList();
    final moving = txs.where((x) => x > 8 && x < 170).toList();
    expect(moving, isNotEmpty, reason: '拖动中滑块应停在两段之间，说明它在跟手而不是跳变');

    await g.up();
    await tester.pumpAndSettle();
    expect(picked, 1);
  });

  testWidgets('只拖一点点就松手会弹回原段，不触发切换', (tester) async {
    int? picked;
    await tester.pumpWidget(host(onChanged: (v) => picked = v));
    await tester.pumpAndSettle();

    final rect = tester.getRect(find.byType(LiquidTabs<int>));
    final g = await tester.startGesture(Offset(rect.left + 30, rect.center.dy));
    await tester.pump();
    await g.moveBy(const Offset(24, 0));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();

    expect(picked, isNull, reason: '没过中线就该回弹，不能算切过去');
  });

  testWidgets('快速甩动（哪怕没过中线）也会切到下一段', (tester) async {
    int? picked;
    await tester.pumpWidget(host(onChanged: (v) => picked = v));
    await tester.pumpAndSettle();

    final rect = tester.getRect(find.byType(LiquidTabs<int>));
    // 小位移 + 高速度：靠 fling 判定，而不是靠距离。
    await tester.flingFrom(Offset(rect.left + 40, rect.center.dy), const Offset(50, 0), 1500);
    await tester.pumpAndSettle();

    expect(picked, 1);
  });

  testWidgets('外部改 value 时滑块跟过去', (tester) async {
    await tester.pumpWidget(host(onChanged: (_) {}, value: 0));
    await tester.pumpAndSettle();

    await tester.pumpWidget(host(onChanged: (_) {}, value: 1));
    await tester.pumpAndSettle();

    // 停在第二段时，右边那段文字的亮度应高于左边那段。
    final texts = tester.widgetList<Text>(find.byType(Text)).toList();
    final left = texts.firstWhere((t) => t.data == '代币');
    final right = texts.firstWhere((t) => t.data == 'NFT');
    expect(
      right.style!.color!.computeLuminance(),
      greaterThan(left.style!.color!.computeLuminance()),
      reason: '选中项应该更亮，否则用户看不出当前在哪一段',
    );
  });
}

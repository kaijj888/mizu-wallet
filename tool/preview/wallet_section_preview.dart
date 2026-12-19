// 离屏渲染「代币 / NFT」分段 + 内容切换，用来确认两件事：
//   1. 滑块是滑过去的（不是换底色）；
//   2. 内容区切换有位移与淡入（不是瞬间替换）。
//
// 用法：flutter test tool/preview/wallet_section_preview.dart --update-goldens
// 产物：tool/preview/out/wallet_section_*.png
library;

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/theme/page_transitions.dart';
import 'package:mizu_wallet/widgets/common.dart';
import 'package:mizu_wallet/widgets/liquid_tabs.dart';

void main() {
  setUpAll(() async {
    // 测试环境默认没有中文字形，文字会渲染成方块，看不出「哪段更亮」。
    // 把系统里的 Noto Sans CJK 注册成默认字族 Roboto，直接覆盖。
    final bytes = await File('/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc').readAsBytes();
    final loader = FontLoader('Roboto')..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
    await loader.load();
  });

  testWidgets('wallet section frames', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 560));

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        home: const Scaffold(body: AppBackground(child: SafeArea(child: _SectionDemo()))),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/wallet_section_0.png'));

    // 点 NFT 段。
    final rect = tester.getRect(find.byType(LiquidTabs<int>));
    await tester.tapAt(Offset(rect.right - 40, rect.center.dy));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/wallet_section_090.png'));

    await tester.pump(const Duration(milliseconds: 110));
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/wallet_section_200.png'));

    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/wallet_section_done.png'));
  });
}

class _SectionDemo extends StatefulWidget {
  const _SectionDemo();

  @override
  State<_SectionDemo> createState() => _SectionDemoState();
}

class _SectionDemoState extends State<_SectionDemo> {
  int section = 0;
  int dir = 1;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.page),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          LiquidTabs<int>(
            value: section,
            height: 42,
            onChanged: (next) {
              if (next == section) return;
              setState(() {
                dir = next > section ? 1 : -1;
                section = next;
              });
            },
            tabs: const [
              LiquidTab(value: 0, label: '代币', icon: Icons.token_rounded, badge: '21'),
              LiquidTab(value: 1, label: 'NFT', icon: Icons.grid_view_rounded, badge: '0'),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 320),
              reverseDuration: const Duration(milliseconds: 170),
              switchInCurve: AppMotionCurves.enter,
              switchOutCurve: const Interval(0.78, 1, curve: Curves.easeOut),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [...previous, ?current],
              ),
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(begin: Offset(0.08 * dir, 0), end: Offset.zero).animate(anim),
                  child: child,
                ),
              ),
              child: KeyedSubtree(key: ValueKey(section), child: section == 0 ? _coins() : _nfts()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _coins() => Column(
    children: [
      for (final (symbol, name, price, change) in const [
        ('SUI', 'Sui', r'$0.831', '-2.33%'),
        ('USDC', 'USD Coin', r'$1.00', '+0.01%'),
        ('DEEP', 'DeepBook', r'$0.042', '+6.10%'),
        ('WAL', 'Walrus', r'$0.318', '-1.24%'),
        ('NAVX', 'NAVI', r'$0.058', '+3.42%'),
      ])
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.tight),
          child: GlassCard(
            radius: AppRadius.md,
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: AppColors.suiBlue.withValues(alpha: 0.16), shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: Text(symbol.substring(0, 1), style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(symbol, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                      Text(name, style: AppType.micro.copyWith(color: context.tone.textFaint)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(price, style: context.money(14, color: context.tone.text)),
                    Text(
                      change,
                      style: AppType.micro.copyWith(
                        color: change.startsWith('-') ? AppColors.down : AppColors.up,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
    ],
  );

  Widget _nfts() => GridView.count(
    crossAxisCount: 2,
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    mainAxisSpacing: 10,
    crossAxisSpacing: 10,
    childAspectRatio: 0.86,
    children: [
      for (var i = 0; i < 4; i++)
        GlassCard(
          padding: EdgeInsets.zero,
          radius: AppRadius.md,
          child: Column(
            children: [
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.md)),
                    gradient: LinearGradient(
                      colors: [
                        AppColors.suiBlue.withValues(alpha: 0.30 + i * 0.05),
                        AppColors.violet.withValues(alpha: 0.18),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('链上对象 #$i', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                    Text('Artifact', style: AppType.micro.copyWith(color: context.tone.textFaint)),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

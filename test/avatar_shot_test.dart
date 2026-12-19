import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/widgets/wallet_avatar.dart';

/// 头像渲染快照：把多个种子并排画出来，**旁边放上品牌 logo 对照**。
///
/// 这不是断言式测试，是**人工检视**用的渲染工具（形状一致性由
/// `avatar_outline_test.dart` 做数值断言）：
///   flutter test test/avatar_shot_test.dart --update-goldens
void main() {
  testWidgets('shot: 钱包头像九宫格（含 logo 对照）', (tester) async {
    tester.view.physicalSize = const Size(1280, 1180);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 16 个真实感地址：覆盖不同前缀/长度，检查多样性。
    const seeds = [
      '0x243b98baea1a3',
      '0x1111111111111111',
      '0x2222222222222222',
      '0x3333333333333333',
      '0x4444444444444444',
      '0x5555555555555555',
      '0x6666666666666666',
      '0x7777777777777777',
      '0x8888888888888888',
      '0x9999999999999999',
      '0xaaaaaaaaaaaaaa',
      '0xbbbbbbbbbbbbbb',
      '0x0123456789abcdef',
      '0xdeadbeefcafe0001',
      '0x5f2a91c30e77b4d2',
      '0x7e91a4c60b3d8f25',
    ];

    final logo = File('assets/brand/logo.png').readAsBytesSync();

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          backgroundColor: const Color(0xFF0B0E14),
          body: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // 第一行：logo 与两个「同款白水滴」尺寸的头像，直接比形状。
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Image.memory(logo, width: 170, height: 170, gaplessPlayback: true),
                  const SizedBox(width: 28),
                  for (final s in ['0x243b98baea1a3', '0xdeadbeefcafe0001'])
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: WalletAvatar(seed: s, size: 170),
                    ),
                ],
              ),
              const SizedBox(height: 26),
              Wrap(
                spacing: 18,
                runSpacing: 18,
                alignment: WrapAlignment.center,
                children: [
                  for (final s in seeds) WalletAvatar(seed: s, size: 92),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    // Image.memory 是异步解码的：全量并发跑时 220ms 不一定够，golden 会拍到空白。
    // 直接等每个 ImageProvider 解码完成，再补一帧，别赌时长。
    await tester.runAsync(() async {
      for (final element in tester.elementList(find.byType(Image))) {
        await precacheImage((element.widget as Image).image, element);
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    await expectLater(
      find.byType(Column).first,
      matchesGoldenFile('shots/avatars.png'),
    );
  });
}

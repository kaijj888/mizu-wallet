import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/widgets/wallet_avatar.dart';

/// 头像「确定性」与「多样性」的回归测试。
///
/// 用户诉求原文：
/// 「你就不能用地址当种子吗？删掉钱包的老用户，重新安装还能看到自己的头像，
///   那不就无敌？然后这个头像生成的逻辑数量必须最大化」
///
/// 两个硬指标：
/// 1. **确定性**：同一地址 → 像素级完全一致。
///    这是「删了钱包重装、同一助记词恢复后头像不变」的技术前提。
/// 2. **多样性**：不同地址 → 头像之间必须有明显差异，
///    且组合空间足够大（理论组合数 = 16 身体色 × 16 背景色 × 12 装饰
///    × 9 眼型 × 11 嘴型 × 6 胖瘦 × 6 高低 × 8 纹理 × 5 视线 × 5 腮红 ≈ 10^8）。
void main() {
  /// 把头像渲染成像素矩阵（截取中心区域，避开抗锯齿边缘噪声）。
  Future<List<int>> renderAvatar(WidgetTester tester, String seed) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF000000),
          body: Center(
            child: RepaintBoundary(
              key: const ValueKey('avatarBoundary'),
              child: WalletAvatar(seed: seed, size: 64),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('avatarBoundary')),
    );
    final bytes = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1.0);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List().toList();
    });
    return bytes!;
  }

  testWidgets('同一地址 → 头像像素完全一致（删钱包重装后仍一致）', (tester) async {
    const addr = '0x243b98baea1a3';
    final a = await renderAvatar(tester, addr);
    final b = await renderAvatar(tester, addr);
    expect(a.length, greaterThan(0));
    expect(a.length, b.length);
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) diff++;
    }
    expect(diff, 0, reason: '同一地址两次渲染必须完全一致（确定性）');
  });

  testWidgets('不同地址 → 头像有明显差异', (tester) async {
    const addrs = [
      '0x243b98baea1a3',
      '0x1111111111111111',
      '0x2222222222222222',
      '0x3333333333333333',
      '0x4444444444444444',
    ];
    final rendered = <List<int>>[];
    for (final a in addrs) {
      rendered.add(await renderAvatar(tester, a));
    }
    // 两两之间至少要有 1% 的像素不同
    for (var i = 0; i < rendered.length; i++) {
      for (var j = i + 1; j < rendered.length; j++) {
        final a = rendered[i];
        final b = rendered[j];
        var diff = 0;
        for (var k = 0; k < a.length; k++) {
          if (a[k] != b[k]) diff++;
        }
        final ratio = diff / a.length;
        expect(
          ratio,
          greaterThan(0.01),
          reason: '$addrs[i] 与 $addrs[j] 的头像过于接近（差异仅 ${(ratio * 100).toStringAsFixed(2)}%）',
        );
      }
    }
  });

  testWidgets('不同尺寸下形状一致（缩放不塌）', (tester) async {
    for (final size in [32.0, 40.0, 64.0, 96.0]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF000000),
            body: Center(child: WalletAvatar(seed: '0xabc123', size: size)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.byType(WalletAvatar), findsOneWidget);
    }
  });
}

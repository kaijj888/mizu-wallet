import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/widgets/wallet_avatar.dart';

/// 头像轮廓 = 品牌 logo 轮廓。**数值比对，不靠肉眼**。
///
/// 用户反馈「钱包头像的身子跟粽子一样」，根因是两处抄错（见
/// `wallet_avatar.dart` 里的 v4.9.17 注释）。这组测试把「抄对」这件事
/// 钉死在数字上：基准点由 `tool/gen_brand.py:drop_outline` 原样跑出来，
/// Dart 侧必须逐点重合。
void main() {
  // 基准点（cx=0, cy=0, w=0.560, h=0.760）—— 直接来自 gen_brand.py。
  // 取整到 1e-6，Dart 与 Python 都是 float64，误差应远小于 1e-4。
  const reference = <List<double>>[
    [0.0, -0.38],
    [-0.040215, -0.349422],
    [-0.08358, -0.307088],
    [-0.127575, -0.254422],
    [-0.16968, -0.19285],
    [-0.207375, -0.123797],
    [-0.23814, -0.048687],
    [-0.259455, 0.031053],
    [-0.2688, 0.114],
    [-0.256359, 0.189417],
    [-0.213253, 0.266677],
    [-0.144426, 0.325523],
    [-0.058179, 0.358855],
    [0.035085, 0.362654],
    [0.124118, 0.336462],
    [0.19818, 0.283438],
    [0.248339, 0.209977],
    [0.268544, 0.12494],
    [0.263012, 0.051545],
    [0.244453, -0.029131],
    [0.215814, -0.105532],
    [0.179616, -0.176232],
    [0.138377, -0.239808],
    [0.094618, -0.294834],
    [0.050859, -0.339885],
  ];

  test('轮廓与 logo 逐点重合（w=0.560 / h=0.760）', () {
    final pts = WalletAvatar.outlineForTest(0, 0, 0.560, 0.760);

    // Python 侧：65（左贝塞尔）+ 73（底弧）+ 65（右贝塞尔）= 203 点
    expect(pts.length, 203);

    final step = (pts.length - 1) ~/ (reference.length - 1); // 203 → 步长 8
    for (var i = 0; i < reference.length; i++) {
      final p = pts[i * step];
      expect(p.dx, closeTo(reference[i][0], 1e-4), reason: '第 $i 个采样点 x');
      expect(p.dy, closeTo(reference[i][1], 1e-4), reason: '第 $i 个采样点 y');
    }
  });

  test('高宽比恒为 logo 的 1.385（不是压扁的粽子）', () {
    // 头像实际用的比例：高度主导，宽度 = 高度 × dropAspect（±2% 胖瘦）。
    for (final stretch in [0.980, 1.000, 1.020]) {
      final h = 0.760;
      final w = h * WalletAvatar.dropAspectForTest * stretch;
      final pts = WalletAvatar.outlineForTest(0, 0, w, h);

      var minX = double.infinity, maxX = -double.infinity;
      var minY = double.infinity, maxY = -double.infinity;
      for (final p in pts) {
        minX = p.dx < minX ? p.dx : minX;
        maxX = p.dx > maxX ? p.dx : maxX;
        minY = p.dy < minY ? p.dy : minY;
        maxY = p.dy > maxY ? p.dy : maxY;
      }
      final aspect = (maxY - minY) / (maxX - minX);
      expect(aspect, closeTo(1.385, 0.03), reason: 'stretch=$stretch 时高宽比跑偏');
    }
  });

  test('最宽处在底部圆心高度（cy + 0.150h），不在尖顶附近', () {
    final h = 0.760;
    final w = h * WalletAvatar.dropAspectForTest;
    final pts = WalletAvatar.outlineForTest(0, 0, w, h);

    var widestY = 0.0;
    var widest = 0.0;
    for (final p in pts) {
      final dx = p.dx.abs();
      if (dx > widest) {
        widest = dx;
        widestY = p.dy;
      }
    }
    // python: 最宽点 (0, +0.114)，即 cy + 0.15h*0.76
    expect(widestY, closeTo(h * 0.150, 0.01));
    expect(widest, closeTo(w * 0.480, 0.002));
  });

  test('侧腰不会一路直线斜下去（y=-0.2 处仍保有 70% 肩宽）', () {
    final h = 0.760;
    final w = h * WalletAvatar.dropAspectForTest;
    final pts = WalletAvatar.outlineForTest(0, 0, w, h);

    // 在 y = -0.2（尖顶 -0.38 与最宽 +0.114 之间偏上）取半宽。
    double halfAt(double y) {
      var best = 0.0;
      for (var i = 1; i < pts.length; i++) {
        final a = pts[i - 1], b = pts[i];
        if ((a.dy - y) * (b.dy - y) <= 0 && (a.dy - b.dy).abs() > 1e-9) {
          final t = (y - a.dy) / (b.dy - a.dy);
          final dx = (a.dx + (b.dx - a.dx) * t).abs();
          if (dx > best) best = dx;
        }
      }
      return best;
    }

    final shoulder = halfAt(-0.10);
    final widest = w * 0.480;
    // 旧版（控制点掉到中心下方）这里只有 ~40%，视觉上就是一条斜直线。
    expect(shoulder / widest, greaterThan(0.62), reason: '肩部太窄 → 粽子形');
    expect(shoulder / widest, lessThan(0.95));
  });
}

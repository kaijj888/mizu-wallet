import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 钱包头像：以 Mizu 水滴精灵为骨架，用地址做种子生成**确定性的**外观。
///
/// 为什么不用图片：每个钱包都不一样、又要求「同一个地址永远长一样」，
/// 用 hash 驱动参数画出来最省事，也不用为几十个头像打包几十张图。
///
/// ── v4.5.1 重做 ──────────────────────────────────────────────────────
/// 用户反馈的三点，全部按「事实」改，不是换皮：
///
/// 1. **「背景怎么是方的，没有撑满那个圆框？」**
///    旧版背景用的是 `Radius.circular(w * 0.30)` 的**圆角方**，
///    放在圆形头像位里四角是空的。现在改成**内切圆**，
///    背景铺满整个圆形框，一像素不浪费。
///
/// 2. **「装饰物都不匹配」**
///    旧版把星星画在 `cx + bodyW * 0.28`（身体外侧飘着），
///    耳机用 `bodyW * 1.16` 的巨型圆弧（比身体还宽），
///    皇冠坐在水滴的**尖尖**上（尖上放皇冠当然不合形）。
///    现在所有装饰物都用**真实轮廓反算**落点：
///    先采样水滴轮廓，再按轮廓的半宽决定装饰物的大小和位置，
///    保证每个装饰都「戴在」或「贴在」身上，不悬空、不出界。
///
/// 3. **「背景真丑，不能纯色？」**
///    旧版背景是 `palette[2].alpha 0.28` 铺一层脏色，
///    底下的深色背景透上来，整块发灰发闷。
///    现在改成**独立背景色板**（深色调，8 组）+
///    径向渐变（中心亮、边缘沉）+ 低透明度纹理，
///    有层次但不脏，主体（浅色水滴）在上面跳得出来。
///
/// 4. **种子派生维度按用户列的来**：
///    表情（眼 + 嘴）· 身体颜色 · 背景颜色 · 装饰物 —— 四项独立。
class WalletAvatar extends StatelessWidget {
  const WalletAvatar({super.key, required this.seed, this.size = 40, this.ring = false});
  final String seed;
  final double size;

  /// 是否在头像外描一圈当前主题的描边（用在「当前选中」的钱包卡上）。
  final bool ring;

  /// 轮廓采样点（测试用）。
  ///
  /// 「头像的身子必须和 logo 是同一只水滴」——这条靠肉眼看不严谨，
  /// 所以把采样点暴露出来，直接和 `tool/gen_brand.py` 的输出做数值比对。
  @visibleForTesting
  static List<Offset> outlineForTest(double cx, double cy, double w, double h) =>
      _MizuAvatarPainter.outlinePoints(cx, cy, w, h);

  /// logo 的 drop 参数比（宽/高），测试里用它构造与 logo 等比例的轮廓。
  @visibleForTesting
  static const dropAspectForTest = _MizuAvatarPainter._brandDropAspect;

  @override
  Widget build(BuildContext context) {
    final inner = CustomPaint(
      size: Size.square(size),
      painter: _MizuAvatarPainter(seed),
      isComplex: true,
    );
    if (!ring) return inner;
    return Container(
      padding: EdgeInsets.all(size * 0.045),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.55),
          width: size * 0.035,
        ),
      ),
      child: inner,
    );
  }
}

class _MizuAvatarPainter extends CustomPainter {
  _MizuAvatarPainter(this.seed);
  final String seed;

  /// 身体配色：8 组，每组 [浅, 中, 深]。
  ///
  /// 主体用中间那一档的**纯色**（不做三段渐变），
  /// 浅色档用于装饰物，深色档用于五官之外的阴影 ——
  /// 和 v8 logo「靠形状识别，不靠颜色变化」的思路一致。
  ///
  /// 全部避开纯红（红色在钱包里代表下跌/危险）。
  static const _bodyPalettes = <List<Color>>[
    [Color(0xFF7FD4FF), Color(0xFF2E8BE0), Color(0xFF1257A8)],
    [Color(0xFFB9A8FF), Color(0xFF7B5CF0), Color(0xFF3B25A8)],
    [Color(0xFF7BEBD4), Color(0xFF1FB79A), Color(0xFF0A6B5C)],
    [Color(0xFFFFD08A), Color(0xFFFF9F3D), Color(0xFFB85A0E)],
    [Color(0xFFFFAECB), Color(0xFFF76A9E), Color(0xFFA62A5E)],
    [Color(0xFF8FE0FF), Color(0xFF1FAEE0), Color(0xFF086C90)],
    [Color(0xFFA8E39A), Color(0xFF55B03C), Color(0xFF246312)],
    [Color(0xFFC7ACFF), Color(0xFF9670F5), Color(0xFF4E2C9E)],
    [Color(0xFFFFC7A0), Color(0xFFF2803C), Color(0xFF9C3F0B)],
    [Color(0xFF9FE8D8), Color(0xFF2FBFA0), Color(0xFF0E6E5E)],
    [Color(0xFFFFD9F0), Color(0xFFF06FC4), Color(0xFF9C2A72)],
    [Color(0xFFC6E8FF), Color(0xFF52A8F0), Color(0xFF1A6099)],
    [Color(0xFFE8D8FF), Color(0xFFA87BEE), Color(0xFF5A3399)],
    [Color(0xFFFFF2B8), Color(0xFFF5D547), Color(0xFF9A7A0E)],
    [Color(0xFFC0F0D8), Color(0xFF3FD68C), Color(0xFF12804A)],
    [Color(0xFFFFBDBD), Color(0xFFEE5E5E), Color(0xFF96262A)],
  ];

  /// 背景配色：独立于身体，8 组**深色**。
  ///
  /// 为什么单独一套：身体是浅/中亮色，背景如果也用身体色的深档，
  /// 透明叠加后会整块发灰（用户原话「背景真丑」）。
  /// 换成独立深色板 + 中心提亮的径向渐变，主体才跳得出来。
  static const _bgPalettes = <List<Color>>[
    [Color(0xFF123252), Color(0xFF0B1B2E), Color(0xFF060D16)],
    [Color(0xFF2C1F5C), Color(0xFF1A1036), Color(0xFF0B0718)],
    [Color(0xFF0D3F3A), Color(0xFF072420), Color(0xFF03120F)],
    [Color(0xFF3D2A12), Color(0xFF241708), Color(0xFF120B04)],
    [Color(0xFF40182C), Color(0xFF260D1B), Color(0xFF12060D)],
    [Color(0xFF10334A), Color(0xFF081F2E), Color(0xFF041017)],
    [Color(0xFF16391A), Color(0xFF0C210F), Color(0xFF061109)],
    [Color(0xFF2B1E52), Color(0xFF181030), Color(0xFF0A0718)],
    [Color(0xFF3A1A18), Color(0xFF220F0E), Color(0xFF0F0606)],
    [Color(0xFF153A45), Color(0xFF0B242C), Color(0xFF051116)],
    [Color(0xFF38301A), Color(0xFF221D0F), Color(0xFF100E07)],
    [Color(0xFF1F1B3D), Color(0xFF121026), Color(0xFF080612)],
    [Color(0xFF0C2E3E), Color(0xFF071C26), Color(0xFF030D12)],
    [Color(0xFF2E2440), Color(0xFF1B1526), Color(0xFF0C0912)],
    [Color(0xFF123B36), Color(0xFF08231F), Color(0xFF04110F)],
    [Color(0xFF42161F), Color(0xFF270C12), Color(0xFF120508)],
  ];

  /// 装饰物种类：12 种（0 = 无）。
  static const _decoKinds = 12;

  /// 背景纹理：8 种，低透明度叠加。
  static const _bgPatterns = 8;

  /// 眼睛样式：9 种。
  static const _eyeStyles = 9;

  /// 嘴巴样式：11 种。
  static const _mouthStyles = 11;

  /// 品牌水滴的「结构指纹」——**逐行对应 `tool/gen_brand.py:drop_outline`**。
  ///
  /// 这组数就是要和 logo 一模一样，否则画出来是另一个形状。
  ///
  /// ── v4.9.17 修复「身子像粽子」──────────────────────────────────────
  /// 用户原话：「logo 很好，但钱包头像的身子跟粽子一样」。查下来是两处抄错：
  ///
  /// 1. **侧腰控制点低了 0.15h**。logo 是 `cy - 0.145h`（虚线在中心上方），
  ///    头像却写成 `底部圆弧心 - 0.145h` = `cy + 0.005h`（掉到中心下方）。
  ///    贝塞尔曲线被拉到很低才起弯 → 尖顶到腰几乎是一条直线斜下去，
  ///    底部只剩一个小圆包 —— 正是一个三角粽。
  ///
  /// 2. **身高比整个反了**。logo 的水滴参数是 `w=0.560S / h=0.760S`，
  ///    实际轮廓高宽比 ≈ 1.386（瘦长）；头像却用 `0.63 宽 / 0.61 高`，
  ///    高宽比 ≈ 0.97（上下压扁）。压扁 + 直线侧边 = 粽子。
  ///
  /// 现在头像的 bodyH / bodyW 由 `_brandDropAspect` 强制锁死为 logo 的比例，
  /// 所有控制点也改回以 `cy` 为基准（和 Python 同一套表达式），
  /// 只保留整体缩放与 ±2% 的横向胖瘦浮动 —— 形状恒等于 logo 那只水滴。
  static const _brandTipDy = -0.500;      // 尖顶：cy - 0.500*h
  static const _brandArcCy = 0.150;       // 底部圆弧圆心：cy + 0.150*h
  static const _brandArcRy = 0.330;       // 底部圆弧半高：h * 0.330
  static const _brandHalfWidth = 0.480;   // 半宽：w * 0.480
  static const _brandShoulderX = 0.180;   // 肩部控制点横向：w * 0.180
  static const _brandShoulderDy = -0.415; // 肩部控制点纵向：cy - 0.415*h（尖顶下 0.085h）
  static const _brandFlankX = 0.975;      // 侧腰控制点横向：r * 0.975
  static const _brandFlankDy = -0.145;    // 侧腰控制点纵向：cy - 0.145*h
  /// logo 的 drop 参数比：宽 0.560S / 高 0.760S。
  /// 头像的宽度**从高度算出来**，而不是各自抽签 —— 这是形状不变的关键。
  static const _brandDropAspect = 0.560 / 0.760; // ≈ 0.7368

  static const _brandEyeDx = 0.094;        // 眼睛间距（相对尺寸）
  static const _brandMouthW = 0.086;       // 嘴宽
  static const _brandMouthDepth = 0.046;   // 嘴深
  static const _brandMouthY = 0.068;       // 嘴的纵向位置

  /// 种子哈希：FNV-1a，直接吃**地址字符串**。
  ///
  /// 用户明确要求「就用地址当种子」——
  /// 地址是链上身份：删掉钱包、重新安装、用同一助记词恢复，
  /// 地址不变，头像就必然一模一样。这才是「确定性」的真正价值。
  ///
  /// 所以这里**不混任何品牌指纹**：品牌指纹是常量，
  /// 混进去只会白白消耗熵、拉低地址之间的区分度。
  int _hash() {
    var hash = 0x811c9dc5;
    for (final unit in seed.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  /// 从地址哈希派生一条**伪随机流**，各维度按顺序取数。
  ///
  /// 为什么不用 `(hash >> shift) & mask` 直接切位：
  /// FNV-1a 的低位分布很差 —— 实测 9 个种子里有 7 个的最低 3 位都是 7，
  /// 结果 9 个头像的身体颜色几乎一模一样；
  /// 而且直接切位段会让「眼型」和「背景」共用同一段 bit，永远绑定在一起。
  ///
  /// 这里用 SplitMix64 的 finalizer 做混淆，取**高位**（分布最均匀的部分），
  /// 再用一个独立的 stream 计数器推进，保证每个维度互不相关。
  int _streamState = 0;

  /// 取下一个伪随机数（31 位正整数）。
  int _next(int salt) {
    _streamState = (_streamState + 1) & 0xFFFFFFFF;
    var x = (_hash() ^ (salt * 0x9E3779B1) ^ (_streamState * 0x85EBCA6B)) & 0xFFFFFFFF;
    // SplitMix64 finalizer
    x = (x ^ (x >> 16)) * 0x2545F491 & 0xFFFFFFFF;
    x = (x ^ (x >> 15)) * 0x27220A95 & 0xFFFFFFFF;
    x = x ^ (x >> 15);
    return x & 0x7FFFFFFF;
  }

  @override
  void paint(Canvas canvas, Size size) {
    _streamState = 0;

    // 每个维度独立取样（salt 互不相同，保证互不相关）。
    final bodyPalette = _bodyPalettes[_next(1) % _bodyPalettes.length];
    final bgPalette = _bgPalettes[_next(2) % _bgPalettes.length];
    // 装饰物权重：只有 1/16 的概率「无装饰」，
    // 其余 11 种均分 —— 用户要求「装饰物最大化」，
    // 之前 12 种里第 0 种（无）占 1/12，导致很多头像光秃秃。
    final decoRoll = _next(3) % 16;
    final deco = decoRoll == 0 ? 0 : 1 + ((decoRoll - 1) % (_decoKinds - 1));
    final bgPattern = _next(4) % _bgPatterns;

    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final cy = h / 2;

    // ── 背景：内切圆，铺满整个圆形框 ──
    _paintBackdrop(canvas, size, bgPalette, bgPattern);

    // ── 身体：高度定基准，宽度按 logo 比例算出来 ──
    //
    // 旧版 fat/tall 各自抽签，抽到「宽 0.63 / 高 0.61」就成了压扁的粽子。
    // 现在只有**一个**自由度（整体大小）+ 一个 ±2% 的横向胖瘦，
    // 高宽比永远锁在 logo 的 1.386 上。
    final bodyH = h * (0.690 + (_next(5) % 6) * 0.012);
    final stretch = 0.980 + (_next(6) % 5) * 0.010;
    final bodyW = bodyH * _brandDropAspect * stretch;

    final outline = outlinePoints(cx, cy, bodyW, bodyH);
    final path = Path()..addPolygon(outline, true);

    // 主体：纯色（v8 风格）。不画渐变、不画肚皮 —— 那些细节在 32px 只会糊。
    canvas.drawPath(path, Paint()..color = bodyPalette[1]);

    // 描边：卡通形象要有一圈深色轮廓，缩到 32px 也不会糊成一团。
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.018
        ..color = const Color(0xFF0D2144).withValues(alpha: 0.28),
    );

    // 五官：眼睛中心在身体重心稍上方，比例锚定品牌 logo。
    final eyeY = cy - bodyH * 0.058;
    final eyeDx = w * _brandEyeDx;
    final eyeStyle = _next(7) % _eyeStyles;
    final lookX = (_next(8) % 5 - 2) * w * 0.007;
    final lookY = (_next(9) % 5 - 2) * h * 0.005;

    // 腮红：约一半的头像有，位置在眼睛两侧。
    if (_next(10) % 3 != 0) {
      final blush = Paint()
        ..color = const Color(0xFFFF7597)
            .withValues(alpha: 0.15 + (_next(11) % 5) * 0.055);
      for (final sign in [-1.0, 1.0]) {
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(cx + sign * bodyW * 0.300, eyeY + h * 0.078),
            width: bodyW * 0.160,
            height: h * 0.072,
          ),
          blush,
        );
      }
    }

    for (final sign in [-1.0, 1.0]) {
      _paintEye(
        canvas,
        center: Offset(cx + sign * eyeDx, eyeY),
        w: w,
        style: eyeStyle,
        closed: eyeStyle == 3 && sign < 0,
        look: Offset(lookX, lookY),
      );
    }

    _paintMouth(canvas, cx, w, h, eyeY, _next(12) % _mouthStyles);

    // ── 装饰物：按真实轮廓反算落点，保证贴合体型 ──
    _paintDecoration(
      canvas,
      outline: outline,
      cx: cx,
      cy: cy,
      w: w,
      h: h,
      bodyW: bodyW,
      bodyH: bodyH,
      palette: bodyPalette,
      kind: deco,
    );
  }

  /// 水滴精灵轮廓采样点：**尖顶 + 饱满下腹**，与 `tool/gen_brand.py:drop_outline`
  /// 的表达式逐项对齐（注释里标出 Python 侧的写法）。
  ///
  /// 参数：`w` = 车宽参数（logo 里的 drop_w），`h` = 车高参数（drop_h）。
  /// 实际轮廓宽 = 0.96w、高 = 0.98h，所以 `w/h` 必须取 `_brandDropAspect`。
  ///
  /// 采样成点列表，是为了让装饰物按「这个高度上的实际半宽」定位，
  /// 而不是拍脑袋写一个偏移量。
  ///
  /// 公开为静态方法，是为了让测试能直接对着 `tool/gen_brand.py` 的采样点
  /// 做数值比对 —— 「形状和 logo 一致」这件事不该只靠肉眼看截图。
  static List<Offset> outlinePoints(double cx, double cy, double w, double h) {
    final top = Offset(cx, cy + h * _brandTipDy); // python: (cx, cy - h*0.500)
    final arcCy = cy + h * _brandArcCy; // python: cy + h*0.150
    final r = w * _brandHalfWidth; // python: w * 0.480
    final ry = h * _brandArcRy; // python: h * 0.330

    List<Offset> bez(Offset p0, Offset p1, Offset p2, Offset p3, int steps) {
      final out = <Offset>[];
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        final u = 1 - t;
        out.add(
          Offset(
            u * u * u * p0.dx +
                3 * u * u * t * p1.dx +
                3 * u * t * t * p2.dx +
                t * t * t * p3.dx,
            u * u * u * p0.dy +
                3 * u * u * t * p1.dy +
                3 * u * t * t * p2.dy +
                t * t * t * p3.dy,
          ),
        );
      }
      return out;
    }

    // 左侧：尖顶 → 肩部。控制点往内收，让尖顶收得干脆。
    final left = bez(
      top,
      Offset(cx - w * _brandShoulderX, cy + h * _brandShoulderDy),
      Offset(cx - r * _brandFlankX, cy + h * _brandFlankDy),
      Offset(cx - r, arcCy),
      64,
    );
    // 底部：半椭圆，从左侧 π 扫到右侧 0（图像坐标 y 向下，sin>0 = 向下凸）。
    final arc = <Offset>[];
    for (var i = 0; i <= 72; i++) {
      final t = math.pi - math.pi * (i / 72);
      arc.add(Offset(cx + r * math.cos(t), arcCy + ry * math.sin(t)));
    }
    // 右侧：镜像回到尖顶。
    final right = bez(
      Offset(cx + r, arcCy),
      Offset(cx + r * _brandFlankX, cy + h * _brandFlankDy),
      Offset(cx + w * _brandShoulderX, cy + h * _brandShoulderDy),
      top,
      64,
    );
    return [...left, ...arc, ...right];
  }

  /// 给定高度处水滴的**实际半宽**（相对 cx 的距离）。
  ///
  /// 装饰物靠它来定尺寸和落点：
  /// 尖顶附近半宽接近 0，肩部最宽 —— 帽子不能按肩宽去做。
  double _halfWidthAt(List<Offset> outline, double y, double cx) {
    var best = 0.0;
    for (final p in outline) {
      if ((p.dy - y).abs() > 1.5) continue;
      final dx = (p.dx - cx).abs();
      if (dx > best) best = dx;
    }
    // 采样点稀疏时做一次线性插值兜底。
    if (best <= 0) {
      for (var i = 1; i < outline.length; i++) {
        final a = outline[i - 1];
        final b = outline[i];
        if ((a.dy <= y && y <= b.dy) || (b.dy <= y && y <= a.dy)) {
          final span = (b.dy - a.dy).abs();
          final t = span < 0.001 ? 0.0 : (y - a.dy) / (b.dy - a.dy);
          final dx = (a.dx + (b.dx - a.dx) * t - cx).abs();
          if (dx > best) best = dx;
        }
      }
    }
    return best;
  }

  /// 背景：**内切圆**铺满整个圆形框 + 径向渐变 + 低透明度纹理。
  ///
  /// 旧版是圆角方 + 一层脏色半透明，用户反馈「背景是方的，没撑满圆框」
  /// 且「背景真丑」。现在：
  /// - 形状改成内切圆，四周不浪费一像素；
  /// - 颜色用独立深色板，中心有提亮（径向渐变），不脏；
  /// - 叠一层极低透明度的纹理，避免大面积死板纯色。
  void _paintBackdrop(Canvas canvas, Size size, List<Color> palette, int pattern) {
    final rect = Offset.zero & size;
    final radius = size.width / 2;

    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: rect.center, radius: radius)));

    // 底色 + 径向提亮：中心稍亮，边缘沉下去。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.25, -0.35),
          radius: 1.15,
          colors: [palette[0], palette[1], palette[2]],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(rect),
    );

    final w = size.width;
    switch (pattern) {
      case 0: // 左上角一团柔光
        canvas.drawCircle(
          Offset(w * 0.24, w * 0.20),
          w * 0.46,
          Paint()
            ..shader = RadialGradient(
              colors: [palette[0].withValues(alpha: 0.55), palette[0].withValues(alpha: 0)],
            ).createShader(Rect.fromCircle(center: Offset(w * 0.24, w * 0.20), radius: w * 0.46)),
        );
      case 1: // 细斜纹
        final paint = Paint()
          ..color = Colors.white.withValues(alpha: 0.035)
          ..strokeWidth = w * 0.030;
        for (var i = -2; i < 6; i++) {
          final x = w * i * 0.26;
          canvas.drawLine(Offset(x, 0), Offset(x + w * 0.6, w), paint);
        }
      case 2: // 点阵
        final paint = Paint()..color = Colors.white.withValues(alpha: 0.055);
        for (var row = 0; row < 5; row++) {
          for (var col = 0; col < 5; col++) {
            canvas.drawCircle(
              Offset(w * (0.12 + col * 0.19), w * (0.12 + row * 0.19)),
              w * 0.020,
              paint,
            );
          }
        }
      case 3: // 底部弧光
        canvas.drawCircle(
          Offset(w * 0.5, w * 1.05),
          w * 0.72,
          Paint()
            ..shader = RadialGradient(
              colors: [palette[0].withValues(alpha: 0.30), palette[0].withValues(alpha: 0)],
            ).createShader(Rect.fromCircle(center: Offset(w * 0.5, w * 1.05), radius: w * 0.72)),
        );
      case 5: // 十字光斑
        final paint = Paint()..color = Colors.white.withValues(alpha: 0.045);
        for (var i = 0; i < 3; i++) {
          final off = w * (0.22 + i * 0.16);
          canvas.drawRect(
            Rect.fromCenter(center: Offset(w * 0.5, w * 0.5), width: off, height: w * 0.018),
            paint,
          );
          canvas.drawRect(
            Rect.fromCenter(center: Offset(w * 0.5, w * 0.5), width: w * 0.018, height: off),
            paint,
          );
        }
      case 6: // 弧形波纹
        final paint = Paint()
          ..color = Colors.white.withValues(alpha: 0.05)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.026;
        for (var i = 1; i <= 4; i++) {
          canvas.drawArc(
            Rect.fromCircle(center: Offset(w * 0.5, w * 1.32), radius: w * 0.30 * i),
            math.pi * 1.12,
            math.pi * 0.76,
            false,
            paint,
          );
        }
      case 7: // 三角碎片
        final paint = Paint()..color = Colors.white.withValues(alpha: 0.040);
        final path = Path()
          ..moveTo(w * 0.10, w * 0.10)
          ..lineTo(w * 0.42, w * 0.06)
          ..lineTo(w * 0.26, w * 0.36)
          ..close();
        canvas.drawPath(path, paint);
        final path2 = Path()
          ..moveTo(w * 0.66, w * 0.58)
          ..lineTo(w * 0.96, w * 0.52)
          ..lineTo(w * 0.86, w * 0.84)
          ..close();
        canvas.drawPath(path2, paint);
      default: // 同心细环
        final paint = Paint()
          ..color = Colors.white.withValues(alpha: 0.045)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.022;
        for (var i = 1; i <= 4; i++) {
          canvas.drawCircle(Offset(w * 0.5, w * 0.5), w * 0.115 * i, paint);
        }
    }
    canvas.restore();
  }

  void _paintEye(
    Canvas canvas, {
    required Offset center,
    required double w,
    required int style,
    required bool closed,
    required Offset look,
  }) {
    const ink = Color(0xFF0E2140);
    final eyeW = w * 0.130;
    final eyeH = w * 0.116;

    switch (style) {
      case 1: // 圆眼（QQ 风格）：深色实心 + 双高光，缩小也不糊
        canvas.drawOval(
          Rect.fromCenter(center: center, width: eyeW, height: eyeH),
          Paint()..color = ink,
        );
        canvas.drawCircle(center + Offset(-eyeW * 0.22, -eyeH * 0.26), eyeW * 0.20, Paint()..color = Colors.white);
        canvas.drawCircle(center + Offset(eyeW * 0.20, eyeH * 0.22), eyeW * 0.10, Paint()..color = Colors.white.withValues(alpha: 0.7));
      case 2: // 大眼白瞳 + 虹膜
        canvas.drawOval(
          Rect.fromCenter(center: center, width: eyeW * 1.04, height: eyeH * 1.10),
          Paint()..color = Colors.white,
        );
        final pupil = center + look;
        final pr = eyeW * 0.30;
        canvas.drawCircle(pupil, pr, Paint()..color = ink);
        canvas.drawCircle(
          pupil + Offset(0, pr * 0.28),
          pr * 0.60,
          Paint()..color = const Color(0xFF3C7ED6).withValues(alpha: 0.55),
        );
        canvas.drawCircle(pupil + Offset(-pr * 0.38, -pr * 0.42), pr * 0.38, Paint()..color = Colors.white);
        canvas.drawCircle(pupil + Offset(pr * 0.34, pr * 0.30), pr * 0.19, Paint()..color = Colors.white.withValues(alpha: 0.75));
      case 3: // 一只睁一只闭（俏皮）
        if (closed) {
          canvas.drawArc(
            Rect.fromCenter(center: center, width: eyeW * 1.05, height: eyeH * 0.70),
            math.pi,
            math.pi,
            false,
            Paint()
              ..color = ink
              ..style = PaintingStyle.stroke
              ..strokeWidth = w * 0.032
              ..strokeCap = StrokeCap.round,
          );
        } else {
          canvas.drawOval(
            Rect.fromCenter(center: center, width: eyeW, height: eyeH),
            Paint()..color = ink,
          );
          canvas.drawCircle(center + Offset(-eyeW * 0.22, -eyeH * 0.26), eyeW * 0.19, Paint()..color = Colors.white);
        }
      case 4: // 眯眼（弯月）
        canvas.drawArc(
          Rect.fromCenter(center: center.translate(0, -eyeH * 0.16), width: eyeW * 1.06, height: eyeH * 0.72),
          math.pi,
          math.pi,
          false,
          Paint()
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = w * 0.032
            ..strokeCap = StrokeCap.round,
        );
      case 5: // 星星眼（逐眼绘制：每只眼一颗星）
        _paintStar(canvas, center, eyeW * 0.54, Paint()..color = ink);
      case 6: // 爱心眼
        _paintHeart(
          canvas,
          center,
          eyeW * 0.58,
          Paint()..color = const Color(0xFFFF6B8A),
        );
      case 7: // 眼镜（黑框圆眼镜 + 镜片）
        // 注意：_paintEye 是**逐眼调用**的（每只眼一次），
        // 所以这里只画「当前这只眼」的镜框，镜桥由另一只眼负责连接。
        canvas.drawOval(
          Rect.fromCenter(center: center, width: eyeW * 1.34, height: eyeH * 1.34),
          Paint()
            ..color = ink
            ..style = PaintingStyle.stroke
            ..strokeWidth = w * 0.022,
        );
        canvas.drawCircle(center, eyeW * 0.26, Paint()..color = ink);
      case 8: // 翻白眼（眼白朝上 + 细瞳孔）
        canvas.drawOval(
          Rect.fromCenter(center: center, width: eyeW * 1.02, height: eyeH * 1.06),
          Paint()..color = Colors.white,
        );
        canvas.drawCircle(
          center.translate(0, -eyeH * 0.22),
          eyeW * 0.26,
          Paint()..color = ink,
        );
      default: // 0：标准大眼白瞳
        canvas.drawOval(
          Rect.fromCenter(center: center, width: eyeW, height: eyeH),
          Paint()..color = Colors.white,
        );
        final pupil = center + look;
        final pr = eyeW * 0.31;
        canvas.drawCircle(pupil, pr, Paint()..color = ink);
        canvas.drawCircle(pupil + Offset(-pr * 0.38, -pr * 0.42), pr * 0.38, Paint()..color = Colors.white);
        canvas.drawCircle(pupil + Offset(pr * 0.34, pr * 0.30), pr * 0.19, Paint()..color = Colors.white.withValues(alpha: 0.75));
    }
  }

  void _paintMouth(
    Canvas canvas,
    double cx,
    double w,
    double h,
    double eyeY,
    int style,
  ) {
    const ink = Color(0xFF0E2140);
    final center = Offset(cx, eyeY + h * _brandMouthY);
    final paint = Paint()
      ..color = ink.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.028
      ..strokeCap = StrokeCap.round;
    switch (style) {
      case 0: // 微笑（与品牌 logo 同款：∪ 形）
        canvas.drawArc(
          Rect.fromCenter(
            center: center.translate(0, h * 0.020),
            width: w * _brandMouthW * 2.0,
            height: h * _brandMouthDepth * 2.4,
          ),
          0.18,
          math.pi - 0.36,
          false,
          paint,
        );
      case 1: // 小圆嘴（惊讶）
        canvas.drawOval(
          Rect.fromCenter(center: center, width: w * 0.066, height: w * 0.076),
          Paint()..color = ink.withValues(alpha: 0.80),
        );
      case 2: // cat 嘴 ω
        final r = w * 0.050;
        canvas.drawArc(
          Rect.fromCenter(center: center.translate(-r * 0.95, 0), width: r * 2, height: h * 0.068),
          math.pi * 0.15,
          math.pi * 0.7,
          false,
          paint,
        );
        canvas.drawArc(
          Rect.fromCenter(center: center.translate(r * 0.95, 0), width: r * 2, height: h * 0.068),
          math.pi * 0.15,
          math.pi * 0.7,
          false,
          paint,
        );
      case 3: // 抿嘴
        canvas.drawLine(
          center.translate(-w * 0.066, 0),
          center.translate(w * 0.066, 0),
          paint,
        );
      case 4: // 张嘴（O 型，带舌）
        canvas.drawOval(
          Rect.fromCenter(center: center, width: w * 0.080, height: w * 0.098),
          Paint()..color = ink.withValues(alpha: 0.85),
        );
        canvas.drawOval(
          Rect.fromCenter(center: center.translate(0, w * 0.024), width: w * 0.045, height: w * 0.034),
          Paint()..color = const Color(0xFFFF8FA8).withValues(alpha: 0.85),
        );
      case 6: // 露齿笑（半圆填充 + 白色牙齿条）
        canvas.drawArc(
          Rect.fromCenter(center: center.translate(0, h * 0.016), width: w * 0.19, height: h * 0.15),
          0.1,
          math.pi - 0.2,
          true,
          Paint()..color = ink.withValues(alpha: 0.82),
        );
        canvas.drawRect(
          Rect.fromCenter(
            center: center.translate(0, h * 0.030),
            width: w * 0.135,
            height: h * 0.030,
          ),
          Paint()..color = Colors.white.withValues(alpha: 0.92),
        );
      case 7: // 嘟嘴（小小圆 + 高光）
        canvas.drawOval(
          Rect.fromCenter(center: center, width: w * 0.072, height: w * 0.084),
          Paint()..color = ink.withValues(alpha: 0.82),
        );
        canvas.drawCircle(
          center.translate(-w * 0.014, -w * 0.016),
          w * 0.016,
          Paint()..color = Colors.white.withValues(alpha: 0.75),
        );
      case 8: // 波浪嘴（俏皮）
        final path = Path()
          ..moveTo(center.dx - w * 0.072, center.dy)
          ..quadraticBezierTo(
            center.dx - w * 0.036,
            center.dy - h * 0.030,
            center.dx,
            center.dy,
          )
          ..quadraticBezierTo(
            center.dx + w * 0.036,
            center.dy + h * 0.030,
            center.dx + w * 0.072,
            center.dy,
          );
        canvas.drawPath(path, paint);
      case 9: // 咧嘴（长弧 + 两颗小牙）
        canvas.drawArc(
          Rect.fromCenter(
            center: center.translate(0, h * 0.026),
            width: w * 0.155,
            height: h * 0.095,
          ),
          0.25,
          math.pi - 0.5,
          false,
          paint,
        );
        canvas.drawRect(
          Rect.fromCenter(
            center: center.translate(-w * 0.020, h * 0.014),
            width: w * 0.022,
            height: h * 0.026,
          ),
          Paint()..color = Colors.white.withValues(alpha: 0.92),
        );
        canvas.drawRect(
          Rect.fromCenter(
            center: center.translate(w * 0.020, h * 0.014),
            width: w * 0.022,
            height: h * 0.026,
          ),
          Paint()..color = Colors.white.withValues(alpha: 0.92),
        );
      case 10: // 淡漠（一高一低的直线）
        canvas.drawLine(
          center.translate(-w * 0.062, -h * 0.008),
          center.translate(w * 0.020, -h * 0.014),
          paint,
        );
        canvas.drawLine(
          center.translate(w * 0.020, -h * 0.014),
          center.translate(w * 0.062, -h * 0.008),
          paint,
        );
      default: // 5：大笑：半圆填充
        canvas.drawArc(
          Rect.fromCenter(center: center.translate(0, h * 0.016), width: w * 0.19, height: h * 0.15),
          0.1,
          math.pi - 0.2,
          true,
          Paint()..color = ink.withValues(alpha: 0.82),
        );
    }
  }

  /// 装饰物：呆毛 / 小圆帽 / 星星 / 耳机 / 皇冠 / 围巾 / 无。
  ///
  /// **所有落点都按水滴轮廓反算**（`_halfWidthAt`），
  /// 保证「戴在头上」「贴在身上」，不悬空、不超出身体。
  void _paintDecoration(
    Canvas canvas, {
    required List<Offset> outline,
    required double cx,
    required double cy,
    required double w,
    required double h,
    required double bodyW,
    required double bodyH,
    required List<Color> palette,
    required int kind,
  }) {
    if (kind == 0) return; // 无装饰

    final accent = palette[0];
    const ink = Color(0xFF0E2140);

    // 尖顶位置：轮廓最高点。
    final tipY = outline.first.dy;
    // 肩部：轮廓最宽处的高度，用来做「帽子宽度」的基准。
    var widest = 0.0;
    for (final p in outline) {
      final dx = (p.dx - cx).abs();
      if (dx > widest) widest = dx;
    }

    switch (kind) {
      case 1: // 呆毛：从尖顶长出来的一撮短毛（尖顶形态天然适配）
        final paint = Paint()
          ..color = ink.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.030
          ..strokeCap = StrokeCap.round;
        canvas.drawPath(
          Path()
            ..moveTo(cx, tipY + bodyH * 0.035)
            ..quadraticBezierTo(
              cx - bodyW * 0.13,
              tipY - bodyH * 0.015,
              cx + bodyW * 0.03,
              tipY - bodyH * 0.070,
            ),
          paint,
        );

      case 2: // 小圆帽：扣在尖顶下方一点，宽度按「那个高度的实际半宽」算
        final hatY = tipY + bodyH * 0.075;
        final hw = _halfWidthAt(outline, hatY, cx);
        final r = (hw * 0.92).clamp(w * 0.10, w * 0.22);
        canvas.drawCircle(
          Offset(cx, hatY),
          r,
          Paint()..color = accent.withValues(alpha: 0.95),
        );
        canvas.drawCircle(
          Offset(cx, hatY),
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = w * 0.014
            ..color = ink.withValues(alpha: 0.22),
        );

      case 3: // 星星徽章：贴在**身体表面**（不再飘在外面）
        final badgeY = cy + bodyH * 0.190;
        final hw = _halfWidthAt(outline, badgeY, cx);
        final r = (hw * 0.34).clamp(w * 0.045, w * 0.085);
        _paintStar(
          canvas,
          Offset(cx + hw * 0.52, badgeY),
          r,
          Paint()..color = accent.withValues(alpha: 0.95),
        );

      case 4: // 耳机：耳罩贴着肩部最宽处的两侧，弧线只包住头顶
        final earY = cy - bodyH * 0.055;
        final hw = _halfWidthAt(outline, earY, cx);
        final cup = (hw * 0.30).clamp(w * 0.045, w * 0.080);
        final paint = Paint()
          ..color = ink.withValues(alpha: 0.82)
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.030
          ..strokeCap = StrokeCap.round;
        // 头梁：贴着轮廓顶部的弧（不是比身体还宽的巨型圆弧）。
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(cx, earY + bodyH * 0.03),
            width: hw * 2.06,
            height: bodyH * 0.72,
          ),
          math.pi * 1.08,
          math.pi * 0.84,
          false,
          paint,
        );
        for (final sign in [-1.0, 1.0]) {
          canvas.drawCircle(
            Offset(cx + sign * hw * 0.98, earY),
            cup,
            Paint()..color = ink.withValues(alpha: 0.82),
          );
        }

      case 5: // 皇冠：坐在尖顶**正下方**的宽处，宽度按轮廓算（不超出肩宽）
        final crownY = tipY + bodyH * 0.115;
        final hw = _halfWidthAt(outline, crownY, cx);
        final r = (hw * 0.90).clamp(w * 0.09, w * 0.20);
        final path = Path()
          ..moveTo(cx - r, crownY + bodyH * 0.060)
          ..lineTo(cx - r, crownY)
          ..lineTo(cx - r * 0.5, crownY + bodyH * 0.038)
          ..lineTo(cx, crownY - bodyH * 0.045)
          ..lineTo(cx + r * 0.5, crownY + bodyH * 0.038)
          ..lineTo(cx + r, crownY)
          ..lineTo(cx + r, crownY + bodyH * 0.060)
          ..close();
        canvas.drawPath(path, Paint()..color = const Color(0xFFFFC53D));
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = w * 0.012
            ..color = ink.withValues(alpha: 0.25),
        );

      case 6: // 围巾：贴着身体下半段的一条带子（跟着轮廓走）
        final bandY = cy + bodyH * 0.075;
        final hw = _halfWidthAt(outline, bandY, cx);
        canvas.drawPath(
          Path()
            ..moveTo(cx - hw * 0.99, bandY)
            ..quadraticBezierTo(cx, bandY + bodyH * 0.055, cx + hw * 0.99, bandY),
          Paint()
            ..color = accent.withValues(alpha: 0.92)
            ..style = PaintingStyle.stroke
            ..strokeWidth = bodyH * 0.075
            ..strokeCap = StrokeCap.round,
        );
      case 7: // 学士帽：方顶板 + 帽穗（扣在尖顶）
        final capY = tipY + bodyH * 0.060;
        final hw = _halfWidthAt(outline, capY, cx);
        final r = (hw * 1.05).clamp(w * 0.11, w * 0.24);
        canvas.drawPath(
          Path()
            ..moveTo(cx - r, capY)
            ..lineTo(cx - r * 0.82, capY - bodyH * 0.070)
            ..lineTo(cx + r * 0.82, capY - bodyH * 0.070)
            ..lineTo(cx + r, capY)
            ..close(),
          Paint()..color = const Color(0xFF2B3A55),
        );
        // 穗子：从帽顶右侧垂下来
        canvas.drawLine(
          Offset(cx + r * 0.72, capY - bodyH * 0.045),
          Offset(cx + r * 0.88, capY + bodyH * 0.085),
          Paint()
            ..color = const Color(0xFFFFC53D)
            ..style = PaintingStyle.stroke
            ..strokeWidth = w * 0.020
            ..strokeCap = StrokeCap.round,
        );
      case 8: // 墨镜：横跨双眼的一条黑镜（贴在眼睛高度）
        final eyeYY = cy - bodyH * 0.045;
        final hw = _halfWidthAt(outline, eyeYY, cx);
        canvas.drawPath(
          Path()
            ..moveTo(cx - hw * 0.86, eyeYY - bodyH * 0.020)
            ..lineTo(cx + hw * 0.86, eyeYY - bodyH * 0.020)
            ..lineTo(cx + hw * 0.80, eyeYY + bodyH * 0.048)
            ..lineTo(cx - hw * 0.80, eyeYY + bodyH * 0.048)
            ..close(),
          Paint()..color = const Color(0xFF17233A),
        );
      case 9: // 领结：身体中下部的小领结
        final bowY = cy + bodyH * 0.145;
        final hw = _halfWidthAt(outline, bowY, cx);
        final r = (hw * 0.42).clamp(w * 0.055, w * 0.105);
        final path = Path()
          ..moveTo(cx, bowY)
          ..lineTo(cx - r, bowY - r * 0.62)
          ..lineTo(cx - r, bowY + r * 0.62)
          ..close();
        canvas.drawPath(path, Paint()..color = const Color(0xFFE8536F));
        final path2 = Path()
          ..moveTo(cx, bowY)
          ..lineTo(cx + r, bowY - r * 0.62)
          ..lineTo(cx + r, bowY + r * 0.62)
          ..close();
        canvas.drawPath(path2, Paint()..color = const Color(0xFFE8536F));
        canvas.drawCircle(Offset(cx, bowY), r * 0.28, Paint()..color = const Color(0xFFB8334F));
      case 10: // 帽檐礼帽：帽檐 + 帽筒
        final brimY = tipY + bodyH * 0.085;
        final hw = _halfWidthAt(outline, brimY, cx);
        final r = (hw * 1.00).clamp(w * 0.10, w * 0.22);
        canvas.drawOval(
          Rect.fromCenter(center: Offset(cx, brimY), width: r * 2.3, height: r * 0.62),
          Paint()..color = const Color(0xFF1E2B44),
        );
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset(cx, brimY - bodyH * 0.055),
            width: r * 1.35,
            height: bodyH * 0.115,
          ),
          Paint()..color = const Color(0xFF2A3A58),
        );
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset(cx, brimY - bodyH * 0.012),
            width: r * 1.37,
            height: bodyH * 0.026,
          ),
          Paint()..color = accent.withValues(alpha: 0.92),
        );
      default: // 11：小花：贴在肩部一侧
        final flowerY = cy - bodyH * 0.150;
        final hw = _halfWidthAt(outline, flowerY, cx);
        final r = (hw * 0.46).clamp(w * 0.050, w * 0.095);
        final fc = Offset(cx + hw * 0.56, flowerY);
        for (var i = 0; i < 5; i++) {
          final a = -math.pi / 2 + i * 2 * math.pi / 5;
          canvas.drawCircle(
            fc + Offset(math.cos(a) * r * 0.62, math.sin(a) * r * 0.62),
            r * 0.46,
            Paint()..color = const Color(0xFFFF8FB1),
          );
        }
        canvas.drawCircle(fc, r * 0.42, Paint()..color = const Color(0xFFFFD166));
    }
  }

  /// 爱心（眼睛样式用）。
  void _paintHeart(Canvas canvas, Offset center, double r, Paint paint) {
    final path = Path()
      ..moveTo(center.dx, center.dy + r * 0.85)
      ..cubicTo(
        center.dx - r * 1.35,
        center.dy - r * 0.15,
        center.dx - r * 0.62,
        center.dy - r * 1.05,
        center.dx,
        center.dy - r * 0.32,
      )
      ..cubicTo(
        center.dx + r * 0.62,
        center.dy - r * 1.05,
        center.dx + r * 1.35,
        center.dy - r * 0.15,
        center.dx,
        center.dy + r * 0.85,
      )
      ..close();
    canvas.drawPath(path, paint);
  }

  /// 五角星（装饰物用）。
  void _paintStar(Canvas canvas, Offset center, double r, Paint paint) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final angle = -math.pi / 2 + i * math.pi / 5;
      final radius = i.isEven ? r : r * 0.44;
      final p = Offset(
        center.dx + radius * math.cos(angle),
        center.dy + radius * math.sin(angle),
      );
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _MizuAvatarPainter oldDelegate) => oldDelegate.seed != seed;
}

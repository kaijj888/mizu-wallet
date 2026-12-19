/// 小额价格的**下标渲染**（`0.0000080855` → `0.0₅8086`）。
///
/// ## 为什么不能直接塞 Unicode 下标字符
///
/// [PriceNotation.plain] 用的是 U+2080–2089。这套码位在 Noto Sans SC /
/// Noto Sans CJK 全系 cmap 里**不存在**（用 fontTools 逐个字体查过，
/// 命中数 0），渲染出来是一排豆腐块 —— 上一版就是因为这个才退回
/// `8.086e-6` 的工程记法，但工程记法在中文语境里既不好读、也不像行情
/// 软件（TradingView / gmgn / 币安全部用下标）。
///
/// 所以这里**不用字形，自己排**：把前导零的个数当成一个更小的数字，
/// 字号缩到 0.72em、基线往下压 0.14em，跟着正文一起排版。任何字体都能
/// 画出来，缩放、加粗、换色全部跟随正文样式。
///
/// ## 为什么是自绘 `RenderBox` 而不是 `Text.rich + WidgetSpan`
///
/// WidgetSpan 版本能出图，但会让 `pumpAndSettle` 永不收敛（`Transform`
/// 参与 `PlaceholderAlignment.baseline` 的固有尺寸测量时，布局与基线
/// 互相等待），实测直接卡到 10 分钟超时。价格本来就是单行、不需要换行
/// 与省略号，直接排成 `RenderBox` 反而更快：一次布局、一次绘制，
/// 不经过 `RenderParagraph` 的整条排版管线。
///
/// 两个出口对应两种排版场景：
/// - [PriceText]：普通组件（列表、详情页大价格、图例）。
/// - [PriceGlyphs]：`CustomPainter` 里（右轴刻度、最新价胶囊、十字光标）。
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsConfiguration;

import '../core/price_notation.dart';

/// 下标字号相对正文的比例。0.72 是实测在 10–30px 各档都不糊的下限：
/// 再小（0.6）在 9.5px 轴字上只有 5.7px，`5` 和 `6` 分不清。
const double _kSubScale = 0.72;

/// 下标基线相对正文基线的下移量（正文 font-size 的比例）。
///
/// 0.16em 是对着 TradingView / gmgn 的截图比出来的：再小（0.10）读起来
/// 像「字号不齐」，再大（0.22）下标底部会顶出正文的下伸部，行高被撑高。
const double _kSubDrop = 0.16;

class _Piece {
  const _Piece(this.text, {required this.sub});
  final String text;
  final bool sub;
}

/// 常规量级（≥ 1e-4）的定点写法：≥1 留两位小数，<1 按有效数字。
String _plainFixed(double v, int digits) {
  if (v == 0) return '0';
  final a = v.abs();
  if (a >= 1e6) return v.toStringAsFixed(0);
  if (a >= 1) return _trimZeros(v.toStringAsFixed(2));
  final s = v.toStringAsPrecision(digits.clamp(1, 10));
  // 极小值上 `toStringAsPrecision` 会切成科学记数，退回定点。
  if (s.contains('e') || s.contains('E')) return _trimZeros(v.toStringAsFixed(8));
  return _trimZeros(s);
}

String _trimZeros(String s) {
  if (!s.contains('.')) return s;
  var out = s;
  while (out.endsWith('0')) {
    out = out.substring(0, out.length - 1);
  }
  if (out.endsWith('.')) out = out.substring(0, out.length - 1);
  return out;
}

/// 把价格拆成「前缀 / 下标数字 / 尾数 / 单位」四段。
List<_Piece> _piecesFor(double value, int digits, String? suffix) {
  final notation = PriceNotation.of(value, significantDigits: digits);
  final out = <_Piece>[];
  if (!notation.subscripted) {
    // 非下标档（≥ 1e-4）不能直接甩 `linear`：它是 10 位定点小数，
    // `0.0120366` 会显示成 `0.0120366385`，把列表卡片的右侧挤满。
    // 价格到这个量级，4 位有效数字已经远超实际精度。
    out.add(_Piece(_plainFixed(value, digits), sub: false));
  } else {
    out
      ..add(_Piece('${notation.sign}${notation.head}', sub: false))
      ..add(_Piece('${notation.zeroCount}', sub: true))
      ..add(_Piece(notation.tail, sub: false));
  }
  if (suffix != null && suffix.isNotEmpty) {
    out.add(_Piece(suffix, sub: false));
  }
  return out;
}

/// 价格文本组件：自动使用下标记法。
///
/// ```dart
/// PriceText(coin.priceSui, style: AppType.display)
/// ```
///
/// [digits] 是**有效数字位数**（只对下标记法生效）：右轴刻度用 3，
/// 详情页大价格用 5，列表卡片用 4。
class PriceText extends LeafRenderObjectWidget {
  const PriceText(
    this.value, {
    super.key,
    this.style,
    this.digits = 4,
    this.textAlign = TextAlign.left,
    this.suffix,
    this.semanticPrefix,
  });

  final double value;
  final TextStyle? style;
  final int digits;
  final TextAlign textAlign;

  /// 单位后缀（` SUI` / ` USD`）。跟着正文样式一起排，不单独设字号。
  final String? suffix;

  /// 无障碍朗读用前缀（如「现价」），不参与显示。
  final String? semanticPrefix;

  String get _semanticLabel {
    final notation = PriceNotation.of(value, significantDigits: digits);
    final prefix = semanticPrefix == null ? '' : '$semanticPrefix ';
    return '$prefix${notation.accessible}${suffix ?? ''}';
  }

  TextStyle _resolvedStyle(BuildContext context) =>
      DefaultTextStyle.of(context).style.merge(style);

  @override
  _PriceRenderObject createRenderObject(BuildContext context) =>
      _PriceRenderObject(
        value: value,
        digits: digits,
        style: _resolvedStyle(context),
        suffix: suffix,
        align: textAlign,
        scaler: MediaQuery.textScalerOf(context),
        semanticLabel: _semanticLabel,
      );

  @override
  void updateRenderObject(BuildContext context, _PriceRenderObject ro) {
    ro
      ..value = value
      ..digits = digits
      ..style = _resolvedStyle(context)
      ..suffix = suffix
      ..align = textAlign
      ..scaler = MediaQuery.textScalerOf(context)
      ..semanticLabel = _semanticLabel;
  }
}

class _PriceRenderObject extends RenderBox {
  _PriceRenderObject({
    required double value,
    required int digits,
    required TextStyle style,
    required String? suffix,
    required TextAlign align,
    required TextScaler scaler,
    required String semanticLabel,
  })  : _value = value,
        _digits = digits,
        _style = style,
        _suffix = suffix,
        _align = align,
        _scaler = scaler,
        _semanticLabel = semanticLabel;

  double _value;
  int _digits;
  TextStyle _style;
  String? _suffix;
  TextAlign _align;
  TextScaler _scaler;
  String _semanticLabel;

  PriceGlyphs? _glyphs;

  set value(double v) {
    if (v == _value) return;
    _value = v;
    _glyphs = null;
    markNeedsLayout();
  }

  set digits(int v) {
    if (v == _digits) return;
    _digits = v;
    _glyphs = null;
    markNeedsLayout();
  }

  set style(TextStyle v) {
    if (v == _style) return;
    _style = v;
    _glyphs = null;
    markNeedsLayout();
  }

  set suffix(String? v) {
    if (v == _suffix) return;
    _suffix = v;
    _glyphs = null;
    markNeedsLayout();
  }

  set align(TextAlign v) {
    if (v == _align) return;
    _align = v;
    markNeedsPaint();
  }

  set scaler(TextScaler v) {
    if (v == _scaler) return;
    _scaler = v;
    _glyphs = null;
    markNeedsLayout();
  }

  set semanticLabel(String v) {
    if (v == _semanticLabel) return;
    _semanticLabel = v;
    markNeedsSemanticsUpdate();
  }

  PriceGlyphs get _g => _glyphs ??= PriceGlyphs.of(
        _value,
        _style.copyWith(fontSize: _scaler.scale(_style.fontSize ?? 14)),
        digits: _digits,
        suffix: _suffix,
      );

  @override
  void performLayout() {
    final g = _g;
    size = constraints.constrain(Size(g.width, g.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final g = _g;
    final dx = switch (_align) {
      TextAlign.center => (size.width - g.width) / 2,
      TextAlign.right || TextAlign.end => size.width - g.width,
      _ => 0.0,
    };
    g.paint(context.canvas, offset + Offset(dx, (size.height - g.height) / 2));
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..label = _semanticLabel
      // 光设 label 不设 textDirection 会触发 framework 断言
      // （`SemanticsData` 要求有方向，否则读屏器不知道从左还是从右念）。
      ..textDirection = TextDirection.ltr;
  }
}

/// `CustomPainter` 用的价格字形。
///
/// 预先 `layout()` 好各段，`paint` 时只做 `offset + paint`。构造一次可以
/// 用很多帧（轴刻度在平移时基本不变），配合 `Map<String, PriceGlyphs>`
/// 缓存后，一帧里没有一次文字排版。
class PriceGlyphs {
  PriceGlyphs._(this._parts, this.width, this.height, this._baseline);

  final List<_GlyphPart> _parts;
  final double width;
  final double height;

  /// 正文基线相对顶部的偏移，供调用方做基线对齐。
  final double _baseline;

  /// [digits] 为有效数字位数；[style] 决定字号 / 颜色 / 字重。
  factory PriceGlyphs.of(
    double value,
    TextStyle style, {
    int digits = 3,
    String? suffix,
  }) {
    final subStyle = style.copyWith(
      fontSize: (style.fontSize ?? 12) * _kSubScale,
      height: 1.0,
      letterSpacing: (style.letterSpacing ?? 0) * _kSubScale,
    );
    final drop = (style.fontSize ?? 12) * _kSubDrop;

    // 第一遍：只排版，拿到正文基线。
    //
    // 下标不能「下移一个固定像素」—— 小字号的行高更小，它自己的基线本来就
    // 比正文高，直接 +drop 出来是**上标**。必须先把小字的基线对齐到正文
    // 基线，再统一下沉 drop，才是真正的下标。
    final laid = <(TextPainter, bool)>[];
    double? baseAscent;
    for (final p in _piecesFor(value, digits, suffix)) {
      if (p.text.isEmpty) continue;
      final tp = TextPainter(
        text: TextSpan(text: p.text, style: p.sub ? subStyle : style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      laid.add((tp, p.sub));
      if (!p.sub) {
        baseAscent ??= tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
      }
    }
    // 退化情形（整串都是下标）：拿字号估一个基线。
    final baseline = baseAscent ?? (style.fontSize ?? 12) * 0.8;

    // 第二遍：按下标规则算 dy 并累加宽度。
    final parts = <_GlyphPart>[];
    var x = 0.0;
    var bottom = 0.0;
    for (final (tp, isSub) in laid) {
      final dy = isSub
          ? baseline -
              tp.computeDistanceToActualBaseline(TextBaseline.alphabetic) +
              drop
          : 0.0;
      parts.add(_GlyphPart(tp, x, dy));
      x += tp.width;
      final h = dy + tp.height;
      if (h > bottom) bottom = h;
    }

    return PriceGlyphs._(parts, x, bottom <= 0 ? 1 : bottom, baseline);
  }

  /// 正文基线 y（相对自身顶部）。
  double get baseline => _baseline;

  ui.Size get size => ui.Size(width, height);

  void paint(Canvas canvas, Offset at) {
    for (final part in _parts) {
      part.painter.paint(canvas, Offset(at.dx + part.dx, at.dy + part.dy));
    }
  }

  /// 以「垂直中心对齐到 [center]」的方式绘制（价格胶囊用）。
  void paintCentered(Canvas canvas, Offset at, double center) =>
      paint(canvas, Offset(at.dx, center - height / 2));
}

class _GlyphPart {
  const _GlyphPart(this.painter, this.dx, this.dy);
  final TextPainter painter;
  final double dx;
  final double dy;
}

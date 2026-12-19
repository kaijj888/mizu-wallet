import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/currency.dart';
import '../core/models.dart';
import '../core/onchain/live_swap_feed.dart';
import '../core/price_history.dart';
import '../core/price_service.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

/// 价格走势图：平滑曲线 + 面积渐变 + 网格 + 拖动十字线。
///
/// 三件事决定成败：
/// 1. 曲线必须平滑且不过冲（单调三次插值，控制点按像素斜率算）；
/// 2. 必须有参照系：右侧价格刻度、底部时间轴、区间高低点；
/// 3. 必须能按着看：拖动出十字线，实时读该点价格与时间。
class PriceChart extends StatefulWidget {
  const PriceChart({
    super.key,
    required this.series,
    this.height = 168,
    this.color,
    this.showAxis = true,
    this.interactive = true,
    this.lineWidth = 2.2,
    this.showReadout = true,
    this.gridColor,
    this.textColor,
    this.surfaceColor,
    this.valueLabel,
  });

  final PriceSeries series;
  final double height;

  /// 不传则按区间首尾涨跌取色（涨红跌绿）。
  final Color? color;
  final bool showAxis;
  final bool interactive;
  final double lineWidth;
  final bool showReadout;

  /// 网格线颜色。不传用主题的 `tone.line`。
  ///
  /// 钱包首页的 hero 是**蓝色渐变**背景，主题的深色网格线画上去几乎看不见，
  /// 所以那里要显式传一个半透明白。
  final Color? gridColor;

  /// 坐标轴文字颜色。不传用主题的 `tone.textFaint`。
  final Color? textColor;

  /// 曲线光点的描边色（用来和背景融在一起）。不传用主题的 `tone.surface`。
  ///
  /// 蓝色渐变背景上传 `Colors.transparent` 即可 —— 光点变成实心圆点，
  /// 不会出现一圈和背景打架的深色描边。
  final Color? surfaceColor;

  /// 数值格式化。默认按 USD（`Money.price`，随全局法币换算）。
  ///
  /// Sui 长尾币只有 SUI 计价的链上价、拿不到可信 USD 汇率时，
  /// 调用方传自己的格式化（带 SUI 单位），宁可少一个换算，也不冒充美元。
  final String Function(double value)? valueLabel;

  @override
  State<PriceChart> createState() => _PriceChartState();
}

class _PriceChartState extends State<PriceChart> with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 640),
  )..forward();

  int? _activeIndex;

  @override
  void didUpdateWidget(covariant PriceChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.series, widget.series)) {
      _activeIndex = null;
      // ⚠️ **只有换了周期才重播入场动画**。
      //
      // 之前只要序列对象变了就 `forward(from: 0)`，于是：
      // 下拉刷新 → 重新拉一次数据 → 序列是新对象 → 动画从头播 →
      // 曲线整个重画一遍 → 用户看到「K 线跳了3次」。
      //
      // 但「换了周期」和「刷新了同样的数据」对用户是完全不同的两件事：
      // 前者值得一个漂亮的入场动画，后者应该纹丝不动。
      // 所以这里用 `range` 判断 —— 只有区间真的变了才重播。
      if (oldWidget.series.range != widget.series.range) {
        _reveal.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final rising = widget.series.changePercent >= 0;
    // 涨红跌绿：走 tone.up / tone.down，与全 App 的行情色一致。
    final color = widget.color ?? (rising ? tone.up : tone.down);
    final points = PriceHistory.downsample(widget.series.points);
    final axisWidth = widget.showAxis ? 46.0 : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final plotWidth = math.max(1.0, width - axisWidth);
        return SizedBox(
          height: widget.height,
          width: width,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) => _updateActive(event.localPosition.dx, plotWidth, points.length),
                  onPointerMove: (event) => _updateActive(event.localPosition.dx, plotWidth, points.length),
                  onPointerUp: (_) => setState(() => _activeIndex = null),
                  onPointerCancel: (_) => setState(() => _activeIndex = null),
                  child: AnimatedBuilder(
                    animation: _reveal,
                    builder: (context, _) => CustomPaint(
                      painter: _ChartPainter(
                        points: points,
                        color: color,
                        gridColor: widget.gridColor ?? tone.line,
                        textColor: widget.textColor ?? tone.textFaint,
                        surface: widget.surfaceColor ?? tone.surface,
                        progress: Curves.easeOutCubic.transform(_reveal.value),
                        activeIndex: _activeIndex,
                        showAxis: widget.showAxis,
                        lineWidth: widget.lineWidth,
                        range: widget.series.range,
                        high: widget.series.high,
                        low: widget.series.low,
                        valueLabel: widget.valueLabel,
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.showReadout && widget.interactive && _activeIndex != null)
                _Tooltip(
                  left: (plotWidth * (_activeIndex! / math.max(1, points.length - 1))).clamp(0.0, math.max(0.0, plotWidth - 96)).toDouble(),
                  point: points[_activeIndex!.clamp(0, points.length - 1)],
                  range: widget.series.range,
                  color: color,
                  valueLabel: widget.valueLabel,
                ),
            ],
          ),
        );
      },
    );
  }

  void _updateActive(double dx, double plotWidth, int count) {
    if (!widget.interactive || count < 2) return;
    final ratio = (dx / plotWidth).clamp(0.0, 1.0);
    final index = (ratio * (count - 1)).round().clamp(0, count - 1);
    if (index != _activeIndex) setState(() => _activeIndex = index);
  }
}

/// 拖动时的手指气泡：显示该点的价格与时间，避开曲线本身。
class _Tooltip extends StatelessWidget {
  const _Tooltip({
    required this.left,
    required this.point,
    required this.range,
    required this.color,
    this.valueLabel,
  });
  final double left;
  final PricePoint point;
  final ChartRange range;
  final Color color;

  /// 与 [PriceChart.valueLabel] 一致的自定义格式化；空则按 USD。
  final String Function(double value)? valueLabel;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Positioned(
      left: left,
      top: 0,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.tight, vertical: AppSpace.hair),
          decoration: BoxDecoration(
            color: tone.surfaceAlt,
            borderRadius: BorderRadius.circular(AppRadius.xs),
            border: Border.all(color: color.withValues(alpha: 0.35)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 8, offset: const Offset(0, 2))],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 4, height: 4, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 5),
              Text(
                valueLabel?.call(point.value) ?? Money.price(point.value),
                style: context.figure(11, weight: FontWeight.w800, color: tone.text),
              ),
              const SizedBox(width: 5),
              Text(
                formatChartTime(point.time, range),
                style: AppType.micro.copyWith(color: tone.textFaint),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String formatChartTime(DateTime time, ChartRange range) {
  String two(int v) => v.toString().padLeft(2, '0');
  return switch (range) {
    ChartRange.h1 || ChartRange.d1 => '${two(time.hour)}:${two(time.minute)}',
    ChartRange.w1 || ChartRange.m1 => '${time.month}/${time.day}',
    ChartRange.y1 => '${time.year % 100}/${time.month}',
  };
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.points,
    required this.color,
    required this.gridColor,
    required this.textColor,
    required this.surface,
    required this.progress,
    required this.activeIndex,
    required this.showAxis,
    required this.lineWidth,
    required this.range,
    required this.high,
    required this.low,
    this.valueLabel,
  });

  final List<PricePoint> points;
  final Color color;
  final Color gridColor;
  final Color textColor;
  final Color surface;
  final double progress;
  final int? activeIndex;
  final bool showAxis;
  final double lineWidth;
  final ChartRange range;
  final double high;
  final double low;

  /// 自定义数值刻度格式（SUI 计价等场景）；空则按 USD 换算。
  final String Function(double value)? valueLabel;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final axisWidth = showAxis ? 46.0 : 0.0;
    final padTop = 8.0;
    final padBottom = showAxis ? 17.0 : 0.0;
    final plot = Rect.fromLTRB(0, padTop, size.width - axisWidth, size.height - padBottom);
    if (plot.width < 8 || plot.height < 8) return;

    var min = points.first.value;
    var max = points.first.value;
    for (final p in points) {
      if (p.value < min) min = p.value;
      if (p.value > max) max = p.value;
    }
    if (max - min < 1e-9) {
      final pad = math.max(max.abs() * 0.002, 1e-9);
      min -= pad;
      max += pad;
    }
    // 上下各留 14% 呼吸空间，曲线不贴边。
    final span = max - min;
    min -= span * 0.14;
    max += span * 0.14;
    final rangeSpan = max - min;

    double xOf(int i) => plot.left + plot.width * (i / (points.length - 1));
    double yOf(double value) => plot.bottom - plot.height * ((value - min) / rangeSpan);

    _paintGrid(canvas, size, plot, min, max, xOf);

    // 曲线：按进度从左往右裁剪，形成「实时绘制」的入场感。
    final linePath = _smoothPath(points, xOf, yOf);
    final fillPath = Path.from(linePath)
      ..lineTo(plot.right, plot.bottom)
      ..lineTo(plot.left, plot.bottom)
      ..close();

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(plot.left - 1, plot.top - 12, plot.left + plot.width * progress + 1, plot.bottom + 1));
    canvas.drawPath(
      fillPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.24), color.withValues(alpha: 0.015)],
        ).createShader(plot),
    );
    canvas.drawPath(
      linePath,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = lineWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();

    // 最新价光点（等动画结束后出现）
    if (progress > 0.985) {
      final dot = Offset(xOf(points.length - 1), yOf(points.last.value));
      canvas.drawCircle(dot, 9, Paint()..color = color.withValues(alpha: 0.16));
      canvas.drawCircle(dot, 3.6, Paint()..color = color);
      canvas.drawCircle(
        dot,
        3.6,
        Paint()
          ..color = surface
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    // 十字线
    final index = activeIndex;
    if (index != null && index >= 0 && index < points.length) {
      final x = xOf(index);
      final y = yOf(points[index].value);
      canvas.drawLine(
        Offset(x, plot.top - 6),
        Offset(x, plot.bottom),
        Paint()
          ..color = textColor.withValues(alpha: 0.5)
          ..strokeWidth = 0.9,
      );
      canvas.drawCircle(Offset(x, y), 9, Paint()..color = color.withValues(alpha: 0.16));
      canvas.drawCircle(Offset(x, y), 3.8, Paint()..color = color);
      canvas.drawCircle(
        Offset(x, y),
        3.8,
        Paint()
          ..color = surface
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  void _paintGrid(Canvas canvas, Size size, Rect plot, double min, double max, double Function(int) xOf) {
    if (!showAxis) return;
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.75)
      ..strokeWidth = 0.7;
    for (var i = 0; i <= 2; i++) {
      final y = plot.top + plot.height * i / 2;
      _dashedLine(canvas, Offset(plot.left, y), Offset(plot.right, y), gridPaint);
    }
    // 右侧价格刻度：极简数字，不带货币符号（顶部已有完整价格）。
    for (var i = 0; i <= 2; i++) {
      final value = max - (max - min) * i / 2;
      final label = _tickLabel(value);
      final painter = _textPainter(label, TextStyle(fontSize: 9, color: textColor, fontWeight: FontWeight.w600));
      painter.paint(canvas, Offset(plot.right + 6, plot.top + plot.height * i / 2 - 5));
    }
    // 起始 / 中间 / 结束三个时间刻度
    for (final i in [0, points.length ~/ 2, points.length - 1]) {
      final label = formatChartTime(points[i].time, range);
      final painter = _textPainter(label, TextStyle(fontSize: 9, color: textColor, fontWeight: FontWeight.w600));
      final dx = (xOf(i) - painter.width / 2).clamp(0.0, math.max(0.0, plot.right - painter.width)).toDouble();
      painter.paint(canvas, Offset(dx, size.height - 12));
    }
  }

  String _tickLabel(double value) {
    final custom = valueLabel;
    if (custom != null) return custom(value);
    final converted = Money.convert(value);
    if (converted.abs() >= 1000000) return '${(converted / 1000000).toStringAsFixed(1)}M';
    if (converted.abs() >= 10000) return '${(converted / 1000).toStringAsFixed(1)}K';
    if (converted.abs() >= 100) return converted.toStringAsFixed(0);
    if (converted.abs() >= 1) return converted.toStringAsFixed(2);
    if (converted.abs() >= 0.01) return converted.toStringAsFixed(3);
    return converted.toStringAsPrecision(3);
  }

  /// 单调三次插值：控制点按相邻段像素斜率推，并做单调性钳制，避免曲线冲出数据范围。
  Path _smoothPath(List<PricePoint> points, double Function(int) xOf, double Function(double) yOf) {
    final path = Path()..moveTo(xOf(0), yOf(points.first.value));
    final n = points.length;
    for (var i = 0; i < n - 1; i++) {
      final x1 = xOf(i), y1 = yOf(points[i].value);
      final x2 = xOf(i + 1), y2 = yOf(points[i + 1].value);
      final dx = math.max(0.001, x2 - x1);
      final segment = (y2 - y1) / dx;
      final slope1 = i == 0 ? segment : (y2 - yOf(points[i - 1].value)) / math.max(0.001, x2 - xOf(i - 1));
      final slope2 = i == n - 2 ? segment : (yOf(points[i + 2].value) - y1) / math.max(0.001, xOf(i + 2) - x1);
      final m1 = _limitSlope(slope1, segment);
      final m2 = _limitSlope(slope2, segment);
      final c1 = Offset(x1 + dx / 3, y1 + m1 * dx / 3);
      final c2 = Offset(x2 - dx / 3, y2 - m2 * dx / 3);
      path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, x2, y2);
    }
    return path;
  }

  /// Fritsch–Carlson 的简化版：斜率与割线反号或超过 3 倍时压回去。
  double _limitSlope(double slope, double segment) {
    if (segment == 0) return 0;
    final limit = segment * 3;
    final lo = math.min(0.0, limit);
    final hi = math.max(0.0, limit);
    return slope.clamp(lo, hi);
  }

  void _dashedLine(Canvas canvas, Offset from, Offset to, Paint paint) {
    const dash = 3.0;
    const gap = 4.0;
    final total = (to - from).distance;
    if (total <= 0) return;
    final direction = (to - from) / total;
    var drawn = 0.0;
    while (drawn < total) {
      final end = math.min(drawn + dash, total);
      canvas.drawLine(from + direction * drawn, from + direction * end, paint);
      drawn = end + gap;
    }
  }

  TextPainter _textPainter(String text, TextStyle style) => TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();

  @override
  bool shouldRepaint(covariant _ChartPainter old) =>
      old.progress != progress ||
      old.activeIndex != activeIndex ||
      !identical(old.points, points) ||
      old.color != color ||
      old.range != range ||
      old.lineWidth != lineWidth;
}

/// 迷你走势线：只画曲线和渐变填充，无坐标轴。嵌在 Hero / 列表行里用。
/// 自动拉 1 天 K 线并缓存，失败时静默隐藏（不占位、不报错）。
class MiniSparkline extends StatefulWidget {
  const MiniSparkline({
    super.key,
    required this.symbol,
    this.coingeckoId,
    this.height = 32,
    this.width = 84,
    this.color,
    this.range = ChartRange.d1,
    this.seriesOverride,
    this.gridColor,
    this.textColor,
    this.surfaceColor,
  });

  final String symbol;
  final String? coingeckoId;
  final double height;
  final double width;
  final Color? color;
  final ChartRange range;

  /// 外部直接指定曲线。
  ///
  /// 钱包首页的总资产走势图用的是**用户自己的资产历史**，
  /// 不是某个代币的价格曲线 —— 它自己算好后直接喂进来，
  /// 不能让这个组件再去拉一遍 SUI 价格。
  final PriceSeries? seriesOverride;

  /// 网格 / 文字 / 描边配色覆盖（画在非主题底色上时用）。
  final Color? gridColor;
  final Color? textColor;
  final Color? surfaceColor;

  @override
  State<MiniSparkline> createState() => _MiniSparklineState();
}

class _MiniSparklineState extends State<MiniSparkline> {
  PriceSeries? _series;

  @override
  void initState() {
    super.initState();
    if (widget.seriesOverride != null) {
      _series = widget.seriesOverride;
      return;
    }
    _series = PriceHistory.cached(widget.symbol, widget.range);
    if (_series == null) _load();
  }

  @override
  void didUpdateWidget(covariant MiniSparkline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.seriesOverride != null) {
      _series = widget.seriesOverride;
      return;
    }
    if (oldWidget.range != widget.range) {
      _series = PriceHistory.cached(widget.symbol, widget.range);
      if (_series == null) _load();
    }
  }

  Future<void> _load() async {
    final series = await PriceHistory.fetch(
      symbol: widget.symbol,
      coingeckoId: widget.coingeckoId,
      range: widget.range,
    );
    if (!mounted || series == null) return;
    setState(() => _series = series);
  }

  @override
  Widget build(BuildContext context) {
    final series = widget.seriesOverride ?? _series;
    if (series == null || series.isEmpty) {
      return SizedBox(width: widget.width, height: widget.height);
    }
    final rising = series.changePercent >= 0;
    final color = widget.color ?? (rising ? context.tone.up : context.tone.down);
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: PriceChart(
        series: series,
        height: widget.height,
        color: color,
        showAxis: false,
        interactive: false,
        showReadout: false,
        lineWidth: 1.7,
        gridColor: widget.gridColor,
        textColor: widget.textColor,
        surfaceColor: widget.surfaceColor,
      ),
    );
  }
}

/// 区间选择条（1时 / 1天 / 1周 / 1月 / 1年）。
class RangeSelector extends StatelessWidget {
  const RangeSelector({super.key, required this.value, required this.onChanged, this.compact = false});
  final ChartRange value;
  final ValueChanged<ChartRange> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tone.surfaceAlt,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final range in ChartRange.values)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(range),
              child: AnimatedContainer(
                duration: AppMotion.fast,
                curve: AppMotion.standard,
                padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 11, vertical: compact ? 4 : 5),
                decoration: BoxDecoration(
                  color: range == value ? tone.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.micro),
                  boxShadow: range == value
                      ? [BoxShadow(color: Colors.black.withValues(alpha: tone.isDark ? 0.30 : 0.06), blurRadius: 6, offset: const Offset(0, 1))]
                      : null,
                ),
                child: Text(
                  range.label,
                  style: TextStyle(
                    fontSize: compact ? 10.5 : 11.5,
                    fontWeight: range == value ? FontWeight.w800 : FontWeight.w600,
                    color: range == value ? tone.text : tone.textFaint,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 详情页用的大图表卡：最新价 + 区间涨跌 + 区间切换 + 曲线 + 高低点。
class PriceChartCard extends StatefulWidget {
  const PriceChartCard({
    super.key,
    required this.symbol,
    this.coingeckoId,
    this.initialRange = ChartRange.d1,
    this.height = 176,
    this.poolId,
    this.coinDecimals,
  });

  final String symbol;
  final String? coingeckoId;
  final ChartRange initialRange;
  final double height;

  /// Cetus 池子 id。给了就订阅这个池子的链上成交，把最新价接到曲线尾部。
  ///
  /// 为什么需要：交易所 K 线只覆盖上了 CEX 的币，Sui 长尾币根本没有；
  /// 而且即便有，交易所那根 15 分钟 K 线也要等收盘才更新，
  /// 用户盯着看盘时价格一动不动 —— 和假数据观感一样。
  final String? poolId;

  /// 代币精度（把链上原始量换算成人读的量，算价必须知道）。
  final int? coinDecimals;

  @override
  State<PriceChartCard> createState() => _PriceChartCardState();
}

class _PriceChartCardState extends State<PriceChartCard> {
  late ChartRange _range = widget.initialRange;
  PriceSeries? _series;
  bool _loading = true;

  /// 最近一笔链上成交换算出的 USD 价（null = 还没有实时数据）。
  double? _liveUsd;
  DateTime? _liveAt;
  StreamSubscription<LiveSwap>? _liveSub;

  @override
  void initState() {
    super.initState();
    _load();
    _listenLive();
  }

  @override
  void didUpdateWidget(covariant PriceChartCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.poolId != widget.poolId) {
      _liveSub?.cancel();
      _liveUsd = null;
      _liveAt = null;
      _listenLive();
    }
  }

  @override
  void dispose() {
    _liveSub?.cancel();
    super.dispose();
  }

  /// 订阅链上实时成交。
  ///
  /// 只在「知道池子 + 知道精度 + 拿得到 SUI 美元价」三条同时成立时才开，
  /// 否则宁可没有实时点，也不要画一个量纲错误的假价格。
  void _listenLive() {
    final poolId = widget.poolId;
    final decimals = widget.coinDecimals;
    if (poolId == null || poolId.isEmpty || decimals == null) return;
    LiveSwapHub.instance.registerPool(poolId, coinDecimals: decimals);
    _liveSub = LiveSwapHub.instance.streamFor(poolId).listen((swap) {
      final suiUsd = PriceService.cachedQuote(suiCoinType)?.usd ?? 0;
      if (suiUsd <= 0 || swap.price <= 0) return;
      if (!mounted) return;
      setState(() {
        _liveUsd = swap.price * suiUsd;
        _liveAt = swap.time;
      });
    });
  }

  /// 把实时价接到曲线尾部。
  ///
  /// 替换最后一个点（而不是追加）：交易所 K 线的最后一根是「正在走的这根」，
  /// 它的收盘价本来就该随成交变化。追加会让点数随时间无限增长，
  /// 而且区间涨跌幅的基准也会漂。
  /// 实时点是否还算「新鲜」。
  ///
  /// 池子可能几分钟都没成交（冷门币），这时最后一笔成交价仍然是最新价，
  /// 但超过 5 分钟就不再往曲线上挂 —— 挂上去等于告诉用户「现在就是这个价」，
  /// 而实际上市场已经换手过了。
  bool get _liveFresh {
    final at = _liveAt;
    if (at == null || _liveUsd == null) return false;
    return DateTime.now().difference(at) < const Duration(minutes: 5);
  }

  PriceSeries? _withLive(PriceSeries? base) {
    final live = _liveUsd;
    if (base == null || base.points.length < 2 || live == null || live <= 0) return base;
    if (!_liveFresh) return base;
    final points = <PricePoint>[...base.points];
    final last = points.removeLast();
    points.add(PricePoint(DateTime.now(), live, volume: last.volume));
    return PriceSeries(points: points, range: base.range, source: base.source);
  }

  Future<void> _load({bool force = false}) async {
    final cached = PriceHistory.cached(widget.symbol, _range);
    if (cached != null) {
      setState(() {
        _series = cached;
        _loading = false;
      });
    }
    final series = await PriceHistory.fetch(
      symbol: widget.symbol,
      coingeckoId: widget.coingeckoId,
      range: _range,
      force: force,
    );
    if (!mounted) return;
    setState(() {
      _series = series ?? _series;
      _loading = false;
    });
  }

  void _changeRange(ChartRange range) {
    if (range == _range) return;
    setState(() {
      _range = range;
      final cached = PriceHistory.cached(widget.symbol, range);
      _series = cached;
      _loading = cached == null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final series = _withLive(_series);
    final rising = (series?.changePercent ?? 0) >= 0;
    final color = rising ? tone.up : tone.down;
    // 与 GlassCard（非 elevated）保持完全一致的观感：
    // surface 底 + 1px 描边 + md 圆角。
    // 这里不直接复用 GlassCard，避免 widgets 之间形成 import 环
    // （common → address_screen → token_detail → price_chart）。
    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpace.inset, 14, 14, 12),
      decoration: BoxDecoration(
        color: tone.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: tone.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, header) {
              // 320dp 上「价格 + 5 个区间」放不下一行：给选择器最多 52% 宽度，
              // 超出时整体等比缩小，而不是把 Row 撑爆。
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(series == null ? '—' : Money.price(series.last), style: context.money(25, color: tone.text)),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Icon(
                              rising ? Icons.trending_up_rounded : Icons.trending_down_rounded,
                              size: AppControl.iconSm,
                              color: color,
                            ),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                series == null ? '—' : '${rising ? '+' : ''}${series.changePercent.toStringAsFixed(2)}%',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.figure(12, weight: FontWeight.w800, color: color),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _range.label,
                              style: AppType.micro.copyWith(color: tone.textFaint),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: header.maxWidth * 0.54),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: RangeSelector(value: _range, onChanged: _changeRange, compact: true),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: widget.height,
            child: series == null
                ? (_loading ? const _ChartSkeleton() : _empty(context))
                : PriceChart(series: series, height: widget.height),
          ),
          const SizedBox(height: 6),
          // 用 Wrap 而不是 Row：窄屏 + 大字号下三个元素一行放不下时自动换行，
          // 不会把卡片撑出 50px 的红色溢出条。
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _stat(context, context.tr('chart.high'), series == null ? '—' : Money.price(series.high), tone.up),
              _stat(context, context.tr('chart.low'), series == null ? '—' : Money.price(series.low), tone.down),
              if (series != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_liveFresh) ...[
                      Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(color: tone.success, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        context.tr('chart.live'),
                        style: AppType.micro.copyWith(color: tone.success, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      series.source,
                      style: AppType.micro.copyWith(color: tone.textFaint.withValues(alpha: 0.85)),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String label, String value, Color color) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 3, height: 9, decoration: BoxDecoration(color: color.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 5),
            Text(label, style: AppType.micro.copyWith(color: context.tone.textFaint)),
            const SizedBox(width: 3),
            Text(value, style: context.figure(10.5, weight: FontWeight.w800, color: context.tone.textSoft)),
          ],
        ),
      );

  Widget _empty(BuildContext context) {
    // 「拿不到 K 线」有三种完全不同的原因，旧版全说成「暂无数据」，
    // 用户看到的就是「你们钱包连 K 线都获取不了」。
    final kind = PriceHistory.marketKind(widget.symbol);
    final noMarket = kind == MarketKind.none;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            noMarket ? Icons.info_outline_rounded : Icons.show_chart_rounded,
            size: AppControl.iconXxl,
            color: context.tone.textFaint.withValues(alpha: 0.55),
          ),
          const SizedBox(height: AppSpace.micro),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              context.tr(noMarket ? 'chart.noPair' : 'chart.noData'),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppType.micro.copyWith(color: context.tone.textFaint),
            ),
          ),
          // 长尾币重试一万次也不会有交易对 —— 不给假按钮。
          if (!noMarket)
            TextButton(
              onPressed: () => _load(force: true),
              style: TextButton.styleFrom(minimumSize: const Size(0, 32), padding: const EdgeInsets.symmetric(horizontal: 10)),
              child: Text(context.tr('common.retry'), style: const TextStyle(fontSize: 11.5)),
            ),
        ],
      ),
    );
  }
}

/// 图表骨架：三条渐隐的占位线，比转圈更贴近最终形态。
class _ChartSkeleton extends StatefulWidget {
  const _ChartSkeleton();

  @override
  State<_ChartSkeleton> createState() => _ChartSkeletonState();
}

class _ChartSkeletonState extends State<_ChartSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) => CustomPaint(
        painter: _SkeletonPainter(tone.line.withValues(alpha: 0.35 + 0.35 * _pulse.value)),
      ),
    );
  }
}

class _SkeletonPainter extends CustomPainter {
  _SkeletonPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.8;
    for (var i = 0; i <= 2; i++) {
      final y = size.height * (0.18 + 0.32 * i);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    final path = Path()
      ..moveTo(0, size.height * 0.72)
      ..cubicTo(size.width * 0.25, size.height * 0.55, size.width * 0.45, size.height * 0.8, size.width * 0.62, size.height * 0.48)
      ..cubicTo(size.width * 0.78, size.height * 0.25, size.width * 0.9, size.height * 0.4, size.width, size.height * 0.3);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SkeletonPainter old) => old.color != color;
}

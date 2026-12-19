/// 打狗平台币详情页的专业 K 线（§五 手势与渲染重构）。
///
/// ## 这一版为什么几乎重写了
///
/// 用户原话：「图表很多问题，滑动不流畅，断触」。三个病灶都在**手势与
/// 重绘模型**上，不在数据：
///
/// 1. **每一帧都 setState 重建整张卡片**。旧版平移/长按读数时走
///    `setState`，于是 6 个 `AnimatedContainer` chip、OHLC 读数、周期条、
///    指标读数全部跟着重建 —— 手指每移动 8ms 就重排一次整棵子树，
///    掉帧是必然的。现在视图窗口与光标放在两个 `ChangeNotifier` 里，
///    手势只 `notifyListeners()`，**只有 `CustomPaint` 重绘**，widget 树
///    在整段手势里一次都不重建（`_Readout` 只在光标落在另一根蜡烛时重建）。
///
/// 2. **图表和页面滚动抢事件（这就是「断触」）**。旧版用
///    `onScaleStart/Update` 接单指平移，而 `ScaleGestureRecognizer` 的
///    平移容差和 `Scrollable` 的纵向拖拽容差都是 18dp：谁先越过阈值谁
///    赢，且是**运行期随机**的。于是在图表上纵向滑，有时页面滚、有时
///    被图表吃掉；滑到一半另一个识别器夺冠，当前手势直接被 cancel ——
///    观感就是「滑着滑着断了」。现在平移和缩放共用**一个**识别器
///    （`_ChartGestureRecognizer`）：两指必录取，单指只在横向位移明显
///    大于纵向时录取，纵向手势一律让给页面滚动。
///
/// 3. **右轴纵向拖动调比例**被删掉了。它同样是在滚动手势里抢纵向拖拽，
///    而且是全站唯一一个「手指落在轴上往上滑改的是比例不是滚动」的地方，
///    除了制造断触没有任何可发现性。纵向比例现在恒为自适应，视觉范围
///    由「好看刻度」决定，不再手调。
///
/// ## 其它补齐的地方
///
/// - **轴刻度取整到 1/2/2.5/5 × 10ⁿ**：旧版 4 条网格线的价位是
///   `hi - (hi-lo)*i/4`，平移时每帧都在变，右轴数字一直在抖，读数也
///   「不是人看的数」（`1.8734e-5`）。现在刻度是整档的，平移时只在跨档
///   那一帧变一次，和真实行情软件一致。
/// - **时间轴按整点对齐**：不再「把可见区间四等分」，而是找该周期下
///   对齐到整分/整点/整日的那几根，标签不重叠、不重复。
/// - **惯性滑动**：松手带 `FrictionSimulation` 减速，滑到底自动停。
/// - **切周期直接换**（不做淡入淡出）：两个周期是两份完全不同的蜡烛，
///   交叉淡化时旧图还在用新窗口的缩放/平移画，会闪出一帧「错误的切片」。
///   换周期本来就是一次点击的即时反馈，加动画只会让人觉得慢。
/// - **指标读数配色与线一致**：旧版图例里 MA5 写的是 `tone.warning`，
///   画的线却是 `ChartSeries.ma5`，颜色对不上 —— 看起来像两张图拼的。
/// - **副图有量纲**：成交量副图右上角标出可见区间的量纲上限，
///   MACD 保留零轴；`最大量` 也取整档，平移时柱子不会整体忽高忽低。
/// - **价格区间只按「看得见的蜡烛」算**：旧版为了连线不断，把窗口外各
///   多取一根一起参与 `high/low`，放大到 20 根时屏幕外那一根会把纵向
///   压掉 10%，蜡烛全挤在上半边。现在绘制多取一根、定区间只取可见的。
/// - **右轴文字缓存**：刻度取整后同一档数字会重复出现几十帧，`TextPainter`
///   直接复用，不再每帧重排七八段文字。
///
/// 数据仍然只画传入的 [LaunchCandle]：指标由
/// `launchpad_indicators.dart` 的纯函数计算，数据不足返回 null 直接断线，
/// **绝不补 0、不凑线、不造数**。
library;

import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show FrictionSimulation;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/launchpad_indicators.dart';
import '../core/launchpad_models.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'sheets.dart';
import 'subscript_price.dart';

const String _rangeKey = 'launchpad.chart.range.v1';
const String _indicatorKey = 'launchpad.chart.indicators.v1';

/// 右侧价格轴宽度。旧版 54 会被 `0.0000123` 这类长数字撑破（§四.4）；
/// 现在价格统一走科学计数大幅缩短，并给到 64 且右对齐，彻底不截断。
const double _axisWidth = 64.0;

/// 双指横向缩放的**最大放大**档：一屏 4 根。
///
/// 旧版给 12，而且 `_minSlotsForCount = min(12, count)` —— 只有 11 根数据的
/// 池子上，上下限都是 11，**双指捏合完全没反应**。用户说的「不能放大缩小」
/// 就是这里：不是手势没接上，是可缩放区间被数据量夹成了 0 宽。
/// 现在下限固定 4，与数据量无关。
const double _minSlots = 4.0;

/// 一屏最多槽位数（缩到最小 = 把全部历史压进一屏）。
const double _maxSlots = 900.0;

/// 右侧留白的最大槽位数（最右蜡烛可拖离右边缘，但不能无限拖）。
const double _maxRightPadSlots = 40.0;

/// 画布内「复位」胶囊的尺寸。与 [_LaunchCandlestickChartState._resetRect]
/// 必须是同一套数字，否则点了没反应 / 点空白也复位。
const double _resetChipW = 44.0;
const double _resetChipH = 18.0;

/// 默认可见槽位数。
const double _defaultSlots = 60.0;

/// 纵向价格轴缩放区间。1 = 自适应铺满；>1 蜡烛变高（放大价格轴）。
const double _minPriceZoom = 0.35;
const double _maxPriceZoom = 24.0;

/// 指标线配色：一个指标一条线，一族一个色系。
///
/// MA 暖（金→橙→深橙），EMA 冷（青→天蓝→蓝），BOLL 紫灰
/// （上紫 / 中灰 / 下淡紫），MA30 与 EMA50 加粗一档。
///
/// ⚠️ 图例必须用**这里的颜色**，不要用 `tone.warning` 之类语义色：
/// 旧版图例和线各写各的，同一个 MA5 显示成琥珀色、画出来是青色。
abstract final class ChartSeries {
  static const ma5 = Color(0xFFFFC53D);
  static const ma10 = Color(0xFFFF8A3D);
  static const ma30 = Color(0xFFD97706);
  static const ema12 = Color(0xFF22D3EE);
  static const ema26 = Color(0xFF38BDF8);
  static const ema50 = Color(0xFF60A5FA);
  static const bollUpper = Color(0xFFA78BFA);
  static const bollMiddle = Color(0xFF94A3B8);
  static const bollLower = Color(0xFFC4B5FD);
}

class LaunchCandlestickChart extends StatefulWidget {
  const LaunchCandlestickChart({
    super.key,
    required this.candlesByRange,
    this.initialRange = LaunchChartRange.m15,
    this.height = 240,
    this.title,
  });

  /// 各周期 K 线（链上成交事件聚合后的只读投影，或离线预览数据）。
  final Map<LaunchChartRange, List<LaunchCandle>> candlesByRange;

  /// 没有持久化记录时的默认周期。
  final LaunchChartRange initialRange;

  /// 绘图区高度（不含工具行、读数行、周期条、指标读数、提示）。
  final double height;

  /// 币名 / 代号：只用于全屏页的标题。为空则不显示「放大」入口。
  final String? title;

  @override
  State<LaunchCandlestickChart> createState() => _LaunchCandlestickChartState();
}

/// 一次性算好的指标结果，随周期/数据缓存，避免每帧重算。
class _IndicatorData {
  const _IndicatorData({
    required this.ma5,
    required this.ma10,
    required this.ma30,
    required this.ema12,
    required this.ema26,
    required this.ema50,
    required this.boll,
    required this.macd,
    required this.volMa5,
    required this.volMa10,
  });

  final List<double?> ma5;
  final List<double?> ma10;
  final List<double?> ma30;
  final List<double?> ema12;
  final List<double?> ema26;
  final List<double?> ema50;
  final BollingerBands boll;
  final MacdResult macd;

  /// 成交量的 5 / 10 根均线：只有柱子看不出「量在放大还是缩小」。
  final List<double?> volMa5;
  final List<double?> volMa10;
}

/// 视图窗口：唯一可变、且**不触发 widget 重建**的状态。
///
/// 平移/缩放只改这里的三个数并 `notifyListeners()`，`CustomPaint` 的
/// `repaint` 直接接在这上面 —— 整段手势里不会有一次 `setState`。
class _ChartViewport extends ChangeNotifier {
  /// 当前周期的根数。
  int count = 0;

  /// 一屏可见槽位数（含右侧留白之外的可见根数）。
  double slotsVisible = _defaultSlots;

  /// 视图右边缘落在哪根（可为小数，可超过最后一根=右侧留白）。
  double viewEnd = 0;

  /// 价格轴纵向缩放。1 = 按可见高低点自适应铺满；>1 蜡烛变高。
  ///
  /// 这是「调整蜡烛长短」的那根轴：TradingView 里双指上下张开就是它。
  /// 早先版本把它删了（当时挂在右轴的单指拖动上，会和页面滚动抢事件），
  /// 但**手势载体错了不等于功能该砍** —— 挂在双指纵向捏合上就不抢滚动了。
  double priceZoom = 1.0;

  /// 纵向平移，单位是「当前可视高度的倍数」。手指整体上下拖时改这个。
  double priceShift = 0.0;

  /// 绘图区像素宽度（不含右轴），由 LayoutBuilder 写入，不通知。
  double plotWidth = 1;

  double get slotWidth => plotWidth / slotsVisible;

  bool get isAtRightEdge => count > 0 && viewEnd >= count - 1;

  /// 视图是否被用户动过（用于决定要不要显示「复位」）。
  bool get isCustomised =>
      (priceZoom - 1).abs() > 0.01 || priceShift.abs() > 0.01;

  /// 换数据 / 换周期时重设窗口。
  ///
  /// [keepRight] 为真且只是**追加**了新蜡烛时，把窗口一起往右挪，
  /// 用户正贴着最新价看盘，新的一根不会跑到屏幕外。
  void configure(int n, {bool keepRight = false}) {
    final prev = count;
    count = n;
    if (prev == 0 || n < prev) {
      // 默认不铺满：60 根是「一屏能看清实体」的密度上限。数据只有 11 根时
      // 铺满会把蜡烛拉成 30px 宽的柱子，看起来像柱状图而不是 K 线。
      slotsVisible = math.min(n.toDouble(), _defaultSlots);
      viewEnd = n - 1 + math.min(3.0, slotsVisible * 0.06);
      priceZoom = 1;
      priceShift = 0;
    } else if (keepRight && n > prev) {
      viewEnd += (n - prev);
    }
    _clamp();
    notifyListeners();
  }

  /// 清掉根数（切周期时用），让下一次 [configure] 走「重设」分支。
  void clear() => count = 0;

  /// 按手指位移平移，返回实际生效的 `viewEnd` 变化量（被夹住时为 0）。
  double panByPixels(double dx) {
    if (count <= 0 || slotWidth <= 0) return 0;
    final before = viewEnd;
    viewEnd -= dx / slotWidth;
    _clamp();
    if (viewEnd != before) notifyListeners();
    return viewEnd - before;
  }

  /// 纵向平移价格轴。[dy] 是手指位移（向下为正）。
  void shiftPrice(double dy, double plotHeight) {
    if (plotHeight <= 0) return;
    // 手指往下拖 = 想看更高的价位 = 窗口上移。
    priceShift += dy / plotHeight / priceZoom;
    _clamp();
    notifyListeners();
  }

  /// 设置缩放。两个轴分开设，互不干扰。
  void setScale({double? slots, double? end, double? zoom, double? shift}) {
    if (slots != null) slotsVisible = slots;
    if (end != null) viewEnd = end;
    if (zoom != null) priceZoom = zoom;
    if (shift != null) priceShift = shift;
    _clamp();
    notifyListeners();
  }

  /// 回到「最新 + 自适应价格轴」。
  void resetView() {
    if (count <= 0) return;
    slotsVisible = math.min(count.toDouble(), _defaultSlots);
    viewEnd = count - 1 + math.min(3.0, slotsVisible * 0.06);
    priceZoom = 1;
    priceShift = 0;
    _clamp();
    notifyListeners();
  }

  void _clamp() {
    if (count <= 0) return;
    final maxSlots = math.max(_minSlots, math.min(_maxSlots, count.toDouble()));
    final minSlots = math.min(_minSlots, maxSlots);
    slotsVisible = slotsVisible.clamp(minSlots, maxSlots).toDouble();
    final minEnd = slotsVisible - 0.5;
    final maxEnd = count - 1 + math.min(_maxRightPadSlots, slotsVisible * 0.7);
    viewEnd = viewEnd.clamp(minEnd, math.max(minEnd, maxEnd)).toDouble();
    priceZoom = priceZoom.clamp(_minPriceZoom, _maxPriceZoom).toDouble();
    priceShift = priceShift.clamp(-4.0, 4.0).toDouble();
  }
}

class _LaunchCandlestickChartState extends State<LaunchCandlestickChart>
    with SingleTickerProviderStateMixin {
  late LaunchChartRange _range = widget.initialRange;
  bool _candleMode = true;
  IndicatorConfig _indicators = const IndicatorConfig();

  final _viewport = _ChartViewport();

  /// 光标所在蜡烛下标；null = 不显示十字光标。
  /// 单独一个 notifier：读数行只在这个值变化时重建，平移/缩放不重建。
  final _active = ValueNotifier<int?>(null);

  // 指标缓存
  _IndicatorData? _data;
  List<LaunchCandle>? _dataCandles;

  /// 当前周期里有真实成交（volume > 0）的根数。
  ///
  /// 上链数据是稀疏的：冷池子 1 分钟里可能一笔都没有，补空档后就是一整排
  /// 平线。用户看到「一条直线」的第一反应是「这图是假的」，得有一句话
  /// 说明「平线 = 那段时间没人交易」，而不是让他自己猜。
  int _tradedCandles = 0;

  // 平移 / 缩放共用一个识别器：手指数变化时重新取基准
  bool _pinching = false;
  int _lastPointers = 1;

  /// 双指基准：起手那一帧两指的横/纵间距。
  ///
  /// 有了它才能区分「横向张开（改时间轴）」和「纵向张开（改价格轴）」——
  /// `ScaleGestureRecognizer` 只给一个标量 `scale`，分不出是哪个方向。
  double _pinchSpanX0 = 0;
  double _pinchSpanY0 = 0;
  double _pinchSlots0 = _defaultSlots;
  double _pinchZoom0 = 1;
  bool _pinchVertical = false;
  double _pinchAnchor = 0;

  /// 所有按下的指针位置（原始事件镜像，只读，不参与竞技场）。
  final Map<int, Offset> _pointers = <int, Offset>{};

  /// 绘图区高度，纵向缩放/平移换算用，由 LayoutBuilder 写入。
  double _plotHeight = 1;

  // 惯性滑动
  FrictionSimulation? _sim;
  Duration? _glideStart;
  double _glideLastX = 0;
  Ticker? _glideTicker;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  @override
  void dispose() {
    _glideTicker?.dispose();
    _active.dispose();
    _viewport.dispose();
    super.dispose();
  }

  List<LaunchCandle> get _candles =>
      widget.candlesByRange[_range] ?? const <LaunchCandle>[];

  Future<void> _loadPreferences() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final name = preferences.getString(_rangeKey);
      final saved =
          LaunchChartRange.values.where((r) => r.name == name).firstOrNull;
      final indRaw = preferences.getStringList(_indicatorKey);
      if (!mounted) return;
      setState(() {
        if (saved != null) _range = saved;
        if (indRaw != null && indRaw.length == 4) {
          final sub = indRaw[3] == 'null'
              ? null
              : IndicatorSubChart.values
                  .where((s) => s.name == indRaw[3])
                  .firstOrNull;
          _indicators = IndicatorConfig(
            ma: indRaw[0] == '1',
            ema: indRaw[1] == '1',
            boll: indRaw[2] == '1',
            subChart: indRaw[3] == 'off' ? null : sub,
          );
        }
      });
    } catch (_) {
      // 读不到就用默认周期 / 默认指标。
    }
  }

  Future<void> _persistRange() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_rangeKey, _range.name);
    } catch (_) {
      // 存不进去不影响本次使用。
    }
  }

  Future<void> _persistIndicators() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setStringList(_indicatorKey, [
        _indicators.ma ? '1' : '0',
        _indicators.ema ? '1' : '0',
        _indicators.boll ? '1' : '0',
        _indicators.subChart == null ? 'off' : _indicators.subChart!.name,
      ]);
    } catch (_) {
      // 同上。
    }
  }

  void _changeRange(LaunchChartRange range) {
    if (range == _range) return;
    _stopGlide();
    HapticFeedback.selectionClick();
    if (_active.value != null) _active.value = null;
    setState(() {
      _range = range;
      _dataCandles = null; // 触发按新周期重算
      _viewport.clear(); // 窗口回到默认（切周期后还停在旧缩放上很怪）
    });
    unawaited(_persistRange());
  }

  _IndicatorData _compute(List<LaunchCandle> candles) {
    final closes = candles.map((c) => c.close).toList();
    final volumes = candles.map((c) => c.volume).toList();
    return _IndicatorData(
      ma5: sma(closes, 5),
      ma10: sma(closes, 10),
      ma30: sma(closes, 30),
      ema12: ema(closes, 12),
      ema26: ema(closes, 26),
      ema50: ema(closes, 50),
      boll: bollinger(closes, period: 20, k: 2),
      macd: macd(closes, fast: 12, slow: 26, signal: 9),
      volMa5: sma(volumes, 5),
      volMa10: sma(volumes, 10),
    );
  }

  /// 数据/根数变化时才重算指标与窗口（不每帧算）。
  void _ensure(List<LaunchCandle> candles) {
    if (identical(_dataCandles, candles)) return;
    final followRight = _viewport.isAtRightEdge;
    _dataCandles = candles;
    _data = _compute(candles);
    var traded = 0;
    for (final c in candles) {
      if (c.volume > 0) traded++;
    }
    _tradedCandles = traded;
    _viewport.configure(candles.length, keepRight: followRight);
    final ai = _active.value;
    if (ai != null && ai >= candles.length) _active.value = null;
  }

  // --------------------------------------------------------------- 坐标换算

  /// 像素 → 浮点索引（不夹取，缩放锚点用）。
  double _floatIndexAt(double dx) {
    final w = _viewport.plotWidth;
    if (w <= 0) return 0;
    return _viewport.viewEnd + 0.5 - (w - dx) * _viewport.slotsVisible / w;
  }

  int _indexAt(double dx) {
    final n = _candles.length;
    if (n == 0) return 0;
    return _floatIndexAt(dx).round().clamp(0, n - 1);
  }

  // --------------------------------------------------------------- 手势
  //
  // 竞技场分工（这是「不抢事件」的关键）：
  // - 轻点 → 显示 / 收起光标；
  // - 长按 ~500ms → 进入读数，之后滑动由 long-press 持续喂坐标；
  // - 单指横向拖 → 平移；纵向手势不录取，交给外层页面滚动；
  // - 双指 → 缩放（同一个识别器，不存在两个识别器互相抢）；
  // - 松手 → 按松手速度惯性滑行。

  void _onTapUp(TapUpDetails d) {
    // 复位胶囊画在画布右上角，命中优先于「显示光标」—— 点它就是要复位，
    // 不该顺手在坐标轴上留一根十字线。
    if (_hitReset(d.localPosition)) {
      HapticFeedback.selectionClick();
      _viewport.resetView();
      return;
    }
    final i = _indexAt(d.localPosition.dx);
    _active.value = _active.value != null ? null : i;
    HapticFeedback.selectionClick();
  }

  /// 复位胶囊的矩形（逻辑像素，相对整块图表）。
  Rect? get _resetRect {
    if (!(_viewport.isCustomised || !_viewport.isAtRightEdge)) return null;
    final right = _viewport.plotWidth - 2;
    return Rect.fromLTWH(right - _resetChipW, 1, _resetChipW, _resetChipH);
  }

  bool _hitReset(Offset p) {
    final r = _resetRect;
    return r != null && r.contains(p);
  }

  void _onLongPressStart(LongPressStartDetails d) {
    HapticFeedback.selectionClick();
    _active.value = _indexAt(d.localPosition.dx);
  }

  void _onLongPressMoveUpdate(LongPressMoveUpdateDetails d) {
    final i = _indexAt(d.localPosition.dx);
    if (i != _active.value) _active.value = i;
  }

  void _onScaleStart(ScaleStartDetails d) {
    _stopGlide();
    _pinching = false;
    _lastPointers = d.pointerCount;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final n = _candles.length;
    if (n <= 0) return;
    // 手指数变化的那一帧，系统会重设缩放基准，这一帧的 delta/scale 都是
    // 跳变的，直接用会让画面猛地一窜。跳过它。
    if (d.pointerCount != _lastPointers) {
      _lastPointers = d.pointerCount;
      _pinching = false;
      return;
    }
    if (d.pointerCount >= 2) {
      _pinchUpdate(d, n);
      return;
    }
    // 拖动画布时不需要光标；旧版会同时显示一根跟着跑的十字线，很晃。
    if (_active.value != null) _active.value = null;
    _viewport.panByPixels(d.focalPointDelta.dx);
  }

  /// 双指：横向张开 → 时间轴缩放；纵向张开 → 价格轴缩放（蜡烛变长变短）。
  void _pinchUpdate(ScaleUpdateDetails d, int n) {
    final pts = _pointers.values.toList(growable: false);
    if (pts.length < 2) return;
    final spanX = (pts[0].dx - pts[1].dx).abs();
    final spanY = (pts[0].dy - pts[1].dy).abs();

    if (!_pinching) {
      _pinching = true;
      // 缩放后光标那一根可能已经不在窗口里，读数留着只会误导。
      if (_active.value != null) _active.value = null;
      // 基准间距有下限：两指几乎叠在一起时，除以 0 会得到无穷大的缩放比。
      _pinchSpanX0 = math.max(spanX, 32);
      _pinchSpanY0 = math.max(spanY, 32);
      _pinchSlots0 = _viewport.slotsVisible;
      _pinchZoom0 = _viewport.priceZoom;
      // 起手方向决定这次捏合改哪根轴。偏斜时归价格轴 —— 绝大多数人
      // 想「把蜡烛拉长看看」时捏的都是竖的。
      _pinchVertical = spanY * 1.15 >= spanX;
      _pinchAnchor = _floatIndexAt(d.localFocalPoint.dx);
      return;
    }

    if (_pinchVertical) {
      final fy = (spanY / _pinchSpanY0).clamp(0.08, 12.0).toDouble();
      _viewport.setScale(zoom: _pinchZoom0 * fy);
      // 同时整体上下拖 = 纵向平移。捏合时 focal 基本不动（delta≈0），
      // 平移时 span 基本不变（fy≈1），两者不会互相干扰。
      final fdy = d.focalPointDelta.dy;
      if (fdy.abs() > 0.5) _viewport.shiftPrice(fdy, _plotHeight);
      return;
    }

    final w = _viewport.plotWidth;
    if (w <= 0) return;
    final fx = (spanX / _pinchSpanX0).clamp(0.05, 20.0).toDouble();
    final maxSlots = math.max(_minSlots, math.min(_maxSlots, n.toDouble()));
    final slots = (_pinchSlots0 / fx).clamp(math.min(_minSlots, maxSlots), maxSlots).toDouble();
    // 让起手时按在指下的那根始终留在指下。
    final end = _pinchAnchor - 0.5 + (w - d.localFocalPoint.dx) * slots / w;
    _viewport.setScale(slots: slots, end: end);
  }

  void _onScaleEnd(ScaleEndDetails d) {
    if (!_pinching) _startGlide(d.velocity.pixelsPerSecond.dx);
    _pinching = false;
    _lastPointers = 1;
  }

  // --------------------------------------------------------------- 惯性

  void _startGlide(double vx) {
    if (vx.abs() < 140) return;
    final clamped = vx.clamp(-4200.0, 4200.0).toDouble();
    _sim = FrictionSimulation(0.14, 0, clamped);
    _glideStart = null;
    _glideLastX = 0;
    (_glideTicker ??= createTicker(_onGlideTick)).start();
  }

  void _onGlideTick(Duration elapsed) {
    final sim = _sim;
    if (sim == null) return;
    _glideStart ??= elapsed;
    final t = (elapsed - _glideStart!).inMicroseconds / 1e6;
    final x = sim.x(t);
    final delta = x - _glideLastX;
    _glideLastX = x;
    final applied = _viewport.panByPixels(delta);
    // 撞到最早/最右边界、或者速度掉到看不出，就收。
    if (sim.isDone(t) || sim.dx(t).abs() < 60 || (delta != 0 && applied == 0)) {
      _stopGlide();
    }
  }

  void _stopGlide() {
    _glideTicker?.stop();
    _sim = null;
    _glideStart = null;
  }

  // --------------------------------------------------------------- 构建

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final fontFamily = DefaultTextStyle.of(context).style.fontFamily;
    final candles = _candles;
    _ensure(candles);
    final data = _data!;
    final resetLabel = context.tr('launch.chart.reset');

    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpace.inset, 12, AppSpace.inset, 12),
      decoration: BoxDecoration(
        color: tone.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: tone.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _indicatorChips(context, tone),
          const SizedBox(height: 10),
          if (candles.isEmpty)
            Text(context.tr('launch.chart.noData'),
                style: AppType.body.copyWith(color: tone.textFaint))
          else
            _Readout(
              active: _active,
              candles: candles,
              range: _range,
              tone: tone,
            ),
          const SizedBox(height: 10),
          _rangeBar(context, tone),
          const SizedBox(height: 10),
          SizedBox(
            height: widget.height,
            width: double.infinity,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                // 手势换算要用到绘图区宽度；写字段不通知，避免在布局期
                // 触发重绘（这会让本帧白跑一次 paint）。
                _viewport.plotWidth =
                    (width - _axisWidth).clamp(1.0, double.infinity);
                _plotHeight = widget.height;
                // 指针镜像必须挂在识别器**里面**：`Listener` 越深越先收到
                // 指针事件，这样 `_onScaleUpdate` 读到的两指间距才是这一帧的
                // 位置；挂在外面就会永远慢一帧，捏合方向判定跟着抖。
                return Stack(
                  children: [
                    Positioned.fill(
                      child: RawGestureDetector(
                        behavior: HitTestBehavior.opaque,
                        gestures: <Type, GestureRecognizerFactory>{
                          TapGestureRecognizer:
                              GestureRecognizerFactoryWithHandlers<
                                  TapGestureRecognizer>(
                            TapGestureRecognizer.new,
                            (r) => r.onTapUp = _onTapUp,
                          ),
                          LongPressGestureRecognizer:
                              GestureRecognizerFactoryWithHandlers<
                                  LongPressGestureRecognizer>(
                            LongPressGestureRecognizer.new,
                            (r) => r
                              ..onLongPressStart = _onLongPressStart
                              ..onLongPressMoveUpdate = _onLongPressMoveUpdate,
                          ),
                          _ChartGestureRecognizer:
                              GestureRecognizerFactoryWithHandlers<
                                  _ChartGestureRecognizer>(
                            _ChartGestureRecognizer.new,
                            (r) => r
                              ..onStart = _onScaleStart
                              ..onUpdate = _onScaleUpdate
                              ..onEnd = _onScaleEnd,
                          ),
                        },
                        // RepaintBoundary：K 线在页面滚动时是一张独立的缓存层，
                        // 页面滚动只移动它的偏移，不会重跑这几十次 drawPath。
                        child: Listener(
                          onPointerDown: (e) =>
                              _pointers[e.pointer] = e.localPosition,
                          onPointerMove: (e) =>
                              _pointers[e.pointer] = e.localPosition,
                          onPointerUp: (e) => _pointers.remove(e.pointer),
                          onPointerCancel: (e) => _pointers.remove(e.pointer),
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _CandlePainter(
                                candles: candles,
                                range: _range,
                                tone: tone,
                                candleMode: _candleMode,
                                indicators: _indicators,
                                activeIndex: _active,
                                viewport: _viewport,
                                data: data,
                                resetLabel: resetLabel,
                                fontFamily: fontFamily,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    // 复位入口画在画布里（见 `_drawResetChip`）：做成 widget 就得
                    // 监听 viewport，平移时每帧重建一次 —— 那正是这一版要消灭的
                    // 「滑一下整张卡重排」。画布内绘制零 widget 重建。
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 4),
          _IndicatorLegend(
            active: _active,
            candles: candles,
            data: data,
            indicators: _indicators,
            tone: tone,
          ),
          if (_isSparse(candles))
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                context.trArgs('launch.chart.sparse',
                    {'n': '$_tradedCandles', 'm': '${candles.length}'}),
                style: AppType.micro.copyWith(
                    color: tone.textFaint, fontSize: 9.5, height: 1.35),
              ),
            ),
          const SizedBox(height: 2),
          Text(context.tr('launch.chart.hint'),
              style: AppType.micro.copyWith(
                  color: tone.textFaint.withValues(alpha: 0.8), fontSize: 9.5)),
        ],
      ),
    );
  }

  /// 有成交的蜡烛不足三成时认为数据稀疏（冷池 / 新池）。
  bool _isSparse(List<LaunchCandle> candles) =>
      candles.length >= 12 && _tradedCandles * 10 < candles.length * 3;

  // ------------------------------------------------------------- 指标 chip

  Widget _indicatorChips(BuildContext context, Tone tone) {
    final sub = _indicators.subChart;
    // 横向紧凑一档：6 个 chip 在 390dp 下必须排成一行，换行后第二行
    // 只剩「折线」一个，看起来像布局坏了。
    return Wrap(
      spacing: 5,
      runSpacing: 6,
      children: [
        _chip(context.tr('launch.chart.ma'), _indicators.ma, tone,
            () => _toggleOverlay(ma: !_indicators.ma)),
        _chip(context.tr('launch.chart.ema'), _indicators.ema, tone,
            () => _toggleOverlay(ema: !_indicators.ema)),
        _chip(context.tr('launch.chart.boll'), _indicators.boll, tone,
            () => _toggleOverlay(boll: !_indicators.boll)),
        // VOL / MACD 互斥：点已选中的那个 = 关闭副图，主图占满；
        // 点另一个 = 直接切换，永远只有一个副图生效。
        _chip(context.tr('launch.chart.vol'), sub == IndicatorSubChart.vol, tone,
            () => _setSubChart(sub == IndicatorSubChart.vol
                ? null
                : IndicatorSubChart.vol)),
        _chip(context.tr('launch.chart.macd'),
            sub == IndicatorSubChart.macd, tone,
            () => _setSubChart(sub == IndicatorSubChart.macd
                ? null
                : IndicatorSubChart.macd)),
        // 直接写「点下去会变成什么」，而不是一个中性的「图型」。
        _chip(
            context.tr(_candleMode ? 'launch.chart.toLine' : 'launch.chart.toCandle'),
            !_candleMode,
            tone,
            () => setState(() => _candleMode = !_candleMode)),
      ],
    );
  }

  Future<void> _openFullscreen(BuildContext context) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ChartFullscreenPage(
          title: widget.title!,
          candlesByRange: widget.candlesByRange,
          initialRange: _range,
        ),
      ),
    );
  }

  void _toggleOverlay({bool? ma, bool? ema, bool? boll}) {
    setState(() {
      _indicators = _indicators.copyWith(ma: ma, ema: ema, boll: boll);
    });
    unawaited(_persistIndicators());
  }

  void _setSubChart(IndicatorSubChart? sub) {
    setState(() {
      _indicators = sub == null
          ? _indicators.copyWith(clearSubChart: true)
          : _indicators.copyWith(subChart: sub);
    });
    unawaited(_persistIndicators());
  }

  Widget _chip(String label, bool selected, Tone tone, VoidCallback onTap) =>
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? tone.accent.withValues(alpha: 0.16)
                : tone.surfaceAlt,
            borderRadius: BorderRadius.circular(AppRadius.xs),
            border: Border.all(
                color: selected
                    ? tone.accent.withValues(alpha: 0.45)
                    : Colors.transparent),
          ),
          child: Text(
            label,
            style: AppType.micro.copyWith(
              color: selected ? tone.accent : tone.textSoft,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ),
      );

  // ------------------------------------------------------------- 周期条
  Widget _rangeBar(BuildContext context, Tone tone) {
    final quick = LaunchChartRange.values.where((r) => r.quick).toList();
    return Row(
      children: [
        for (final range in quick)
          Expanded(child: _rangeItem(context, tone, range)),
        // 「更多」展开全部 8 档（含 5m / 1H / 4H / 1D）。
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openMoreRanges(context, tone),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: !_range.quick
                    ? tone.accent.withValues(alpha: 0.16)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
              child: Center(
                child: Text(
                  _range.quick
                      ? context.tr('launch.chart.more')
                      : _range.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.micro.copyWith(
                    color: !_range.quick ? tone.accent : tone.textFaint,
                    fontWeight: !_range.quick
                        ? FontWeight.w800
                        : FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
        // 全屏入口放在周期条最右：和 6 个指标 chip 挤一行会直接换行，
        // 放到工具区末尾既不挤、语义也对（周期也是图表操作）。
        if (widget.title != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openFullscreen(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Icon(Icons.open_in_full_rounded,
                  size: 15, color: tone.textFaint),
            ),
          ),
      ],
    );
  }

  Widget _rangeItem(BuildContext context, Tone tone, LaunchChartRange range) =>
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _changeRange(range),
        child: AnimatedContainer(
          duration: AppMotion.fast,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: range == _range
                ? tone.accent.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.xs),
          ),
          child: Center(
            child: Text(
              range.label,
              style: AppType.micro.copyWith(
                color: range == _range ? tone.accent : tone.textFaint,
                fontWeight:
                    range == _range ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ),
        ),
      );

  Future<void> _openMoreRanges(BuildContext context, Tone tone) async {
    await showLiquidSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: tone.surface,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.page, 4, AppSpace.page, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('launch.chart.range.title'),
                  style: AppType.sectionTitle.copyWith(color: tone.text)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in LaunchChartRange.values)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        _changeRange(r);
                        if (sheet.mounted) Navigator.pop(sheet);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: r == _range
                              ? tone.accent.withValues(alpha: 0.16)
                              : tone.surfaceAlt,
                          borderRadius: BorderRadius.circular(AppRadius.xs),
                        ),
                        child: Text(r.label,
                            style: AppType.body.copyWith(
                                color: r == _range ? tone.accent : tone.textSoft,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 只在「光标换了一根」时重建的读数行。
///
/// 旧版整张卡片都在 `setState` 里重建；这里用 [ValueListenableBuilder]
/// 把重建范围压到这一行，平移 / 缩放 / 惯性滑行期间它一次都不重建。
class _Readout extends StatelessWidget {
  const _Readout({
    required this.active,
    required this.candles,
    required this.range,
    required this.tone,
  });

  final ValueListenable<int?> active;
  final List<LaunchCandle> candles;
  final LaunchChartRange range;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int?>(
      valueListenable: active,
      builder: (context, ai, _) {
        final index = (ai != null && ai >= 0 && ai < candles.length)
            ? ai
            : candles.length - 1;
        final c = candles[index];
        final color = c.isUp ? tone.up : tone.down;
        final sign = c.changePercent >= 0 ? '+' : '';
        return Wrap(
          spacing: 11,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // 长按读数时最需要知道「这是哪一根」，旧版只给 OHLC，时间得靠猜。
            _item(context.tr('launch.chart.time'), _timeLabel(c.time, range),
                tone.textFaint),
            _priceItem(context.tr('launch.chart.open'), c.open, tone.textSoft),
            _priceItem(context.tr('launch.chart.high'), c.high, tone.up),
            _priceItem(context.tr('launch.chart.low'), c.low, tone.down),
            _priceItem(context.tr('launch.chart.close'), c.close, color),
            _item('%', '$sign${c.changePercent.toStringAsFixed(2)}', color),
            _item(context.tr('launch.chart.volume'), _volume(c.volume),
                tone.textSoft),
          ],
        );
      },
    );
  }

  TextStyle get _style => AppType.micro.copyWith(
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  Widget _item(String label, String value, Color color) => Text(
        '$label $value',
        style: _style.copyWith(color: color),
      );

  /// 价格类读数：走小数角标（`0.0₅8086`），与右轴、卡片价格同一套记法。
  Widget _priceItem(String label, double value, Color color) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$label ', style: _style.copyWith(color: color)),
          PriceText(value,
              style: _style.copyWith(color: color), digits: 5),
        ],
      );
}

/// 指标读数行：同样只随光标变化重建。
class _IndicatorLegend extends StatelessWidget {
  const _IndicatorLegend({
    required this.active,
    required this.candles,
    required this.data,
    required this.indicators,
    required this.tone,
  });

  final ValueListenable<int?> active;
  final List<LaunchCandle> candles;
  final _IndicatorData data;
  final IndicatorConfig indicators;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    if (candles.isEmpty) {
      return Text(context.tr('launch.chart.noData'),
          style: AppType.micro.copyWith(color: tone.textFaint));
    }
    return ValueListenableBuilder<int?>(
      valueListenable: active,
      builder: (context, ai, _) {
        final index = (ai != null && ai >= 0 && ai < candles.length)
            ? ai
            : candles.length - 1;
        final items = <Widget>[];
        void add(String label, double? value, Color color) {
          items.add(_LegendItem(label: label, price: value, color: color));
        }

        // 颜色必须与画线用的 ChartSeries 一致（旧版这里用的是 tone.*，
        // 同一个 MA5 图例琥珀色、线是青色）。
        if (indicators.ma) {
          add('MA5', data.ma5[index], ChartSeries.ma5);
          add('MA10', data.ma10[index], ChartSeries.ma10);
          add('MA30', data.ma30[index], ChartSeries.ma30);
        }
        if (indicators.ema) {
          add('EMA12', data.ema12[index], ChartSeries.ema12);
          add('EMA26', data.ema26[index], ChartSeries.ema26);
          add('EMA50', data.ema50[index], ChartSeries.ema50);
        }
        if (indicators.boll) {
          add('BOLL.U', data.boll.upper[index], ChartSeries.bollUpper);
          add('BOLL.M', data.boll.middle[index], ChartSeries.bollMiddle);
          add('BOLL.L', data.boll.lower[index], ChartSeries.bollLower);
        }
        if (indicators.subChart == IndicatorSubChart.macd) {
          add('DIF', data.macd.dif[index], ChartSeries.ema12);
          add('DEA', data.macd.dea[index], ChartSeries.ma5);
          add('MACD', data.macd.histogram[index], tone.textSoft);
        }
        if (indicators.subChart == IndicatorSubChart.vol) {
          items.add(_LegendItem(
              label: 'VOL',
              text: _volume(candles[index].volume),
              color: tone.up));
          // 主图也有一条 MA5，同名的两条线在同一个图例里会认错，加前缀区分。
          items.add(_LegendItem(
              label: 'VOL.MA5',
              text: _volume(data.volMa5[index] ?? 0),
              color: ChartSeries.ma5));
        }
        if (items.isEmpty) {
          return Text(context.tr('launch.chart.empty.indicator'),
              style: AppType.micro.copyWith(color: tone.textFaint));
        }
        return Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: items,
        );
      },
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.label,
    required this.color,
    this.price,
    this.text,
  });

  final String label;
  final Color color;

  /// 价格（走小数角标）。与 [text] 二选一。
  final double? price;

  /// 非价格文本（成交量、计数）。
  final String? text;

  @override
  Widget build(BuildContext context) {
    final style = AppType.micro.copyWith(
      color: color,
      fontWeight: FontWeight.w700,
      fontSize: 10,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 3),
        Text('$label ', style: style),
        if (price != null)
          PriceText(price!, style: style, digits: 4)
        else
          Text(text ?? '—', style: style),
      ],
    );
  }
}

/// 平移 + 缩放**共用**一个识别器，并自带方向判定。
///
/// 为什么不用 `GestureDetector(onScaleUpdate + onHorizontalDragUpdate)`：
/// 两个识别器会在同一根手指上互相争夺竞技场，谁先跨过 18dp 容差谁赢，
/// 而且这是运行期随机的 —— 用户看到的就是「滑到一半断了」。
///
/// 这里只有一个识别器，录取规则写死：
/// - 两根及以上手指 → 直接录取（缩放）；
/// - 一根手指 → 只有**横向位移明显大于纵向**时才录取（平移），
///   纵向留给外层 `Scrollable`，页面滚动不会再被图表吃掉。
///
/// 原生 [ScaleGestureRecognizer] 的平移容差和 `Scrollable` 的纵向拖拽容差
/// 都是 18dp，两边同时越过阈值时谁夺冠是随机的 —— 这正是「断触」的根因。
class _ChartGestureRecognizer extends ScaleGestureRecognizer {
  _ChartGestureRecognizer({super.debugOwner});

  Offset? _downAt;
  Offset? _lastAt;

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerDownEvent) {
      _downAt ??= event.position;
      _lastAt = event.position;
    } else if (event is PointerMoveEvent) {
      _lastAt = event.position;
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (pointerCount <= 1) {
        _downAt = null;
        _lastAt = null;
      }
    }
    super.handleEvent(event);
  }

  @override
  void resolve(GestureDisposition disposition) {
    if (disposition == GestureDisposition.accepted && pointerCount < 2) {
      final from = _downAt;
      final to = _lastAt;
      final horizontal = from != null &&
          to != null &&
          (to - from).dx.abs() > (to - from).dy.abs() * 1.2 &&
          (to - from).dx.abs() > kTouchSlop;
      if (!horizontal) return; // 纵向 / 还没锁定方向 → 交给页面滚动
    }
    super.resolve(disposition);
  }
}

/// 时间轴 / 读数行共用的时间标签。
///
/// 周期决定精度：1D 只给月/日，1H 给「月/日 时」，次分钟周期必须带秒
/// —— 否则 90 根 1s 蜡烛会显示成同一个时间戳。
String _timeLabel(DateTime t, LaunchChartRange range) {
  final h = t.hour.toString().padLeft(2, '0');
  final m = t.minute.toString().padLeft(2, '0');
  final s = t.second.toString().padLeft(2, '0');
  if (range.stepSeconds >= 86400) return '${t.month}/${t.day}';
  if (range.stepSeconds >= 3600) return '${t.month}/${t.day} $h:00';
  if (range.stepSeconds < 60) return '$h:$m:$s';
  return '$h:$m';
}

/// 成交量缩写：`20K` / `1.25M`。与价格记法无关，不参与下标逻辑。
String _volume(double v) {
  if (v >= 1e9) return '${_trim((v / 1e9).toStringAsFixed(2))}B';
  if (v >= 1e6) return '${_trim((v / 1e6).toStringAsFixed(2))}M';
  if (v >= 1e3) return '${_trim((v / 1e3).toStringAsFixed(1))}K';
  return v.toStringAsFixed(0);
}

/// 去掉无意义的小数尾巴：`20.0K` → `20K`，`1.25K` 保持 `1.25K`。
String _trim(String s) {
  if (!s.contains('.')) return s;
  var out = s;
  while (out.endsWith('0')) {
    out = out.substring(0, out.length - 1);
  }
  if (out.endsWith('.')) out = out.substring(0, out.length - 1);
  return out;
}

/// 全屏 K 线页。
///
/// 手机竖屏的图表卡最多给到 340 高一档，60~90 根蜡烛 + 副图无论如何都嫌挤。
/// 这里铺满屏高、去掉卡片内边距，横过来就是桌面端的密度。
class _ChartFullscreenPage extends StatelessWidget {
  const _ChartFullscreenPage({
    required this.title,
    required this.candlesByRange,
    required this.initialRange,
  });

  final String title;
  final Map<LaunchChartRange, List<LaunchCandle>> candlesByRange;
  final LaunchChartRange initialRange;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    // 屏高 68% 给绘图区：再减去 AppBar、工具行、读数、周期条与副图，
    // 刚好铺满一屏，不留下面那一大块空白。
    final height =
        (MediaQuery.sizeOf(context).height * 0.68).clamp(300.0, 900.0);
    return Scaffold(
      backgroundColor: tone.bg,
      appBar: AppBar(
        backgroundColor: tone.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        title: Text(title,
            style: AppType.sectionTitle.copyWith(color: tone.text)),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 16),
          child: LaunchCandlestickChart(
            candlesByRange: candlesByRange,
            initialRange: initialRange,
            height: height,
          ),
        ),
      ),
    );
  }
}

/// 轻量点击包装：保留这个公开类，避免外部引用被破坏。
class PressableLike extends StatelessWidget {
  const PressableLike({super.key, required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: child,
      );
}

/// 一次 paint 的几何与刻度。
///
/// 抽出来是为了让绘制函数只拿「算好的坐标」—— 旧版把 hi/lo/startI/endI
/// 一路当参数传，改一个轴线要动六个签名。
class _Geom {
  _Geom({
    required this.size,
    required this.width,
    required this.slot,
    required this.startI,
    required this.endI,
    required this.rangeStart,
    required this.rangeEnd,
    required this.priceTop,
    required this.priceBottom,
    required this.subTop,
    required this.subBottom,
    required this.timeY,
    required this.hi,
    required this.lo,
    required this.step,
    required this.bodyWidth,
    required this.viewEnd,
  });

  final Size size;

  /// 绘图区宽度（不含右轴）。
  final double width;
  final double slot;
  final int startI;
  final int endI;

  /// 可见区间（定价格/量纲用，不含为连线多取的那一两根）。
  final int rangeStart;
  final int rangeEnd;
  final double priceTop;
  final double priceBottom;
  final double subTop;
  final double subBottom;
  final double timeY;

  /// 主图价格上/下沿（已按「好看刻度」对齐）。
  final double hi;
  final double lo;

  /// 价格刻度步长。
  final double step;
  final double bodyWidth;
  final double viewEnd;

  double get height => size.height;

  bool get hasSub => subBottom > 0;

  double yOf(double price) =>
      priceTop + (hi - price) / (hi - lo) * (priceBottom - priceTop);

  double xOf(int i) => width - (viewEnd - i) * slot - slot / 2;
}

class _CandlePainter extends CustomPainter {
  _CandlePainter({
    required this.candles,
    required this.range,
    required this.tone,
    required this.candleMode,
    required this.indicators,
    required this.activeIndex,
    required this.viewport,
    required this.data,
    required this.resetLabel,
    this.fontFamily,
  }) : super(repaint: Listenable.merge([viewport, activeIndex]));

  final List<LaunchCandle> candles;
  final LaunchChartRange range;
  final Tone tone;
  final bool candleMode;
  final IndicatorConfig indicators;
  final ValueListenable<int?> activeIndex;
  final _ChartViewport viewport;
  final _IndicatorData data;

  /// 复位胶囊文案（由 State 从本地化表取好传进来 —— painter 拿不到 context）。
  final String resetLabel;

  final String? fontFamily;

  /// 副图量纲上限（成交量），在裁剪区之外绘制，由 paint 在 restore 后使用。
  String? _volMaxLabel;

  /// 与最新价胶囊重叠的那一档刻度 y：这一档不画文字，避免叠字。
  double? _skipTickY;

  TextStyle get _axisStyle => AppType.micro.copyWith(
        color: tone.textFaint,
        fontSize: 9.5,
        fontFamily: fontFamily,
      );

  /// 价格字形（带缓存）。
  ///
  /// 轴刻度取整后同一档数字会重复出现几十帧，缓存命中后这一帧里连
  /// `TextPainter.layout()` 都不用跑 —— 平移时省下的是排版，不是绘制。
  PriceGlyphs _priceGlyphs(double value, int digits, TextStyle style) {
    final key = '${value.toStringAsExponential(4)}|$digits|${style.fontSize}'
        '|${style.fontWeight?.value}|${style.color?.toARGB32()}'
        '|${style.fontFamily}';
    final cached = _kGlyphCache[key];
    if (cached != null) return cached;
    final glyphs = PriceGlyphs.of(value, style, digits: digits);
    if (_kGlyphCache.length > 320) _kGlyphCache.clear();
    _kGlyphCache[key] = glyphs;
    return glyphs;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final n = candles.length;
    if (n == 0) {
      _drawEmpty(canvas, size);
      return;
    }
    final width = size.width - _axisWidth;
    if (width <= 0) return;

    final slots = viewport.slotsVisible;
    final viewEnd = viewport.viewEnd;
    final slot = width / slots;
    // 绘制范围比可见范围各多一根，指标线/蜡烛才不会在边缘被齐刷刷切断。
    final startI = math.max(0, (viewEnd - slots).floor() - 1);
    final endI = math.min(n - 1, viewEnd.ceil() + 1);
    // 但**定价格区间**只能用真正看得见的那几根：多算一根屏幕外的蜡烛，
    // 就可能把 20 根的窗口压掉 10% 的高度，蜡烛全挤在上半边。
    final visStart = math.max(0, (viewEnd - slots).ceil());
    final visEnd = math.min(n - 1, (viewEnd + 0.5).floor());

    // 主图价格范围：可见窗口内的 high/low + 开启的叠加指标值，
    // 否则 MA/BOLL 线会被画到图外。
    var hi = -double.infinity;
    var lo = double.infinity;
    void consider(double? v) {
      if (v == null || !v.isFinite) return;
      if (v > hi) hi = v;
      if (v < lo) lo = v;
    }

    final rangeStart = visEnd >= visStart ? visStart : startI;
    final rangeEnd = visEnd >= visStart ? visEnd : endI;
    for (var i = rangeStart; i <= rangeEnd; i++) {
      consider(candles[i].high);
      consider(candles[i].low);
      if (indicators.ma) {
        consider(data.ma5[i]);
        consider(data.ma10[i]);
        consider(data.ma30[i]);
      }
      if (indicators.ema) {
        consider(data.ema12[i]);
        consider(data.ema26[i]);
        consider(data.ema50[i]);
      }
      if (indicators.boll) {
        consider(data.boll.upper[i]);
        consider(data.boll.middle[i]);
        consider(data.boll.lower[i]);
      }
    }
    if (!hi.isFinite || !lo.isFinite) {
      hi = candles.first.high;
      lo = candles.first.low;
    }
    // 上下各留 6%：蜡烛贴边会读不出影线。
    final pad = (hi - lo) * 0.06;
    hi += pad;
    lo -= pad;
    if (hi <= lo) hi = lo + math.max(lo.abs() * 1e-6, 1e-12);

    // 纵向缩放：以可见区中心为锚点拉伸 / 压缩价格轴（「调整蜡烛长短」）。
    // 放在取整刻度**之前** —— 缩放后仍重新取整，右轴永远是 1/2/2.5/5×10ⁿ
    // 这种整档数字，不会因为捏合出现 `7.9312e-6`。
    final zoom = viewport.priceZoom;
    final shift = viewport.priceShift;
    if ((zoom - 1).abs() > 1e-6 || shift.abs() > 1e-6) {
      final mid = (hi + lo) / 2 + (hi - lo) / 2 * shift;
      final half = (hi - lo) / 2 / zoom;
      hi = mid + half;
      lo = mid - half;
    }

    // 刻度对齐到 1/2/2.5/5 × 10ⁿ：右轴价位是整档的，平移时只在跨档那一帧
    // 变一次。旧版每帧按 (hi-lo)/4 重算，数字一直在跳。
    final step = _niceStep((hi - lo) / 4);
    var axisHi = (hi / step).ceil() * step;
    var axisLo = (lo / step).floor() * step;
    if (axisHi - axisLo < step) axisHi = axisLo + step;

    final hasSub = indicators.subChart != null;
    const priceTop = 8.0;
    // 有副图：主图 66% / 间隔 4% / 副图 23% / 时间轴贴底。
    // 旧版主图 63% + 间隔 6%，中间那条空带在 300 高的卡片里就是 18px 的
    // 「断层」，看起来像两张图没对齐。
    final priceBottom = size.height * (hasSub ? 0.66 : 0.86);
    final subTop = size.height * 0.70;
    final subBottom = size.height * 0.93;
    final geom = _Geom(
      size: size,
      width: width,
      slot: slot,
      startI: startI,
      endI: endI,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
      priceTop: priceTop,
      priceBottom: priceBottom,
      subTop: subTop,
      subBottom: hasSub ? subBottom : 0,
      timeY: size.height - 13,
      hi: axisHi,
      lo: axisLo,
      step: step,
      // 槽位太窄时把实体占比放大，否则 60~90 根挤在一起只剩「一排毛刺」。
      bodyWidth: (slot * (slot < 3.2 ? 0.86 : 0.66)).clamp(1.0, 14.0),
      viewEnd: viewEnd,
    );

    // 最新价那一行会被右轴的价格胶囊盖住，但胶囊宽度不一定够，
    // 刻度文字会从旁边露出半截（看起来像两个数字叠在一起）。
    // 与其去调胶囊宽度，不如让那一行**不画刻度文字** —— 胶囊本身就是刻度。
    _skipTickY = (activeIndex.value == null && viewEnd >= n - 1)
        ? geom.yOf(candles.last.close).clamp(geom.priceTop, geom.priceBottom)
        : null;
    _drawGrid(canvas, geom);
    _drawAxisSeparator(canvas, geom);

    // 绘图区裁剪：最左/最右超出可见窗口的蜡烛不会画到价格轴区（§四.4）。
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, width, size.height));
    _drawSeries(canvas, geom);
    _drawOverlays(canvas, geom);
    _volMaxLabel = null;
    _drawSubChart(canvas, geom);
    canvas.restore();

    // 副图量纲写在右轴槽里（裁剪区之外），不压在最高的柱子上。
    final volLabel = _volMaxLabel;
    if (volLabel != null) {
      final tp = _label(volLabel, _axisStyle);
      tp.paint(
        canvas,
        Offset(math.max(geom.width + 5, geom.size.width - tp.width - 2),
            geom.subTop + 1),
      );
    }

    _drawTimeAxis(canvas, geom);

    final ai = activeIndex.value;
    // 最新价锚点：用户平移看历史时最右一根不在窗口里，就不该画。
    if (ai == null && viewEnd >= n - 1) {
      _drawLastPrice(canvas, geom, candles.last.close);
    }

    // 复位胶囊压在光标之下、最新价之上：它是常驻控件，不该被十字线切一刀。
    _drawResetChip(canvas, geom);

    if (ai != null && ai >= 0 && ai < n) {
      _drawCrosshair(canvas, geom, candles[ai], ai);
    }
  }

  /// 右上角的「复位」胶囊。
  ///
  /// 双击复位是 TradingView 的标准操作，但这里单击已经被光标占用；再叠一个
  /// 双击识别器会让单击延迟 300ms。做成只在「视图被改过 / 不在最右」时
  /// 出现的实体按钮，比藏起来的手势更可发现。
  void _drawResetChip(Canvas canvas, _Geom g) {
    if (!viewport.isCustomised && viewport.isAtRightEdge) return;
    final right = g.width - 2;
    final rect = Rect.fromLTWH(
        right - _resetChipW, 1, _resetChipW, _resetChipH);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(3)),
      Paint()..color = tone.surfaceAlt.withValues(alpha: 0.92),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(3)),
      Paint()
        ..color = tone.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    final tp = _label(
      resetLabel,
      _axisStyle.copyWith(color: tone.textSoft, fontSize: 9.5),
    );
    tp.paint(
      canvas,
      Offset(rect.center.dx - tp.width / 2, rect.center.dy - tp.height / 2),
    );
  }

  // ------------------------------------------------------------- 网格 / 轴

  /// 右轴与绘图区之间的分隔线。只画一条，极淡。
  void _drawAxisSeparator(Canvas canvas, _Geom g) {
    canvas.drawLine(
      Offset(g.width + 0.5, 0),
      Offset(g.width + 0.5, g.height),
      Paint()
        ..color = tone.line.withValues(alpha: 0.55)
        ..strokeWidth = 1,
    );
  }

  void _drawGrid(Canvas canvas, _Geom g) {
    final grid = Paint()
      ..color = tone.line.withValues(alpha: 0.42)
      ..strokeWidth = 1;
    final tick = Paint()
      ..color = tone.line.withValues(alpha: 0.8)
      ..strokeWidth = 1;
    final steps = ((g.hi - g.lo) / g.step).round();
    for (var i = 0; i <= steps; i++) {
      final price = g.lo + i * g.step;
      final y = g.yOf(price).roundToDouble() + 0.5;
      canvas.drawLine(Offset(0, y), Offset(g.width, y), grid);
      // 轴上的短刻度：有它才像行情软件，而不是几条背景线。
      canvas.drawLine(
          Offset(g.width + 1, y), Offset(g.width + 4, y), tick);
      // 与最新价胶囊重合的那一档不画文字（见 _skipTickY）。
      if (_skipTickY != null && (_skipTickY! - y).abs() < 11) continue;
      // 价格走下标（`0.0₅809`），比 `8.09e-6` 少 2 个字符、也不像科学记数，
      // 与 TradingView / gmeme 这些行情软件的读法一致。
      final glyphs = _priceGlyphs(price, 3, _axisStyle);
      // 右对齐到画布右边缘，永不越界被截断（§四.4）。
      final x = math.max(g.width + 5, g.size.width - glyphs.width - 2);
      glyphs.paint(
        canvas,
        Offset(x, (y - glyphs.height / 2).clamp(0.0, g.height - glyphs.height)),
      );
    }
  }

  void _drawEmpty(Canvas canvas, Size size) {
    final p = Paint()
      ..color = tone.line.withValues(alpha: 0.7)
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * 0.08 + (size.height * 0.78) * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width - _axisWidth, y), p);
    }
  }

  /// 最新价：横向虚线 + 右轴胶囊，给「现在在哪个位置」一个锚点。
  ///
  /// 只在没有十字光标时画 —— 光标自带价格胶囊，两个叠在同一高度会糊成一团。
  void _drawLastPrice(Canvas canvas, _Geom g, double price) {
    final y = g.yOf(price).clamp(g.priceTop, g.priceBottom);
    final line = Paint()
      ..color = tone.accent.withValues(alpha: 0.5)
      ..strokeWidth = 1;
    const dash = 3.0;
    for (var x = 0.0; x < g.width; x += dash * 2) {
      canvas.drawLine(
          Offset(x, y), Offset(math.min(x + dash, g.width), y), line);
    }

    final glyphs = _priceGlyphs(
      price,
      4,
      _axisStyle.copyWith(color: tone.onAccent, fontWeight: FontWeight.w800),
    );
    // 胶囊铺满整个右轴槽：旧版只按文字宽度 + 8，窄于轴宽，
    // 刻度文字（同一 y 的那一档）会从胶囊右边露出半截，像两个字叠在一起。
    final labelW = _axisWidth - 2;
    final top = (y - glyphs.height / 2 - 2)
        .clamp(0.0, math.max(0.0, g.height - glyphs.height - 4))
        .toDouble();
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(g.width + 1, top, labelW, glyphs.height + 4),
        const Radius.circular(3),
      ),
      Paint()..color = tone.accent.withValues(alpha: 0.9),
    );
    glyphs.paint(
      canvas,
      Offset(g.width + 1 + math.max(0, (labelW - glyphs.width) / 2), top + 2),
    );
  }

  // ------------------------------------------------------------- 主图

  void _drawSeries(Canvas canvas, _Geom g) {
    if (candleMode) {
      final wickPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      final bodyPaint = Paint()..style = PaintingStyle.fill;
      final body = math.max(1.0, g.bodyWidth.roundToDouble());
      for (var i = g.startI; i <= g.endI; i++) {
        final c = candles[i];
        final color = c.isUp ? tone.up : tone.down;
        final x = g.xOf(i);
        final centerX = x.roundToDouble() + 0.5;
        wickPaint.color = color;
        // 槽位窄到 2px 以下时影线只会糊成一条竖线，干脆不画。
        if (g.bodyWidth > 2.2) {
          canvas.drawLine(Offset(centerX, g.yOf(c.high)),
              Offset(centerX, g.yOf(c.low)), wickPaint);
        }
        final top = g.yOf(c.open > c.close ? c.open : c.close);
        final bottom = g.yOf(c.open < c.close ? c.open : c.close);
        final h = math.max(1.0, (bottom - top).roundToDouble());
        bodyPaint.color = color;
        canvas.drawRect(
          Rect.fromLTWH(
              (x - body / 2).roundToDouble(), top.roundToDouble(), body, h),
          bodyPaint,
        );
      }
      return;
    }

    final path = Path();
    var started = false;
    for (var i = g.startI; i <= g.endI; i++) {
      final p = Offset(g.xOf(i), g.yOf(candles[i].close));
      if (!started) {
        path.moveTo(p.dx, p.dy);
        started = true;
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    if (!started) return;
    final rising = candles[g.endI].close >= candles[g.startI].close;
    final color = rising ? tone.up : tone.down;
    final fill = Path.from(path)
      ..lineTo(g.xOf(g.endI), g.priceBottom)
      ..lineTo(g.xOf(g.startI), g.priceBottom)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0)],
        ).createShader(
            Rect.fromLTRB(0, g.priceTop, g.width, g.priceBottom)),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    // 折线末端的点：一眼看清「现在到哪」。
    canvas.drawCircle(
      Offset(g.xOf(g.endI), g.yOf(candles[g.endI].close)),
      2.4,
      Paint()..color = color,
    );
  }

  void _drawOverlays(Canvas canvas, _Geom g) {
    if (indicators.ma) {
      _drawLine(canvas, data.ma5, g, ChartSeries.ma5);
      _drawLine(canvas, data.ma10, g, ChartSeries.ma10);
      _drawLine(canvas, data.ma30, g, ChartSeries.ma30, width: 1.6);
    }
    if (indicators.ema) {
      _drawLine(canvas, data.ema12, g, ChartSeries.ema12);
      _drawLine(canvas, data.ema26, g, ChartSeries.ema26);
      _drawLine(canvas, data.ema50, g, ChartSeries.ema50, width: 1.6);
    }
    if (indicators.boll) {
      // 通道填充：上下轨之间铺一层极淡的紫，一眼看出「价格在通道哪一侧」。
      _drawBollBand(canvas, g);
      // 上下轨同族（紫），中轨提亮；线更细，不抢蜡烛。
      _drawLine(canvas, data.boll.upper, g, ChartSeries.bollUpper,
          width: 1.0, alpha: 0.75);
      _drawLine(canvas, data.boll.middle, g, ChartSeries.bollMiddle,
          width: 1.0, alpha: 0.88);
      _drawLine(canvas, data.boll.lower, g, ChartSeries.bollLower,
          width: 1.0, alpha: 0.75);
    }
  }

  /// BOLL 通道填充（上下轨之间）。
  ///
  /// 数据不足段（null）会断开：路径重新 moveTo，避免把两段不相邻的通道
  /// 用一条直线连起来，凭空造出一块「假通道」。
  void _drawBollBand(Canvas canvas, _Geom g) {
    final upper = data.boll.upper;
    final lower = data.boll.lower;
    var i = g.startI;
    while (i <= g.endI && i < upper.length) {
      if (upper[i] == null || lower[i] == null) {
        i++;
        continue;
      }
      final path = Path();
      final segStart = i;
      while (i <= g.endI &&
          i < upper.length &&
          upper[i] != null &&
          lower[i] != null) {
        final u = Offset(g.xOf(i), g.yOf(upper[i]!));
        if (i == segStart) {
          path.moveTo(u.dx, u.dy);
        } else {
          path.lineTo(u.dx, u.dy);
        }
        i++;
      }
      for (var j = i - 1; j >= segStart; j--) {
        path.lineTo(g.xOf(j), g.yOf(lower[j]!));
      }
      path.close();
      canvas.drawPath(
        path,
        Paint()..color = ChartSeries.bollUpper.withValues(alpha: 0.10),
      );
    }
  }

  /// 指标线：null（数据不足）直接跳过，不补 0、不连到首值（§四.1）。
  void _drawLine(
    Canvas canvas,
    List<double?> values,
    _Geom g,
    Color color, {
    double width = 1.2,
    double alpha = 0.92,
    double Function(double)? yMap,
  }) {
    final path = Path();
    var started = false;
    for (var i = g.startI; i <= g.endI && i < values.length; i++) {
      final v = values[i];
      if (v == null) {
        started = false; // 断线，不跨越 null 强行连
        continue;
      }
      final p = Offset(g.xOf(i), yMap == null ? g.yOf(v) : yMap(v));
      if (!started) {
        path.moveTo(p.dx, p.dy);
        started = true;
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
    );
  }

  // ------------------------------------------------------------- 副图

  void _drawSubChart(Canvas canvas, _Geom g) {
    final sub = indicators.subChart;
    if (sub == null) return;
    // 副图顶部分隔线（细、淡）。
    canvas.drawLine(
      Offset(0, g.subTop - 5),
      Offset(g.width, g.subTop - 5),
      Paint()
        ..color = tone.line.withValues(alpha: 0.45)
        ..strokeWidth = 1,
    );
    if (sub == IndicatorSubChart.vol) {
      var maxVol = 0.0;
      for (var i = g.rangeStart; i <= g.rangeEnd; i++) {
        if (candles[i].volume > maxVol) maxVol = candles[i].volume;
      }
      // 量纲取整档：旧版取可见区间原值，平移一格所有柱子就整体跳一次高。
      maxVol = _niceStep(maxVol <= 0 ? 1 : maxVol);
      final paint = Paint()..style = PaintingStyle.fill;
      final body = math.max(1.0, g.bodyWidth.roundToDouble());
      for (var i = g.startI; i <= g.endI; i++) {
        final c = candles[i];
        final h = (c.volume / maxVol) * (g.subBottom - g.subTop);
        paint.color = (c.isUp ? tone.up : tone.down).withValues(alpha: 0.55);
        canvas.drawRect(
          Rect.fromLTWH((g.xOf(i) - body / 2).roundToDouble(),
              g.subBottom - h, body, math.max(1.0, h)),
          paint,
        );
      }
      // 均量线：只画柱子看不出「量在放大还是缩小」，两条线一压就清楚了。
      double volY(double v) =>
          g.subBottom - (v / maxVol) * (g.subBottom - g.subTop);
      _drawLine(canvas, data.volMa5, g, ChartSeries.ma5,
          width: 1.0, alpha: 0.8, yMap: volY);
      _drawLine(canvas, data.volMa10, g, ChartSeries.ema12,
          width: 1.0, alpha: 0.8, yMap: volY);
      // 量纲上限：柱子高度到底代表多少量，得有个数。
      // 右轴槽在裁剪区之外，这里只记下来，由 paint 在 restore 之后画。
      _volMaxLabel = _volume(maxVol);
      return;
    }

    // MACD：零轴 + 红绿柱 + DIF/DEA 双线（§四.13）。
    var maxAbs = 1e-12;
    for (var i = g.rangeStart; i <= g.rangeEnd; i++) {
      for (final v in [
        data.macd.dif[i],
        data.macd.dea[i],
        data.macd.histogram[i],
      ]) {
        if (v != null && v.abs() > maxAbs) maxAbs = v.abs();
      }
    }
    maxAbs = _niceStep(maxAbs);
    final zeroY = (g.subTop + g.subBottom) / 2;
    double subY(double v) =>
        zeroY - v / maxAbs * (g.subBottom - g.subTop) / 2 * 0.9;
    canvas.drawLine(
      Offset(0, zeroY),
      Offset(g.width, zeroY),
      Paint()
        ..color = tone.textFaint.withValues(alpha: 0.5)
        ..strokeWidth = 1,
    );
    final barPaint = Paint()..style = PaintingStyle.fill;
    final body = math.max(1.0, g.bodyWidth.roundToDouble());
    for (var i = g.startI; i <= g.endI; i++) {
      final h = data.macd.histogram[i];
      if (h == null) continue;
      final y = subY(h);
      barPaint.color = (h >= 0 ? tone.up : tone.down).withValues(alpha: 0.9);
      canvas.drawRect(
        Rect.fromLTWH(
            (g.xOf(i) - body / 2).roundToDouble(),
            math.min(y, zeroY),
            body,
            (y - zeroY).abs().clamp(1.5, double.infinity)),
        barPaint,
      );
    }
    _drawLine(canvas, data.macd.dif, g, ChartSeries.ema12,
        width: 1.1, alpha: 1, yMap: subY);
    _drawLine(canvas, data.macd.dea, g, ChartSeries.ma5,
        width: 1.1, alpha: 1, yMap: subY);
  }

  // ------------------------------------------------------------- 时间轴

  void _drawTimeAxis(Canvas canvas, _Geom g) {
    final gridPaint = Paint()
      ..color = tone.line.withValues(alpha: 0.32)
      ..strokeWidth = 1;
    final gridBottom = g.hasSub ? g.subBottom : g.priceBottom;
    var lastRight = -double.infinity;
    for (final i in _timeTicks(g)) {
      final tp = _label(_timeLabel(candles[i].time, range), _axisStyle);
      final x = (g.xOf(i) - tp.width / 2)
          .clamp(0.0, math.max(0.0, g.width - tp.width))
          .toDouble();
      // 标签互相压住就跳过（宁可少一个刻度，也不让字叠字）。
      if (x < lastRight + 10) continue;
      lastRight = x + tp.width;
      // 竖网格与时间标签对齐：横竖都有网格，读价、读时间才不用靠猜。
      canvas.drawLine(Offset(g.xOf(i), 0), Offset(g.xOf(i), gridBottom),
          gridPaint);
      tp.paint(canvas, Offset(x, g.timeY));
    }
  }

  /// 时间刻度：取「对齐到整分 / 整点 / 整日」的那几根，而不是把可见区间
  /// 四等分。四等分的结果是标签落在 14:07、14:37 这种位置，既不好读，
  /// 又会在平移时每帧换一次文字。
  List<int> _timeTicks(_Geom g) {
    final span = (g.endI - g.startI + 1).clamp(1, candles.length);
    final desired = (g.width / 70).clamp(2, 5).floor();
    final rawStep = span * range.stepSeconds / desired;
    final nice = _kTimeSteps.firstWhere((s) => s >= rawStep,
        orElse: () => _kTimeSteps.last);
    final stepMs = nice * 1000;
    final out = <int>[];
    for (var i = g.startI; i <= g.endI; i++) {
      final t = candles[i].time;
      // 按本地时间对齐：不加时区偏移，「整点」会落在 xx:30。
      final local = t.millisecondsSinceEpoch + t.timeZoneOffset.inMilliseconds;
      if (local % stepMs == 0) out.add(i);
    }
    if (out.length >= 2) return out;
    // 兜底：可见区间太短 / 没有整点对齐的根，退化成等距刻度。
    final count = math.min(4, math.max(2, g.endI - g.startI + 1));
    final res = <int>{};
    for (var k = 0; k < count; k++) {
      res.add(g.startI + ((g.endI - g.startI) * k / (count - 1)).round());
    }
    return res.toList()..sort();
  }

  // ------------------------------------------------------------- 光标

  void _drawCrosshair(Canvas canvas, _Geom g, LaunchCandle c, int index) {
    final x = g.xOf(index);
    // 光标那根被平移/缩放挤出窗口时，只画一条贴边的假竖线毫无意义。
    if (x < -g.slot || x > g.width + g.slot) return;
    final p = Paint()
      ..color = tone.textSoft.withValues(alpha: 0.6)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    const dash = 4.0;
    final bottom = g.hasSub ? g.subBottom : g.priceBottom;
    for (var y = g.priceTop; y < bottom; y += dash * 2) {
      canvas.drawLine(
          Offset(x, y), Offset(x, (y + dash).clamp(g.priceTop, bottom)), p);
    }
    final y = g.yOf(c.close).clamp(g.priceTop, g.priceBottom);
    canvas.drawLine(Offset(0, y), Offset(g.width, y), p);
    canvas.drawCircle(
      Offset(x, y),
      3.2,
      Paint()..color = c.isUp ? tone.up : tone.down,
    );
    // 单一价格胶囊：不再叠加「贯穿线 + 右轴实心块」形成两道横杠。
    final glyphs = _priceGlyphs(
      c.close,
      4,
      _axisStyle.copyWith(color: tone.onAccent, fontWeight: FontWeight.w800),
    );
    final labelW = math.min(glyphs.width + 9, _axisWidth - 4);
    final chipTop = (y - glyphs.height / 2 - 2)
        .clamp(0.0, math.max(0.0, g.height - glyphs.height - 4))
        .toDouble();
    final chipLeft = math.min(g.width + 2, g.size.width - labelW);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(chipLeft, chipTop, labelW, glyphs.height + 4),
        const Radius.circular(3),
      ),
      Paint()..color = tone.accent,
    );
    glyphs.paint(
      canvas,
      Offset(
          chipLeft + math.max(2, (labelW - glyphs.width) / 2), chipTop + 2),
    );

    // 时间胶囊：贴在时间轴那一行，读数时不用再回头找是哪一刻。
    final ttp = _label(_timeLabel(c.time, range),
        _axisStyle.copyWith(color: tone.onAccent, fontWeight: FontWeight.w700));
    final tw = ttp.width + 10;
    final tx = (x - tw / 2).clamp(0.0, math.max(0.0, g.width - tw)).toDouble();
    final ty = g.timeY - 3;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(tx, ty, tw, ttp.height + 4),
        const Radius.circular(3),
      ),
      Paint()..color = tone.accent.withValues(alpha: 0.92),
    );
    ttp.paint(canvas, Offset(tx + 5, ty + 2));
  }

  @override
  bool shouldRepaint(covariant _CandlePainter old) =>
      !identical(old.candles, candles) ||
      old.range != range ||
      old.candleMode != candleMode ||
      old.indicators.ma != indicators.ma ||
      old.indicators.ema != indicators.ema ||
      old.indicators.boll != indicators.boll ||
      old.indicators.subChart != indicators.subChart ||
      !identical(old.data, data) ||
      old.resetLabel != resetLabel ||
      old.fontFamily != fontFamily ||
      old.tone.redUp != tone.redUp ||
      old.tone.isDark != tone.isDark;
}

/// 轴文字缓存的键 → 已排好的 [TextPainter]。
///
/// 平移时右轴价位大多不变（刻度已取整），时间轴更是几秒才换一次；每帧
/// 重新 `layout()` 七八段文字，在 120Hz 上是实打实的浪费。缓存命中后
/// 只是 `paint`，省下的是排版而不是绘制。
final Map<String, TextPainter> _kLabelCache = <String, TextPainter>{};

/// 价格字形缓存（下标记法要排 2~3 段，比纯文本更值得缓存）。
final Map<String, PriceGlyphs> _kGlyphCache = <String, PriceGlyphs>{};

TextPainter _label(String text, TextStyle style) {
  final key = '$text|${style.fontSize}|${style.fontWeight?.value}'
      '|${style.color?.toARGB32()}|${style.fontFamily}';
  final cached = _kLabelCache[key];
  if (cached != null) return cached;
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  // 缓存不会无限长：价位只在小范围内重复，超过就整块丢掉重建。
  if (_kLabelCache.length > 240) _kLabelCache.clear();
  _kLabelCache[key] = tp;
  return tp;
}

/// 时间轴候选步长（秒）：1s 到 1 天，覆盖全部 8 个周期。
const List<int> _kTimeSteps = <int>[
  1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800,
  3600, 7200, 14400, 21600, 43200, 86400,
];

/// 把 [raw] 向上取到一个「好看」的步长：1 / 2 / 2.5 / 5 × 10ⁿ。
double _niceStep(double raw) {
  if (raw <= 0 || !raw.isFinite) return 1;
  final exp = (math.log(raw) / math.ln10).floor();
  final base = math.pow(10, exp).toDouble();
  final f = raw / base;
  final m = f <= 1 ? 1.0 : (f <= 2 ? 2.0 : (f <= 2.5 ? 2.5 : (f <= 5 ? 5.0 : 10.0)));
  return m * base;
}


import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// 分段条里的一项。
class LiquidTab<T> {
  const LiquidTab({required this.value, required this.label, this.icon, this.badge});

  final T value;
  final String label;

  /// 可选图标。图标和文字一起走「跟手变色」。
  final IconData? icon;

  /// 尾部的计数（代币 21 / NFT 0）。为 null 时不显示。
  final String? badge;
}

/// 会「跟手」的分段切换条 —— 拖动时滑块跟着手指走，松手用弹簧吸附。
///
/// 和普通分段控件的区别：
/// - 普通做法是「点击 → 选中项换底色」，中间没有位置关系，只能跳变；
///   这里滑块有一个真实的连续位置（`_pos`），点击只是「让弹簧从当前值出发」，
///   所以从第 1 项点到第 2 项，滑块是**滑过去**的，且带过冲回弹。
/// - 文字颜色按「离滑块中心的距离」连续插值，不是按选中态二值切换。
///   滑块停在两段之间时，两边文字都处于中间色，看起来像水漫过去。
class LiquidTabs<T> extends StatefulWidget {
  const LiquidTabs({
    super.key,
    required this.tabs,
    required this.value,
    required this.onChanged,
    this.height = 36,
    this.width,
    this.radius = AppRadius.sm,
    this.outerPadding = 3,
  });

  final List<LiquidTab<T>> tabs;
  final T value;
  final ValueChanged<T> onChanged;

  /// 控件总高（含内边距）。
  final double height;

  /// 固定宽度。为 null 时撑满父级约束 —— 撑满时每段等分。
  final double? width;

  final double radius;
  final double outerPadding;

  @override
  State<LiquidTabs<T>> createState() => _LiquidTabsState<T>();
}

class _LiquidTabsState<T> extends State<LiquidTabs<T>> with SingleTickerProviderStateMixin {
  /// 单位是「第几段」，可以是小数：1.37 表示滑块在第 1 段和第 2 段之间 37% 处。
  late final AnimationController _pos;

  /// 拖动开始时的位置，用于把像素位移换算成段位移。
  double _dragFrom = 0;

  bool _dragging = false;

  /// 弹簧：欠阻尼，稳定时间约 0.26s，过冲约 8%。
  ///
  /// 阻尼比 = 28 / (2 * sqrt(520)) ≈ 0.61。给到 0.9 以上就没有回弹，
  /// 看起来像 `easeOut`；低于 0.45 会来回晃两次，像抽动。
  static const _spring = SpringDescription(mass: 1, stiffness: 520, damping: 28);

  @override
  void initState() {
    super.initState();
    _pos = AnimationController.unbounded(vsync: this, value: _indexOf(widget.value).toDouble());
  }

  @override
  void didUpdateWidget(covariant LiquidTabs<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部改了 value（比如父级重置），把滑块弹到新位置。
    // 拖动中不打断 —— 否则手指还按着，滑块突然被人拽走。
    final target = _indexOf(widget.value).toDouble();
    if (!_dragging && (_pos.value - target).abs() > 0.01) {
      _settleTo(target, 0);
    }
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  int _indexOf(T value) {
    final i = widget.tabs.indexWhere((t) => t.value == value);
    return i < 0 ? 0 : i;
  }

  void _settleTo(double target, double velocity) {
    _pos.animateWith(SpringSimulation(_spring, _pos.value, target, velocity));
  }

  void _onDragStart(DragStartDetails d) {
    if (widget.tabs.length < 2) return;
    _pos.stop();
    _dragFrom = _pos.value;
    setState(() => _dragging = true);
  }

  void _onDragUpdate(DragUpdateDetails d, double segWidth) {
    if (!_dragging || segWidth <= 0) return;
    final raw = _dragFrom + d.primaryDelta! / segWidth;
    final last = (widget.tabs.length - 1).toDouble();
    // 越界只跟 35%：给出「拉到头了」的阻力反馈，而不是硬停。
    _pos.value = raw < 0 ? raw * 0.35 : (raw > last ? last + (raw - last) * 0.35 : raw);
  }

  void _onDragEnd(DragEndDetails d, double segWidth) {
    if (!_dragging) return;
    setState(() => _dragging = false);
    final last = (widget.tabs.length - 1).toDouble();
    final velocity = (d.primaryVelocity ?? 0) / (segWidth <= 0 ? 1 : segWidth);

    // 甩得够快就跳向甩的方向，否则就近吸附 —— 列表 / PageView 的通用手感。
    double target;
    if (velocity.abs() > 1.6) {
      target = velocity > 0 ? _pos.value.ceilToDouble() : _pos.value.floorToDouble();
    } else {
      target = _pos.value.roundToDouble();
    }
    target = target.clamp(0.0, last);

    if (target.round() != _indexOf(widget.value)) {
      HapticFeedback.selectionClick();
      widget.onChanged(widget.tabs[target.round()].value);
    }
    _settleTo(target, velocity);
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final n = widget.tabs.length;
    final pad = widget.outerPadding;
    final inner = widget.height - pad * 2;
    final innerRadius = math.max(6.0, widget.radius - pad);

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = widget.width ?? constraints.maxWidth;
        final segWidth = math.max(1.0, (totalWidth - pad * 2) / n);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: _onDragStart,
          onHorizontalDragUpdate: (d) => _onDragUpdate(d, segWidth),
          onHorizontalDragEnd: (d) => _onDragEnd(d, segWidth),
          onHorizontalDragCancel: () {
            if (_dragging) setState(() => _dragging = false);
          },
          child: Container(
            width: totalWidth,
            height: widget.height,
            padding: EdgeInsets.all(pad),
            decoration: BoxDecoration(
              color: tone.surfaceAlt,
              borderRadius: BorderRadius.circular(widget.radius),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // 滑块。用 Transform 移动而不是改 left：改 left 每帧触发布局。
                AnimatedBuilder(
                  animation: _pos,
                  builder: (context, _) {
                    final p = _pos.value;
                    // 过冲不能让滑块跑出容器：位移先夹在 [0, n-1]，越界部分
                    // 只体现为「变窄」。早先直接乘 p，弹簧过 8% 时滑块右边缘
                    // 会顶出分段条十几像素，看起来像渲染错位。
                    final last = (n - 1).toDouble();
                    final clamped = p.clamp(0.0, last);
                    final squeeze = ((p - clamped).abs() * segWidth).clamp(0.0, 8.0);
                    return Transform.translate(
                      offset: Offset(clamped * segWidth + squeeze * 0.5, 0),
                      child: Container(
                        width: segWidth - squeeze,
                        height: inner,
                        decoration: BoxDecoration(
                          // 不用纯色：顶部亮一点、底部暗一点，才有「一块实体浮起来」的感觉。
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [tone.surface, Color.lerp(tone.surface, tone.surfaceAlt, 0.55)!],
                          ),
                          borderRadius: BorderRadius.circular(innerRadius),
                          border: Border.all(color: tone.border),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: _dragging ? 0.18 : 0.10),
                              blurRadius: _dragging ? 16 : 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                Row(
                  children: [
                    for (var i = 0; i < n; i++)
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            final tab = widget.tabs[i];
                            if (tab.value == widget.value) return;
                            HapticFeedback.selectionClick();
                            widget.onChanged(tab.value);
                            // 初速朝目标方向：弹簧起点就带一点动量，
                            // 点击不会「先愣一下再滑」，过冲也更明显。
                            _settleTo(i.toDouble(), (i - _pos.value) * 6);
                          },
                          child: _TabLabel<T>(
                            tab: widget.tabs[i],
                            position: _pos,
                            index: i,
                            iconSize: math.min(15, inner * 0.42),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 单段文字。颜色按「离滑块中心的距离」连续插值。
class _TabLabel<T> extends StatelessWidget {
  const _TabLabel({required this.tab, required this.position, required this.index, required this.iconSize});

  final LiquidTab<T> tab;
  final Animation<double> position;
  final int index;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return AnimatedBuilder(
      animation: position,
      builder: (context, _) {
        // 0 = 滑块完全在本段上，1 = 完全不在。
        final d = (position.value - index).abs().clamp(0.0, 1.0);
        // 幂次 < 1 让颜色「早一点变亮」：滑块还没到，字已经开始亮，
        // 像水漫过去时边缘先湿。用线性会显得颜色比滑块慢半拍。
        final t = math.pow(1 - d, 0.7).toDouble();
        final color = Color.lerp(tone.textFaint, tone.text, t)!;

        return Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (tab.icon != null) ...[
                  Icon(tab.icon, size: iconSize, color: color),
                  const SizedBox(width: 4),
                ],
                Text(
                  tab.label,
                  style: TextStyle(
                    fontSize: 12,
                    // 字重固定：换字重会改字形宽度，动画时整段文字会左右抖。
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                    color: color,
                  ),
                ),
                if (tab.badge != null) ...[
                  const SizedBox(width: 4),
                  Text(
                    tab.badge!,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color.lerp(tone.textFaint.withValues(alpha: 0.75), tone.textSoft, t),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

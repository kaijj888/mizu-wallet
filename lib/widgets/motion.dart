import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/page_transitions.dart';

/// 入场动画：淡入 + 上浮。
///
/// 只用一次，`didUpdateWidget` 不会重播 —— 否则列表滚动回来、键盘弹起
/// 导致 rebuild 时，内容会「重新浮一遍」，非常廉价。
///
/// 透明度走 [FadeTransition]：`RenderAnimatedOpacity` 在 alpha 到 255 之后
/// 会直接 paint child，不再 `saveLayer`。所以动画结束后的滚动开销是 0，
/// 这点和自己套 `Opacity` 有本质区别（后者每帧都要合成一整层）。
class Entrance extends StatefulWidget {
  const Entrance({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 420),
    this.offset = 14,
    this.scaleFrom = 1,
    this.enabled = true,
  });

  final Widget child;

  /// 同屏多个元素依次入场时的错峰时间。
  final Duration delay;
  final Duration duration;

  /// 起始下移量（逻辑像素）。列表行用 10–14，整块卡片用 18–24。
  final double offset;

  /// 起始缩放。< 1 时配合上浮会有「浮起来」的纵深。
  final double scaleFrom;

  /// 关掉后直接透传 child，用于「减少动态效果」或测试。
  final bool enabled;

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.delay + widget.duration);

  late final Animation<double> _opacity = CurvedAnimation(
    parent: _c,
    // 前 25% 留给 delay，之后 55% 淡入完成，剩下的时间给回弹收尾。
    curve: Interval(_delayFraction, (_delayFraction + 0.55).clamp(0.0, 1.0), curve: Curves.easeOut),
  );

  late final Animation<double> _move = CurvedAnimation(
    parent: _c,
    // 整块内容位移，不用带过冲的曲线：12–20dp 的位移里 2% 过冲虽然只有
    // 半像素，但当十来块内容同时上浮时，那半像素会让整页「齐刷刷颤一下」。
    curve: Interval(_delayFraction, 1, curve: AppMotionCurves.flow),
  );

  double get _delayFraction {
    final total = widget.delay.inMicroseconds + widget.duration.inMicroseconds;
    if (total <= 0) return 0;
    return widget.delay.inMicroseconds / total;
  }

  @override
  void initState() {
    super.initState();
    // 先停在起点（不可见），真正要不要播等 didChangeDependencies 判断 ——
    // 那时候才拿得到 `ModalRoute`。
    _c.value = widget.enabled ? 0 : 1;
  }

  /// 只在「第一次被允许显示」时播一次。
  ///
  /// 五个 tab 页面是常驻的，initState 时它们全都不可见；如果那时就播，
  /// 用户切过去看到的是动画尾巴，等于没有。这里等 `enabled` 翻成 true
  /// 才开始，播完就不再重复 —— 切回来时重播会让页面显得迟钝。
  bool _played = false;

  bool _resolved = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_resolved) return;
    _resolved = true;
    if (widget.enabled) _play();
  }

  /// 决定「播」还是「交给路由转场」。
  ///
  /// 页面如果是由路由转场推进来的，入场已经由转场负责：转场里整页在
  /// 从右侧推进，页内五块内容又各自上浮，两条动画叠在一起就是
  /// 「一边滑进来、里面还在抖」。所以这种情况下直接停在终态。
  ///
  /// 判断依据：路由动画若不是 `completed`，说明 push 还在进行中。
  /// tab 切进来的页面不经过路由动画（HomeShell 的 route 早就稳定），
  /// 所以它们的错峰入场照常播放，节奏不变。
  void _play() {
    if (_played) return;
    _played = true;
    final anim = ModalRoute.of(context)?.animation;
    if (anim != null && anim.status != AnimationStatus.completed) {
      _c.value = 1;
      return;
    }
    _c.value = 0;
    _c.forward();
  }

  @override
  void didUpdateWidget(covariant Entrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled && !_played) _play();
    if (!widget.enabled) _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      // child 只构建一次，动画每帧只做矩阵和透明度，不重建子树。
      child: widget.child,
      builder: (context, child) {
        final move = _move.value;
        final fade = _opacity.value;
        // 动画结束就把所有包装层摘掉：之后滚动列表不会多出一次合成。
        if (fade >= 1 && move >= 1) return child!;
        return Opacity(
          opacity: fade,
          child: Transform.translate(
            offset: Offset(0, (1 - move) * widget.offset),
            child: Transform.scale(scale: widget.scaleFrom + (1 - widget.scaleFrom) * move, child: child),
          ),
        );
      },
    );
  }
}

/// 逐项错峰入场：把 index 换算成一个递增的 delay。
///
/// 上限 6 项 —— 第 20 项等 720ms 才出现，用户会以为卡住了。
Duration staggerDelay(int index, {Duration step = const Duration(milliseconds: 34)}) {
  final n = index < 0 ? 0 : (index > 6 ? 6 : index);
  return step * n;
}

/// 点击时「弹一下」：按下缩小，松手用强回弹曲线弹回。
///
/// 和 [Pressable] 的区别：这个不接管 `onTap`，只是视觉包装，
/// 用在已经有 InkWell / GestureDetector 的场合（比如底栏、chip）。
class BounceTap extends StatefulWidget {
  const BounceTap({super.key, required this.child, this.scale = 0.94, this.enabled = true});
  final Widget child;
  final double scale;
  final bool enabled;

  @override
  State<BounceTap> createState() => BounceTapState();
}

class BounceTapState extends State<BounceTap> {
  bool _down = false;

  void press() => setState(() => _down = true);
  void release() => setState(() => _down = false);

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return AnimatedScale(
      scale: _down ? widget.scale : 1,
      // 按下要快（跟手），回弹要慢（有惯性）。
      duration: _down ? AppMotion.press : AppMotion.springing,
      curve: _down ? Curves.easeOut : AppMotion.bouncy,
      child: widget.child,
    );
  }
}

/// 把第 [index] 个子组件套上错峰入场。
///
/// 页面里一屏十来块内容时，逐个写 `Entrance(delay: staggerDelay(i))` 太啰嗦，
/// 这个函数把「序号 → 延迟」的换算收在一处，页面代码只表达意图。
Widget stagger(int index, Widget child, {double offset = 14}) => Entrance(
      delay: staggerDelay(index),
      offset: offset,
      child: child,
    );

/// 数字/短文案变化时「推上去」而不是「啪一下换掉」。
///
/// 用在报价、汇率这类「同一位置、值会刷新」的地方：
/// 旧值淡出并轻微上移，新值从下方 35% 处浮上来，方向一致读起来是「翻页」。
/// 换 `Opacity` 组件的代价只有一次 220ms 的合成，静止后无开销。
class FlowingText extends StatelessWidget {
  const FlowingText(
    this.text, {
    super.key,
    required this.style,
    this.alignment = Alignment.centerLeft,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.duration = const Duration(milliseconds: 240),
    this.child,
  });

  final String text;
  final TextStyle? style;
  final Alignment alignment;
  final int maxLines;
  final TextOverflow overflow;
  final Duration duration;

  /// 自定义内容（如带小数角标的价格）。
  ///
  /// 给了 [child] 时，[text] 只作为 `AnimatedSwitcher` 的 key —— 内容变化
  /// 仍然会触发「推一下」的入场动画，只是渲染不必是纯文本。
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: AppMotionCurves.flow,
      // 退场拿到的是 ReverseAnimation（1→0），前 30% 就要走完，
      // 所以区间写在**高值段**：写 Interval(0, 0.3) 会变成「最后 30% 才淡」。
      switchOutCurve: const Interval(0.7, 1, curve: Curves.easeOut),
      layoutBuilder: (current, previous) => Stack(
        alignment: alignment,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.35),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey<String>(text),
        child: child ??
            Text(
              text,
              style: style,
              maxLines: maxLines,
              overflow: overflow,
            ),
      ),
    );
  }
}

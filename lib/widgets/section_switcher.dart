import 'package:flutter/material.dart';

import '../theme/page_transitions.dart';

/// 分区内容切换：新内容从切换方向推入，旧内容朝反方向快速淡出。
///
/// 为什么不用 `IndexedStack`：它只负责「显示第 N 个」，切换是硬切，
/// 没有任何中间帧，所以看起来像网页跳转而不是原生应用。
/// 为什么不用裸 `AnimatedSwitcher`：它不知道用户是从左往右切还是反过来，
/// 位移方向只能写死，来回切两次会「顺着倒着都往一边跑」。
///
/// 这里用 `didUpdateWidget` 比较新旧 index 得到方向，再交给子内容。
class SectionSwitcher extends StatefulWidget {
  const SectionSwitcher({
    super.key,
    required this.index,
    required this.builder,
    this.duration = const Duration(milliseconds: 320),
    this.reverseDuration = const Duration(milliseconds: 170),
    this.animateSize = false,
    this.offset = 0.06,
    this.alignment = Alignment.topCenter,
  });

  /// 当前分区序号。变化即触发切换。
  final int index;

  /// 只构建当前分区 —— 不常用的分区（比如设置里的深层页）
  /// 不应该在首帧就建出来。
  final Widget Function(int index) builder;

  final Duration duration;
  final Duration reverseDuration;

  /// 两个分区高度差很大时（比如「代币列表 → NFT 网格」）打开，
  /// 外层高度会跟着动画过渡，不会突然跳一下。
  final bool animateSize;

  /// 位移幅度，按「一个屏宽的比例」给。0.06 ≈ 23dp，够看见方向又不晕。
  final double offset;

  final Alignment alignment;

  @override
  State<SectionSwitcher> createState() => _SectionSwitcherState();
}

class _SectionSwitcherState extends State<SectionSwitcher> {
  late int _index = widget.index;

  /// 1 = 往右切（新内容从右侧进），-1 = 往左切。
  int _dir = 1;

  @override
  void didUpdateWidget(covariant SectionSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _dir = widget.index > oldWidget.index ? 1 : -1;
      _index = widget.index;
    }
  }

  @override
  Widget build(BuildContext context) {
    final switcher = AnimatedSwitcher(
      duration: widget.duration,
      reverseDuration: widget.reverseDuration,
      // 用转场曲线而不是元件曲线：这里位移的是整个内容面板，
      // `enter` 的 1.02 过冲会让面板「推到位又弹回来一点」，读起来是抖。
      switchInCurve: AppMotionCurves.flow,
      // 退场拿到的是 `ReverseAnimation`（value 1 → 0），所以「前 20% 淡完」
      // 必须写成高值段 `Interval(0.78, 1)`。写成 `Interval(0, 0.2)` 会变成
      // 「最后 20% 才消失」，中间整段时间两套内容叠在一起、文字互相压。
      switchOutCurve: const Interval(0.78, 1, curve: Curves.easeOut),
      layoutBuilder: (current, previous) => Stack(
        alignment: widget.alignment,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          // 新旧内容用同一个 Tween，旧内容反着播 —— 读起来是「新面板把
          // 旧面板推走」，而不是两套内容各自从相反方向钻进来。
          position: Tween<Offset>(
            begin: Offset(widget.offset * _dir, 0),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      child: KeyedSubtree(
        key: ValueKey<int>(_index),
        child: widget.builder(_index),
      ),
    );

    if (!widget.animateSize) return switcher;
    return AnimatedSize(
      duration: widget.duration,
      // 高度也一样：过冲会让列表「长高一点再缩回」，卡片边缘闪一下。
      curve: AppMotionCurves.flow,
      alignment: widget.alignment,
      child: switcher,
    );
  }
}

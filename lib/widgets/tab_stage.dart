import 'package:flutter/material.dart';

import '../theme/page_transitions.dart';

/// Tab 舞台：**新页从下方 14dp 顶上来，旧页往上退 6dp**，240ms，纯位移。
///
/// 为什么不用 `AnimatedSwitcher`：它会**销毁**离开的子树，五个页面的
/// 滚动位置、已加载的行情、输入框内容全部丢失。这里用常驻 `Stack` +
/// `Offstage`，位置固定、state 不丢，只切换可见性。
///
/// 为什么不用 `IndexedStack`：它只「显示第 N 个」，切换没有任何过渡，
/// 用户感知到的就是「咔」一下。而且它不会停掉不可见页的动画 ticker ——
/// 五个 tab 里有三个带常驻循环动画，在别的 tab 上仍然每帧回调。
///
/// ## 为什么这里一个缩放都不留
///
/// 之前是 `scale = 0.94 + 0.06 * e`，`e` 取自带 1.02 过冲的 `enter`
/// 曲线。于是从「钱包」点「兑换」时，整页缩放会走 `0.94 → 1.0012 → 1`：
/// 先长大、再缩回一点。满屏尺度下那 0.12% 的回弹就是肉眼可见的
/// 「抖一下」，而整页缩放本身又让 raster cache 每帧失效 —— 又抖又卡。
///
/// 现在只做**位移**：`Transform.translate` 改 paint offset，不重绘、
/// 不 saveLayer，是最便宜的动画形态。新页不透明地盖在旧页上，全程
/// 亮度不变 —— 这一点很重要，整页 fade 会在中途把屏幕压暗一截，
/// 深色主题下看起来就是「闪了一下」。
///
/// 顺序上旧页先退（上移 6dp，被新页盖住）、新页后到位（从 +14dp 到 0），
/// 交叠部分只有新页顶边那十几 dp，不会出现两页文字压在一起的双影。
class TabStage extends StatefulWidget {
  const TabStage({
    super.key,
    required this.index,
    required this.children,
    this.duration = const Duration(milliseconds: 240),
  });

  final int index;
  final List<Widget> children;
  final Duration duration;

  @override
  State<TabStage> createState() => TabStageState();
}

class TabStageState extends State<TabStage> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);

  /// 正在离场的那个 tab；null 表示没有进行中的切换。
  int? _leaving;

  @override
  void initState() {
    super.initState();
    // 初始就是「已完成」：否则首帧的 opacity 是 0，冷启动会白屏一帧。
    _c.value = 1;
    _c.addStatusListener((status) {
      if (status == AnimationStatus.completed && _leaving != null) {
        setState(() => _leaving = null);
      }
    });
  }

  @override
  void didUpdateWidget(covariant TabStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index) {
      _leaving = oldWidget.index;
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layers = <Widget>[];
    for (var i = 0; i < widget.children.length; i++) {
      final current = i == widget.index;
      final leaving = i == _leaving;
      layers.add(
        // key 必须给：下面会改变堆叠顺序（当前页要压在最上层），
        // 没有 key 时 Stack 按位置匹配 element，顺序一变 state 就串了。
        KeyedSubtree(
          key: ValueKey(i),
          child: Offstage(
            offstage: !current && !leaving,
            child: TickerMode(
              // 不可见 = 动画控制器静音。这是本组件最大的省帧来源。
              enabled: current,
              // ⚠️ 包装层级必须**恒定**。
              //
              // 之前这里是 `current ? _enterLayer(x) : (leaving ? _leaveLayer(x) : x)`，
              // 三种状态对应三种树深度，Element 无法匹配，于是每次切走再切回
              // 页面都会被销毁重建 —— 输入框内容、滚动位置、已加载的数据全丢。
              // 现在无论什么状态都是同一个 AnimatedBuilder，只有参数在变。
              child: _layer(i, widget.children[i]),
            ),
          ),
        ),
      );
    }

    // 当前页永远在最上层：切到左边的 tab 时，旧页的 index 更大，
    // 若按序号堆叠会盖住新页，看起来像「没切换」。
    final ordered = [
      ...layers.where((w) => (w.key as ValueKey<int>).value != widget.index),
      ...layers.where((w) => (w.key as ValueKey<int>).value == widget.index),
    ];

    return Stack(fit: StackFit.expand, children: ordered);
  }

  Widget _layer(int i, Widget child) => AnimatedBuilder(
    animation: _c,
    child: child,
    builder: (context, child) {
      final current = i == widget.index;
      final leaving = i == _leaving;
      final t = _c.value;

      // 只做位移，**不做整页淡入淡出**。
      //
      // 早先是「旧页 0–45% 淡出、新页 28% 起淡入」，实测 60ms 那一帧旧页
      // 只剩 0.3、新页才 0.1 —— 整屏几乎全黑。深色主题下这就是「闪了一下」，
      // 比没有动画还难受。两页叠加时总亮度必然下降，这是 alpha 混合的
      // 宿命，怎么调区间都躲不掉。
      //
      // 现在新页**不透明**地从下方 14dp 顶上来，旧页往上退 6dp。新页盖住
      // 旧页，只有顶边那 14dp 露出旧页 —— 那正是「上一页还在」的层次提示，
      // 全程亮度不变、无重影、无 saveLayer。
      var dy = 0.0;

      if (current && t < 1) {
        final e = AppMotionCurves.flow.transform(t);
        dy = (1 - e) * 14;
      } else if (leaving) {
        dy = -AppMotionCurves.flow.transform(t) * 6;
      }

      // ⚠️ 无论什么状态都返回**同一组**包装。
      //
      // 曾经这里写过「稳态直接 return child，动画时才包 Opacity」，
      // 结果包装层数在两种状态间变化，child 的 Element 被 deactivate
      // 再 inflate —— 页面整个重建，输入框内容、滚动位置、已加载行情全丢。
      //
      // 恒定的代价是零：`Transform.translate(0)` 只是一次矩阵。
      return Transform.translate(offset: Offset(0, dy), child: child);
    },
  );
}

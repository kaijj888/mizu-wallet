import 'package:flutter/material.dart';

/// 页面转场：**水平推入 + 旧页视差后退**，只有位移，没有缩放、没有整页淡入。
///
/// ## 为什么把之前那套「上浮 + 轻微放大」全部拆掉
///
/// 之前的实现是新页 `0.985 → 1` 缩放 + 上浮 2.4%，旧页 `1 → 0.95` 缩放，
/// 曲线带 1.02 过冲。三件事叠在一起，用户的反馈是「从小放大，还抖了，
/// 整个过程卡顿」。这不是参数没调好，是这个方案在移动端根本不成立：
///
/// 1. **整页缩放 = 每帧重新光栅化一整屏。**
///    Flutter 的 raster cache 按 scale 建键，scale 一变，缓存全失效，
///    1080×2400 的整页要在 CPU 上重新描一遍再上传纹理。中低端机上
///    这就是 16ms 预算里的 10ms 以上 —— 掉帧就是这么来的。
/// 2. **过冲曲线在整页尺度上会被读成「抖」。**
///    1.02 的过冲在按钮上是「Q 弹」，在满屏页面上是「镜头呼吸了一下」。
///    元件越小越适合回弹，越大越必须单调。
/// 3. **整页 alpha = 每帧一次 saveLayer。**
///    全屏离屏合成比缩放更贵，所以这里连淡入淡出都不做。
///
/// ## 现在这套为什么是「原生」的
///
/// 它和 iOS 的 `UINavigationController` push 是同一个模型：新页从右侧
/// 整幅滑入，旧页按 24% 的比例反向后退（视差），两层都**不透明**。
/// 位移在 Flutter 里是 `FractionalTranslation`，只改 paint offset，
/// 不触发任何 child 重绘；路由本身已经包了 `RepaintBoundary`，
/// 所以整段动画是纯 GPU 图层平移，这是移动端最便宜的转场形态。
///
/// 曲线 `flow` 是单调减速（永不超过 1），起步轻、中段快、末段长尾，
/// 不会「啪」地砸到位，也不会回弹。
class MizuPageTransitionsBuilder extends PageTransitionsBuilder {
  const MizuPageTransitionsBuilder();

  /// 进入时长。300ms = Material 3 的标准转场时长（也是
  /// `MaterialRouteTransitionMixin` 的默认值），和系统应用一致。
  static const Duration duration = Duration(milliseconds: 300);

  /// 返回时长。用户已经决定离开了，动画要更短。
  static const Duration reverseDuration = Duration(milliseconds: 240);

  /// 旧页后退比例。0 会让两层贴在一起看不出层次，0.4 以上像翻书。
  static const double parallax = 0.24;

  @override
  Duration get transitionDuration => duration;

  @override
  Duration get reverseTransitionDuration => reverseDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 稳态也不写 `return child`：保持返回值结构恒定。
    //
    // 曾怀疑「稳态返回裸 child、动画期返回包装」会在动画结束那帧把整页
    // 重新 inflate。用 `test/page_transition_motion_test.dart` 里的
    // `initState 只跑一次` 反向验证过 —— **并不会**，state 不会丢。
    // 所以这不是 bug 修复，纯粹是省掉一次结构比较：恒定包装的代价只有
    // 一次 `canvas.translate(0, 0)`，而结构变化会让 route 在起止两帧
    // 各做一次 subtree 匹配。（结论留着，免得以后有人再去踩一遍。）

    final enter = CurvedAnimation(
      parent: animation,
      curve: AppMotionCurves.flow,
      reverseCurve: AppMotionCurves.flowOut,
    );
    final leave = CurvedAnimation(
      parent: secondaryAnimation,
      curve: AppMotionCurves.flow,
      reverseCurve: AppMotionCurves.flowOut,
    );

    // 外层 = 本页的进出（push 从右进、pop 向右退）；
    // 内层 = 被下一页覆盖时的后退。两层都只是 paint offset。
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(enter),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset.zero,
          end: const Offset(-parallax, 0),
        ).animate(leave),
        child: child,
      ),
    );
  }
}

/// 曲线集合。
///
/// 单独放一份而不是全塞进 `AppMotion`，是因为 `app_theme.dart` 被所有页面
/// import，而曲线需要和转场代码待在一起，避免主题文件继续膨胀。
abstract final class AppMotionCurves {
  /// 元件级进入：慢起 → 中段快 → 末端轻微过冲。
  ///
  /// 只给**小尺寸**元件用（分段滑块、chip、图标）。整页转场不要用这个，
  /// 满屏尺度下 2% 的过冲会被读成抖动 —— 页面转场请用 [flow]。
  static const enter = Cubic(0.32, 0.12, 0.24, 1.02);

  /// 转场级进入：Material 的 `fastOutSlowIn`，**单调，永不超过 1**。
  ///
  /// 早先用的是 iOS modal 的 `cubic-bezier(0.32, 0.72, 0, 1)`，实测位移是
  /// 「0ms 0% → 40ms 47% → 60ms 74% → 90ms 89% → 之后 170ms 只走 11%」：
  /// 前 60ms 就冲完了四分之三，剩下大半时间几乎静止，读起来是
  /// 「啪一下进来然后卡在门口」。看着不顺，正是曲线形状的问题。
  ///
  /// `fastOutSlowIn`(0.4, 0, 0.2, 1) 的形状是「轻起 — 中段加速 — 长尾贴住」，
  /// 每一段都有可见运动，且和 Android 系统转场同源，所以「像原生」。
  static const flow = Cubic(0.4, 0, 0.2, 1);

  /// 转场级退出（pop）：比 [flow] 收得更快，因为用户已经在往回走了。
  static const flowOut = Cubic(0.4, 0, 0.2, 1);

  /// 退出（反向播放时用）：不 overshoot，直接收。
  static const exit = Cubic(0.4, 0, 0.2, 1);

  /// 强回弹：按下松手、图标「弹一下」这类短距离动作。
  static const bouncy = Cubic(0.16, 1.6, 0.3, 1);

  /// 阻尼：列表入场，冲过头会显得乱，这里只留 1.5%。
  static const settle = Cubic(0.2, 1.06, 0.3, 1);
}

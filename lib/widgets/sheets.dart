import 'package:flutter/material.dart';

import '../theme/page_transitions.dart';

/// 全站统一的底部弹层入口。
///
/// 为什么不直接调 `showModalBottomSheet`：Material 默认的 250ms
/// `easeOutCubic` 弹层读起来是「一块板子被推上来又停住」，没有重量。
/// 这里只改两件事：
///   1. 时长给到 340ms —— 太短看不出行程，太长像卡顿；
///   2. 曲线用 [AppMotionCurves.enter]（末段有极小过冲），收尾会「顿」一下。
///
/// ⚠️ 不能用带明显过冲的 `bouncy`：弹层的位移动画是按
/// `(1 - value) * height` 换算的，value 冲过 1 会让整块板子**越过目标位置**，
/// 底部露出一条底色缝隙，看起来像渲染错位。
///
/// 参数与 `showModalBottomSheet` 完全一致，调用方只换函数名。
Future<T?> showLiquidSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  String? barrierLabel,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  Color? barrierColor,
  bool isScrollControlled = false,
  double scrollControlDisabledMaxHeightRatio = 9.0 / 16.0,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
  AnimationController? transitionAnimationController,
  Offset? anchorPoint,
  AnimationStyle? sheetAnimationStyle,
  bool? requestFocus,
}) {
  return showModalBottomSheet<T>(
    context: context,
    builder: builder,
    backgroundColor: backgroundColor,
    barrierLabel: barrierLabel,
    elevation: elevation,
    shape: shape,
    clipBehavior: clipBehavior,
    constraints: constraints,
    barrierColor: barrierColor,
    isScrollControlled: isScrollControlled,
    scrollControlDisabledMaxHeightRatio: scrollControlDisabledMaxHeightRatio,
    useRootNavigator: useRootNavigator,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: showDragHandle,
    useSafeArea: useSafeArea,
    routeSettings: routeSettings,
    transitionAnimationController: transitionAnimationController,
    anchorPoint: anchorPoint,
    requestFocus: requestFocus,
    sheetAnimationStyle: sheetAnimationStyle ?? liquidSheetStyle,
  );
}

/// 弹层的动效参数。以后要统一调手感，只改这里。
const AnimationStyle liquidSheetStyle = AnimationStyle(
  duration: Duration(milliseconds: 300),
  reverseDuration: Duration(milliseconds: 220),
  curve: _sheetIn,
  reverseCurve: AppMotionCurves.exit,
);

/// 弹层专用的进场曲线。
///
/// 不能用带过冲的 `enter`：Flutter 的弹层位移是
/// `dy = viewport.height - sheet.height * value`，value 一旦超过 1，
/// 整块板子会**越过目标位置**，屏幕底部露出一条底色缝 —— 看着像渲染错误。
/// 这里用「起步快、末段长尾」的材料强调曲线，没有过冲但有重量。
const Cubic _sheetIn = Cubic(0.16, 0.84, 0.24, 1);

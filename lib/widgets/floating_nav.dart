import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

class NavItem {
  const NavItem(this.icon, this.activeIcon, this.labelKey);
  final IconData icon;
  final IconData activeIcon;
  final String labelKey;
}

/// 悬浮底栏：5 个入口 + 滑块高亮。
///
/// 之前选中项的文字用 `AppColors.ink`（纯黑）压在蓝色块上，浅色主题下几乎看不见；
/// 现在统一用 accent 上的对比色，两套主题都清楚。
class FloatingNav extends StatelessWidget {
  const FloatingNav({super.key, required this.index, required this.onChanged, this.frosted = true});
  final int index;
  final ValueChanged<int> onChanged;

  /// 是否开启磨砂。滚动中传 false —— 下方内容每帧在变，模糊要每帧重采样，
  /// 是滑动掉帧的主要来源；而滚动时用户也看不清磨砂效果。
  final bool frosted;

  static const items = [
    NavItem(Icons.account_balance_wallet_outlined, Icons.account_balance_wallet_rounded, 'nav.wallet'),
    NavItem(Icons.swap_horiz_outlined, Icons.swap_horiz_rounded, 'nav.swap'),
    // 第三个入口由「链上/区块浏览器」改为「打狗平台」。
    // 区块浏览器是钱包自带工具，移到「应用」页顶部与「连接钱包」放一起，
    // 不再占一个底栏 tab，也不与第三方 DApp 混在目录里。
    NavItem(Icons.rocket_launch_outlined, Icons.rocket_launch_rounded, 'nav.launchpad'),
    NavItem(Icons.public_outlined, Icons.public_rounded, 'nav.dapp'),
    NavItem(Icons.tune_rounded, Icons.tune_rounded, 'nav.settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, 10),
      // RepaintBoundary 把底栏从页面里隔离出来：滑块每帧移动时只重绘这 64dp
      // 的一条，不会把整个 Scaffold 一起拉进重绘。
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          child: _FrostedShell(
            enabled: frosted,
            child: Container(
              height: 64,
              decoration: BoxDecoration(
                // 关掉磨砂时底色要更实：没有模糊兜底，半透明会让下方文字透上来。
                color: tone.isDark
                    ? tone.surface.withValues(alpha: frosted ? 0.90 : 0.98)
                    : Colors.white.withValues(alpha: frosted ? 0.95 : 0.99),
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: tone.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: tone.isDark ? 0.30 : 0.05),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  // 滑块用 AnimatedAlign 而不是 AnimatedPositioned：
                  // 后者每帧改 layout，会把整条 Row 的 5 个格子重新排版；
                  // AnimatedAlign 只改绘制偏移，子树完全不参与布局。
                  AnimatedAlign(
                    alignment: Alignment(_slotX, 0),
                    duration: AppMotion.springing,
                    // 滑块是「短距离大块」的动作，过冲必须够大才看得出来：
                    // 5 格宽 390dp 时一格 78dp，2.6% 的过冲只有 2px，
                    // 而 bouncy 的 9% 是 7px，才有「弹过去再回正」的手感。
                    curve: AppMotion.bouncy,
                    child: FractionallySizedBox(
                      widthFactor: 1 / items.length,
                      heightFactor: 1,
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: tone.accent.withValues(alpha: tone.isDark ? 0.16 : 0.10),
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: List.generate(items.length, (itemIndex) {
                      final item = items[itemIndex];
                      final selected = itemIndex == index;
                      return Expanded(
                        child: Semantics(
                          selected: selected,
                          button: true,
                          label: context.tr(item.labelKey),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              onChanged(itemIndex);
                            },
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                // 选中时图标先冲过 1.12 再落回，就是这个「弹一下」
                                // 让切换有落点；取消选中直接缩回 1。
                                TweenAnimationBuilder<double>(
                                  tween: Tween<double>(begin: 1, end: selected ? 1.12 : 1),
                                  duration: AppMotion.springing,
                                  curve: selected ? AppMotion.bouncy : AppMotion.standard,
                                  builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                                  child: Icon(
                                    selected ? item.activeIcon : item.icon,
                                    size: AppControl.iconLg,
                                    color: selected ? tone.accent : tone.textFaint,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  context.tr(item.labelKey),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10,
                                    height: 1,
                                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                    color: selected ? tone.accent : tone.textFaint,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 把 0..n-1 映射到 -1..1（Align 的坐标系）。
  double get _slotX {
    final n = items.length;
    if (n <= 1) return 0;
    return index / (n - 1) * 2 - 1;
  }
}

/// 磨砂外壳。关掉时完全不创建 `BackdropFilter` ——
/// 把 sigma 设成 0 仍然会走一次图层采样，等于没省。
class _FrostedShell extends StatelessWidget {
  const _FrostedShell({required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return BackdropFilter(
      // 24 的 sigma 在 1080p 上要采 49×49 的卷积核，中端机每帧 4–6ms 就没了。
      // 14 与 24 在「磨砂玻璃」这个观感上几乎无法区分，但采样数少一半以上。
      filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
      child: child,
    );
  }
}

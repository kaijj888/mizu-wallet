import 'package:flutter/material.dart';

import 'core/currency.dart';
import 'l10n/app_localizations.dart';
import 'screens/home_shell.dart';
import 'screens/onboarding_screen.dart';
import 'screens/unlock_screen.dart';
import 'state/wallet_controller.dart';
import 'theme/app_theme.dart';

class MizuApp extends StatefulWidget {
  const MizuApp({super.key, required this.controller});
  final WalletController controller;

  @override
  State<MizuApp> createState() => _MizuAppState();
}

class _MizuAppState extends State<MizuApp> {
  final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  late AppStage _stage = widget.controller.stage;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onStageChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onStageChanged);
    super.dispose();
  }

  /// 上锁 / 换钱包时把压在上面的页面全部弹掉。
  ///
  /// `MaterialApp.home` 换了只替换**根路由**，压在上面的页面还在：
  /// 用户切了钱包或者自动上锁后，屏幕上仍停着上一个钱包的详情页、发送页，
  /// 上面的按钮还能继续点 —— 那不是显示问题，是直接操作了别的账户。
  void _onStageChanged() {
    final stage = widget.controller.stage;
    if (stage == _stage) return;
    final locking = stage == AppStage.locked && _stage == AppStage.ready;
    _stage = stage;
    if (!locking) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
    });
  }

  @override
  Widget build(BuildContext context) {
    // 同时监听钱包状态与「计价货币」修订号：切换法币后整棵树重建，
    // 避免只有部分页面立即换符号、其他页面还是旧货币。
    return AnimatedBuilder(
      animation: Listenable.merge([widget.controller, Money.revision]),
      builder: (context, _) => MaterialApp(
        navigatorKey: _navigator,
        title: 'Mizu · Sui Wallet',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(redUp: widget.controller.redUp),
        darkTheme: AppTheme.dark(redUp: widget.controller.redUp),
        themeMode: widget.controller.themeMode,
        locale: widget.controller.locale,
        // 全局滚动行为：统一成 iOS 的橡皮筋回弹。
        //
        // 之前大多数页面各写各的 physics，剩下没写的用 Android 默认的
        // Clamping（到边界直接死停）—— 同一个 App 里两种手感，滑到底部
        // 有的页面「弹一下」有的页面「撞墙」。这里给一个全局默认，
        // 页面里显式写的 physics 仍然优先。
        scrollBehavior: const _MizuScrollBehavior(),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: switch (widget.controller.stage) {
          AppStage.onboarding => OnboardingScreen(controller: widget.controller),
          // key 里带地址：解锁页上「换个钱包」时 stage 仍是 locked，
          // 没有 key 的话 Flutter 会复用同一个 State —— 于是图案开关、
          // 指纹按钮、已输入的密码全停在上一个钱包上，
          // 新钱包（尤其是只设了密码的那个）会卡在图案界面画不出来。
          AppStage.locked => UnlockScreen(key: ValueKey(widget.controller.address), controller: widget.controller),
          AppStage.ready => HomeShell(controller: widget.controller),
        },
      ),
    );
  }
}

/// 橡皮筋回弹 + 关掉 Android 的拉伸指示器。
///
/// 两者不能同时开：`StretchingOverscrollIndicator` 会在越界时把内容拉伸，
/// 而 `BouncingScrollPhysics` 已经让内容位移了，叠在一起会看到「拉长又偏移」。
class _MizuScrollBehavior extends MaterialScrollBehavior {
  const _MizuScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/integrity.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/floating_nav.dart';
import '../widgets/tab_stage.dart';
import 'activity_screen.dart';
import 'dapp_screen.dart';
import 'launchpad_screen.dart';
import 'settings_screen.dart';
import 'swap_screen.dart';
import 'wallet_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});
  final WalletController controller;
  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int index = 0;

  /// 每次进程启动只提示一次，不在每个页面都弹。
  static bool _integrityWarned = false;

  /// 页面是否正在滚动。
  ///
  /// 底栏的磨砂玻璃（`BackdropFilter`）每帧都要把下方 64dp 的内容重新采样
  /// 一次高斯模糊。静止时这是 0 开销（有 RepaintBoundary），但滚动时下方
  /// 内容每帧都在变，模糊就得每帧重算 —— 这是「滑动时掉帧」最主要的来源，
  /// 而且滑动中的磨砂本来也看不清。所以滚动期间直接退回半透明纯色。
  bool _scrolling = false;
  Timer? _scrollIdle;

  /// 退到后台多久之后自动上锁。
  ///
  /// 之前根本没有自动上锁：解锁后把手机放进兜里，拿起来的人直接就是
  /// 已解锁的钱包，指纹 / 图案只是「打开时的一道门」。留一分钟是给
  /// 「切出去复制个地址再切回来」留余地，再久就必须重新解锁。
  static const Duration _autoLockAfter = Duration(seconds: 60);
  DateTime? _backgroundedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _warnIfCompromised());
  }

  @override
  void dispose() {
    _scrollIdle?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 滚动开始 / 结束的通知。
  ///
  /// 只在「状态翻转」时 setState：滚动中每帧都会来一次通知，
  /// 每帧 setState 反而会把整个骨架标记为需要重建。
  bool _onScrollNotification(ScrollNotification notification) {
    if (!_scrolling) setState(() => _scrolling = true);
    _scrollIdle?.cancel();
    _scrollIdle = Timer(const Duration(milliseconds: 240), () {
      if (mounted) setState(() => _scrolling = false);
    });
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 只认 paused / hidden：inactive 在拉通知栏、系统指纹框弹出时也会来，
    // 用它计时会把用户正常操作当成「离开了」。
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _backgroundedAt ??= DateTime.now();
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    final since = _backgroundedAt;
    _backgroundedAt = null;
    if (since == null) return;
    if (DateTime.now().difference(since) >= _autoLockAfter) {
      // lock() 内部会卸掉签名器并把 stage 切到 locked；
      // 观察地址 / 多签没有本地私钥，stage 保持不变。
      widget.controller.lock();
    }
  }

  /// root / 注入提示。
  ///
  /// 为什么只在「设备已被控制系统」时弹：这是在说「你正在用的这些保护
  /// 已经不成立了」，属于必须知道的事。可疑级别的信号（test-keys、
  /// 可调试构建）大多是定制 ROM，弹了只会让正常用户以为出 bug ——
  /// 那些放在设置页里可查。
  Future<void> _warnIfCompromised() async {
    if (_integrityWarned) return;
    _integrityWarned = true;
    final report = await IntegrityService.scan();
    if (!mounted || !report.isCompromised) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(Icons.gpp_bad_rounded, color: dialogContext.tone.danger),
        title: Text(dialogContext.tr('integrity.warnTitle')),
        content: Text(dialogContext.tr('integrity.warnBody')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(dialogContext.tr('integrity.ack'))),
        ],
      ),
    );
  }

  void selectTab(int value) {
    if (value == index) return;
    HapticFeedback.selectionClick();
    setState(() => index = value);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      WalletScreen(
        controller: widget.controller,
        // 只有当前可见的资产页才轮询，避免在其它 Tab 时也在刷网络。
        isActive: index == 0,
        onOpenActivity: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => ActivityScreen(controller: widget.controller))),
      ),
      SwapScreen(controller: widget.controller),
      // 第三个 tab 现在是打狗平台；区块浏览器改为「应用」页顶部的钱包原生工具入口。
      LaunchpadScreen(controller: widget.controller, isActive: index == 2),
      DappScreen(controller: widget.controller),
      SettingsScreen(controller: widget.controller),
    ];
    return Scaffold(
      extendBody: true,
      // 以前这里直接是 `IndexedStack`：切换 tab 是「咔」一下硬切，没有任何
      // 过渡。现在换成 `TabStage`（短促淡入 + 8dp 上浮，**不缩放**），
      // 同时用 `TickerMode` 把不可见页面的动画 ticker 全部静音 ——
      // 首页的骨架闪动、打狗页的行情脉冲、应用页的加载动画，在别的
      // tab 上本来还在每帧跑。
      body: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: TabStage(index: index, children: pages),
      ),
      bottomNavigationBar: FloatingNav(index: index, onChanged: selectTab, frosted: !_scrolling),
    );
  }
}

import 'dart:async';

import 'package:flutter/services.dart';

/// Best-effort screen capture protection via a tiny platform channel.
///
/// On Android this toggles `FLAG_SECURE` on the activity window. On platforms
/// without support (or if the channel is unavailable) the call is a no-op.
///
/// 重要：FLAG_SECURE 是 activity 级全局开关，多个页面各自 set(false) 会互相
/// 踩踏 —— 例如用户查看一次助记词后，助记词页 dispose 时关掉开关，
/// 导致整个钱包（解锁页、资产页）的截屏保护被永久关闭。
/// 因此这里用引用计数管理：只有最后一个持有者释放时才真正关闭。
abstract final class SecureFlag {
  static const _channel = MethodChannel('com.mizu.wallet/secure');

  /// 当前持有防截屏的「持有者」数量。
  static int _holders = 0;

  /// 实际下发到平台的防截屏状态（避免重复下发同一状态）。
  static bool _applied = false;

  /// 申请防截屏保护。返回一个释放函数，调用后释放自己的那份保护。
  ///
  /// 用法：`final release = SecureFlag.acquire(); ... release();`
  static Future<void> Function() acquire() {
    _holders++;
    // 实际下发是异步的，但调用方不需要等待：FLAG_SECURE 下一帧生效即可。
    unawaited(_apply());
    return () async {
      if (_holders > 0) _holders--;
      await _apply();
    };
  }

  /// 直接设置开关（兼容旧调用点）。
  /// 注意：优先使用 [acquire]，避免多处 set(false) 互相覆盖。
  static Future<void> set(bool secure) async {
    if (secure) {
      _holders = _holders > 0 ? _holders : 1;
    } else {
      _holders = 0;
    }
    await _apply();
  }

  /// 当前是否处于防截屏状态（供自检与测试使用）。
  static bool get isSecure => _applied;

  static Future<void> _apply() async {
    final target = _holders > 0;
    if (target == _applied) return;
    _applied = target;
    try {
      await _channel.invokeMethod('setSecureFlag', {'secure': target});
    } catch (_) {
      // Non-fatal: capture protection is best-effort.
    }
  }
}

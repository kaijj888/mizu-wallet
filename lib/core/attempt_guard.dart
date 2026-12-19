import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 解锁失败节流：图案 / 密码连续输错后强制冷却，重启应用也无法绕过。
///
/// 之前失败次数只存在于内存里，杀进程重进就能无限试 —— 对 4 位密码来说
/// 这是实打实的暴力破解窗口。这里把计数与冷却截止时间落到本机偏好存储。
abstract final class AttemptGuard {
  static const _threshold = 5;
  static const _baseSeconds = 30;
  static const _maxSeconds = 300;

  static String _key(String scope) => 'attempt_$scope';

  static Future<_State> _read(String scope) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(scope));
    if (raw == null) return const _State(0, 0);
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return _State((map['count'] as num?)?.toInt() ?? 0, (map['until'] as num?)?.toInt() ?? 0);
    } catch (_) {
      return const _State(0, 0);
    }
  }

  static Future<void> _write(String scope, _State state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(scope), jsonEncode({'count': state.count, 'until': state.until}));
  }

  /// 剩余冷却时间；为 0 表示可以尝试。
  static Future<Duration> cooldown(String scope) async {
    final state = await _read(scope);
    if (state.until <= 0) return Duration.zero;
    final remain = state.until - DateTime.now().millisecondsSinceEpoch;
    return remain > 0 ? Duration(milliseconds: remain) : Duration.zero;
  }

  /// 记一次失败，返回本次需要冷却的时长（0 表示还没触发）。
  static Future<Duration> fail(String scope) async {
    final state = await _read(scope);
    final count = state.count + 1;
    if (count < _threshold) {
      await _write(scope, _State(count, 0));
      return Duration.zero;
    }
    // 5 次后锁 30s，之后每多错 3 次再加 30s，上限 5 分钟。
    final extra = ((count - _threshold) ~/ 3) * _baseSeconds;
    final seconds = (_baseSeconds + extra).clamp(_baseSeconds, _maxSeconds);
    final until = DateTime.now().add(Duration(seconds: seconds)).millisecondsSinceEpoch;
    await _write(scope, _State(count, until));
    return Duration(seconds: seconds);
  }

  /// 成功一次即清零。
  static Future<void> clear(String scope) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(scope));
  }
}

class _State {
  const _State(this.count, this.until);
  final int count;
  final int until;
}

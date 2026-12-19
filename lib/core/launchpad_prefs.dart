/// 发射台下单偏好：快捷金额、滑点、Gas 预算口径。
///
/// 用户明确要求「快捷金额不能自定义」——旧的 `[0.5, 1, 2, 5]` 是写死的常数。
/// 这里改成可增删、去重、排序、落盘的真实用户配置。
library;

import 'package:shared_preferences/shared_preferences.dart';

class LaunchpadPrefs {
  LaunchpadPrefs._();

  static final LaunchpadPrefs instance = LaunchpadPrefs._();

  static const String _keyQuickAmounts = 'launchpad.quickAmounts.v1';
  static const String _keySlippageBps = 'launchpad.slippageBps.v1';

  /// 默认快捷金额（SUI）。
  static const List<double> defaultQuickAmounts = [0.5, 1.0, 2.0, 5.0];

  /// 允许的边界：单笔上限 50 SUI（与 [LaunchpadPolicy.maxTradeMist] 一致）。
  static const double minAmount = 0.001;
  static const double maxAmount = 50.0;
  static const int maxQuickCount = 8;

  List<double> _quickAmounts = List.of(defaultQuickAmounts);
  int _slippageBps = 500;

  List<double> get quickAmounts => List.unmodifiable(_quickAmounts);

  int get slippageBps => _slippageBps;

  double get slippagePercent => _slippageBps / 100.0;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_keyQuickAmounts);
      if (raw != null) _quickAmounts = _sanitize(raw);
      final bps = prefs.getInt(_keySlippageBps);
      if (bps != null) _slippageBps = bps.clamp(10, 5000);
    } catch (_) {
      _quickAmounts = List.of(defaultQuickAmounts);
      _slippageBps = 500;
    }
  }

  static List<double> _sanitize(List<String> raw) {
    final out = <double>[];
    final seen = <String>{};
    for (final s in raw) {
      final v = double.tryParse(s);
      if (v == null || v < minAmount || v > maxAmount) continue;
      // 规范到 4 位小数再去重，避免 0.5 / 0.5000 并存。
      final key = v.toStringAsFixed(4);
      if (!seen.add(key)) continue;
      out.add(v);
      if (out.length >= maxQuickCount) break;
    }
    if (out.isEmpty) return List.of(defaultQuickAmounts);
    out.sort();
    return out;
  }

  /// 添加一个快捷金额。越界 / 重复 / 超数量返回 false。
  Future<bool> addQuickAmount(double value) async {
    if (value < minAmount || value > maxAmount) return false;
    final key = value.toStringAsFixed(4);
    if (_quickAmounts.any((v) => v.toStringAsFixed(4) == key)) return false;
    if (_quickAmounts.length >= maxQuickCount) return false;
    _quickAmounts = [..._quickAmounts, value]..sort();
    await _persist();
    return true;
  }

  Future<void> removeQuickAmount(double value) async {
    final key = value.toStringAsFixed(4);
    _quickAmounts = _quickAmounts.where((v) => v.toStringAsFixed(4) != key).toList();
    // 不允许清空到无法使用：删空时回落到默认。
    if (_quickAmounts.isEmpty) _quickAmounts = List.of(defaultQuickAmounts);
    await _persist();
  }

  Future<void> resetQuickAmounts() async {
    _quickAmounts = List.of(defaultQuickAmounts);
    await _persist();
  }

  /// 滑点用基点（bps）：50% 上限、0.1% 下限。
  Future<bool> setSlippageBps(int bps) async {
    if (bps < 10 || bps > 5000) return false;
    _slippageBps = bps;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_keySlippageBps, bps);
    } catch (_) {}
    return true;
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _keyQuickAmounts,
        _quickAmounts.map((v) => v.toString()).toList(growable: false),
      );
    } catch (_) {}
  }

  /// 测试注入点。
  void configureForTest({List<double>? quickAmounts, int? slippageBps}) {
    if (quickAmounts != null) _quickAmounts = _sanitize(quickAmounts.map((v) => '$v').toList());
    if (slippageBps != null) _slippageBps = slippageBps.clamp(10, 5000);
  }

  /// 快捷金额的可读标签（去掉无意义的 .0）。
  static String label(double v) {
    final s = v.toStringAsFixed(4).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return s.isEmpty ? '0' : s;
  }
}

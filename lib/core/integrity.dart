import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';

/// 设备完整性等级。
enum DeviceIntegrity {
  /// 没能检测（非 Android、平台通道缺失、检测抛异常）。
  unknown,
  clean,

  /// 有可疑迹象但没到"已被控制系统"的程度（如 test-keys、开了 adb 调试）。
  suspicious,

  /// 有 root / 注入迹象。前面那些 Keystore、图案密钥保护都可能已被绕过。
  compromised,
}

class IntegrityReport {
  const IntegrityReport({
    required this.integrity,
    this.signals = const [],
    this.device = '',
    this.sdk = 0,
    this.scannedAt,
  });

  final DeviceIntegrity integrity;

  /// 命中的信号 id（如 `su_binary`、`frida_injected`）。
  final List<String> signals;

  final String device;
  final int sdk;
  final DateTime? scannedAt;

  bool get isCompromised => integrity == DeviceIntegrity.compromised;
  bool get isClean => integrity == DeviceIntegrity.clean;
  bool get isKnown => integrity != DeviceIntegrity.unknown;

  /// 命中项的可读文案（按当前语言渲染）。
  List<String> get signalLabels => [
        for (final id in signals) AppLocalizations.tOf('integrity.signal.$id'),
      ];

  static const unknown = IntegrityReport(integrity: DeviceIntegrity.unknown);

  IntegrityReport copyWith({DateTime? scannedAt}) => IntegrityReport(
        integrity: integrity,
        signals: signals,
        device: device,
        sdk: sdk,
        scannedAt: scannedAt ?? this.scannedAt,
      );
}

/// 设备完整性检测。
///
/// **这不是安全边界。** root 设备上这段代码本身就可能被 hook、返回值可能是
/// 伪造的"干净"。它只解决两件事：
///   1. 让用户知道自己处在一个「之前的保护可能已失效」的环境里；
///   2. 给导出助记词这类不可逆操作加一道闸。
///
/// 任何基于它的"防护"都不应该把用户锁死在门外 —— 那种设计的实际效果是
/// 拦住诚实用户、拦不住攻击者（Magisk Hide / Zygisk 专门干这个）。
abstract final class IntegrityService {
  static const MethodChannel _channel = MethodChannel('com.mizu.wallet/integrity');

  static const _cacheTtl = Duration(minutes: 5);

  static IntegrityReport? _cache;

  @visibleForTesting
  static void debugSet(IntegrityReport? report) => _cache = report;

  /// 单元测试跑在桌面上，`Platform.isAndroid` 恒为 false。
  /// 打开这个开关让测试也能打到通道上（否则测的永远是 unknown 分支）。
  @visibleForTesting
  static bool debugScanOnAnyPlatform = false;

  /// 扫描一次（结果缓存 5 分钟：启动期多处会查询，重复扫没意义）。
  static Future<IntegrityReport> scan({bool force = false}) async {
    final cached = _cache;
    if (!force && cached != null && cached.scannedAt != null) {
      if (DateTime.now().difference(cached.scannedAt!) < _cacheTtl) return cached;
    }
    if (!Platform.isAndroid && !debugScanOnAnyPlatform) {
      // iOS 的越狱检测需要单独实现（见 README 已知限制），这里如实返回未知，
      // 不要假装"干净"——那会让 UI 显示一个假的绿色盾牌。
      return _cache = IntegrityReport.unknown.copyWith(scannedAt: DateTime.now());
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('scan');
      if (raw == null) {
        return _cache = IntegrityReport.unknown.copyWith(scannedAt: DateTime.now());
      }
      final level = (raw['level'] as num?)?.toInt() ?? 0;
      final signals = (raw['signals'] as List?)?.map((e) => '$e').toList() ?? const [];
      final report = IntegrityReport(
        integrity: switch (level) {
          >= 2 => DeviceIntegrity.compromised,
          1 => DeviceIntegrity.suspicious,
          _ => DeviceIntegrity.clean,
        },
        signals: signals,
        device: raw['device'] as String? ?? '',
        sdk: (raw['sdk'] as num?)?.toInt() ?? 0,
        scannedAt: DateTime.now(),
      );
      return _cache = report;
    } on MissingPluginException {
      return _cache = IntegrityReport.unknown.copyWith(scannedAt: DateTime.now());
    } catch (_) {
      return _cache = IntegrityReport.unknown.copyWith(scannedAt: DateTime.now());
    }
  }
}

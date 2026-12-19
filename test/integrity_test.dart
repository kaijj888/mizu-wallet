import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/integrity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.mizu.wallet/integrity');

  void mock(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  setUp(() => IntegrityService.debugScanOnAnyPlatform = true);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    IntegrityService.debugSet(null);
    IntegrityService.debugScanOnAnyPlatform = false;
  });

  test('level=2 判为 compromised（root / 注入）', () async {
    mock((call) async => {
          'level': 2,
          'signals': ['su_binary', 'magisk'],
          'device': 'Xiaomi 14',
          'sdk': 34,
        });
    IntegrityService.debugSet(null);
    final report = await IntegrityService.scan(force: true);
    expect(report.integrity, DeviceIntegrity.compromised);
    expect(report.isCompromised, isTrue);
    expect(report.signals, contains('su_binary'));
    expect(report.device, 'Xiaomi 14');
  });

  test('level=1 是可疑但不是已被控制系统', () async {
    mock((call) async => {
          'level': 1,
          'signals': ['test_keys'],
          'device': 'Pixel',
          'sdk': 33,
        });
    IntegrityService.debugSet(null);
    final report = await IntegrityService.scan(force: true);
    expect(report.integrity, DeviceIntegrity.suspicious);
    // 关键：可疑级别不能当成 compromised —— 定制 ROM 很常见，
    // 一上来就弹红色警告会让正常用户以为 App 坏了。
    expect(report.isCompromised, isFalse);
  });

  test('通道缺失时如实返回 unknown，而不是假装干净', () async {
    IntegrityService.debugSet(null);
    mock((call) async => throw MissingPluginException());
    final report = await IntegrityService.scan(force: true);
    expect(report.integrity, DeviceIntegrity.unknown);
    expect(report.isClean, isFalse);
    expect(report.isKnown, isFalse);
  });

  test('结果缓存，不重复扫（启动期多处查询）', () async {
    var calls = 0;
    mock((call) async {
      calls++;
      return {'level': 0, 'signals': <String>[], 'device': 'd', 'sdk': 34};
    });
    IntegrityService.debugSet(null);
    await IntegrityService.scan(force: true);
    await IntegrityService.scan();
    await IntegrityService.scan();
    expect(calls, 1);
  });

  test('未知信号 id 也要有兜底文案，不能抛异常', () async {
    mock((call) async => {
          'level': 2,
          'signals': ['some_future_signal'],
          'device': 'd',
          'sdk': 34,
        });
    IntegrityService.debugSet(null);
    final report = await IntegrityService.scan(force: true);
    expect(() => report.signalLabels, returnsNormally);
  });

  test('原生侧检测项必须覆盖已知的 root / 注入手段', () {
    // 结构断言：这些是「本来能查到却没查」的典型遗漏，用测试钉住。
    final kotlin = File(
      'android/app/src/main/kotlin/com/mizu/mizu_wallet/MainActivity.kt',
    ).readAsStringSync();
    for (final marker in [
      '/system/bin/su',
      'magisk',
      'ro.debuggable',
      'frida',
      'xposed',
      'getprop',
    ]) {
      expect(kotlin.contains(marker), isTrue, reason: '缺少检测项：$marker');
    }
  });
}

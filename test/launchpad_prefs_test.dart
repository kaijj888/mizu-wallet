/// 快捷金额 / 滑点的真实用户配置（去重、排序、范围、落盘）。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LaunchpadPrefs.instance.configureForTest(
      quickAmounts: LaunchpadPrefs.defaultQuickAmounts,
      slippageBps: 500,
    );
  });

  test('默认 4 个快捷金额，滑点 5%', () {
    expect(LaunchpadPrefs.instance.quickAmounts,
        LaunchpadPrefs.defaultQuickAmounts);
    expect(LaunchpadPrefs.instance.slippageBps, 500);
    expect(LaunchpadPrefs.instance.slippagePercent, 5.0);
  });

  test('用户可添加自定义金额，结果排序去重', () async {
    expect(await LaunchpadPrefs.instance.addQuickAmount(3.5), isTrue);
    expect(LaunchpadPrefs.instance.quickAmounts,
        [0.5, 1.0, 2.0, 3.5, 5.0]);
    // 重复 / 越界 / 超 8 个都拒绝。
    expect(await LaunchpadPrefs.instance.addQuickAmount(3.5), isFalse);
    expect(await LaunchpadPrefs.instance.addQuickAmount(0), isFalse);
    expect(await LaunchpadPrefs.instance.addQuickAmount(0.0001), isFalse);
    expect(await LaunchpadPrefs.instance.addQuickAmount(51), isFalse);
  });

  test('最多 8 个快捷金额', () async {
    for (var i = 1; i <= LaunchpadPrefs.maxQuickCount + 2; i++) {
      await LaunchpadPrefs.instance.addQuickAmount(i + 10.0);
    }
    expect(LaunchpadPrefs.instance.quickAmounts.length,
        lessThanOrEqualTo(LaunchpadPrefs.maxQuickCount));
  });

  test('删除后仍可用：删空自动回落默认', () async {
    for (final v in List<double>.of(LaunchpadPrefs.instance.quickAmounts)) {
      await LaunchpadPrefs.instance.removeQuickAmount(v);
    }
    expect(LaunchpadPrefs.instance.quickAmounts,
        LaunchpadPrefs.defaultQuickAmounts);
  });

  test('重置恢复默认', () async {
    await LaunchpadPrefs.instance.addQuickAmount(9);
    await LaunchpadPrefs.instance.resetQuickAmounts();
    expect(LaunchpadPrefs.instance.quickAmounts,
        LaunchpadPrefs.defaultQuickAmounts);
  });

  test('滑点范围 0.1% ~ 50%，越界拒绝', () async {
    expect(await LaunchpadPrefs.instance.setSlippageBps(300), isTrue);
    expect(LaunchpadPrefs.instance.slippageBps, 300);
    expect(await LaunchpadPrefs.instance.setSlippageBps(9), isFalse);
    expect(await LaunchpadPrefs.instance.setSlippageBps(5001), isFalse);
    expect(LaunchpadPrefs.instance.slippageBps, 300,
        reason: '越界不能改变已保存的值');
  });

  test('配置落盘，重启后恢复', () async {
    await LaunchpadPrefs.instance.addQuickAmount(7.5);
    await LaunchpadPrefs.instance.setSlippageBps(150);
    LaunchpadPrefs.instance.configureForTest(
      quickAmounts: LaunchpadPrefs.defaultQuickAmounts,
      slippageBps: 500,
    );
    expect(LaunchpadPrefs.instance.quickAmounts,
        isNot(contains(7.5)));
    await LaunchpadPrefs.instance.load();
    expect(LaunchpadPrefs.instance.quickAmounts, contains(7.5));
    expect(LaunchpadPrefs.instance.slippageBps, 150);
  });

  test('label 去掉无意义的尾零', () {
    expect(LaunchpadPrefs.label(0.5), '0.5');
    expect(LaunchpadPrefs.label(5.0), '5');
    expect(LaunchpadPrefs.label(1.25), '1.25');
  });
}

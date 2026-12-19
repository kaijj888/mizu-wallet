/// 官方 core 包配置：fail-closed + 按 Sui 地址规范校验 + 持久化 + 链上路径可达。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pkg = '0xabababababababababababababababababababababababababababababababab';
  const reg = '0xcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LaunchpadConfig.instance.configureForTest();
  });

  test('默认未配置 → fail-closed，链上路径不可用', () {
    expect(LaunchpadPolicy.isConfigured, isFalse);
    expect(LaunchpadPolicy.officialEventType, isEmpty);
    expect(LaunchpadPolicy.officialPackageId, isEmpty);
  });

  test('保存合法 ID 后链上路径立即生效（不再是编译期空常量死代码）', () async {
    final ok = await LaunchpadConfig.instance.save(
      packageId: pkg,
      registryId: reg,
      network: 'testnet',
    );
    expect(ok, isTrue);
    expect(LaunchpadPolicy.isConfigured, isTrue);
    expect(LaunchpadPolicy.officialPackageId, pkg);
    expect(LaunchpadPolicy.registryObjectId, reg);
    expect(LaunchpadConfig.instance.network, 'testnet');
    expect(LaunchpadPolicy.officialEventType,
        '$pkg::launchpad::NewCoin');
  });

  test('短写 ID 也按官方口径补零后再保存', () async {
    final ok = await LaunchpadConfig.instance.save(
      packageId: '0xab',
      registryId: '0xcd',
    );
    expect(ok, isTrue);
    expect(LaunchpadPolicy.officialPackageId.length, 66);
    expect(LaunchpadPolicy.officialPackageId, endsWith('ab'));
  });

  test('非法 ID / 系统地址一律拒绝，且不改变已有配置', () async {
    expect(await LaunchpadConfig.instance.save(
        packageId: 'DEMO_NOT_DEPLOYED', registryId: reg), isFalse);
    expect(await LaunchpadConfig.instance.save(
        packageId: '0x2', registryId: reg), isFalse,
        reason: '0x2 是系统包地址，不可能是自建 core 包');
    expect(await LaunchpadConfig.instance.save(
        packageId: pkg, registryId: ''), isFalse);
    expect(await LaunchpadConfig.instance.save(
        packageId: pkg, registryId: '0x${'z' * 64}'), isFalse);
    expect(LaunchpadPolicy.isConfigured, isFalse);
  });

  test('网络只接受 mainnet/testnet/devnet，其余回落 mainnet', () async {
    await LaunchpadConfig.instance.save(
        packageId: pkg, registryId: reg, network: 'evil-net');
    expect(LaunchpadConfig.instance.network, 'mainnet');
  });

  test('配置可持久化并在重启后恢复', () async {
    await LaunchpadConfig.instance.save(
        packageId: pkg, registryId: reg, network: 'devnet');
    // 模拟进程重启：内存清空，但 SharedPreferences 里还在。
    LaunchpadConfig.instance.configureForTest();
    expect(LaunchpadPolicy.isConfigured, isFalse);
    await LaunchpadConfig.instance.load();
    expect(LaunchpadPolicy.isConfigured, isTrue);
    expect(LaunchpadPolicy.officialPackageId, pkg);
    expect(LaunchpadConfig.instance.network, 'devnet');
  });

  test('clear 回到 fail-closed', () async {
    await LaunchpadConfig.instance.save(packageId: pkg, registryId: reg);
    expect(LaunchpadPolicy.isConfigured, isTrue);
    await LaunchpadConfig.instance.clear();
    expect(LaunchpadPolicy.isConfigured, isFalse);
    await LaunchpadConfig.instance.load();
    expect(LaunchpadPolicy.isConfigured, isFalse);
  });

  test('配置后事件类型判断用规范化比较（短写与补零等价）', () async {
    await LaunchpadConfig.instance.save(packageId: pkg, registryId: reg);
    final short = '0x${pkg.substring(2).replaceFirst(RegExp(r'^0+'), '')}'
        '::launchpad::NewCoin';
    // pkg 本身无前导零，这里主要验证完整类型可识别、fork 包不可识别。
    expect(LaunchpadPolicy.isOfficialEvent(short), isTrue);
    expect(LaunchpadPolicy.isOfficialEvent('0xf::launchpad::NewCoin'), isFalse);
    expect(LaunchpadPolicy.isOfficialEvent('::launchpad::NewCoin'), isFalse);
  });
}

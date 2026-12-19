import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 凭据只有一份，用途是两个开关。
///
/// 这一组测试盯的是用户实际会踩的路径：
///   1. 引导流程不写凭据（创建完就是纯密码钱包）；
///   2. 录一次图案 / 指纹，解锁和签名**都能用**，不需要录两遍；
///   3. 关掉某个用途只影响那个操作，凭据本身还在；
///   4. 指纹失效时能落到图案，不会直接掉回密码；
///   5. 删光凭据后用途开关自动关闭，不留空开关。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mnemonic = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
  const otherMnemonic = 'legal winner thank year wave sausage worth useful legal winner thank yellow';
  const password = 'passA-123456';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<WalletController> withWallet() async {
    final controller = WalletController();
    await controller.createWallet(mnemonic: mnemonic, password: password);
    await controller.finishSetup();
    return controller;
  }

  test('创建钱包后没有任何快捷凭据，两个用途都用密码', () async {
    final controller = await withWallet();
    final address = controller.address!;
    expect(await controller.methodFor(CredentialUsage.unlock), CredentialKind.password);
    expect(await controller.methodFor(CredentialUsage.sign), CredentialKind.password);
    expect(await controller.hasPatternCredential(address: address), isFalse);
    expect(await controller.hasBiometricCredential(address: address), isFalse);
    expect(await controller.usagesFor(address: address), isEmpty);
  });

  test('第一次录入图案：解锁和签名默认都用它', () async {
    final controller = await withWallet();
    await controller.setPattern([0, 1, 2, 5], password);

    // 录一次就够了 —— 用户刚画完图案，期待的是两处都不再输密码。
    expect(await controller.methodFor(CredentialUsage.unlock), CredentialKind.pattern);
    expect(await controller.methodFor(CredentialUsage.sign), CredentialKind.pattern);
    expect(await controller.patternPassword([0, 1, 2, 5]), password);

    controller.lock();
    expect(await controller.unlockWithPattern([0, 1, 2, 5]), isTrue);
  });

  test('关掉「确认转账前」：签名回到密码，图案凭据仍在', () async {
    final controller = await withWallet();
    await controller.setPattern([0, 1, 2, 5], password);

    await controller.setUsage(CredentialUsage.sign, false);

    expect(await controller.methodFor(CredentialUsage.sign), CredentialKind.password);
    expect(await controller.methodFor(CredentialUsage.unlock), CredentialKind.pattern,
        reason: '只关签名用途，不能顺带把解锁也关掉');
    expect(await controller.hasPatternCredential(address: controller.address), isTrue,
        reason: '关用途只是不用它，不是删凭据');

    // 再打开就恢复，不需要重新画一次图案。
    await controller.setUsage(CredentialUsage.sign, true);
    expect(await controller.methodFor(CredentialUsage.sign), CredentialKind.pattern);
  });

  test('再录指纹：指纹优先于图案，图案作为兜底仍保留', () async {
    final controller = await withWallet();
    await controller.setPattern([0, 1, 2, 5], password);
    final ok = await controller.enableBiometricWithPassword(password);
    expect(ok, isTrue);

    expect(await controller.methodFor(CredentialUsage.unlock), CredentialKind.biometric);
    expect(await controller.methodFor(CredentialUsage.sign), CredentialKind.biometric);
    expect(await controller.hasPatternCredential(address: controller.address), isTrue,
        reason: '指纹被系统作废时还要靠图案兜底，不能设指纹就把图案删了');
  });

  test('删除指纹后回落到图案，不会直接掉回密码', () async {
    final controller = await withWallet();
    await controller.setPattern([0, 1, 2, 5], password);
    await controller.enableBiometricWithPassword(password);

    await controller.removeBiometric();

    expect(await controller.hasBiometricCredential(address: controller.address), isFalse);
    expect(await controller.methodFor(CredentialUsage.sign), CredentialKind.pattern);
    expect(await controller.methodFor(CredentialUsage.unlock), CredentialKind.pattern);
  });

  test('删光快捷凭据后用途开关自动关闭，不留空开关', () async {
    final controller = await withWallet();
    await controller.setPattern([0, 1, 2, 5], password);
    await controller.enableBiometricWithPassword(password);

    await controller.removeBiometric();
    await controller.removePattern();

    expect(await controller.usagesFor(address: controller.address), isEmpty,
        reason: '没有任何凭据时，两个用途开关必须是关的');
    expect(await controller.methodFor(CredentialUsage.unlock), CredentialKind.password);
    expect(await controller.methodFor(CredentialUsage.sign), CredentialKind.password);
  });

  test('凭据按钱包隔离，不跨钱包生效', () async {
    final controller = await withWallet();
    final first = controller.address!;
    await controller.setPattern([0, 1, 2, 5], password);

    await controller.createWallet(mnemonic: otherMnemonic, password: 'passB-654321');
    await controller.finishSetup();
    final second = controller.address!;
    expect(second, isNot(first));

    expect(await controller.methodFor(CredentialUsage.unlock, second), CredentialKind.password);
    expect(await controller.methodFor(CredentialUsage.sign, second), CredentialKind.password);
    // A 的凭据仍在，切回去照样能用。
    expect(await controller.methodFor(CredentialUsage.unlock, first), CredentialKind.pattern);
  });

  test('删钱包清掉凭据与硬件密钥', () async {
    final controller = await withWallet();
    final address = controller.address!;
    await controller.setPattern([0, 1, 2, 5], password);
    await controller.enableBiometricWithPassword(password);

    await controller.deleteWallet(address);

    expect(await controller.hasPatternCredential(address: address), isFalse);
    expect(await controller.hasBiometricCredential(address: address), isFalse);
    expect(await controller.usagesFor(address: address), isEmpty);
  });

  test('从 4.9.3 升级：旧签名槽凭据被认领为「签名」用途', () async {
    final controller = await withWallet();
    final address = controller.address!;
    // 模拟 4.9.3 的双槽存储：两个用途各一份，没有 usage_ 标记。
    const storage = FlutterSecureStorage();
    await storage.write(key: 'pat_$address', value: 'sealed-unlock');
    await storage.write(key: 'pat@sign_$address', value: 'sealed-sign');

    // 不能因为新模型只有一份凭据就把用户设过的签名方式丢掉。
    expect(await controller.usagesFor(address: address),
        containsAll([CredentialUsage.unlock, CredentialUsage.sign]));
    // 推断结果落盘后，后续读写以它为准。
    expect(await controller.usagesFor(address: address),
        containsAll([CredentialUsage.unlock, CredentialUsage.sign]));
  });

  test('所有签名入口都走统一网关（不许某个页面自己弹密码框）', () {
    // 只要有一个入口自己收密码，用户设的「签名用指纹 / 图案」就等于没设。
    const screens = [
      'send_screen.dart',
      'swap_screen.dart',
      'dapp_screen.dart',
      'contract_screen.dart',
      'contract_detail.dart',
      'contract_editor.dart',
      'launch_detail_screen.dart',
      'multisig_screen.dart',
    ];
    for (final name in screens) {
      final source = File('lib/screens/$name').readAsStringSync();
      expect(source.contains('SignAuth.ask'), isTrue, reason: '$name 没接签名网关');
      expect(source.contains('SecureKeyboard.ask'), isFalse,
          reason: '$name 自己弹了密码框，签名方式设置会被绕过');
    }
  });

  test('指纹失败 / 图案画错时都留了退路', () {
    final source = File('lib/widgets/sign_auth.dart').readAsStringSync();
    expect(source.contains("'sign.usePassword'"), isTrue,
        reason: '图案凭据损坏时不能把用户堵死在弹层里');
    expect(source.contains('_usePassword'), isTrue);
    // 指纹被取消或作废后必须先试图案，再退密码，而不是直接返回 null。
    expect(source.contains('shortcuts.contains(CredentialKind.pattern)'), isTrue);
  });

  test('设置页把「录什么」和「何时问」分成两层', () {
    final settings = File('lib/screens/settings_screen.dart').readAsStringSync();
    // 上半区：三种凭据的录入 / 删除入口。
    expect(settings.contains("tr('settings.methodPattern')"), isTrue);
    expect(settings.contains("tr('settings.methodBiometric')"), isTrue);
    // 下半区：两个用途开关。
    expect(settings.contains("tr('settings.usageUnlock')"), isTrue);
    expect(settings.contains("tr('settings.usageSign')"), isTrue);
    // 删除必须验密码。
    expect(settings.contains('controller.verifyPassword(password)'), isTrue);
    // 只让一行转圈：旧的全局 bioBusy 已经不存在。
    expect(settings.contains('bool bioBusy'), isFalse);
  });
}

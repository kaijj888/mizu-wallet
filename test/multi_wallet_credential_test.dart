import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 多钱包凭据隔离。
///
/// 用户真实会同时放三种钱包：只设密码的、开指纹的、开图案的。
/// 这里断言的是「隔离是结构性的」，不是某次赋值恰好写对了：
///   1. 凭据键按地址分（bio_ / pat_ / path_ + 地址），A 的图案不会出现在 B；
///   2. 同一地址换密码重新导入时，旧凭据必须销毁，否则指纹解出旧密码；
///   3. 同一钱包只留一种快捷解锁（互斥），且切换时不碰其它钱包；
///   4. 图案解锁只对当前钱包有效，拿 B 的图案解 A 必须失败。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mnemonicA = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
  const mnemonicB = 'legal winner thank year wave sausage worth useful legal winner thank yellow';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<WalletController> withWallet(String mnemonic, String password) async {
    final controller = WalletController();
    await controller.createWallet(mnemonic: mnemonic, password: password);
    // 引导流程里钱包落盘后还要走完安全设置才 finishSetup；
    // 凭据是在这一步从 pending 迁到「地址键」的。
    await controller.finishSetup();
    return controller;
  }

  test('A 钱包的图案不会出现在 B 钱包上', () async {
    final controller = await withWallet(mnemonicA, 'passA-123456');
    final addrA = controller.address!;
    await controller.setPattern([0, 1, 2, 5], 'passA-123456');
    expect(await controller.hasPatternCredential(address: addrA), isTrue);

    await controller.createWallet(mnemonic: mnemonicB, password: 'passB-123456');
    final addrB = controller.address!;
    expect(addrB, isNot(addrA));

    expect(await controller.hasPatternCredential(address: addrB), isFalse, reason: 'B 没设过图案，不能因为 A 设了就显示图案解锁');
    expect(await controller.hasBiometricCredential(address: addrB), isFalse);
    // A 自己的凭据仍在，切换不影响它。
    expect(await controller.hasPatternCredential(address: addrA), isTrue);
  });

  test('拿 B 的图案解不开 A，A 自己的图案才有效', () async {
    final controller = await withWallet(mnemonicA, 'passA-123456');
    final addrA = controller.address!;
    await controller.setPattern([0, 1, 2, 5], 'passA-123456');

    await controller.createWallet(mnemonic: mnemonicB, password: 'passB-123456');
    await controller.setPattern([0, 3, 6, 7], 'passB-123456');

    await controller.switchWallet(addrA);
    expect(await controller.unlockWithPattern([0, 3, 6, 7]), isFalse, reason: 'B 的图案不能解开 A');
    expect(controller.stage, AppStage.locked);

    expect(await controller.unlockWithPattern([0, 1, 2, 5]), isTrue);
    expect(controller.stage, AppStage.ready);
  });

  test('同一钱包图案与指纹共存（指纹优先），且只动这个钱包', () async {
    final controller = await withWallet(mnemonicA, 'passA-123456');
    final addrA = controller.address!;
    await controller.setPattern([0, 1, 2, 5], 'passA-123456');

    await controller.createWallet(mnemonic: mnemonicB, password: 'passB-123456');
    final addrB = controller.address!;
    await controller.setPattern([0, 3, 6, 7], 'passB-123456');

    await controller.switchWallet(addrA);
    final ok = await controller.enableBiometricWithPassword('passA-123456');
    expect(ok, isTrue);

    expect(await controller.hasBiometricCredential(address: addrA), isTrue);
    // 指纹是首选，图案留作兜底：指纹被系统作废（换了手指）时还有路可走。
    expect(await controller.hasPatternCredential(address: addrA), isTrue,
        reason: '录指纹不该把图案删掉');
    expect(await controller.methodFor(CredentialUsage.unlock, addrA), CredentialKind.biometric);
    expect(await controller.hasPatternCredential(address: addrB), isTrue, reason: 'A 的凭据不能影响 B 的图案');
  });

  test('同助记词换密码重新导入：旧指纹/图案凭据必须销毁', () async {
    final controller = await withWallet(mnemonicA, 'passA-123456');
    final addrA = controller.address!;
    final originalName = controller.accountName;
    await controller.setPattern([0, 1, 2, 5], 'passA-123456');
    await controller.enableBiometricWithPassword('passA-123456');

    // 同一个助记词，新密码。
    await controller.createWallet(mnemonic: mnemonicA, password: 'totally-new-pass');
    expect(controller.address, addrA, reason: '同一助记词必然是同一地址');

    expect(await controller.hasPatternCredential(address: addrA), isFalse,
        reason: '旧图案里封的是旧密码，留着只会「图案对了却提示密码错误」');
    expect(await controller.hasBiometricCredential(address: addrA), isFalse,
        reason: '旧指纹里托管的也是旧密码，新 vault 解不开');
    // 名称沿用原记录，不在列表里冒出一个同名同地址的第二条。
    expect(controller.accountName, originalName);
    expect(controller.wallets.where((w) => w.address == addrA).length, 1);
  });

  test('同助记词同密码重新导入：凭据保留，不该无故清掉', () async {
    final controller = await withWallet(mnemonicA, 'passA-123456');
    final addrA = controller.address!;
    await controller.setPattern([0, 1, 2, 5], 'passA-123456');

    await controller.createWallet(mnemonic: mnemonicA, password: 'passA-123456');
    expect(await controller.hasPatternCredential(address: addrA), isTrue);
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/pattern_lock.dart';
import 'package:mizu_wallet/core/secure_wallet.dart';

/// 4.9.2：图案解锁的「画完卡半天」有两个来源，这里是它们的回归测试。
///
/// 1. **没有即时反馈**：抬手后要等 21 万轮 KDF 跑完才 setState，画面冻住；
/// 2. **两次 KDF**：图案解出密码后，解锁流程又拿密码重跑一次 PBKDF2。
///
/// 第 2 点靠「seal2 把 vault 主密钥一起封进去」消掉：
/// 图案 → 一次 KDF → 主密钥 → AES 解 vault（毫秒级）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const password = 'correct horse battery staple';
  final vaultKey = Uint8List.fromList(List<int>.generate(32, (i) => (i * 7 + 3) & 0xff));

  group('seal2：密码 + vault 主密钥一起封', () {
    test('正确图案能同时取回密码与主密钥', () async {
      final sealed = await sealBundleWithPattern([0, 1, 2, 5, 8], password, vaultKey);
      expect(sealed.startsWith('seal2\$'), isTrue, reason: '新格式必须能和 seal1 区分');
      final bundle = await openBundleWithPattern([0, 1, 2, 5, 8], sealed);
      expect(bundle, isNotNull);
      expect(bundle!.password, password);
      expect(bundle.vaultKey, vaultKey);
    });

    test('错误图案取不到任何东西', () async {
      final sealed = await sealBundleWithPattern([0, 1, 2, 5, 8], password, vaultKey);
      expect(await openBundleWithPattern([0, 1, 2], sealed), isNull);
      expect(await openBundleWithPattern([8, 7, 6, 5], sealed), isNull);
    });

    test('密文里不含明文密码，也不含主密钥原文', () async {
      final sealed = await sealBundleWithPattern([3, 4, 5, 8], password, vaultKey);
      expect(sealed.contains(password), isFalse);
      expect(sealed.contains(base64Encode(vaultKey)), isFalse);
    });

    test('seal1 / seal2 互不串味', () async {
      final legacy = await sealWithPattern([1, 2, 3, 4], password);
      final bundle = await sealBundleWithPattern([1, 2, 3, 4], password, vaultKey);
      expect(await openBundleWithPattern([1, 2, 3, 4], legacy), isNull);
      expect(await openWithPattern([1, 2, 3, 4], bundle), isNull);
      expect(isSealedPattern(legacy), isTrue);
      expect(isBundlePattern(legacy), isFalse);
      expect(isBundlePattern(bundle), isTrue);
    });
  });

  group('主密钥直接解 vault（跳过第二次 PBKDF2）', () {
    test('派生一次即可解密，且结果与密码路径一致', () {
      final payload = VaultCrypto.encrypt('{"mnemonic":"a b c"}', password);
      final key = VaultCrypto.deriveKey(payload, password);
      expect(VaultCrypto.decryptWithKey(payload, key), VaultCrypto.decrypt(payload, password));
      key.fillRange(0, key.length, 0);
    });

    test('错的密钥解不开（GCM 认证失败，不是返回垃圾）', () {
      final payload = VaultCrypto.encrypt('{"mnemonic":"a b c"}', password);
      final wrong = Uint8List.fromList(List<int>.filled(32, 0));
      expect(() => VaultCrypto.decryptWithKey(payload, wrong), throwsA(isA<VaultException>()));
    });

    test('封存的密钥确实能解开同一份 vault', () async {
      final payload = VaultCrypto.encrypt('{"mnemonic":"a b c"}', password);
      final key = VaultCrypto.deriveKey(payload, password);
      final sealed = await sealBundleWithPattern([0, 4, 8, 5], password, key);
      key.fillRange(0, key.length, 0);

      final bundle = await openBundleWithPattern([0, 4, 8, 5], sealed);
      expect(bundle?.vaultKey, isNotNull);
      expect(VaultCrypto.decryptWithKey(payload, bundle!.vaultKey!), '{"mnemonic":"a b c"}');
    });
  });

  group('结构：不许再退回「两次 KDF + 无反馈」', () {
    final controller = File('lib/state/wallet_controller.dart').readAsStringSync();
    final unlock = File('lib/screens/unlock_screen.dart').readAsStringSync();

    test('图案解锁不再调用 _decryptVault（那正是第二次 KDF）', () {
      final body = _methodBody(controller, 'Future<bool> unlockWithPattern(List<int> path)');
      expect(body.isNotEmpty, isTrue);
      expect(body.contains('_decryptVault'), isFalse,
          reason: '拿密码重跑 PBKDF2 就是「画完卡半天」的另一半');
      expect(body.contains('decryptWithKey'), isTrue);
    });

    test('抬手后先亮「验证中」，再等 KDF 结果', () {
      final verifying = unlock.indexOf('_verifying = true');
      final awaitCall = unlock.indexOf('await widget.controller.unlockWithPattern(path)');
      expect(verifying, greaterThan(0));
      expect(awaitCall, greaterThan(verifying),
          reason: '必须先给出反馈再等结果，否则画面是冻住的');
    });

    test('验证态不复用全屏 busy 遮罩（会盖掉刚画的轨迹）', () {
      final body = _methodBody(unlock, 'Future<void> _onPattern(List<int> path)');
      expect(body.contains('setState(() => busy = true)'), isFalse);
      expect(body.contains('_lock.lock()'), isTrue);
    });
  });

  group('结构：安全设置只在设置页，引导流程不收集凭据', () {
    final onboarding = File('lib/screens/onboarding_screen.dart').readAsStringSync();
    final settings = File('lib/screens/settings_screen.dart').readAsStringSync();

    test('引导页彻底不出现指纹 / 图案设置', () {
      expect(onboarding.contains('PatternLock('), isFalse);
      expect(onboarding.contains('PatternSetupPage'), isFalse,
          reason: '创建 / 导入完就直接进钱包，安全设置留到设置页');
      expect(onboarding.contains('_OnboardingStep.security'), isFalse);
      expect(onboarding.contains('enableBiometricWithPassword'), isFalse);
      expect(onboarding.contains('finishSetup'), isTrue, reason: '创建完必须收尾进主页');
    });

    test('设置页与图案设置页共用同一个实现', () {
      expect(settings.contains('PatternSetupPage'), isTrue);
      expect(settings.contains('_PatternSetupPage'), isFalse);
      expect(File('lib/screens/pattern_setup_page.dart').existsSync(), isTrue);
    });

    test('设置页分为「录凭据 / 选用途」两层，且标注按钱包生效', () {
      // 上半区：录什么（密码 / 图案 / 指纹）。
      expect(settings.contains("tr('settings.methodPattern')"), isTrue);
      expect(settings.contains("tr('settings.methodBiometric')"), isTrue);
      // 下半区：何时要求验证，两个用途各自一个开关。
      expect(settings.contains("tr('settings.usageUnlock')"), isTrue);
      expect(settings.contains("tr('settings.usageSign')"), isTrue);
      expect(settings.contains('_toggleUsage(CredentialUsage.unlock'), isTrue);
      expect(settings.contains('_toggleUsage(CredentialUsage.sign'), isTrue);
      // 用户明确要求：界面上要写清只对哪个钱包有效。
      expect(settings.contains("tr('settings.onlyForWallet')"), isTrue);
      expect(settings.contains("tr('settings.perWalletHint')"), isTrue);
    });
  });
}

String _methodBody(String source, String signature) {
  final start = source.indexOf(signature);
  if (start < 0) return '';
  var parens = 0;
  var open = -1;
  for (var i = start; i < source.length; i++) {
    final ch = source[i];
    if (ch == '(') parens++;
    if (ch == ')') parens--;
    if (ch == '{' && parens <= 0) {
      open = i;
      break;
    }
  }
  if (open < 0) return '';
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    final ch = source[i];
    if (ch == '{') depth++;
    if (ch == '}') {
      depth--;
      if (depth == 0) return source.substring(open, i + 1);
    }
  }
  return '';
}

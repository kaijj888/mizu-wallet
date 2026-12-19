import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/biometric_vault.dart';
import 'package:mizu_wallet/core/pattern_lock.dart';

/// 4.8.9 的凭据强化：把「指纹 / 图案 = UI 门禁」变成「= 解密密钥」。
///
/// 这里断言的是**密码学性质**，不是实现细节：
///   1. 图案错 → 拿不到任何明文（GCM 认证失败）；
///   2. 存储里的图案凭据不含明文密码，且同一密码两次封存密文不同（有盐）；
///   3. 指纹通道失败时返回明确状态，绝不退化成「当密码是空串」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('图案封存：图案即密钥', () {
    test('正确图案能解出原密码', () async {
      const password = 'correct horse battery staple';
      final sealed = await sealWithPattern([0, 1, 2, 5], password);
      expect(sealed.startsWith('seal1\$'), isTrue, reason: '必须带上格式前缀，旧数据靠它区分');
      final opened = await openWithPattern([0, 1, 2, 5], sealed);
      expect(opened, password);
    });

    test('错误图案解不开，且返回 null 而不是空串', () async {
      final sealed = await sealWithPattern([0, 1, 2, 5], 'hunter2');
      expect(await openWithPattern([0, 1, 2], sealed), isNull);
      expect(await openWithPattern([5, 4, 3, 2], sealed), isNull);
    });

    test('密文里不含明文密码', () async {
      const password = 'MySecretPassphrase123';
      final sealed = await sealWithPattern([3, 4, 5, 8], password);
      expect(sealed.contains(password), isFalse);
      // base64 之后也不该出现明文的 base64。
      expect(sealed.contains('TXlTZWNyZXRQYXNzcGhyYXNlMTIz'), isFalse);
    });

    test('同一图案 + 同一密码，两次封存结果不同（随机盐 / IV）', () async {
      final a = await sealWithPattern([0, 4, 8], 'same-password');
      final b = await sealWithPattern([0, 4, 8], 'same-password');
      expect(a, isNot(b));
      // 但两者都能解开。
      expect(await openWithPattern([0, 4, 8], a), 'same-password');
      expect(await openWithPattern([0, 4, 8], b), 'same-password');
    });

    test('篡改密文会被 GCM 拒绝', () async {
      final sealed = await sealWithPattern([0, 1, 2, 5], 'hunter2');
      final parts = sealed.split('\$');
      // 翻掉密文最后一个 base64 字符。
      final ct = parts[4];
      final flipped = ct.substring(0, ct.length - 1) + (ct.endsWith('A') ? 'B' : 'A');
      final tampered = [...parts]..[4] = flipped;
      expect(await openWithPattern([0, 1, 2, 5], tampered.join('\$')), isNull);
    });

    test('isSealedPattern 只认新格式', () {
      expect(isSealedPattern('seal1\$210000\$abc\$def\$ghi'), isTrue);
      expect(isSealedPattern('plain-password'), isFalse);
      expect(isSealedPattern('v2\$30000\$salt\$hash'), isFalse);
    });

    test('旧格式（明文密码）不会被误当成新格式', () {
      // 旧数据 pat_ 里就是明文密码，绝不能走解封路径（那会永远返回 null）。
      expect(isSealedPattern('suiro-wallet-pass'), isFalse);
    });
  });

  group('指纹通道协议', () {
    const channel = MethodChannel('com.mizu.wallet/biometric');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() {
      BiometricVault.resetSupportCache();
      BiometricVault.debugForceSupported = true;
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      BiometricVault.resetSupportCache();
    });

    test('seal 成功返回密文，open 成功返回明文', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'seal':
            final args = call.arguments as Map;
            expect(args['id'], 'addr1');
            expect(args['secret'], 'p@ssw0rd');
            return 'BASE64PAYLOAD';
          case 'open':
            final args = call.arguments as Map;
            expect(args['sealed'], 'BASE64PAYLOAD');
            return 'p@ssw0rd';
          default:
            return null;
        }
      });

      final sealed = await BiometricVault.seal(
        id: 'addr1',
        secret: 'p@ssw0rd',
        title: 't',
      );
      expect(sealed.isOk, isTrue);
      expect(sealed.value, 'BASE64PAYLOAD');

      final opened = await BiometricVault.open(
        id: 'addr1',
        sealed: sealed.value!,
        title: 't',
      );
      expect(opened.isOk, isTrue);
      expect(opened.value, 'p@ssw0rd');
    });

    test('用户取消 → cancelled（不能当成"密码为空"）', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'BIO_CANCELLED');
      });
      final result = await BiometricVault.open(id: 'a', sealed: 'x', title: 't');
      expect(result.status, BioVaultStatus.cancelled);
      expect(result.value, isNull);
      expect(result.isCancelled, isTrue);
    });

    test('密钥被新指纹作废 → keyInvalid', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'BIO_KEY_INVALIDATED');
      });
      final result = await BiometricVault.open(id: 'a', sealed: 'x', title: 't');
      expect(result.status, BioVaultStatus.keyInvalid);
    });

    test('密钥不存在 → keyMissing', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'BIO_KEY_MISSING');
      });
      final result = await BiometricVault.open(id: 'a', sealed: 'x', title: 't');
      expect(result.status, BioVaultStatus.keyMissing);
    });

    test('平台不支持时直接返回 unsupported，不抛异常', () async {
      BiometricVault.debugForceSupported = false;
      final result = await BiometricVault.open(id: 'a', sealed: 'x', title: 't');
      expect(result.status, BioVaultStatus.unsupported);
    });
  });

  group('结构：不许再出现明文回写', () {
    final controller = File('lib/state/wallet_controller.dart').readAsStringSync();

    test('unlock() 不再把密码写进 bio_ / pat_', () {
      final unlockBody = _methodBody(controller, 'Future<void> unlock(String password)');
      expect(unlockBody.contains('_bioStore.write'), isFalse,
          reason: '每次解锁回写明文，等于把刚做好的封装拆掉');
      expect(unlockBody.contains('_refreshCredentialFlags'), isTrue);
    });

    test('setPattern 用图案密钥封存，而不是直接存密码', () {
      final body = _methodBody(controller, 'Future<void> setPattern(');
      // 已建钱包：连 vault 主密钥一起封（解锁只需一次 KDF）。
      expect(body.contains('sealBundleWithPattern'), isTrue);
      // 引导期还没有 vault，只能封密码。
      expect(body.contains('sealWithPattern'), isTrue);
      expect(body.contains('_patKey('), isTrue,
          reason: '凭据必须按「地址 + 用途」写到各自的键上');
      expect(body.contains('value: password'), isFalse,
          reason: 'pat_ 里必须是密文，不能是明文密码');
    });

    test('图案解锁一次 KDF 直接解 vault，不再返回密码让上层重跑 PBKDF2', () {
      expect(controller.contains('Future<bool> unlockWithPattern(List<int> path)'), isTrue);
      final body = _methodBody(controller, 'Future<bool> unlockWithPattern(List<int> path)');
      // 新格式一次 KDF 就拿到主密钥，解密是毫秒级。
      expect(body.contains('openBundleWithPattern'), isTrue);
      expect(body.contains('decryptWithKey'), isTrue);
      // 绝不能再把密码交回去让调用方重跑 21 万轮。
      expect(body.contains('patternUnlockPassword'), isFalse);
    });

    test('开启指纹先尝试硬件封装，失败才降级并如实标记', () {
      final body = _methodBody(controller, 'Future<bool> enableBiometricWithPassword(');
      expect(body.contains('BiometricVault.seal'), isTrue);
      expect(body.contains('biometricLegacy = sealed == null'), isTrue,
          reason: '降级必须留下痕迹，不能让用户以为在用硬件保护');
      expect(body.contains('if (result.isCancelled) return false'), isTrue,
          reason: '用户取消必须反馈给调用方，否则开关会假装已开启');
    });

    test('只设图案的引导流程也能把凭据迁移到地址键', () {
      final body = _methodBody(controller, 'Future<void> _migratePendingCredentials(String address)');
      // 图案路径不写 pending 明文密码（密码已封存），若仍以它做迁移总开关，
      // 用户设完图案后 pat_ 永远为空 —— 表现就是「图案开关凭空消失」。
      expect(body.contains('if (pending == null || pending.isEmpty) return;'), isFalse);
      expect(body.contains('_pendingPatternSealKey'), isTrue);
    });

    test('图案路径不再额外存一份明文待迁移密码', () {
      final body = _methodBody(controller, 'Future<void> setPattern(');
      final onboardingBlock = body.split('} else {').first;
      // 只查真正的写调用，别把注释也算进去。
      expect(onboardingBlock.contains('write(key: _pendingUnlockKey'), isFalse,
          reason: '密码已经封进 sealed，再存明文只是多一个泄露面');
    });

    test('删除指纹 / 删除钱包时销毁硬件密钥', () {
      // 一个钱包一把密钥，删除必须走 _bioId，且要连 4.9.3 的旧别名
      // （地址@sign）一起销毁 —— 否则留着的是能解旧密码的残留。
      expect(controller.contains('BiometricVault.delete(_bioId('), isTrue);
      expect(controller.contains('BiometricVault.delete(_legacySignBioId('), isTrue);
      final deleteBody = _methodBody(controller, 'Future<void> deleteWallet(String address)');
      expect(deleteBody.contains('_clearAllCredentials(address)'), isTrue,
          reason: '删钱包要清掉全部凭据与硬件密钥（含旧签名槽）');
      final clearBody = _methodBody(controller, 'Future<void> _clearAllCredentials(String address)');
      expect(clearBody.contains('_legacySignBioKey(address)'), isTrue);
      expect(clearBody.contains('_usageKey(address)'), isTrue);
    });
  });

  group('结构：原生侧必须是"认证绑定"密钥', () {
    final kotlin = File(
      'android/app/src/main/kotlin/com/mizu/mizu_wallet/MainActivity.kt',
    ).readAsStringSync();

    test('密钥要求用户认证', () {
      expect(kotlin.contains('.setUserAuthenticationRequired(true)'), isTrue);
    });

    test('新录入指纹会让旧密钥永久失效', () {
      expect(kotlin.contains('.setInvalidatedByBiometricEnrollment(true)'), isTrue);
    });

    test('只接受强生物识别，不接受可被照片骗过的 WEAK', () {
      expect(kotlin.contains('Authenticators.BIOMETRIC_STRONG'), isTrue);
      expect(kotlin.contains('Authenticators.BIOMETRIC_WEAK'), isFalse);
    });

    test('解密必须带 CryptoObject（而不是先认证再随便解）', () {
      expect(kotlin.contains('BiometricPrompt.CryptoObject(cipher)'), isTrue);
      expect(kotlin.contains('AES/GCM/NoPadding'), isTrue);
    });

    test('Activity 销毁时把挂起调用明确失败，避免 Dart 侧永久等待', () {
      expect(kotlin.contains('override fun onDestroy()'), isTrue);
      expect(kotlin.contains('bioPending?.error'), isTrue);
    });
  });
}

/// 从源码里抠出某个方法的方法体（按大括号配平）。
///
/// 注意要跳过参数列表里的 `{bool verify = true}` —— 那是命名参数，
/// 不是方法体开头。用圆括号深度判断。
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
  return source.substring(open);
}

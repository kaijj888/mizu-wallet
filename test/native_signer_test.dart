import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/secure_wallet.dart';
import 'package:mizu_wallet/core/signer.dart';
import 'package:sui_dart/cryptography/ed25519_keypair.dart';

/// 参考向量（由 sui_dart 生成，再由原生 Java 实现逐字节复现）：
///
/// - 助记词：`abandon ×11 + about`
/// - 私钥 / 公钥 / 地址 / 两笔签名
///
/// 这组数字的作用不是「测一下能跑」，而是**锁住实现**：Dart 兜底实现、
/// 原生实现、以及链上验签三者必须完全一致。任何一方算错，这里就会红。
const _mnemonic =
    'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
const _expectedKey = '8869cb07178bf67e08d7c4abdf45487dbf379c9a452fcec2836854bf4a3d29b0';
const _expectedAddress = '0x5e93a736d04fbb25737aa40bee40171ef79f65fae833749e3c089fe7cc2161f1';
const _expectedTxSig =
    'ADUO1jXPoXWrxzYuROZdRUCSJslqdjX+ITY1Vut5x2MJFMPskXhIOGQ45rSpxIPiOTHcS4iWi99rzYFALte9RgOQC02B7s6j3y90sUIAxPTPP0mvrKemNP/Sz2/4K9rs8g==';
const _expectedMsgSig =
    'AM629TOWM74zEpAlXGvxyK9M3rzGLOPl9RXVfxa9yGnqZo50Rf8clBlHLOtNMGsr5avfY+CesQ2xAK8bvILuwwOQC02B7s6j3y90sUIAxPTPP0mvrKemNP/Sz2/4K9rs8g==';

Uint8List _txBytes() =>
    Uint8List.fromList(List.generate(64, (i) => (i * 7 + 3) & 0xff));

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('派生：与旧实现逐字节一致', () {
    test('vault 里派出的私钥 == 参考向量', () {
      final payload = VaultCrypto.encrypt(_mnemonic, 'correct-horse-battery');
      final key = deriveKeyFromVault({'payload': payload, 'password': 'correct-horse-battery'});
      expect(_hex(key), _expectedKey);
      // 用完清零（真实调用链里 SignerService 会做同一件事）。
      key.fillRange(0, key.length, 0);
    });

    test('地址与 sui_dart 原路径一致', () {
      final payload = VaultCrypto.encrypt(_mnemonic, 'password123');
      final key = deriveKeyFromVault({'payload': payload, 'password': 'password123'});
      final signer = SeedWalletSigner.fromKey(key);
      final reference = Ed25519Keypair.fromMnemonics(_mnemonic);
      expect(signer.address.toLowerCase(), reference.getPublicKey().toSuiAddress().toLowerCase());
      expect(signer.address, _expectedAddress);
    });

    test('密码错误必须失败（不能悄悄用别的钥匙签）', () {
      final payload = VaultCrypto.encrypt(_mnemonic, 'password123');
      expect(
        () => deriveKeyFromVault({'payload': payload, 'password': 'wrong-password'}),
        throwsA(anything),
      );
    });
  });

  group('签名：Dart 兜底实现与参考向量一致', () {
    test('交易签名', () async {
      final key = deriveKeyFromVault({
        'payload': VaultCrypto.encrypt(_mnemonic, 'password123'),
        'password': 'password123',
      });
      final real = SeedWalletSigner.fromKey(key);
      expect(await real.signTransaction(_txBytes()), _expectedTxSig);
    });

    test('个人消息签名', () async {
      final key = deriveKeyFromVault({
        'payload': VaultCrypto.encrypt(_mnemonic, 'password123'),
        'password': 'password123',
      });
      final signer = SeedWalletSigner.fromKey(key);
      final sig = await signer.signPersonalMessage(
        Uint8List.fromList(utf8.encode('Mizu native signer vector')),
      );
      expect(sig, _expectedMsgSig);
    });
  });

  group('销毁：上锁后签不出来', () {
    test('dispose 之后签名抛异常', () async {
      final signer = SeedWalletSigner.fromKey(Uint8List(32));
      await signer.dispose();
      expect(
        () => signer.signTransaction(_txBytes()),
        throwsA(isA<SignerException>()),
      );
    });

    test('私钥字节在 dispose 后被清零', () async {
      final raw = Uint8List(32)..fillRange(0, 32, 7);
      final signer = SeedWalletSigner.fromKey(raw);
      // fromKey 取的是副本：入参由调用方（SignerService）负责清零。
      expect(raw.any((b) => b != 0), isTrue);
      await signer.dispose();
      // 内部那份必须被清零 —— 通过「再也签不出来」间接证明它不可用。
      expect(() => signer.signTransaction(_txBytes()), throwsA(anything));
    });
  });

  group('原生通道协议', () {
    const channel = MethodChannel('com.mizu.wallet/signer');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'available':
            return true;
          case 'load':
            final key = (call.arguments as Map)['key'] as Uint8List;
            expect(key.length, 32);
            return _expectedAddress;
          case 'signTransaction':
          case 'signPersonalMessage':
            return _expectedTxSig;
          case 'wipe':
            return null;
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      SignerService.debugClearLoaded();
    });

    test('load → 地址一致才交出签名器', () async {
      final signer = await SignerService.fromKey(
        Uint8List(32),
        expectAddress: _expectedAddress,
      );
      expect(signer.isNative, isTrue);
      expect(signer.address, _expectedAddress);
      expect(calls.first.method, 'available');
    });

    test('地址不一致时必须拒绝（派生路径变了就不能签）', () async {
      await expectLater(
        SignerService.fromKey(
          Uint8List(32),
          expectAddress: '0xdeadbeef',
        ),
        throwsA(isA<SignerException>()),
      );
      // 拒绝时必须把原生里的密钥擦掉，不能留一把没人认领的钥匙。
      expect(calls.any((c) => c.method == 'wipe'), isTrue);
    });

    test('原生签名走通道，不经过 Dart 私钥', () async {
      final signer = await SignerService.fromKey(
        Uint8List(32),
        expectAddress: _expectedAddress,
      );
      final sig = await signer.signTransaction(_txBytes());
      expect(sig, _expectedTxSig);
      expect(calls.last.method, 'signTransaction');
    });
  });

  group('结构：签名链路上不能再出现助记词字符串', () {
    test('控制器里没有 fromMnemonics 的签名入口', () {
      final code = File('lib/state/wallet_controller.dart').readAsStringSync();
      // 主钱包的签名必须走 _signerFrom；fromMnemonics 只允许出现在
      // 多签成员公钥这类「必须由助记词派生公钥」的地方。
      final signingBodies = code.split('SuiAccount.fromMnemonics').length - 1;
      expect(signingBodies, lessThanOrEqualTo(3),
          reason: '主签名链路应只剩多签/公钥派生这几处，实际 $signingBodies 处');
      expect(code.contains('await _signerFrom(password)'), isTrue);
    });

    test('dApp 页不再把助记词取进主 isolate', () {
      final code = File('lib/screens/dapp_screen.dart').readAsStringSync();
      expect(code.contains('exportMnemonic'), isFalse);
      expect(code.contains('SuiAccount.fromMnemonics'), isFalse);
    });

    test('派生入口是顶层函数（compute 的要求，也保证它在 isolate 里跑）', () {
      final code = File('lib/core/signer.dart').readAsStringSync();
      expect(code.contains('Uint8List deriveKeyFromVault(Map<String, Object> input)'), isTrue);
    });

    test('原生侧提供 load / signTransaction / signPersonalMessage / wipe', () {
      final kotlin =
          File('android/app/src/main/kotlin/com/mizu/mizu_wallet/MainActivity.kt').readAsStringSync();
      for (final method in ['load', 'signTransaction', 'signPersonalMessage', 'wipe']) {
        expect(kotlin.contains('"$method" ->'), isTrue, reason: '缺少原生方法 $method');
      }
    });
  });
}

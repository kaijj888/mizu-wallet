import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sui_dart/cryptography/ed25519_keypair.dart';
import 'package:sui_dart/cryptography/mnemonics.dart';
// ignore: implementation_imports
import 'package:sui_dart/utils/ed25519_hd_key.dart' as hd;

import 'secure_wallet.dart';

/// 一个能签交易的密钥。
///
/// 为什么要有这层抽象：签名是唯一一处「私钥必须解密到内存」的地方。
/// 旧代码每次签名都 `SuiAccount.fromMnemonics(mnemonic)` —— 也就是每次都
/// 把助记词字符串（Dart `String`，不可变、无法清零）解出来放在主 isolate
/// 的堆上，签完还留在那里等 GC。
///
/// 现在只有两种实现，都不在主 isolate 里持有助记词：
/// - [NativeWalletSigner]：私钥交给原生（Android Keystore 之外的原生内存），
///   签名在原生完成，Dart 只拿到 97 字节签名；
/// - [SeedWalletSigner]：平台通道缺失时的兜底，私钥是一个可以 `fillRange(0)`
///   的 `Uint8List`，用完显式清零。
abstract class WalletSigner {
  WalletSigner(this.address);

  /// 该密钥对应的 Sui 地址（`0x…`）。
  final String address;

  /// 是否在原生侧签名（私钥不在 Dart 堆里）。
  bool get isNative;

  /// 签交易，返回 Sui 序列化签名（base64）。
  Future<String> signTransaction(Uint8List bytes);

  /// 签个人消息，返回 Sui 序列化签名（base64）。
  Future<String> signPersonalMessage(Uint8List bytes);

  /// 释放密钥材料（上锁、切钱包、页面销毁时调用）。
  Future<void> dispose();
}

/// 原生签名器：私钥只存在于原生进程内存，Dart 侧永远拿不到。
class NativeWalletSigner extends WalletSigner {
  NativeWalletSigner(super.address, this._channel);

  final MethodChannel _channel;

  @override
  bool get isNative => true;

  @override
  Future<String> signTransaction(Uint8List bytes) async {
    final sig = await _channel.invokeMethod<String>('signTransaction', {
      'bytes': bytes,
    });
    if (sig == null || sig.isEmpty) {
      throw const SignerException('signer.nativeFailed');
    }
    return sig;
  }

  @override
  Future<String> signPersonalMessage(Uint8List bytes) async {
    final sig = await _channel.invokeMethod<String>('signPersonalMessage', {
      'bytes': bytes,
    });
    if (sig == null || sig.isEmpty) {
      throw const SignerException('signer.nativeFailed');
    }
    return sig;
  }

  @override
  Future<void> dispose() async {
    try {
      await _channel.invokeMethod<void>('wipe');
    } catch (_) {
      // 通道没了（进程正在退出）时无需处理：原生内存随进程消失。
    }
  }
}

/// 兜底签名器：私钥是一个能清零的字节数组。
///
/// 只在平台通道不可用时使用（单元测试、桌面调试、被裁剪过的构建）。
class SeedWalletSigner extends WalletSigner {
  SeedWalletSigner._(super.address, this._seed, this._keypair);

  /// 从 32 字节私钥构造。
  factory SeedWalletSigner.fromKey(Uint8List key) {
    final kp = Ed25519Keypair.fromSeed(Uint8List.fromList(key));
    return SeedWalletSigner._(
      kp.getPublicKey().toSuiAddress(),
      Uint8List.fromList(key),
      kp,
    );
  }

  final Uint8List _seed;
  final Ed25519Keypair _keypair;
  bool _wiped = false;

  @override
  bool get isNative => false;

  @override
  Future<String> signTransaction(Uint8List bytes) async {
    if (_wiped) throw const SignerException('signer.wiped');
    return _keypair.signTransactionBlock(bytes).signature;
  }

  @override
  Future<String> signPersonalMessage(Uint8List bytes) async {
    if (_wiped) throw const SignerException('signer.wiped');
    return _keypair.signPersonalMessage(bytes).signature;
  }

  @override
  Future<void> dispose() async {
    // 这是本类存在的全部理由：把私钥在内存里真的抹掉。
    // 注意 Ed25519Keypair 内部那份 copy 无法访问，只能保证本引用被清零
    // 且不再可用 —— 所以它只是兜底，不是首选路径。
    _seed.fillRange(0, _seed.length, 0);
    _wiped = true;
  }
}

class SignerException implements Exception {
  const SignerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 平台通道封装 + 私钥派生。
///
/// 派生路径与 sui_dart 完全一致（m/44'/784'/0'/0'/0'），已用参考向量
/// 交叉验证：同一个助记词在两边得到同一个地址、同一串签名。
abstract final class SignerService {
  static const MethodChannel _channel = MethodChannel('com.mizu.wallet/signer');

  static const String derivationPath = "m/44'/784'/0'/0'/0'";

  /// 每个地址当前是否有原生会话（用于判断能否跳过重复装载）。
  static final Set<String> _loaded = <String>{};

  @visibleForTesting
  static void debugClearLoaded() => _loaded.clear();

  /// 原生签名通道是否可用（首次调用会实际探一次）。
  static bool? _nativeAvailable;

  static Future<bool> get nativeAvailable async {
    final cached = _nativeAvailable;
    if (cached != null) return cached;
    try {
      final ok = await _channel.invokeMethod<bool>('available') ?? false;
      return _nativeAvailable = ok;
    } on MissingPluginException {
      return _nativeAvailable = false;
    } catch (_) {
      return _nativeAvailable = false;
    }
  }

  /// 用「已派生好的 32 字节私钥」建立签名器。
  ///
  /// 私钥以 `Uint8List` 传递：原生侧拿到就 `fillRange` 擦掉 Dart 这份，
  /// 兜底实现则自己持有并在 [WalletSigner.dispose] 时清零。
  static Future<WalletSigner> fromKey(Uint8List key, {required String expectAddress}) async {
    if (await nativeAvailable) {
      try {
        final address = await _channel.invokeMethod<String>('load', {
          'key': key,
        });
        if (address != null && address.isNotEmpty) {
          // 地址必须与钱包记录一致：不一致说明派生路径或库版本变了，
          // 这种时候宁可直接失败，也不能用另一把钥匙去签用户的钱。
          if (expectAddress.isNotEmpty && _sameAddress(address, expectAddress)) {
            _loaded.add(address);
            key.fillRange(0, key.length, 0);
            return NativeWalletSigner(address, _channel);
          }
          await _channel.invokeMethod<void>('wipe');
        }
      } catch (_) {
        // 原生失败就退回 Dart 实现：少一层保护，但不能让用户发不出交易。
      }
    }
    final signer = SeedWalletSigner.fromKey(key);
    key.fillRange(0, key.length, 0);
    if (expectAddress.isNotEmpty && !_sameAddress(signer.address, expectAddress)) {
      await signer.dispose();
      throw const SignerException('signer.addressMismatch');
    }
    return signer;
  }

  /// 清掉原生会话（上锁 / 切钱包 / 删除钱包）。
  static Future<void> wipe(String? address) async {
    try {
      await _channel.invokeMethod<void>('wipe');
    } catch (_) {
      // 通道缺失时无副作用。
    }
    if (address != null) _loaded.remove(address);
    _loaded.clear();
  }

  static bool _sameAddress(String a, String b) {
    return a.toLowerCase().replaceFirst('0x', '') ==
        b.toLowerCase().replaceFirst('0x', '');
  }
}

/// 从「vault 密文 + 密码」直接派生 32 字节私钥，**在独立 isolate 里完成**。
///
/// 这是本文件最关键的一段：助记词只在一次性 isolate 的堆里存在（解完就随
/// isolate 一起回收），永远不会回到主 isolate，也不会被任何 UI/网络代码
/// 顺手捕获。返回的私钥交给 [SignerService.fromKey] 后立刻清零。
///
/// 必须是顶层函数：`compute` 只接受顶层/静态函数。
Uint8List deriveKeyFromVault(Map<String, Object> input) {
  final payload = (input['payload']! as Map).cast<String, dynamic>();
  final password = input['password']! as String;
  final mnemonic = VaultCrypto.decrypt(payload, password);
  final normalized = mnemonic.trim().split(RegExp(r'\s+')).join(' ');
  final seedHex = mnemonicToSeedHex(normalized);
  final key = hd.derivePath(SignerService.derivationPath, seedHex).key;
  if (key == null || key.length != 32) {
    throw const SignerException('signer.deriveFailed');
  }
  return Uint8List.fromList(key);
}

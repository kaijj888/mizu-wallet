import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bip39_plus/bip39_plus.dart' as bip39;
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';

abstract final class EntropyFactory {
  static Uint8List systemBytes(int length) {
    final random = math.Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
  }

  /// The OS CSPRNG remains the primary entropy source. User gestures are only
  /// an additional input and can never reduce the system randomness to zero.
  static String mnemonic({required int words, required List<int> userEntropy}) {
    if (words != 12 && words != 24) throw const VaultException('error.mnemonicLength');
    final length = words == 12 ? 16 : 32;
    final system = systemBytes(length);
    final user = userEntropy.isEmpty ? <int>[] : userEntropy;
    final mixed = crypto.sha512.convert([
      ...system,
      ...user,
      ...systemBytes(32),
    ]).bytes;
    final entropy = Uint8List.fromList(mixed.sublist(0, length));
    return bip39.entropyToMnemonic(_hex(entropy));
  }

  static String _hex(List<int> bytes) =>
      bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

abstract final class VaultCrypto {
  static const iterations = 210000;

  static Uint8List _deriveKey(String password, Uint8List salt) {
    final derivator = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))
      ..init(pc.Pbkdf2Parameters(salt, iterations, 32));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }

  static Map<String, String> encrypt(String plaintext, String password) {
    if (password.length < 8) throw const VaultException('error.passwordTooShort');
    final salt = EntropyFactory.systemBytes(16);
    final iv = EntropyFactory.systemBytes(12);
    final key = _deriveKey(password, salt);
    try {
      final cipher = pc.GCMBlockCipher(pc.AESEngine())
        ..init(
          true,
          pc.AEADParameters(pc.KeyParameter(key), 128, iv, utf8.encode('suiro-wallet-v1')),
        );
      final output = cipher.process(Uint8List.fromList(utf8.encode(plaintext)));
      return {
        'salt': base64Encode(salt),
        'iv': base64Encode(iv),
        'data': base64Encode(output),
      };
    } finally {
      // 任何分支（包括加密抛异常）都必须清掉派生密钥，避免残留在内存里。
      key.fillRange(0, key.length, 0);
    }
  }

  static String decrypt(Map<String, dynamic> payload, String password) {
    try {
      final salt = base64Decode(payload['salt'] as String);
      final encrypted = base64Decode(payload['data'] as String);
      final key = _deriveKey(password, salt);
      try {
        return _openWithKey(payload, encrypted, key);
      } finally {
        key.fillRange(0, key.length, 0);
      }
    } catch (_) {
      throw const VaultException('error.vaultCorrupted');
    }
  }

  /// 从既有 payload 的盐派生 vault 主密钥（PBKDF2 21 万轮）。
  ///
  /// 图案锁封存的就是这把密钥，因此图案解锁不必再从密码重跑一次 KDF。
  /// 调用方负责在用完后 `key.fillRange(0, key.length, 0)`。
  static Uint8List deriveKey(Map<String, dynamic> payload, String password) {
    final salt = base64Decode(payload['salt'] as String);
    return _deriveKey(password, salt);
  }

  /// 用已派生的主密钥解密（纯 AES-GCM，无 KDF，毫秒级）。
  ///
  /// 密码错 / 数据损坏都会在这里被 GCM tag 拦住，抛 [VaultException]。
  static String decryptWithKey(Map<String, dynamic> payload, Uint8List key) {
    try {
      final encrypted = base64Decode(payload['data'] as String);
      return _openWithKey(payload, encrypted, key);
    } catch (_) {
      throw const VaultException('error.vaultCorrupted');
    }
  }

  static String _openWithKey(Map<String, dynamic> payload, Uint8List encrypted, Uint8List key) {
    final iv = base64Decode(payload['iv'] as String);
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        false,
        pc.AEADParameters(pc.KeyParameter(key), 128, iv, utf8.encode('suiro-wallet-v1')),
      );
    return utf8.decode(cipher.process(encrypted));
  }
}

/// 钱包库相关错误。
///
/// 文案以 i18n key 承载（`error.*`），[message] 按当前语言渲染，
/// core / state 层无需 BuildContext 也能给出正确语言的提示。
class VaultException implements Exception {
  const VaultException(this.code, [this.args = const {}]);

  /// 错误码（i18n key）。
  final String code;

  /// 文案里的占位符参数。
  final Map<String, String> args;

  /// 提示文案（按当前语言渲染）。
  String get message => AppLocalizations.tOf(code, args);

  @override
  String toString() => message;
}

class WalletRecord {
  const WalletRecord({
    required this.address,
    required this.name,
    required this.createdAt,
    required this.payload,
  });

  final String address;
  final String name;
  final String createdAt;
  final Map<String, dynamic> payload;

  Map<String, dynamic> toJson() => {
        'version': 1,
        'address': address,
        'name': name,
        'createdAt': createdAt,
        'kdf': 'PBKDF2-HMAC-SHA256',
        'iterations': VaultCrypto.iterations,
        'cipher': 'AES-256-GCM',
        ...payload,
      };

  factory WalletRecord.fromJson(Map<String, dynamic> json) => WalletRecord(
        address: json['address'] as String,
        name: json['name'] as String? ?? AppLocalizations.tOf('wallet.defaultName'),
        createdAt: json['createdAt'] as String? ?? '',
        payload: {
          'salt': json['salt'],
          'iv': json['iv'],
          'data': json['data'],
        },
      );
}

class SecureWalletStore {
  static const _indexKey = 'suiro_wallet_index_v1';
  static const _prefix = 'suiro_wallet_v1_';
  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  Future<List<WalletRecord>> list() async {
    final preferences = await SharedPreferences.getInstance();
    final addresses = preferences.getStringList(_indexKey) ?? <String>[];
    final result = <WalletRecord>[];
    for (final address in addresses) {
      final raw = await _storage.read(key: '$_prefix$address');
      if (raw == null) continue;
      try {
        result.add(WalletRecord.fromJson(jsonDecode(raw) as Map<String, dynamic>));
      } catch (_) {
        // A malformed record is not silently replaced or deleted.
      }
    }
    return result;
  }

  Future<void> save(WalletRecord record) async {
    final preferences = await SharedPreferences.getInstance();
    final addresses = preferences.getStringList(_indexKey) ?? <String>[];
    if (!addresses.contains(record.address)) addresses.add(record.address);
    await _storage.write(
      key: '$_prefix${record.address}',
      value: jsonEncode(record.toJson()),
    );
    await preferences.setStringList(_indexKey, addresses);
  }

  Future<void> delete(String address) async {
    final preferences = await SharedPreferences.getInstance();
    final addresses = preferences.getStringList(_indexKey) ?? <String>[];
    addresses.remove(address);
    await _storage.delete(key: '$_prefix$address');
    await preferences.setStringList(_indexKey, addresses);
  }
}

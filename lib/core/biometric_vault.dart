import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 硬件密钥托管的结局。
///
/// 区分「用户取消」和「密钥失效」很重要：前者什么都不用做，后者意味着
/// 旧密文永久解不开，必须引导用户改用密码并重新开启。
enum BioVaultStatus {
  ok,
  cancelled,
  /// 设备不支持强生物识别 / 无锁屏 / 平台不是 Android。
  unsupported,
  /// KeyStore 里没有这把密钥（首次使用、或被系统清理）。
  keyMissing,
  /// 密钥因「新录入指纹」被系统永久作废。
  keyInvalid,
  failed,
}

class BioVaultResult {
  const BioVaultResult(this.status, [this.value]);

  final BioVaultStatus status;
  final String? value;

  bool get isOk => status == BioVaultStatus.ok;

  /// 用户主动取消：不应弹错误提示，也不应清除任何凭据。
  bool get isCancelled => status == BioVaultStatus.cancelled;
}

/// 把解锁密码加密托管的通道（Android：Keystore + BiometricPrompt）。
///
/// 设计要点：
/// - 密钥由 **AndroidKeyStore** 持有且 `setUserAuthenticationRequired(true)`，
///   私钥材料不进入应用进程内存，解密必须携带 `CryptoObject` 过系统认证；
/// - 密钥绑定 `setInvalidatedByBiometricEnrollment(true)`：新录入指纹 →
///   旧密钥作废，攻击者拿到解锁的手机后补一枚手指也没用；
/// - **任何失败都不会让钱包打不开**：密码 → PBKDF2 → AES-GCM 解 vault 这条
///   权威路径完全不依赖本类。这里坏掉的唯一后果是「指纹解锁不可用」。
abstract final class BiometricVault {
  static const MethodChannel _channel = MethodChannel('com.mizu.wallet/biometric');

  /// 仅测试使用：在 host 上跑 `flutter test` 时 `Platform.isAndroid` 为 false，
  /// 需要能强制打开分支来验证协议解析。
  @visibleForTesting
  static bool? debugForceSupported;

  static bool? _cachedSupport;

  /// 本机是否具备「硬件绑定」能力。结果缓存：设置页会反复查询。
  static Future<bool> supported() async {
    if (debugForceSupported != null) return debugForceSupported!;
    if (!Platform.isAndroid) return false;
    final cached = _cachedSupport;
    if (cached != null) return cached;
    try {
      final ok = await _channel.invokeMethod<bool>('available') ?? false;
      _cachedSupport = ok;
      return ok;
    } on MissingPluginException {
      // 平台通道没注册（例如老包或测试环境）：按「不支持」处理，走降级。
      _cachedSupport = false;
      return false;
    } catch (_) {
      _cachedSupport = false;
      return false;
    }
  }

  @visibleForTesting
  static void resetSupportCache() {
    _cachedSupport = null;
    debugForceSupported = null;
  }

  /// 加密 [secret]。成功返回不透明字符串（base64），失败返回对应状态。
  ///
  /// 会弹一次系统生物识别框 —— 这是「把密码交给硬件密钥」必须付的代价。
  static Future<BioVaultResult> seal({
    required String id,
    required String secret,
    required String title,
    String subtitle = '',
  }) async {
    if (!await supported()) return const BioVaultResult(BioVaultStatus.unsupported);
    try {
      final out = await _channel.invokeMethod<String>('seal', {
        'id': id,
        'secret': secret,
        'title': title,
        'subtitle': subtitle,
      });
      if (out == null || out.isEmpty) return const BioVaultResult(BioVaultStatus.failed);
      return BioVaultResult(BioVaultStatus.ok, out);
    } on PlatformException catch (error) {
      return BioVaultResult(_mapError(error.code));
    } catch (_) {
      return const BioVaultResult(BioVaultStatus.failed);
    }
  }

  /// 认证并解密。成功时 [BioVaultResult.value] 是原始明文。
  static Future<BioVaultResult> open({
    required String id,
    required String sealed,
    required String title,
    String subtitle = '',
  }) async {
    if (!await supported()) return const BioVaultResult(BioVaultStatus.unsupported);
    try {
      final out = await _channel.invokeMethod<String>('open', {
        'id': id,
        'sealed': sealed,
        'title': title,
        'subtitle': subtitle,
      });
      if (out == null) return const BioVaultResult(BioVaultStatus.failed);
      return BioVaultResult(BioVaultStatus.ok, out);
    } on PlatformException catch (error) {
      return BioVaultResult(_mapError(error.code));
    } catch (_) {
      return const BioVaultResult(BioVaultStatus.failed);
    }
  }

  /// 删除某个 id 对应的硬件密钥（关闭指纹、删除钱包时调用）。
  static Future<void> delete(String id) async {
    if (!await supported()) return;
    try {
      await _channel.invokeMethod<void>('delete', {'id': id});
    } catch (_) {
      // 删不掉也不影响：下次 open 会报 keyMissing / keyInvalid 并走降级。
    }
  }

  static BioVaultStatus _mapError(String? code) => switch (code) {
        'BIO_CANCELLED' => BioVaultStatus.cancelled,
        'BIO_KEY_MISSING' => BioVaultStatus.keyMissing,
        'BIO_KEY_INVALIDATED' => BioVaultStatus.keyInvalid,
        'BIO_DECRYPT_FAILED' => BioVaultStatus.keyInvalid,
        _ => BioVaultStatus.failed,
      };
}

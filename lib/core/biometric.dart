import 'package:local_auth/local_auth.dart';

/// 指纹 / 面容解锁。密钥校验本身仍走密码派生；生物识别通过后，
/// 使用安全存储中的生物识别专用密文解锁，避免把支付密码明文放在内存。
class BiometricService {
  BiometricService._();
  static final instance = BiometricService._();
  final LocalAuthentication _auth = LocalAuthentication();

  Future<bool> available() async {
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) return false;
      final methods = await _auth.getAvailableBiometrics();
      return methods.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
          useErrorDialogs: true,
        ),
      );
    } catch (_) {
      return false;
    }
  }
}

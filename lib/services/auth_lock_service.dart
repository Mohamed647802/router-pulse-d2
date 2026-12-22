import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

class AuthLockService {
  final LocalAuthentication _auth = LocalAuthentication();

  Future<bool> canUseBiometrics() async {
    if (kIsWeb) return false;
    try {
      final supported = await _auth.isDeviceSupported();
      final canCheck = await _auth.canCheckBiometrics;
      return supported && canCheck;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticateWithBiometrics({required bool arabic}) async {
    if (kIsWeb) return false;
    try {
      return await _auth.authenticate(
        localizedReason: arabic
            ? 'تحقق بهويتك لفتح تطبيق التحكم بالراوتر'
            : 'Authenticate to unlock RouterPulse D2',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
    } catch (_) {
      return false;
    }
  }
}

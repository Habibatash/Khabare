import 'package:local_auth/local_auth.dart';

class DeviceSecurityService {
  DeviceSecurityService({LocalAuthentication? authentication})
      : _authentication = authentication ?? LocalAuthentication();

  final LocalAuthentication _authentication;

  Future<bool> isDeviceSupported() async {
    try {
      return await _authentication.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  /// Uses device biometrics or the secure device credential.
  /// This is local device authentication, not server-side account MFA.
  Future<bool> authenticate({required String localizedReason}) async {
    try {
      if (!await _authentication.isDeviceSupported()) return false;
      return await _authentication.authenticate(
        localizedReason: localizedReason,
        persistAcrossBackgrounding: true,
      );
    } catch (_) {
      return false;
    }
  }
}

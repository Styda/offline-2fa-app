import 'errors.dart';

class VaultProtection {
  static const String passwordMode = 'password';
  static const String quickUnlockMode = 'quick-unlock-v1';

  static bool isQuickUnlock(String password) => password.isEmpty;

  static bool requiresPassword(String password) => !isQuickUnlock(password);

  static String protectionModeFor(bool requiresPassword) {
    return requiresPassword ? passwordMode : quickUnlockMode;
  }

  static String protectionModeForPassword(String password) {
    return protectionModeFor(requiresPassword(password));
  }

  static void ensurePasswordProtected(String password) {
    if (password.trim().isEmpty) {
      throw VaultPasswordRequiredException();
    }
  }
}

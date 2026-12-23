import 'package:shared_preferences/shared_preferences.dart';

enum AppLanguage { system, zh, en }

enum AppThemeMode { system, light, dark }

class AppSettings {
  AppLanguage language = AppLanguage.system;
  AppThemeMode themeMode = AppThemeMode.system;
  int backgroundLockMinutes = 5;
  bool biometricPrompted = false;
  List<String> pinnedEntryIds = <String>[];
}

class SettingsStore {
  static const String _keyLanguage = 'settings.language';
  static const String _keyThemeMode = 'settings.theme_mode';
  static const String _keyBackgroundLock = 'settings.background_lock_minutes';
  static const String _keyBiometricPrompted = 'settings.biometric_prompted';
  static const String _keyPinnedEntryIds = 'settings.pinned_entry_ids';

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final settings = AppSettings();
    final languageName = prefs.getString(_keyLanguage);
    settings.language = AppLanguage.values.firstWhere(
      (value) => value.name == languageName,
      orElse: () => AppLanguage.system,
    );
    final themeModeName = prefs.getString(_keyThemeMode);
    settings.themeMode = AppThemeMode.values.firstWhere(
      (value) => value.name == themeModeName,
      orElse: () => AppThemeMode.system,
    );
    final backgroundMinutes = prefs.getInt(_keyBackgroundLock);
    if (backgroundMinutes != null && [0, 1, 5, 30].contains(backgroundMinutes)) {
      settings.backgroundLockMinutes = backgroundMinutes;
    }
    settings.biometricPrompted = prefs.getBool(_keyBiometricPrompted) ?? false;
    final rawPinned = prefs.getStringList(_keyPinnedEntryIds) ?? const <String>[];
    final seen = <String>{};
    settings.pinnedEntryIds = <String>[
      for (final id in rawPinned)
        if (id.isNotEmpty && seen.add(id)) id,
    ];
    return settings;
  }

  Future<void> save(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLanguage, settings.language.name);
    await prefs.setString(_keyThemeMode, settings.themeMode.name);
    await prefs.setInt(_keyBackgroundLock, settings.backgroundLockMinutes);
    await prefs.setBool(_keyBiometricPrompted, settings.biometricPrompted);
    await prefs.setStringList(_keyPinnedEntryIds, settings.pinnedEntryIds);
  }
}

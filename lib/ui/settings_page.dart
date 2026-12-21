import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import '../platform/platform_bridge.dart';
import '../state/app_controller.dart';
import '../state/app_settings.dart';
import '../app.dart';
import 'dialogs.dart';
import 'password_actions.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  static const String appVersion = '1.1.0';
  static const String appAuthor = 'Styda';
  static const String appContact = 'nico281@foxmail.com';
  static const String projectUrl = 'https://github.com/Styda/offline-2fa-app';

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final t = controller.text;
    return Scaffold(
      appBar: AppBar(title: Text(t['settingsTitle'])),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _sectionHeader(context, t['language']),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              children: [
                for (final language in AppLanguage.values)
                  ListTile(
                    leading: Icon(
                      controller.settings.language == language
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(_languageLabel(t, language)),
                    onTap: () => controller.updateLanguage(language),
                  ),
              ],
            ),
          ),
          _sectionHeader(context, t['theme']),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              children: [
                for (final mode in AppThemeMode.values)
                  ListTile(
                    leading: Icon(
                      controller.settings.themeMode == mode
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(_themeLabel(t, mode)),
                    onTap: () => controller.updateThemeMode(mode),
                  ),
              ],
            ),
          ),
          _sectionHeader(context, t['security']),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              children: [
                _biometricTile(controller, t),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.password),
                  title: Text(
                    controller.quickUnlockVault
                        ? t['quickUnlockUpgradeAction']
                        : t['changeMasterPassword'],
                  ),
                  onTap: () => showChangePasswordDialog(
                    context,
                    controller,
                    upgrade: controller.quickUnlockVault,
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t['autoLockBackground'], style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 4),
                      for (final minutes in const [0, 1, 5, 30])
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            controller.settings.backgroundLockMinutes == minutes
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            size: 20,
                          ),
                          title: Text(_backgroundLockLabel(t, minutes)),
                          onTap: () => controller.updateBackgroundLockMinutes(minutes),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        t['foregroundLockNote'],
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _sectionHeader(context, t['vaultSection']),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.upload_outlined),
                  title: Text(t['exportVault']),
                  onTap: () => _exportVault(context, controller),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: Text(t['importVault']),
                  onTap: () => _importVault(context, controller),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.delete_sweep_outlined, color: Theme.of(context).colorScheme.error),
                  title: Text(
                    t['clearVault'],
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                  onTap: () => _clearVault(context, controller),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              '${t.fmt('vaultLocation', [controller.vaultPath])}\n${t['recoveryCopyDir']}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ),
          _sectionHeader(context, t['about']),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: ListTile(
              leading: const Icon(Icons.info_outline),
              title: Text(t['about']),
              onTap: () => _showAbout(context, t),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }

  Widget _biometricTile(AppController controller, AppText t) {
    final availability = controller.biometricAvailability;
    final String? subtitle;
    if (controller.quickUnlockVault) {
      subtitle = t['quickUnlockNotice'];
    } else if (availability == BiometricAvailability.notEnrolled) {
      subtitle = t['biometricNotEnrolledLabel'];
    } else if (availability != BiometricAvailability.available) {
      subtitle = t['biometricUnavailableLabel'];
    } else if (controller.hasBiometricEnrollment) {
      subtitle = t['biometricEnabledStatus'];
    } else {
      subtitle = null;
    }
    final canToggle = !controller.busy &&
        (controller.canUseBiometricUnlock || controller.hasBiometricEnrollment);
    return SwitchListTile(
      secondary: const Icon(Icons.fingerprint),
      title: Text(t['biometricUnlock']),
      subtitle: subtitle == null ? null : Text(subtitle),
      value: controller.hasBiometricEnrollment,
      onChanged: canToggle
          ? (value) async {
              if (value) {
                await controller.enableBiometricUnlock();
              } else {
                await controller.disableBiometricUnlock();
              }
            }
          : null,
    );
  }

  String _languageLabel(AppText t, AppLanguage language) {
    switch (language) {
      case AppLanguage.system:
        return t['followSystem'];
      case AppLanguage.zh:
        return t['chinese'];
      case AppLanguage.en:
        return t['english'];
    }
  }

  String _themeLabel(AppText t, AppThemeMode mode) {
    switch (mode) {
      case AppThemeMode.system:
        return t['followSystem'];
      case AppThemeMode.light:
        return t['themeLight'];
      case AppThemeMode.dark:
        return t['themeDark'];
    }
  }

  String _backgroundLockLabel(AppText t, int minutes) {
    switch (minutes) {
      case 0:
        return t['lockImmediately'];
      case 1:
        return t['lock1min'];
      case 5:
        return t['lock5min'];
      case 30:
        return t['lock30min'];
      default:
        return '$minutes';
    }
  }

  Future<void> _exportVault(BuildContext context, AppController controller) async {
    final t = controller.text;
    if (controller.entries.isEmpty) {
      await showMessageDialog(
        context,
        title: t['exportVault'],
        message: t['exportVaultNoEntries'],
      );
      return;
    }
    final password = await showPasswordDialog(
      context,
      title: t['exportVault'],
      description: t['exportVaultPrompt'],
      label: t['masterPassword'],
      confirmLabel: t['exportVaultConfirm'],
      emptyError: t['passwordRequired'],
      mismatchError: t['passwordMismatch'],
      cancelLabel: t['cancel'],
      okLabel: t['ok'],
    );
    if (password == null) {
      return;
    }
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final stamp = '${now.year.toString().padLeft(4, '0')}${two(now.month)}${two(now.day)}'
        '-${two(now.hour)}${two(now.minute)}${two(now.second)}';
    await controller.exportBackup(password, 'authenticator-vault-$stamp.2fav');
  }

  Future<void> _importVault(BuildContext context, AppController controller) async {
    final t = controller.text;
    final file = await controller.pickImportFile();
    if (file == null || !context.mounted) {
      return;
    }
    if (!file.name.toLowerCase().endsWith('.2fav')) {
      await showMessageDialog(
        context,
        title: t['importVault'],
        message: t['errorVaultExtension'],
      );
      return;
    }
    final confirmed = await showConfirmDialog(
      context,
      title: t['importVault'],
      message: t['importVaultConfirm'],
      confirmLabel: t['confirm'],
      cancelLabel: t['cancel'],
    );
    if (!confirmed || !context.mounted) {
      return;
    }
    var status = await controller.importBackup(file);
    if (!context.mounted) {
      return;
    }
    if (status == VaultImportStatus.passwordRequired) {
      final password = await showPasswordDialog(
        context,
        title: t['importVault'],
        description: t['importVaultPrompt'],
        label: t['masterPassword'],
        emptyError: t['passwordRequired'],
        cancelLabel: t['cancel'],
        okLabel: t['ok'],
      );
      if (password == null || !context.mounted) {
        return;
      }
      status = await controller.importBackup(file, sourcePassword: password);
    }
    if (status == VaultImportStatus.invalidFormat && context.mounted) {
      await showMessageDialog(
        context,
        title: t['importVault'],
        message: t['errorVaultFormat'],
      );
    }
  }

  Future<void> _clearVault(BuildContext context, AppController controller) async {
    final t = controller.text;
    if (controller.entries.isEmpty) {
      await showMessageDialog(
        context,
        title: t['clearVault'],
        message: t['clearVaultNoEntries'],
      );
      return;
    }
    final first = await showConfirmDialog(
      context,
      title: t['clearVault'],
      message: t.fmt('clearVaultInitial', [controller.entries.length]),
      confirmLabel: t['confirm'],
      cancelLabel: t['cancel'],
    );
    if (!first || !context.mounted) {
      return;
    }
    final second = await showConfirmDialog(
      context,
      title: t['clearVault'],
      message: t['clearVaultFinal'],
      confirmLabel: t['confirm'],
      cancelLabel: t['cancel'],
    );
    if (!second || !context.mounted) {
      return;
    }
    await controller.clearAllEntries();
  }

  Future<void> _showAbout(BuildContext context, AppText t) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t['aboutTitle']),
        content: SingleChildScrollView(
          child: Text(
            t.fmt('aboutMessage', [appVersion, appAuthor, appContact, projectUrl]),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(t['close']),
          ),
        ],
      ),
    );
  }
}

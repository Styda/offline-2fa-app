import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_2fa_app/app.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/platform/platform_bridge.dart';
import 'package:offline_2fa_app/state/app_controller.dart';
import 'package:offline_2fa_app/state/app_settings.dart';
import 'package:offline_2fa_app/ui/export_entry_page.dart';
import 'package:offline_2fa_app/ui/settings_page.dart';
import 'package:offline_2fa_app/ui/unlock_page.dart';
import 'package:offline_2fa_app/ui/vault_page.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'controller_test.dart' show FakeFileExchange;
import 'package:shared_preferences/shared_preferences.dart';

class FakePlatformBridge extends PlatformBridge {
  int unlockCalls = 0;
  final List<String> copied = [];
  final List<String> cleared = [];

  @override
  Future<BiometricAvailability> biometricAvailability() async =>
      BiometricAvailability.available;

  @override
  Future<bool> biometricHasEnrollment() async => true;

  @override
  Future<BiometricUnlockResult> biometricUnlock({
    required String title,
    required String cancel,
  }) async {
    unlockCalls++;
    return const BiometricUnlockResult(BiometricUnlockStatus.cancelled);
  }

  @override
  Future<void> copySensitive(String text) async {
    copied.add(text);
  }

  @override
  Future<bool> clearClipboardIfMatches(String text) async {
    cleared.add(text);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppController controller;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    controller = AppController(fileExchange: FakeFileExchange());
    controller.phase = VaultPhase.unlocked;
    controller.entries = [
      TotpEntry(
        id: 'entry-1',
        issuer: 'GitHub',
        accountName: 'alice@example.com',
        secret: 'JBSWY3DPEHPK3PXP',
      ),
      TotpEntry(
        id: 'entry-2',
        issuer: '',
        accountName: 'bob@example.org',
        secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
        digits: 8,
        algorithm: TotpAlgorithm.sha256,
      ),
    ];
    controller.quickUnlockVault = false;
  });

  tearDown(() {
    controller.dispose();
  });

  Widget wrap(Widget child) {
    return AppScope(
      controller: controller,
      child: MaterialApp(home: child),
    );
  }

  testWidgets('vault page renders entry cards with issuer, account and code', (tester) async {
    await tester.pumpWidget(wrap(const VaultPage()));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('TOTP Vault'), findsOneWidget);
    expect(find.text('GitHub'), findsOneWidget);
    expect(find.text('alice@example.com'), findsOneWidget);
    expect(find.text('(No issuer)'), findsOneWidget);
    expect(find.text('bob@example.org'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^\d{3} \d{3}$')), findsNWidgets(1));
    expect(find.textContaining(RegExp(r'^\d{4} \d{4}$')), findsNWidgets(1));
    final codeFinder = find.textContaining(RegExp(r'^\d{3} \d{3}$'));
    final codeText = tester.widget<Text>(codeFinder);
    expect(codeText.style?.fontSize, inInclusiveRange(26, 32));
    expect(
      tester.getCenter(codeFinder).dx,
      greaterThan(tester.getCenter(find.text('GitHub')).dx),
    );
    expect(find.textContaining('s'), findsWidgets);

    await tester.longPress(find.text('GitHub'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Export entry'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    // The first entry cannot move up.
    expect(find.text('Move up'), findsNothing);
    expect(find.text('Move down'), findsOneWidget);
  });

  testWidgets('empty vault shows guidance and add button', (tester) async {
    controller.entries = [];
    await tester.pumpWidget(wrap(const VaultPage()));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('No entries yet. Tap + to add one.'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Add manually'), findsOneWidget);
    expect(find.text('Import otpauth URI'), findsOneWidget);
    expect(find.text('Scan QR code'), findsOneWidget);
    expect(find.text('Import QR image'), findsOneWidget);
  });

  testWidgets('export entry page shows QR code and otpauth URI', (tester) async {
    final entry = TotpEntry(
      issuer: 'ACME Co',
      accountName: 'john.doe@email.com',
      secret: 'HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ',
    );
    await tester.pumpWidget(wrap(ExportEntryPage(entry: entry)));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Export TOTP Entry'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(
      find.textContaining('otpauth://totp/ACME%20Co%3Ajohn.doe%40email.com?secret='),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Copy URI'), findsOneWidget);
  });

  testWidgets('settings page shows security, language and vault actions', (tester) async {
    await tester.pumpWidget(wrap(const SettingsPage()));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Follow system'), findsNWidgets(2));
    expect(find.text('Light'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);
    expect(find.text('简体中文'), findsOneWidget);
    expect(find.text('Biometric unlock'), findsOneWidget);
    expect(find.text('Lock when in background'), findsOneWidget);
    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Export vault'), 200, scrollable: scrollable);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Export vault'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Import vault'), 100, scrollable: scrollable);
    expect(find.text('Import vault'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Clear vault'), 100, scrollable: scrollable);
    expect(find.text('Clear vault'), findsOneWidget);
  });

  testWidgets('theme mode defaults to system and can be changed in settings', (tester) async {
    expect(controller.settings.themeMode, AppThemeMode.system);
    await tester.pumpWidget(wrap(const SettingsPage()));
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Dark'));
    await tester.pump();
    expect(controller.settings.themeMode, AppThemeMode.dark);

    await tester.tap(find.text('Light'));
    await tester.pump();
    expect(controller.settings.themeMode, AppThemeMode.light);
  });

  testWidgets('unlock page triggers biometric prompt automatically', (tester) async {
    final bridge = FakePlatformBridge();
    final biometricController = AppController(
      bridge: bridge,
      fileExchange: FakeFileExchange(),
    );
    addTearDown(biometricController.dispose);
    biometricController.phase = VaultPhase.locked;
    biometricController.hasBiometricEnrollment = true;
    biometricController.biometricAvailability = BiometricAvailability.available;

    await tester.pumpWidget(
      AppScope(
        controller: biometricController,
        child: const MaterialApp(home: UnlockPage()),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(bridge.unlockCalls, 1);
    expect(find.text('2FA Authenticator'), findsOneWidget);

    final retryButton = find.widgetWithText(OutlinedButton, 'Unlock with fingerprint / face');
    expect(retryButton, findsOneWidget);
    await tester.tap(retryButton);
    await tester.pump();
    await tester.pump();
    expect(bridge.unlockCalls, 2);
  });

  testWidgets('app theme follows system by default and applies chosen mode', (tester) async {
    final missingDir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}offline_2fa_theme_missing',
    );
    final themeController = AppController(
      fileExchange: FakeFileExchange(),
      supportDirectoryProvider: () async => missingDir,
    );
    addTearDown(themeController.dispose);

    await tester.pumpWidget(Offline2FaApp(controller: themeController));
    await tester.pump(const Duration(milliseconds: 50));
    MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app().themeMode, ThemeMode.system);
    expect(app().theme, isNotNull);
    expect(app().darkTheme, isNotNull);

    await themeController.updateThemeMode(AppThemeMode.dark);
    await tester.pump();
    expect(app().themeMode, ThemeMode.dark);

    await themeController.updateThemeMode(AppThemeMode.light);
    await tester.pump();
    expect(app().themeMode, ThemeMode.light);
  });

  testWidgets('clipboard auto-clear after copy does not emit a new status', (tester) async {
    final bridge = FakePlatformBridge();
    final clipboardController = AppController(
      bridge: bridge,
      fileExchange: FakeFileExchange(),
    );
    addTearDown(clipboardController.dispose);

    await clipboardController.copySensitiveText('123456', copiedStatusKey: 'codeCopied');
    expect(bridge.copied, ['123456']);
    expect(clipboardController.statusKey, 'codeCopied');
    final serialAfterCopy = clipboardController.statusSerial;

    await tester.pump(const Duration(seconds: 21));
    await tester.pump();
    expect(bridge.cleared, ['123456']);
    expect(clipboardController.statusKey, 'codeCopied');
    expect(clipboardController.statusSerial, serialAfterCopy);
  });
}

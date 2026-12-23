import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_2fa_app/app.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/platform/file_exchange.dart';
import 'package:offline_2fa_app/platform/platform_bridge.dart';
import 'package:offline_2fa_app/state/app_controller.dart';
import 'package:offline_2fa_app/state/app_settings.dart';
import 'package:offline_2fa_app/ui/export_entry_page.dart';
import 'package:offline_2fa_app/ui/settings_page.dart';
import 'package:offline_2fa_app/ui/unlock_page.dart';
import 'package:offline_2fa_app/ui/vault_page.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late InMemoryPlatformBridge bridge;
  late FakeFileExchange fileExchange;
  late AppController controller;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('offline_2fa_widget_');
    bridge = InMemoryPlatformBridge();
    fileExchange = FakeFileExchange();
    controller = AppController(
      bridge: bridge,
      fileExchange: fileExchange,
      supportDirectoryProvider: () async => tempDir,
    );
    await controller.init();
    await controller.createVault('master-pass');
    await controller.addEntry(
      TotpEntry(
        id: 'entry-1',
        issuer: 'GitHub',
        accountName: 'alice@example.com',
        secret: 'JBSWY3DPEHPK3PXP',
      ),
    );
    await controller.addEntry(
      TotpEntry(
        id: 'entry-2',
        issuer: '',
        accountName: 'bob@example.org',
        secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
        digits: 8,
        algorithm: TotpAlgorithm.sha256,
      ),
    );
  });

  tearDown(() async {
    controller.dispose();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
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
    expect(find.text('Pin to top'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Export entry'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Move up'), findsNothing);
    expect(find.text('Move down'), findsNothing);
  });

  testWidgets('pinning shows indicator and divider, and unpinning restores order', (tester) async {
    await tester.pumpWidget(wrap(const VaultPage()));
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byIcon(Icons.drag_indicator), findsNWidgets(2));
    expect(find.byType(ReorderableDragStartListener), findsNWidgets(2));
    expect(find.byIcon(Icons.push_pin), findsNothing);
    expect(find.byType(Divider), findsNothing);

    // Long press the second entry and pin it.
    await tester.longPress(find.text('(No issuer)'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Pin to top'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(controller.pinnedEntries.map((e) => e.id).toList(), ['entry-2']);
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
    // Each section now has only 1 entry, so drag handles stay visible but disabled.
    expect(find.byIcon(Icons.drag_indicator), findsNWidgets(2));
    expect(find.byType(ReorderableDragStartListener), findsNothing);
    expect(
      tester.getCenter(find.text('(No issuer)')).dy,
      lessThan(tester.getCenter(find.text('GitHub')).dy),
    );

    // Long press the pinned entry and unpin it to restore its vault order.
    await tester.longPress(find.text('(No issuer)'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Unpin'), findsOneWidget);
    await tester.tap(find.text('Unpin'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(controller.pinnedEntries, isEmpty);
    expect(find.byIcon(Icons.push_pin), findsNothing);
    expect(find.byType(Divider), findsNothing);
    expect(find.byType(ReorderableDragStartListener), findsNWidgets(2));
    expect(
      tester.getCenter(find.text('GitHub')).dy,
      lessThan(tester.getCenter(find.text('(No issuer)')).dy),
    );
  });

  testWidgets('dragging handle reorders entries within a section', (tester) async {
    await tester.pumpWidget(wrap(const VaultPage()));
    await tester.pump(const Duration(milliseconds: 50));

    final handles = find.byType(ReorderableDragStartListener);
    expect(handles, findsNWidgets(2));
    final firstHandle = tester.getCenter(handles.first);
    final secondHandle = tester.getCenter(handles.last);

    final gesture = await tester.startGesture(firstHandle);
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(0, 10));
    await tester.pump(const Duration(milliseconds: 50));
    const steps = 8;
    final target = Offset(secondHandle.dx, secondHandle.dy + 20);
    final start = firstHandle + const Offset(0, 10);
    final step = Offset(
      (target.dx - start.dx) / steps,
      (target.dy - start.dy) / steps,
    );
    for (var i = 0; i < steps; i++) {
      await gesture.moveBy(step);
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0; i < 100 && controller.busy; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(milliseconds: 100));

    expect(controller.entries.map((e) => e.id).toList(), ['entry-2', 'entry-1']);
  });

  testWidgets('empty vault shows guidance and add button', (tester) async {
    await tester.runAsync(() => controller.clearAllEntries());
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

  testWidgets('import vault rejects files without the .2fav extension', (tester) async {
    fileExchange.nextVaultFile = PickedFileData(
      name: 'not-a-vault.txt',
      bytes: Uint8List.fromList([1, 2, 3]),
    );
    await tester.pumpWidget(wrap(const SettingsPage()));
    await tester.pump(const Duration(milliseconds: 50));

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Import vault'), 100, scrollable: scrollable);
    await tester.ensureVisible(find.text('Import vault'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Import vault'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Only .2fav vault files can be imported.'), findsOneWidget);
    expect(find.textContaining('overwrite the current vault'), findsNothing);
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
    final biometricBridge = InMemoryPlatformBridge(
      availability: BiometricAvailability.available,
    );
    late Directory biometricDir;
    late AppController biometricController;
    await tester.runAsync(() async {
      biometricDir = await Directory.systemTemp.createTemp('offline_2fa_bio_');
      biometricController = AppController(
        bridge: biometricBridge,
        fileExchange: FakeFileExchange(),
        supportDirectoryProvider: () async => biometricDir,
      );
      await biometricController.init();
      await biometricController.createVault('master-pass');
      await biometricController.enableBiometricUnlock();
      await biometricController.lock();
      biometricBridge.unlockStatusOverride = BiometricUnlockStatus.cancelled;
    });
    addTearDown(() async {
      biometricController.dispose();
      if (biometricDir.existsSync()) {
        await biometricDir.delete(recursive: true);
      }
    });

    await tester.pumpWidget(
      AppScope(
        controller: biometricController,
        child: const MaterialApp(home: UnlockPage()),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(biometricBridge.unlockCalls, 1);
    expect(find.text('2FA Authenticator'), findsOneWidget);

    final retryButton = find.widgetWithText(OutlinedButton, 'Unlock with fingerprint / face');
    expect(retryButton, findsOneWidget);
    await tester.tap(retryButton);
    await tester.pump();
    await tester.pump();
    expect(biometricBridge.unlockCalls, 2);
  });

  testWidgets('app theme follows system by default and applies chosen mode', (tester) async {
    final missingDir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}offline_2fa_theme_missing',
    );
    final themeController = AppController(
      bridge: InMemoryPlatformBridge(),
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
    final clipboardBridge = InMemoryPlatformBridge();
    final clipboardController = AppController(
      bridge: clipboardBridge,
      fileExchange: FakeFileExchange(),
    );
    addTearDown(clipboardController.dispose);

    await clipboardController.copySensitiveText('123456', copiedStatusKey: 'codeCopied');
    expect(clipboardBridge.copied, ['123456']);
    expect(clipboardController.statusKey, 'codeCopied');
    final serialAfterCopy = clipboardController.statusSerial;

    await tester.pump(const Duration(seconds: 21));
    await tester.pump();
    expect(clipboardBridge.cleared, ['123456']);
    expect(clipboardController.statusKey, 'codeCopied');
    expect(clipboardController.statusSerial, serialAfterCopy);
  });
}

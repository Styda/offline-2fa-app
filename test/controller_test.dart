import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/core/vault_crypto.dart';
import 'package:offline_2fa_app/platform/file_exchange.dart';
import 'package:offline_2fa_app/platform/platform_bridge.dart';
import 'package:offline_2fa_app/state/app_controller.dart';
import 'package:offline_2fa_app/state/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late FakeFileExchange fileExchange;
  late InMemoryPlatformBridge bridge;
  late DateTime fakeNow;
  late AppController controller;

  Future<AppController> createController({
    BiometricAvailability availability = BiometricAvailability.notSupported,
  }) async {
    bridge.availability = availability;
    final result = AppController(
      bridge: bridge,
      fileExchange: fileExchange,
      supportDirectoryProvider: () async => tempDir,
      clock: () => fakeNow,
    );
    await result.init();
    return result;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('offline_2fa_controller_');
    fileExchange = FakeFileExchange();
    bridge = InMemoryPlatformBridge();
    fakeNow = DateTime.utc(2026, 6, 1, 12, 0, 0);
  });

  tearDown(() async {
    controller.dispose();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  String fixture(String name) =>
      File('test/fixtures/$name').readAsStringSync();

  test('full in-app lifecycle with password vault', () async {
    controller = await createController();
    expect(controller.phase, VaultPhase.noVault);

    await controller.createVault('master-pass');
    expect(controller.phase, VaultPhase.unlocked);
    expect(controller.requiresPassword, isTrue);
    expect(File(controller.vaultPath).existsSync(), isTrue);

    final entry = TotpEntry(
      issuer: 'GitHub',
      accountName: 'alice',
      secret: 'JBSWY3DPEHPK3PXP',
    );
    expect(
      await controller.addEntry(TotpEntry(accountName: ' ', secret: 'JBSWY3DPEHPK3PXP')),
      EntryAddOutcome.invalid,
    );
    expect(controller.statusKey, 'accountRequired');
    expect(
      await controller.addEntry(TotpEntry(accountName: 'alice', secret: 'not-base32!')),
      EntryAddOutcome.invalid,
    );
    expect(controller.statusKey, 'secretInvalid');

    expect(await controller.addEntry(entry), EntryAddOutcome.added);
    expect(controller.entries.length, 1);

    expect(
      await controller.addEntry(entry.copyWith(issuer: ' GitHub ')),
      EntryAddOutcome.duplicate,
    );
    expect(controller.statusKey, 'duplicateEntry');

    final second = TotpEntry(
      issuer: 'Example',
      accountName: 'bob',
      secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
      digits: 8,
      algorithm: TotpAlgorithm.sha256,
    );
    expect(await controller.addEntry(second), EntryAddOutcome.added);
    final statusBeforeReorder = controller.statusSerial;
    expect(await controller.reorderUnpinnedEntry(1, 0), isTrue);
    expect(controller.entries.first.id, second.id);
    expect(controller.statusSerial, statusBeforeReorder);
    expect(await controller.reorderUnpinnedEntry(0, 5), isFalse);
    expect(await controller.reorderUnpinnedEntry(0, 0), isFalse);

    final targetId = controller.entries.last.id;
    expect(
      await controller.editEntryLabel(
        targetId,
        issuer: 'GitHub',
        accountName: 'alice-renamed',
      ),
      EntryAddOutcome.added,
    );
    expect(controller.entries.last.accountName, 'alice-renamed');

    expect(await controller.importOtpAuthUri('not a uri'), EntryAddOutcome.invalid);
    expect(
      await controller.importOtpAuthUri(
        'otpauth://totp/ACME:carol?secret=JBSWY3DPEHPK3PXP',
      ),
      EntryAddOutcome.added,
    );
    expect(controller.entries.length, 3);
    expect(
      await controller.importOtpAuthUri(
        'otpauth://totp/ACME:carol?secret=JBSWY3DPEHPK3PXP',
      ),
      EntryAddOutcome.duplicate,
    );

    expect(await controller.deleteEntry(second.id), isTrue);
    expect(controller.entries.length, 2);

    await controller.lock();
    expect(controller.phase, VaultPhase.locked);
    expect(controller.entries, isEmpty);

    expect(await controller.unlockWithPassword('wrong'), isFalse);
    expect(controller.unlockErrorKey, 'errorUnlockFailed');
    expect(await controller.unlockWithPassword('master-pass'), isTrue);
    expect(controller.phase, VaultPhase.unlocked);
    expect(controller.entries.length, 2);

    await controller.changeMasterPassword('new-master');
    await controller.lock();
    expect(await controller.unlockWithPassword('master-pass'), isFalse);
    expect(await controller.unlockWithPassword('new-master'), isTrue);
  });

  test('exports and imports a backup keeping the current vault password', () async {
    controller = await createController();
    await controller.createVault('master-pass');
    await controller.addEntry(
      TotpEntry(issuer: 'Exporter', accountName: 'demo', secret: 'JBSWY3DPEHPK3PXP'),
    );

    // Backup export always enforces a non-empty Master Password.
    expect(await controller.exportBackup('', 'empty-pass.2fav'), isFalse);
    expect(controller.statusKey, 'passwordRequired');
    expect(await controller.exportBackup('   ', 'space-pass.2fav'), isFalse);
    expect(fileExchange.saved, isEmpty);

    expect(await controller.exportBackup('backup-pass', 'test-backup.2fav'), isTrue);
    expect(fileExchange.saved.length, 1);
    final saved = fileExchange.saved.single;
    expect(saved.fileName, 'test-backup.2fav');

    final exportedText = utf8.decode(saved.bytes);
    final exportedPayload = await VaultCrypto().decrypt(exportedText, 'backup-pass');
    expect(exportedPayload.entries.single.issuer, 'Exporter');

    final invalidFile = PickedFileData(
      name: 'corrupt.2fav',
      bytes: Uint8List.fromList(utf8.encode('not-a-vault')),
    );
    expect(
      await controller.importBackup(invalidFile),
      VaultImportStatus.invalidFormat,
    );

    final file = PickedFileData(
      name: 'windows_default_password.2fav',
      bytes: Uint8List.fromList(utf8.encode(fixture('windows_default_password.2fav'))),
    );
    expect(
      await controller.importBackup(file),
      VaultImportStatus.passwordRequired,
    );
    expect(
      await controller.importBackup(file, sourcePassword: 'wrong'),
      VaultImportStatus.wrongPassword,
    );
    expect(controller.entries.length, 1);

    expect(
      await controller.importBackup(file, sourcePassword: 'P@ssw0rd!测试'),
      VaultImportStatus.imported,
    );
    expect(controller.entries.length, 3);
    expect(controller.entries.first.issuer, 'Microsoft');
    expect(controller.statusKey, 'importVaultDoneWithRecovery');

    final recoveryDir = Directory(controller.recoveryDirectory);
    expect(recoveryDir.existsSync(), isTrue);
    final recoveryFiles = recoveryDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.2fav'))
        .toList();
    expect(recoveryFiles.length, 1);

    await controller.lock();
    expect(await controller.unlockWithPassword('master-pass'), isTrue);
    expect(controller.entries.length, 3);

    expect(await controller.clearAllEntries(), isTrue);
    expect(controller.entries, isEmpty);
    expect(await controller.clearAllEntries(), isFalse);
    expect(controller.statusKey, 'clearVaultNoEntries');
  });

  test('opens a Windows quick-unlock vault and upgrades it to a master password', () async {
    final vaultPath = '${tempDir.path}/vault.2fav';
    await File(vaultPath).writeAsString(fixture('windows_quick_unlock.2fav'));

    controller = await createController();
    expect(controller.phase, VaultPhase.unlocked);
    expect(controller.quickUnlockVault, isTrue);
    expect(controller.requiresPassword, isFalse);
    expect(controller.entries.length, 3);

    await controller.changeMasterPassword('upgraded-pass');
    expect(controller.quickUnlockVault, isFalse);
    expect(controller.requiresPassword, isTrue);

    final envelope = VaultCrypto().parseEnvelope(File(vaultPath).readAsStringSync());
    expect(envelope.requiresPassword, isTrue);
    expect(envelope.protectionMode, 'password');

    await controller.lock();
    expect(controller.phase, VaultPhase.locked);
    expect(await controller.unlockWithPassword('upgraded-pass'), isTrue);
    expect(controller.entries.length, 3);
  });

  test('reset vault removes the vault file and returns to creation flow', () async {
    controller = await createController();
    await controller.createVault('master-pass');
    await controller.lock();
    await controller.resetVault();
    expect(controller.phase, VaultPhase.noVault);
    expect(File(controller.vaultPath).existsSync(), isFalse);
  });

  test('quick-unlock image result status is reported when decoder is unavailable', () async {
    controller = await createController();
    await controller.createVault('master-pass');
    final outcome = await controller.importQrImage(
      PickedFileData(name: 'none.png', bytes: Uint8List.fromList([1, 2, 3])),
    );
    expect(outcome, ImportOutcome.notFound);
    expect(controller.statusKey, 'qrNotFound');
  });

  test('theme mode defaults to system and persists across reloads', () async {
    SharedPreferences.setMockInitialValues({});
    controller = await createController();
    expect(controller.settings.themeMode, AppThemeMode.system);

    await controller.updateThemeMode(AppThemeMode.dark);
    final reloaded = await SettingsStore().load();
    expect(reloaded.themeMode, AppThemeMode.dark);
  });

  test('biometric unlock lifecycle: enable, unlock, preserve on import/clear, invalidate on password change and reset', () async {
    controller = await createController(
      availability: BiometricAvailability.available,
    );
    await controller.createVault('master-pass');
    expect(controller.shouldPromptBiometric, isTrue);
    expect(controller.canUseBiometricUnlock, isTrue);

    await controller.markBiometricPromptHandled();
    expect(controller.shouldPromptBiometric, isFalse);

    // Cancelled enrollment keeps biometric disabled.
    bridge.enableResult = false;
    expect(await controller.enableBiometricUnlock(), isFalse);
    expect(controller.hasBiometricEnrollment, isFalse);
    expect(controller.statusKey, 'biometricEnableCancelled');

    // Successful enrollment unlocks the locked vault via biometric.
    bridge.enableResult = true;
    expect(await controller.enableBiometricUnlock(), isTrue);
    expect(controller.hasBiometricEnrollment, isTrue);
    expect(controller.statusKey, 'biometricEnabledStatus');

    await controller.lock();
    expect(controller.biometricUnlockReady, isTrue);
    expect(await controller.unlockWithBiometric(), isTrue);
    expect(controller.phase, VaultPhase.unlocked);

    // Import and clearAllEntries preserve Master Password and biometric enrollment (ADR 0002).
    final importFile = PickedFileData(
      name: 'windows_quick_unlock.2fav',
      bytes: Uint8List.fromList(utf8.encode(fixture('windows_quick_unlock.2fav'))),
    );
    expect(
      await controller.importBackup(importFile),
      VaultImportStatus.imported,
    );
    expect(controller.hasBiometricEnrollment, isTrue);
    expect(await controller.clearAllEntries(), isTrue);
    expect(controller.hasBiometricEnrollment, isTrue);

    // Changing Master Password invalidates biometric enrollment.
    await controller.changeMasterPassword('new-master-pass');
    expect(controller.hasBiometricEnrollment, isFalse);
    expect(bridge.hasStoredSecret, isFalse);
    expect(controller.statusKey, 'biometricDisabledByChange');

    // Re-enable, then simulate Keystore invalidation on unlock.
    expect(await controller.enableBiometricUnlock(), isTrue);
    await controller.lock();
    bridge.unlockStatusOverride = BiometricUnlockStatus.invalidated;
    expect(await controller.unlockWithBiometric(), isFalse);
    expect(controller.hasBiometricEnrollment, isFalse);
    expect(controller.unlockErrorKey, 'biometricInvalidated');

    // Re-enable, then resetVault disables biometric enrollment.
    bridge.unlockStatusOverride = null;
    expect(await controller.unlockWithPassword('new-master-pass'), isTrue);
    expect(await controller.enableBiometricUnlock(), isTrue);
    await controller.resetVault();
    expect(controller.phase, VaultPhase.noVault);
    expect(controller.hasBiometricEnrollment, isFalse);
    expect(bridge.hasStoredSecret, isFalse);
  });

  test('biometric unlock invalidates enrollment when stored secret no longer decrypts vault', () async {
    controller = await createController(
      availability: BiometricAvailability.available,
    );
    await controller.createVault('master-pass');
    expect(await controller.enableBiometricUnlock(), isTrue);
    await controller.lock();

    // Overwrite the vault file with a different password behind Keystore's back.
    final reencrypted = await VaultCrypto().encrypt(VaultPayload(), 'other-pass');
    await File(controller.vaultPath).writeAsString(reencrypted);

    expect(await controller.unlockWithBiometric(), isFalse);
    expect(controller.hasBiometricEnrollment, isFalse);
    expect(bridge.hasStoredSecret, isFalse);
    expect(controller.unlockErrorKey, 'biometricInvalidated');
  });

  test('auto-lock enforces screen off, background grace period, and external flow exemption', () async {
    controller = await createController();
    await controller.createVault('master-pass');

    // Screen off locks immediately.
    bridge.triggerScreenOff();
    expect(controller.phase, VaultPhase.locked);
    expect(controller.statusKey, 'autoLockedScreenOff');

    expect(await controller.unlockWithPassword('master-pass'), isTrue);

    // Background grace period: 5 minutes by default.
    controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    fakeNow = fakeNow.add(const Duration(minutes: 4));
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(controller.phase, VaultPhase.unlocked);

    controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    fakeNow = fakeNow.add(const Duration(minutes: 5));
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(controller.phase, VaultPhase.locked);
    expect(controller.statusKey, 'autoLockedBackground');

    // Immediate background lock (0 minutes), exempted during external file picker flow.
    expect(await controller.unlockWithPassword('master-pass'), isTrue);
    await controller.updateBackgroundLockMinutes(0);

    final pickerCompleter = Completer<PickedFileData?>();
    fileExchange.onPickVaultFile = () => pickerCompleter.future;
    final pickFuture = controller.pickImportFile();
    controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(controller.phase, VaultPhase.unlocked);
    pickerCompleter.complete(null);
    await pickFuture;

    // Once external flow ends, backgrounding locks immediately.
    controller.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(controller.phase, VaultPhase.locked);
    expect(controller.statusKey, 'autoLockedBackground');
  });

  test('pinning and section reordering persist locally without mutating vault format', () async {
    controller = await createController();
    await controller.createVault('master-pass');

    final e1 = TotpEntry(
      id: 'e1',
      issuer: 'One',
      accountName: 'a1',
      secret: 'JBSWY3DPEHPK3PXP',
    );
    final e2 = TotpEntry(
      id: 'e2',
      issuer: 'Two',
      accountName: 'a2',
      secret: 'JBSWY3DPEHPK3PXP',
    );
    final e3 = TotpEntry(
      id: 'e3',
      issuer: 'Three',
      accountName: 'a3',
      secret: 'JBSWY3DPEHPK3PXP',
    );
    final e4 = TotpEntry(
      id: 'e4',
      issuer: 'Four',
      accountName: 'a4',
      secret: 'JBSWY3DPEHPK3PXP',
    );
    for (final entry in [e1, e2, e3, e4]) {
      expect(await controller.addEntry(entry), EntryAddOutcome.added);
    }

    final statusSerialBefore = controller.statusSerial;
    final vaultTextBeforePin = File(controller.vaultPath).readAsStringSync();

    // Pin places the newly pinned entry at index 0 of the pinned section.
    expect(await controller.togglePinEntry('e2'), isTrue);
    expect(await controller.togglePinEntry('e4'), isTrue);
    expect(controller.pinnedEntries.map((e) => e.id).toList(), ['e4', 'e2']);
    expect(controller.unpinnedEntries.map((e) => e.id).toList(), ['e1', 'e3']);
    expect(controller.entries.map((e) => e.id).toList(), ['e4', 'e2', 'e1', 'e3']);
    expect(controller.isEntryPinned('e2'), isTrue);
    expect(controller.isEntryPinned('e1'), isFalse);
    // Pinning is local-only and silent (no snackbar status bump, no vault rewrite).
    expect(controller.statusSerial, statusSerialBefore);
    expect(File(controller.vaultPath).readAsStringSync(), vaultTextBeforePin);

    // Reordering inside the pinned section stays local-only and silent.
    expect(await controller.reorderPinnedEntry(0, 1), isTrue);
    expect(controller.pinnedEntries.map((e) => e.id).toList(), ['e2', 'e4']);
    expect(controller.statusSerial, statusSerialBefore);
    expect(File(controller.vaultPath).readAsStringSync(), vaultTextBeforePin);

    // Reordering inside the unpinned section updates the vault file while
    // keeping pinned entries at their original slots in the .2fav file.
    expect(await controller.reorderUnpinnedEntry(1, 0), isTrue);
    expect(controller.unpinnedEntries.map((e) => e.id).toList(), ['e3', 'e1']);
    expect(controller.statusSerial, statusSerialBefore);

    // Lock and unlock preserves both local pinned order and persisted vault order.
    await controller.lock();
    expect(await controller.unlockWithPassword('master-pass'), isTrue);
    expect(controller.pinnedEntries.map((e) => e.id).toList(), ['e2', 'e4']);
    expect(controller.unpinnedEntries.map((e) => e.id).toList(), ['e3', 'e1']);

    // Unpinning restores the entry to its original slot in the .2fav file.
    expect(await controller.togglePinEntry('e2'), isTrue);
    expect(controller.pinnedEntries.map((e) => e.id).toList(), ['e4']);
    expect(controller.unpinnedEntries.map((e) => e.id).toList(), ['e3', 'e2', 'e1']);

    // Exported backup reflects the .2fav file order, not local pin order.
    expect(await controller.exportBackup('bak-pass', 'order.2fav'), isTrue);
    final exported = await VaultCrypto().decrypt(
      utf8.decode(fileExchange.saved.last.bytes),
      'bak-pass',
    );
    expect(exported.entries.map((e) => e.id).toList(), ['e3', 'e2', 'e1', 'e4']);

    // Deleting a pinned entry removes it from local pinned IDs.
    expect(await controller.deleteEntry('e4'), isTrue);
    expect(controller.pinnedEntries, isEmpty);
    expect((await SettingsStore().load()).pinnedEntryIds, isEmpty);

    // Importing a backup clears all local pinned entries.
    expect(await controller.togglePinEntry('e2'), isTrue);
    expect(controller.pinnedEntries.map((e) => e.id).toList(), ['e2']);
    final importFile = PickedFileData(
      name: 'windows_quick_unlock.2fav',
      bytes: Uint8List.fromList(utf8.encode(fixture('windows_quick_unlock.2fav'))),
    );
    expect(await controller.importBackup(importFile), VaultImportStatus.imported);
    expect(controller.pinnedEntries, isEmpty);
    expect((await SettingsStore().load()).pinnedEntryIds, isEmpty);

    // Clearing or resetting the vault also clears local pinned entries.
    final firstImportedId = controller.entries.first.id;
    expect(await controller.togglePinEntry(firstImportedId), isTrue);
    expect(await controller.clearAllEntries(), isTrue);
    expect((await SettingsStore().load()).pinnedEntryIds, isEmpty);
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/core/vault_crypto.dart';
import 'package:offline_2fa_app/core/vault_store.dart';
import 'package:offline_2fa_app/platform/file_exchange.dart';
import 'package:offline_2fa_app/state/app_controller.dart';
import 'package:offline_2fa_app/state/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeFileExchange implements FileExchange {
  PickedFileData? nextVaultFile;
  PickedFileData? nextImageFile;
  bool saveResult = true;
  final List<({String fileName, Uint8List bytes})> saved = [];

  @override
  Future<PickedFileData?> pickVaultFile() async => nextVaultFile;

  @override
  Future<PickedFileData?> pickImageFile() async => nextImageFile;

  @override
  Future<bool> saveFile({required String fileName, required Uint8List bytes}) async {
    saved.add((fileName: fileName, bytes: bytes));
    return saveResult;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late FakeFileExchange fileExchange;
  late AppController controller;

  Future<AppController> createController() async {
    final result = AppController(
      fileExchange: fileExchange,
      supportDirectoryProvider: () async => tempDir,
    );
    await result.init();
    return result;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('offline_2fa_controller_');
    fileExchange = FakeFileExchange();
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
    expect(await controller.moveEntry(second.id, -1), isTrue);
    expect(controller.entries.first.id, second.id);
    expect(await controller.moveEntry(second.id, -5), isFalse);

    final updated = controller.entries.last.copyWith(accountName: 'alice-renamed');
    expect(await controller.updateEntry(updated), EntryAddOutcome.added);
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

    expect(await controller.exportBackup('backup-pass', 'test-backup.2fav'), isTrue);
    expect(fileExchange.saved.length, 1);
    final saved = fileExchange.saved.single;
    expect(saved.fileName, 'test-backup.2fav');

    final exportedText = utf8.decode(saved.bytes);
    final exportedPayload = await VaultCrypto().decrypt(exportedText, 'backup-pass');
    expect(exportedPayload.entries.single.issuer, 'Exporter');

    final windowsSnapshot = VaultSnapshot(
      fixture('windows_default_password.2fav'),
      VaultCrypto().parseEnvelope(fixture('windows_default_password.2fav')),
    );
    final file = PickedFileData(
      name: 'windows_default_password.2fav',
      bytes: Uint8List.fromList(utf8.encode(windowsSnapshot.encryptedJson)),
    );
    expect(
      await controller.applyImportedSnapshot(file, windowsSnapshot, 'wrong'),
      isFalse,
    );
    expect(controller.entries.length, 1);

    expect(
      await controller.applyImportedSnapshot(file, windowsSnapshot, 'P@ssw0rd!测试'),
      isTrue,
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
}

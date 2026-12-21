import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/core/vault_crypto.dart';
import 'package:offline_2fa_app/core/vault_store.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('offline_2fa_test_');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  VaultStore createStore({String? vaultPath, String? recoveryDirectory}) {
    return VaultStore(
      vaultPath: vaultPath ?? '${tempDir.path}/vault.2fav',
      recoveryDirectory: recoveryDirectory ?? '${tempDir.path}/recovery',
    );
  }

  VaultPayload samplePayload() => VaultPayload(
        entries: [
          TotpEntry(
            issuer: 'GitHub',
            accountName: 'alice',
            secret: 'JBSWY3DPEHPK3PXP',
          ),
          TotpEntry(
            issuer: 'Example',
            accountName: 'bob',
            secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
            digits: 8,
            algorithm: TotpAlgorithm.sha256,
          ),
        ],
      );

  Uint8List fixtureBytes(String name) =>
      Uint8List.fromList(File('test/fixtures/$name').readAsBytesSync());

  List<File> recoveryFiles(String recoveryDir) {
    final dir = Directory(recoveryDir);
    if (!dir.existsSync()) {
      return const <File>[];
    }
    return dir
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.2fav'))
        .toList();
  }

  group('VaultStore lifecycle (openInitial / unlock / save / delete)', () {
    test('saves, opens, unlocks, and deletes a password vault atomically', () async {
      final store = createStore();
      expect(store.exists, isFalse);
      expect(await store.openInitial(), isA<VaultOpenMissing>());
      expect(await store.unlock('master'), isA<VaultUnlockMissing>());

      final saveResult = await store.save(samplePayload(), 'master');
      expect(saveResult, isA<VaultSaved>());
      final saved = saveResult as VaultSaved;
      expect(saved.isQuickUnlock, isFalse);
      expect(saved.envelope.protectionMode, VaultCrypto.passwordProtectionMode);
      expect(store.exists, isTrue);

      final files = tempDir.listSync().map((e) => e.path).toList();
      expect(files.where((p) => p.contains('.tmp-')), isEmpty);

      final openResult = await store.openInitial();
      expect(openResult, isA<VaultOpenLocked>());
      expect(
        (openResult as VaultOpenLocked).envelope.protectionMode,
        VaultCrypto.passwordProtectionMode,
      );

      expect(await store.unlock('wrong'), isA<VaultUnlockWrongPassword>());

      final unlockResult = await store.unlock('master');
      expect(unlockResult, isA<VaultUnlocked>());
      final unlocked = unlockResult as VaultUnlocked;
      expect(unlocked.isQuickUnlock, isFalse);
      expect(unlocked.payload.entries.length, 2);
      expect(unlocked.payload.entries.first.accountName, 'alice');

      expect(await store.delete(), isA<VaultDeleted>());
      expect(store.exists, isFalse);
      expect(await store.delete(), isA<VaultDeleted>());
      expect(await store.unlock('master'), isA<VaultUnlockMissing>());
    });

    test('enforces Master Password and prevents creating or downgrading to quick-unlock', () async {
      final store = createStore();

      // Cannot create a new quick-unlock vault, even with allowExistingQuickUnlock: true.
      expect(await store.save(samplePayload(), ''), isA<VaultSavePasswordRequired>());
      expect(await store.save(samplePayload(), '   '), isA<VaultSavePasswordRequired>());
      expect(
        await store.save(samplePayload(), '', allowExistingQuickUnlock: true),
        isA<VaultSavePasswordRequired>(),
      );
      expect(store.exists, isFalse);

      // Cannot downgrade an existing password-protected vault to quick-unlock.
      expect(await store.save(samplePayload(), 'master'), isA<VaultSaved>());
      expect(
        await store.save(samplePayload(), '', allowExistingQuickUnlock: true),
        isA<VaultSavePasswordRequired>(),
      );
      expect(await store.unlock('master'), isA<VaultUnlocked>());
    });

    test('auto-opens Windows quick-unlock vault, allows write-back before upgrade, and upgrades to password', () async {
      final store = createStore();
      await File(store.vaultPath).writeAsBytes(
        fixtureBytes('windows_quick_unlock.2fav'),
      );

      final openResult = await store.openInitial();
      expect(openResult, isA<VaultOpenQuickUnlocked>());
      final opened = openResult as VaultOpenQuickUnlocked;
      expect(opened.envelope.requiresPassword, isFalse);
      expect(opened.payload.entries.length, 3);

      // Whitespace-only is still rejected even for existing quick-unlock vaults.
      expect(
        await store.save(opened.payload, '   ', allowExistingQuickUnlock: true),
        isA<VaultSavePasswordRequired>(),
      );

      // Write-back in quick-unlock mode is allowed when explicitly opted in.
      final writeBack = await store.save(
        samplePayload(),
        '',
        allowExistingQuickUnlock: true,
      );
      expect(writeBack, isA<VaultSaved>());
      expect((writeBack as VaultSaved).isQuickUnlock, isTrue);

      // Upgrading to Master Password switches protection mode to password.
      final upgraded = await store.save(samplePayload(), 'upgraded-pass');
      expect(upgraded, isA<VaultSaved>());
      expect((upgraded as VaultSaved).isQuickUnlock, isFalse);
      expect(await store.openInitial(), isA<VaultOpenLocked>());
      expect(await store.unlock('upgraded-pass'), isA<VaultUnlocked>());
    });

    test('reports corrupt for oversized, non-UTF8, or malformed vault files', () async {
      final store = createStore();

      await File(store.vaultPath).writeAsString('x' * (16 * 1024 * 1024 + 1));
      expect(await store.openInitial(), isA<VaultOpenCorrupt>());
      expect(await store.unlock('master'), isA<VaultUnlockCorrupt>());

      await File(store.vaultPath).writeAsBytes([0xFF, 0xFE, 0xFD]);
      expect(await store.openInitial(), isA<VaultOpenCorrupt>());

      await File(store.vaultPath).writeAsString('{"not":"a vault"}');
      expect(await store.openInitial(), isA<VaultOpenCorrupt>());
    });
  });

  group('VaultStore Backup export', () {
    test('rejects empty or whitespace Master Password and emits password-protected bytes', () async {
      final store = createStore();
      final payload = samplePayload();

      expect(
        await store.exportBackup(payload, ''),
        isA<BackupExportPasswordRequired>(),
      );
      expect(
        await store.exportBackup(payload, '   '),
        isA<BackupExportPasswordRequired>(),
      );

      final result = await store.exportBackup(payload, 'backup-pass');
      expect(result, isA<BackupExported>());
      final bytes = (result as BackupExported).bytes;

      final exportedText = utf8.decode(bytes);
      final envelope = VaultCrypto().parseEnvelope(exportedText);
      expect(envelope.requiresPassword, isTrue);
      expect(envelope.protectionMode, VaultCrypto.passwordProtectionMode);

      final decrypted = await VaultCrypto().decrypt(exportedText, 'backup-pass');
      expect(decrypted.entries.length, 2);
      expect(decrypted.entries.last.issuer, 'Example');
    });
  });

  group('VaultStore Backup import & Recovery Copy', () {
    test('handles corrupt, password-required, wrong-password, and successful two-phase import', () async {
      final store = createStore();
      await store.save(samplePayload(), 'current-master');
      final originalVaultContent = File(store.vaultPath).readAsStringSync();

      // 1. Corrupt bytes -> no recovery copy, current vault untouched.
      expect(
        await store.importBackup(
          Uint8List.fromList(utf8.encode('not-json')),
          targetSecret: 'current-master',
        ),
        isA<VaultImportCorruptFormat>(),
      );
      expect(recoveryFiles(store.recoveryDirectory), isEmpty);

      // 2. Password-protected source without sourcePassword -> VaultImportPasswordRequired.
      final windowsPasswordBytes = fixtureBytes('windows_default_password.2fav');
      expect(
        await store.importBackup(
          windowsPasswordBytes,
          targetSecret: 'current-master',
        ),
        isA<VaultImportPasswordRequired>(),
      );
      expect(recoveryFiles(store.recoveryDirectory), isEmpty);
      expect(File(store.vaultPath).readAsStringSync(), originalVaultContent);

      // 3. Wrong sourcePassword -> VaultImportWrongPassword, no recovery copy.
      expect(
        await store.importBackup(
          windowsPasswordBytes,
          targetSecret: 'current-master',
          sourcePassword: 'wrong-password',
        ),
        isA<VaultImportWrongPassword>(),
      );
      expect(recoveryFiles(store.recoveryDirectory), isEmpty);
      expect(File(store.vaultPath).readAsStringSync(), originalVaultContent);

      // 4. Correct sourcePassword -> Recovery Copy written first, then vault atomically replaced.
      final imported = await store.importBackup(
        windowsPasswordBytes,
        targetSecret: 'current-master',
        sourcePassword: 'P@ssw0rd!测试',
      );
      expect(imported, isA<VaultImported>());
      final success = imported as VaultImported;
      expect(success.payload.entries.length, 3);
      expect(success.payload.entries.first.issuer, 'Microsoft');
      expect(success.envelope.requiresPassword, isTrue);

      final copies = recoveryFiles(store.recoveryDirectory);
      expect(copies.length, 1);
      expect(success.recoveryCopyPath, copies.single.path);
      expect(
        RegExp(r'pre-import-recovery-\d{8}-\d{6}-\d{3}-[0-9a-f]{8}\.2fav$')
            .hasMatch(success.recoveryCopyPath.replaceAll('\\', '/')),
        isTrue,
      );
      expect(File(success.recoveryCopyPath).readAsStringSync(), originalVaultContent);

      // Current vault is encrypted with current-master, not the backup's password.
      expect(await store.unlock('P@ssw0rd!测试'), isA<VaultUnlockWrongPassword>());
      final unlocked = await store.unlock('current-master') as VaultUnlocked;
      expect(unlocked.payload.entries.length, 3);
    });

    test('imports Windows quick-unlock backup in one call without prompting password', () async {
      final store = createStore();
      await store.save(samplePayload(), 'current-master');

      final result = await store.importBackup(
        fixtureBytes('windows_quick_unlock.2fav'),
        targetSecret: 'current-master',
      );
      expect(result, isA<VaultImported>());
      final success = result as VaultImported;
      expect(success.payload.entries.length, 3);
      expect(success.envelope.requiresPassword, isTrue);
      expect(recoveryFiles(store.recoveryDirectory).length, 1);
    });

    test('rejects empty targetSecret on a password vault without creating a Recovery Copy', () async {
      final store = createStore();
      await store.save(samplePayload(), 'current-master');
      final originalVaultContent = File(store.vaultPath).readAsStringSync();

      expect(
        await store.importBackup(
          fixtureBytes('windows_quick_unlock.2fav'),
          targetSecret: '',
          allowExistingQuickUnlockTarget: true,
        ),
        isA<VaultImportTargetPasswordRequired>(),
      );
      expect(recoveryFiles(store.recoveryDirectory), isEmpty);
      expect(File(store.vaultPath).readAsStringSync(), originalVaultContent);
    });

    test('leaves current vault untouched if Recovery Copy creation fails', () async {
      // Point recoveryDirectory at a regular file so creating the directory fails.
      final blockingFile = File('${tempDir.path}/not-a-dir');
      await blockingFile.writeAsString('blocker');

      final store = createStore(recoveryDirectory: blockingFile.path);
      await store.save(samplePayload(), 'current-master');
      final originalVaultContent = File(store.vaultPath).readAsStringSync();

      expect(
        await store.importBackup(
          fixtureBytes('windows_quick_unlock.2fav'),
          targetSecret: 'current-master',
        ),
        isA<VaultImportRecoveryFailed>(),
      );
      expect(File(store.vaultPath).readAsStringSync(), originalVaultContent);
    });
  });
}

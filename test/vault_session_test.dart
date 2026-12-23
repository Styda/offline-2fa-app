import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/errors.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/core/session_lock.dart';
import 'package:offline_2fa_app/core/vault_crypto.dart';
import 'package:offline_2fa_app/core/vault_session.dart';
import 'package:offline_2fa_app/core/vault_store.dart';

class _FailingSaveVaultStore extends VaultStore {
  _FailingSaveVaultStore({
    required super.vaultPath,
    required super.recoveryDirectory,
  });

  bool failNextSave = false;

  @override
  Future<VaultSaveResult> save(
    VaultPayload payload,
    String secret, {
    bool allowExistingQuickUnlock = false,
  }) {
    if (failNextSave) {
      failNextSave = false;
      return Future<VaultSaveResult>.value(const VaultSaveIoError());
    }
    return super.save(
      payload,
      secret,
      allowExistingQuickUnlock: allowExistingQuickUnlock,
    );
  }
}

void main() {
  late Directory tempDir;
  late DateTime fakeNow;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('offline_2fa_session_');
    fakeNow = DateTime.utc(2026, 6, 1, 12, 0, 0);
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  VaultStore createStore() {
    return VaultStore(
      vaultPath: '${tempDir.path}/vault.2fav',
      recoveryDirectory: '${tempDir.path}/recovery',
    );
  }

  VaultSession createSession() {
    return VaultSession(clock: () => fakeNow);
  }

  Uint8List fixtureBytes(String name) =>
      Uint8List.fromList(File('test/fixtures/$name').readAsBytesSync());

  test('manages full password vault lifecycle, entries, and secret clearing', () async {
    final session = createSession();
    expect(session.phase, VaultPhase.loading);

    expect(await session.open(createStore()), SessionOpenOutcome.missing);
    expect(session.phase, VaultPhase.noVault);
    expect(session.copySecretUtf8(), isNull);

    await expectLater(
      session.createVault('   '),
      throwsA(isA<VaultPasswordRequiredException>()),
    );

    await session.createVault('master-pass');
    expect(session.phase, VaultPhase.unlocked);
    expect(session.isUnlocked, isTrue);
    expect(session.requiresPassword, isTrue);
    expect(session.quickUnlockVault, isFalse);
    expect(utf8.decode(session.copySecretUtf8()!), 'master-pass');

    final e1 = TotpEntry(
      id: 'e1',
      issuer: 'GitHub',
      accountName: 'alice',
      secret: 'JBSWY3DPEHPK3PXP',
    );
    final e2 = TotpEntry(
      id: 'e2',
      issuer: 'Example',
      accountName: 'bob',
      secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
    );
    expect(await session.addEntry(e1), isA<SessionEntrySaved>());
    expect(await session.addEntry(e1), isA<SessionEntryDuplicate>());
    expect(await session.addEntry(e2), isA<SessionEntrySaved>());
    expect(session.rawEntries.map((e) => e.id).toList(), ['e1', 'e2']);

    var optimisticSeen = false;
    final reorderOutcome = await session.reorderSubset(
      ['e2', 'e1'],
      onOptimisticUpdate: () {
        optimisticSeen = true;
        expect(session.rawEntries.map((e) => e.id).toList(), ['e2', 'e1']);
      },
    );
    expect(reorderOutcome, SessionReorderOutcome.reordered);
    expect(optimisticSeen, isTrue);
    expect(session.rawEntries.map((e) => e.id).toList(), ['e2', 'e1']);

    // Locking clears in-memory entries and secret immediately.
    expect(session.lock(), isTrue);
    expect(session.lock(), isFalse);
    expect(session.phase, VaultPhase.locked);
    expect(session.rawEntries, isEmpty);
    expect(session.requiresPassword, isFalse);
    expect(session.copySecretUtf8(), isNull);

    expect(await session.unlock('wrong'), SessionUnlockOutcome.wrongPassword);
    expect(await session.unlock('master-pass'), SessionUnlockOutcome.unlocked);
    expect(session.rawEntries.map((e) => e.id).toList(), ['e2', 'e1']);

    await session.changeMasterPassword('new-pass');
    expect(utf8.decode(session.copySecretUtf8()!), 'new-pass');

    expect(await session.deleteEntry('e2'), isA<SessionEntryDeleted>());
    expect(await session.clearEntries(), SessionClearOutcome.cleared);
    expect(await session.clearEntries(), SessionClearOutcome.empty);

    await session.resetVault();
    expect(session.phase, VaultPhase.noVault);
    expect(File(session.vaultPath).existsSync(), isFalse);
  });

  test('rolls back optimistic reorder when persistence fails', () async {
    final store = _FailingSaveVaultStore(
      vaultPath: '${tempDir.path}/vault.2fav',
      recoveryDirectory: '${tempDir.path}/recovery',
    );
    final session = createSession();
    await session.open(store);
    await session.createVault('master-pass');
    await session.addEntry(
      TotpEntry(
        id: 'e1',
        issuer: 'One',
        accountName: 'a1',
        secret: 'JBSWY3DPEHPK3PXP',
      ),
    );
    await session.addEntry(
      TotpEntry(
        id: 'e2',
        issuer: 'Two',
        accountName: 'a2',
        secret: 'JBSWY3DPEHPK3PXP',
      ),
    );

    store.failNextSave = true;
    expect(
      await session.reorderSubset(['e2', 'e1']),
      SessionReorderOutcome.saveFailed,
    );
    expect(session.rawEntries.map((e) => e.id).toList(), ['e1', 'e2']);
  });

  test('enforces auto-lock invariants, external flow exemption, and backup import/export', () async {
    final session = createSession();
    await session.open(createStore());
    await session.createVault('master-pass');

    final importResult = await session.importBackup(
      fixtureBytes('windows_default_password.2fav'),
      sourcePassword: 'P@ssw0rd!测试',
    );
    expect(importResult, isA<SessionImported>());
    expect(session.rawEntries.length, 3);

    final exportResult = await session.exportBackup('backup-pass');
    expect(exportResult, isA<BackupExported>());
    final decrypted = await VaultCrypto().decrypt(
      utf8.decode((exportResult as BackupExported).bytes),
      'backup-pass',
    );
    expect(decrypted.entries.length, 3);

    // External flow exempts immediate background lock.
    final completer = Completer<void>();
    final flowFuture = session.runExternalFlow(() => completer.future);
    expect(session.onBackgrounded(backgroundLockMinutes: 0), isNull);
    expect(session.isUnlocked, isTrue);
    completer.complete();
    await flowFuture;

    // Once external flow ends, backgrounding locks and clears memory atomically.
    expect(
      session.onBackgrounded(backgroundLockMinutes: 0),
      AutoLockReason.backgroundTimeout,
    );
    expect(session.phase, VaultPhase.locked);
    expect(session.rawEntries, isEmpty);
    expect(session.copySecretUtf8(), isNull);

    // Foreground idle timeout locks and clears memory atomically.
    expect(await session.unlock('master-pass'), SessionUnlockOutcome.unlocked);
    fakeNow = fakeNow.add(const Duration(minutes: 30));
    expect(session.evaluateForegroundIdle(), AutoLockReason.foregroundIdle);
    expect(session.phase, VaultPhase.locked);
    expect(session.rawEntries, isEmpty);

    // Screen-off locks immediately.
    expect(await session.unlock('master-pass'), SessionUnlockOutcome.unlocked);
    expect(session.onScreenOff(), AutoLockReason.screenOff);
    expect(session.phase, VaultPhase.locked);
    expect(session.copySecretUtf8(), isNull);
  });

  test('opens Windows quick-unlock vault, preserves mode on edit, and upgrades cleanly', () async {
    final vaultFile = File('${tempDir.path}/vault.2fav');
    await vaultFile.writeAsBytes(fixtureBytes('windows_quick_unlock.2fav'));

    final session = createSession();
    expect(await session.open(createStore()), SessionOpenOutcome.quickUnlocked);
    expect(session.isUnlocked, isTrue);
    expect(session.quickUnlockVault, isTrue);
    expect(session.requiresPassword, isFalse);
    expect(session.copySecretUtf8(), isNull);

    expect(
      await session.addEntry(
        TotpEntry(
          id: 'added-in-quick',
          issuer: 'Quick',
          accountName: 'user',
          secret: 'JBSWY3DPEHPK3PXP',
        ),
      ),
      isA<SessionEntrySaved>(),
    );
    expect(session.quickUnlockVault, isTrue);

    await session.changeMasterPassword('upgraded-pass');
    expect(session.quickUnlockVault, isFalse);
    expect(session.requiresPassword, isTrue);
    expect(utf8.decode(session.copySecretUtf8()!), 'upgraded-pass');
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/backup_service.dart';
import 'package:offline_2fa_app/core/errors.dart';
import 'package:offline_2fa_app/core/models.dart';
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

  group('VaultStore', () {
    test('saves, reads and deletes a vault atomically', () async {
      final path = '${tempDir.path}/vault.2fav';
      final store = VaultStore(path);
      expect(store.exists, isFalse);

      await store.save(samplePayload(), 'master');
      expect(store.exists, isTrue);

      final snapshot = await store.readSnapshot();
      expect(snapshot.envelope.protectionMode, 'password');

      final loaded = await store.load('master');
      expect(loaded.entries.length, 2);
      expect(loaded.entries.first.accountName, 'alice');

      final files = tempDir.listSync().map((e) => e.path).toList();
      expect(files.where((p) => p.contains('.tmp-')), isEmpty);

      await store.delete();
      expect(store.exists, isFalse);
      expect(() => store.load('master'), throwsA(isA<FileSystemException>()));
    });

    test('rejects oversized vault documents', () async {
      final path = '${tempDir.path}/huge.2fav';
      final file = File(path);
      await file.writeAsString('x' * (16 * 1024 * 1024 + 1));
      await expectLater(
        VaultSnapshot.read(path),
        throwsA(isA<VaultFormatException>()),
      );
    });
  });

  group('BackupService', () {
    test('exports password-protected backups and imports them back', () async {
      final service = BackupService();
      final payload = samplePayload();
      final path = '${tempDir.path}/backup.2fav';

      await expectLater(
        service.exportBackup(payload, '', path),
        throwsA(isA<VaultPasswordRequiredException>()),
      );
      await expectLater(
        service.exportBackup(payload, '   ', path),
        throwsA(isA<VaultPasswordRequiredException>()),
      );

      await service.exportBackup(payload, 'backup-pass', path);
      expect(await service.requiresPassword(path), isTrue);

      final imported = await service.importBackup(path, 'backup-pass');
      expect(imported.entries.length, 2);
      expect(imported.entries.last.issuer, 'Example');

      await expectLater(
        service.importBackup(path, 'wrong'),
        throwsA(isA<VaultUnlockException>()),
      );
    });

    test('reads quick-unlock backup snapshots without a password', () async {
      final vaultPath = '${tempDir.path}/quick.2fav';
      await VaultStore(vaultPath).save(samplePayload(), '');
      final service = BackupService();
      expect(await service.requiresPassword(vaultPath), isFalse);
      final imported = await service.importBackup(vaultPath, '');
      expect(imported.entries.length, 2);
    });

    test('creates recovery copies before destructive operations', () async {
      final vaultPath = '${tempDir.path}/vault.2fav';
      final store = VaultStore(vaultPath);
      await store.save(samplePayload(), 'master');

      final service = BackupService();
      final copyPath = await service.createRecoveryCopy(
        vaultPath,
        '${tempDir.path}/recovery',
        'vault',
      );

      expect(File(copyPath).existsSync(), isTrue);
      expect(copyPath, endsWith('.2fav'));
      expect(
        RegExp(r'vault-\d{8}-\d{6}-\d{3}-[0-9a-f]+\.2fav$').hasMatch(copyPath.replaceAll('\\', '/')),
        isTrue,
      );
      expect(File(copyPath).readAsStringSync(), File(vaultPath).readAsStringSync());
    });
  });
}

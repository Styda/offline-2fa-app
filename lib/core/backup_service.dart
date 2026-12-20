import 'dart:io';
import 'dart:math';

import 'models.dart';
import 'vault_crypto.dart';
import 'vault_protection.dart';
import 'vault_store.dart';

class BackupService {
  BackupService({VaultCrypto? vaultCrypto})
      : _vaultCrypto = vaultCrypto ?? VaultCrypto();

  final VaultCrypto _vaultCrypto;

  Future<void> exportBackup(
    VaultPayload payload,
    String password,
    String destinationPath,
  ) async {
    VaultProtection.ensurePasswordProtected(password);
    if (destinationPath.trim().isEmpty) {
      throw ArgumentError.value(destinationPath, 'destinationPath');
    }
    final encrypted = await _vaultCrypto.encrypt(payload, password);
    await writeTextAtomic(destinationPath, encrypted);
  }

  Future<VaultSnapshot> readSnapshot(String sourcePath) {
    if (sourcePath.trim().isEmpty) {
      throw ArgumentError.value(sourcePath, 'sourcePath');
    }
    return VaultSnapshot.read(sourcePath);
  }

  Future<bool> requiresPassword(String sourcePath) async {
    final snapshot = await readSnapshot(sourcePath);
    return snapshot.envelope.requiresPassword;
  }

  Future<VaultPayload> importBackup(String sourcePath, String password) async {
    final snapshot = await readSnapshot(sourcePath);
    return importSnapshot(snapshot, password);
  }

  Future<VaultPayload> importSnapshot(VaultSnapshot snapshot, String password) {
    return _vaultCrypto.decrypt(snapshot.encryptedJson, password);
  }

  Future<String> createRecoveryCopy(
    String sourceVaultPath,
    String backupDirectory,
    String filePrefix,
  ) async {
    if (sourceVaultPath.trim().isEmpty ||
        backupDirectory.trim().isEmpty ||
        filePrefix.trim().isEmpty) {
      throw ArgumentError('Recovery copy arguments must not be empty');
    }
    final directory = Directory(backupDirectory);
    if (!directory.existsSync()) {
      await directory.create(recursive: true);
    }
    final now = DateTime.now().toUtc();
    final stamp = _formatStamp(now);
    final random = Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    final fileName = '$filePrefix-$stamp-$random.2fav';
    final destinationPath = '$backupDirectory${Platform.pathSeparator}$fileName';
    await copyFileAtomic(sourceVaultPath, destinationPath);
    return destinationPath;
  }

  static String _formatStamp(DateTime utc) {
    String two(int value) => value.toString().padLeft(2, '0');
    String three(int value) => value.toString().padLeft(3, '0');
    return '${utc.year.toString().padLeft(4, '0')}'
        '${two(utc.month)}${two(utc.day)}-'
        '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}-'
        '${three(utc.millisecond)}';
  }
}

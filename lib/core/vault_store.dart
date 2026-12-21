import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'errors.dart';
import 'models.dart';
import 'vault_crypto.dart';

sealed class VaultOpenResult {
  const VaultOpenResult();
}

final class VaultOpenMissing extends VaultOpenResult {
  const VaultOpenMissing();
}

final class VaultOpenLocked extends VaultOpenResult {
  const VaultOpenLocked(this.envelope);

  final VaultEnvelope envelope;
}

final class VaultOpenQuickUnlocked extends VaultOpenResult {
  const VaultOpenQuickUnlocked({
    required this.payload,
    required this.envelope,
  });

  final VaultPayload payload;
  final VaultEnvelope envelope;
}

final class VaultOpenCorrupt extends VaultOpenResult {
  const VaultOpenCorrupt();
}

final class VaultOpenIoError extends VaultOpenResult {
  const VaultOpenIoError();
}

sealed class VaultUnlockResult {
  const VaultUnlockResult();
}

final class VaultUnlocked extends VaultUnlockResult {
  const VaultUnlocked({
    required this.payload,
    required this.envelope,
    required this.isQuickUnlock,
  });

  final VaultPayload payload;
  final VaultEnvelope envelope;
  final bool isQuickUnlock;
}

final class VaultUnlockWrongPassword extends VaultUnlockResult {
  const VaultUnlockWrongPassword();
}

final class VaultUnlockCorrupt extends VaultUnlockResult {
  const VaultUnlockCorrupt();
}

final class VaultUnlockMissing extends VaultUnlockResult {
  const VaultUnlockMissing();
}

final class VaultUnlockIoError extends VaultUnlockResult {
  const VaultUnlockIoError();
}

sealed class VaultSaveResult {
  const VaultSaveResult();
}

final class VaultSaved extends VaultSaveResult {
  const VaultSaved({
    required this.envelope,
    required this.isQuickUnlock,
  });

  final VaultEnvelope envelope;
  final bool isQuickUnlock;
}

final class VaultSavePasswordRequired extends VaultSaveResult {
  const VaultSavePasswordRequired();
}

final class VaultSaveInvalidPayload extends VaultSaveResult {
  const VaultSaveInvalidPayload();
}

final class VaultSaveIoError extends VaultSaveResult {
  const VaultSaveIoError();
}

sealed class VaultDeleteResult {
  const VaultDeleteResult();
}

final class VaultDeleted extends VaultDeleteResult {
  const VaultDeleted();
}

final class VaultDeleteIoError extends VaultDeleteResult {
  const VaultDeleteIoError();
}

sealed class BackupExportResult {
  const BackupExportResult();
}

final class BackupExported extends BackupExportResult {
  const BackupExported(this.bytes);

  final Uint8List bytes;
}

final class BackupExportPasswordRequired extends BackupExportResult {
  const BackupExportPasswordRequired();
}

final class BackupExportInvalidPayload extends BackupExportResult {
  const BackupExportInvalidPayload();
}

sealed class VaultImportResult {
  const VaultImportResult();
}

final class VaultImported extends VaultImportResult {
  const VaultImported({
    required this.payload,
    required this.envelope,
    required this.recoveryCopyPath,
  });

  final VaultPayload payload;
  final VaultEnvelope envelope;
  final String recoveryCopyPath;
}

final class VaultImportPasswordRequired extends VaultImportResult {
  const VaultImportPasswordRequired();
}

final class VaultImportWrongPassword extends VaultImportResult {
  const VaultImportWrongPassword();
}

final class VaultImportCorruptFormat extends VaultImportResult {
  const VaultImportCorruptFormat();
}

final class VaultImportTargetPasswordRequired extends VaultImportResult {
  const VaultImportTargetPasswordRequired();
}

final class VaultImportRecoveryFailed extends VaultImportResult {
  const VaultImportRecoveryFailed();
}

final class VaultImportWriteFailed extends VaultImportResult {
  const VaultImportWriteFailed({required this.recoveryCopyPath});

  final String recoveryCopyPath;
}

class VaultStore {
  VaultStore({
    required this.vaultPath,
    required this.recoveryDirectory,
    VaultCrypto? vaultCrypto,
  }) : _vaultCrypto = vaultCrypto ?? VaultCrypto() {
    if (vaultPath.trim().isEmpty) {
      throw ArgumentError.value(vaultPath, 'vaultPath', 'Must not be empty');
    }
    if (recoveryDirectory.trim().isEmpty) {
      throw ArgumentError.value(
        recoveryDirectory,
        'recoveryDirectory',
        'Must not be empty',
      );
    }
  }

  static const String _importRecoveryPrefix = 'pre-import-recovery';

  final String vaultPath;
  final String recoveryDirectory;
  final VaultCrypto _vaultCrypto;
  Future<void> _gate = Future<void>.value();

  bool get exists => File(vaultPath).existsSync();

  Future<VaultOpenResult> openInitial() {
    return _locked(() async {
      if (!exists) {
        return const VaultOpenMissing();
      }
      final String encrypted;
      final VaultEnvelope envelope;
      try {
        encrypted = await _readTextWithinLimit(
          vaultPath,
          VaultCrypto.maximumEncryptedDocumentBytes,
        );
        envelope = _vaultCrypto.parseEnvelope(encrypted);
      } on VaultFormatException {
        return const VaultOpenCorrupt();
      } on FileSystemException {
        return const VaultOpenIoError();
      } catch (_) {
        return const VaultOpenIoError();
      }

      if (envelope.requiresPassword) {
        return VaultOpenLocked(envelope);
      }

      try {
        final payload = await _vaultCrypto.decrypt(encrypted, '');
        return VaultOpenQuickUnlocked(payload: payload, envelope: envelope);
      } on VaultFormatException {
        return const VaultOpenCorrupt();
      } on VaultUnlockException {
        return const VaultOpenCorrupt();
      } catch (_) {
        return const VaultOpenIoError();
      }
    });
  }

  Future<VaultUnlockResult> unlock(String masterPassword) {
    return _locked(() async {
      if (!exists) {
        return const VaultUnlockMissing();
      }
      final String encrypted;
      final VaultEnvelope envelope;
      try {
        encrypted = await _readTextWithinLimit(
          vaultPath,
          VaultCrypto.maximumEncryptedDocumentBytes,
        );
        envelope = _vaultCrypto.parseEnvelope(encrypted);
      } on VaultFormatException {
        return const VaultUnlockCorrupt();
      } on FileSystemException {
        return const VaultUnlockIoError();
      } catch (_) {
        return const VaultUnlockIoError();
      }

      try {
        final payload = await _vaultCrypto.decrypt(encrypted, masterPassword);
        return VaultUnlocked(
          payload: payload,
          envelope: envelope,
          isQuickUnlock: !envelope.requiresPassword,
        );
      } on VaultUnlockException {
        if (!envelope.requiresPassword) {
          return const VaultUnlockCorrupt();
        }
        return const VaultUnlockWrongPassword();
      } on VaultFormatException {
        return const VaultUnlockCorrupt();
      } catch (_) {
        return const VaultUnlockIoError();
      }
    });
  }

  Future<VaultSaveResult> save(
    VaultPayload payload,
    String secret, {
    bool allowExistingQuickUnlock = false,
  }) {
    return _locked(() async {
      if (!await _canWriteWithSecret(
        secret,
        allowExistingQuickUnlock: allowExistingQuickUnlock,
      )) {
        return const VaultSavePasswordRequired();
      }
      final String encrypted;
      final VaultEnvelope envelope;
      try {
        encrypted = await _vaultCrypto.encrypt(payload, secret);
        envelope = _vaultCrypto.parseEnvelope(encrypted);
      } on VaultFormatException {
        return const VaultSaveInvalidPayload();
      } catch (_) {
        return const VaultSaveIoError();
      }
      try {
        await _writeTextAtomic(vaultPath, encrypted);
        return VaultSaved(
          envelope: envelope,
          isQuickUnlock: !envelope.requiresPassword,
        );
      } catch (_) {
        return const VaultSaveIoError();
      }
    });
  }

  Future<VaultDeleteResult> delete() {
    return _locked(() async {
      try {
        final file = File(vaultPath);
        if (file.existsSync()) {
          await file.delete();
        }
        return const VaultDeleted();
      } catch (_) {
        return const VaultDeleteIoError();
      }
    });
  }

  Future<BackupExportResult> exportBackup(
    VaultPayload payload,
    String masterPassword,
  ) async {
    if (masterPassword.trim().isEmpty) {
      return const BackupExportPasswordRequired();
    }
    try {
      final encrypted = await _vaultCrypto.encrypt(payload, masterPassword);
      return BackupExported(Uint8List.fromList(utf8.encode(encrypted)));
    } on VaultFormatException {
      return const BackupExportInvalidPayload();
    }
  }

  Future<VaultImportResult> importBackup(
    Uint8List sourceBytes, {
    required String targetSecret,
    String? sourcePassword,
    bool allowExistingQuickUnlockTarget = false,
  }) async {
    if (targetSecret.trim().isEmpty &&
        (!allowExistingQuickUnlockTarget || targetSecret.isNotEmpty)) {
      return const VaultImportTargetPasswordRequired();
    }

    if (sourceBytes.length > VaultCrypto.maximumEncryptedDocumentBytes) {
      return const VaultImportCorruptFormat();
    }

    final String encryptedSource;
    final VaultEnvelope sourceEnvelope;
    try {
      encryptedSource = utf8.decode(sourceBytes);
      sourceEnvelope = _vaultCrypto.parseEnvelope(encryptedSource);
    } on FormatException {
      return const VaultImportCorruptFormat();
    } on VaultFormatException {
      return const VaultImportCorruptFormat();
    }

    if (sourceEnvelope.requiresPassword && sourcePassword == null) {
      return const VaultImportPasswordRequired();
    }

    final effectiveSourcePassword =
        sourceEnvelope.requiresPassword ? sourcePassword! : '';
    final VaultPayload imported;
    try {
      imported = await _vaultCrypto.decrypt(
        encryptedSource,
        effectiveSourcePassword,
      );
    } on VaultUnlockException {
      if (!sourceEnvelope.requiresPassword) {
        return const VaultImportCorruptFormat();
      }
      return const VaultImportWrongPassword();
    } on VaultFormatException {
      return const VaultImportCorruptFormat();
    }

    return _locked(() async {
      if (!await _canWriteWithSecret(
        targetSecret,
        allowExistingQuickUnlock: allowExistingQuickUnlockTarget,
      )) {
        return const VaultImportTargetPasswordRequired();
      }

      final String reencrypted;
      final VaultEnvelope targetEnvelope;
      try {
        reencrypted = await _vaultCrypto.encrypt(imported, targetSecret);
        targetEnvelope = _vaultCrypto.parseEnvelope(reencrypted);
      } on VaultFormatException {
        return const VaultImportCorruptFormat();
      }

      final String recoveryCopyPath;
      try {
        recoveryCopyPath = await _createRecoveryCopy(_importRecoveryPrefix);
      } catch (_) {
        return const VaultImportRecoveryFailed();
      }

      try {
        await _writeTextAtomic(vaultPath, reencrypted);
      } catch (_) {
        return VaultImportWriteFailed(recoveryCopyPath: recoveryCopyPath);
      }

      return VaultImported(
        payload: imported,
        envelope: targetEnvelope,
        recoveryCopyPath: recoveryCopyPath,
      );
    });
  }

  Future<bool> _canWriteWithSecret(
    String secret, {
    required bool allowExistingQuickUnlock,
  }) async {
    if (secret.trim().isNotEmpty) {
      return true;
    }
    if (!allowExistingQuickUnlock || secret.isNotEmpty) {
      return false;
    }
    if (!exists) {
      return false;
    }
    try {
      final encrypted = await _readTextWithinLimit(
        vaultPath,
        VaultCrypto.maximumEncryptedDocumentBytes,
      );
      final envelope = _vaultCrypto.parseEnvelope(encrypted);
      return !envelope.requiresPassword;
    } catch (_) {
      return false;
    }
  }

  Future<String> _createRecoveryCopy(String filePrefix) async {
    final directory = Directory(recoveryDirectory);
    if (!directory.existsSync()) {
      await directory.create(recursive: true);
    }
    final now = DateTime.now().toUtc();
    final stamp = _formatStamp(now);
    final random =
        Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    final fileName = '$filePrefix-$stamp-$random.2fav';
    final destinationPath =
        '$recoveryDirectory${Platform.pathSeparator}$fileName';
    await _copyFileAtomic(vaultPath, destinationPath);
    return destinationPath;
  }

  Future<T> _locked<T>(Future<T> Function() action) {
    final completer = _gate;
    final result = completer.then((_) => action());
    _gate = result.then((_) {}, onError: (_) {});
    return result;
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

Future<String> _readTextWithinLimit(String path, int maximumBytes) async {
  final file = File(path);
  if (!file.existsSync()) {
    throw FileSystemException('File not found', path);
  }
  final length = await file.length();
  if (length > maximumBytes) {
    throw VaultFormatException();
  }
  final bytes = await file.readAsBytes();
  if (bytes.length > maximumBytes) {
    throw VaultFormatException();
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw VaultFormatException();
  }
}

Future<void> _writeTextAtomic(String path, String content) async {
  final file = File(path);
  final directory = file.parent;
  if (!directory.existsSync()) {
    await directory.create(recursive: true);
  }
  final suffix = Random.secure().nextInt(1 << 32).toRadixString(16);
  final tempPath = '$path.tmp-$suffix';
  final tempFile = File(tempPath);
  try {
    await tempFile.writeAsString(content, encoding: utf8, flush: true);
    await tempFile.rename(path);
  } catch (_) {
    if (tempFile.existsSync()) {
      try {
        await tempFile.delete();
      } catch (_) {
        // Ignore cleanup failure.
      }
    }
    rethrow;
  }
}

Future<void> _copyFileAtomic(String sourcePath, String destinationPath) async {
  final source = File(sourcePath);
  if (!source.existsSync()) {
    throw FileSystemException('Source file not found', sourcePath);
  }
  final destination = File(destinationPath);
  if (!destination.parent.existsSync()) {
    await destination.parent.create(recursive: true);
  }
  final tempPath =
      '$destinationPath.tmp-${Random.secure().nextInt(1 << 32).toRadixString(16)}';
  final tempFile = File(tempPath);
  try {
    await source.copy(tempPath);
    final sink = await tempFile.open(mode: FileMode.append);
    try {
      await sink.flush();
    } finally {
      await sink.close();
    }
    await tempFile.rename(destinationPath);
  } catch (_) {
    if (tempFile.existsSync()) {
      try {
        await tempFile.delete();
      } catch (_) {
        // Ignore cleanup failure.
      }
    }
    rethrow;
  }
}

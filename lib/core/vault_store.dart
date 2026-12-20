import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'errors.dart';
import 'models.dart';
import 'vault_crypto.dart';

class VaultSnapshot {
  VaultSnapshot(this.encryptedJson, this.envelope);

  final String encryptedJson;
  final VaultEnvelope envelope;

  static Future<VaultSnapshot> read(String path) async {
    final encrypted = await readTextWithinLimit(
      path,
      VaultCrypto.maximumEncryptedDocumentBytes,
    );
    final envelope = VaultCrypto().parseEnvelope(encrypted);
    return VaultSnapshot(encrypted, envelope);
  }
}

class VaultStore {
  VaultStore(this.vaultPath, {VaultCrypto? vaultCrypto})
      : _vaultCrypto = vaultCrypto ?? VaultCrypto();

  final String vaultPath;
  final VaultCrypto _vaultCrypto;
  Future<void> _gate = Future<void>.value();

  bool get exists => File(vaultPath).existsSync();

  Future<void> save(VaultPayload payload, String password) async {
    await _locked(() async {
      final encrypted = await _vaultCrypto.encrypt(payload, password);
      await writeTextAtomic(vaultPath, encrypted);
    });
  }

  Future<VaultPayload> load(String password) async {
    final snapshot = await readSnapshot();
    return loadSnapshot(snapshot, password);
  }

  Future<VaultPayload> loadSnapshot(VaultSnapshot snapshot, String password) {
    return _vaultCrypto.decrypt(snapshot.encryptedJson, password);
  }

  Future<VaultSnapshot> readSnapshot() {
    return _locked(() async {
      if (!exists) {
        throw FileSystemException('Vault file not found', vaultPath);
      }
      return VaultSnapshot.read(vaultPath);
    });
  }

  Future<void> delete() async {
    await _locked(() async {
      final file = File(vaultPath);
      if (file.existsSync()) {
        await file.delete();
      }
    });
  }

  Future<T> _locked<T>(Future<T> Function() action) {
    final completer = _gate;
    final result = completer.then((_) => action());
    _gate = result.then((_) {}, onError: (_) {});
    return result;
  }
}

Future<String> readTextWithinLimit(String path, int maximumBytes) async {
  final file = File(path);
  if (!file.existsSync()) {
    throw FileSystemException('File not found', path);
  }
  final length = await file.length();
  if (length > maximumBytes) {
    throw VaultFormatException();
  }
  try {
    return await file.readAsString(encoding: utf8);
  } on FormatException {
    throw VaultFormatException();
  }
}

Future<void> writeTextAtomic(String path, String content) async {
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

Future<void> copyFileAtomic(String sourcePath, String destinationPath) async {
  final source = File(sourcePath);
  if (!source.existsSync()) {
    throw FileSystemException('Source file not found', sourcePath);
  }
  final destination = File(destinationPath);
  if (!destination.parent.existsSync()) {
    await destination.parent.create(recursive: true);
  }
  final tempPath = '$destinationPath.tmp-${Random.secure().nextInt(1 << 32).toRadixString(16)}';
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

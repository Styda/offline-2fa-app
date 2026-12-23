import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'errors.dart';
import 'models.dart';
import 'session_lock.dart';
import 'vault_store.dart';

enum VaultPhase { loading, noVault, locked, unlocked }

enum SessionOpenOutcome { missing, locked, quickUnlocked, corrupt, ioError }

enum SessionUnlockOutcome {
  unlocked,
  notLocked,
  wrongPassword,
  corrupt,
  missing,
  ioError,
}

sealed class SessionEntryWriteResult {
  const SessionEntryWriteResult();
}

final class SessionEntrySaved extends SessionEntryWriteResult {
  const SessionEntrySaved(this.entry);

  final TotpEntry entry;
}

final class SessionEntryDuplicate extends SessionEntryWriteResult {
  const SessionEntryDuplicate(this.existing);

  final TotpEntry existing;
}

final class SessionEntryInvalid extends SessionEntryWriteResult {
  const SessionEntryInvalid(this.issue);

  final EntryValidationIssue issue;
}

final class SessionEntryNotFound extends SessionEntryWriteResult {
  const SessionEntryNotFound();
}

final class SessionEntrySaveFailed extends SessionEntryWriteResult {
  const SessionEntrySaveFailed();
}

sealed class SessionEntryDeleteResult {
  const SessionEntryDeleteResult();
}

final class SessionEntryDeleted extends SessionEntryDeleteResult {
  const SessionEntryDeleted(this.removed);

  final TotpEntry removed;
}

final class SessionEntryDeleteNotFound extends SessionEntryDeleteResult {
  const SessionEntryDeleteNotFound();
}

final class SessionEntryDeleteSaveFailed extends SessionEntryDeleteResult {
  const SessionEntryDeleteSaveFailed();
}

enum SessionClearOutcome { cleared, empty, saveFailed }

enum SessionReorderOutcome { reordered, noChange, saveFailed }

sealed class SessionImportResult {
  const SessionImportResult();
}

final class SessionImported extends SessionImportResult {
  const SessionImported({required this.recoveryCopyPath});

  final String recoveryCopyPath;
}

final class SessionImportPasswordRequired extends SessionImportResult {
  const SessionImportPasswordRequired();
}

final class SessionImportWrongPassword extends SessionImportResult {
  const SessionImportWrongPassword();
}

final class SessionImportInvalidFormat extends SessionImportResult {
  const SessionImportInvalidFormat();
}

final class SessionImportFailed extends SessionImportResult {
  const SessionImportFailed();
}

/// Pure-Dart vault session state machine that owns the unlocked payload,
/// unlock secret, protection mode guard, atomic persistence, and auto-lock
/// invariants.
class VaultSession {
  VaultSession({
    Duration foregroundIdleTimeout = SessionLock.defaultForegroundIdleTimeout,
    DateTime Function()? clock,
  }) : _sessionLock = SessionLock(
          foregroundIdleTimeout: foregroundIdleTimeout,
          clock: clock,
        );

  final SessionLock _sessionLock;

  VaultStore? _store;
  VaultPhase _phase = VaultPhase.loading;
  VaultPayload _payload = VaultPayload();
  VaultEnvelope? _envelope;
  String _saveSecret = '';
  bool _quickUnlockVault = false;

  VaultPhase get phase => _phase;
  bool get isUnlocked => _phase == VaultPhase.unlocked;
  bool get quickUnlockVault => _quickUnlockVault;
  bool get requiresPassword => _saveSecret.isNotEmpty;
  VaultPayload get payload => _payload;
  List<TotpEntry> get rawEntries => _payload.entries;
  VaultEnvelope? get envelope => _envelope;
  String get vaultPath => _store?.vaultPath ?? '';
  String get recoveryDirectory => _store?.recoveryDirectory ?? '';

  Uint8List? copySecretUtf8() {
    if (_phase != VaultPhase.unlocked || _saveSecret.isEmpty) {
      return null;
    }
    return Uint8List.fromList(utf8.encode(_saveSecret));
  }

  Future<SessionOpenOutcome> open(VaultStore store) async {
    _store = store;
    switch (await store.openInitial()) {
      case VaultOpenMissing():
        _resetLockedState(VaultPhase.noVault);
        return SessionOpenOutcome.missing;
      case VaultOpenLocked(:final envelope):
        _resetLockedState(VaultPhase.locked, envelope: envelope);
        return SessionOpenOutcome.locked;
      case VaultOpenQuickUnlocked(:final payload, :final envelope):
        _applyUnlocked(
          payload,
          secret: '',
          quickUnlock: true,
          envelope: envelope,
        );
        return SessionOpenOutcome.quickUnlocked;
      case VaultOpenCorrupt():
        _resetLockedState(VaultPhase.locked);
        return SessionOpenOutcome.corrupt;
      case VaultOpenIoError():
        _resetLockedState(VaultPhase.locked);
        return SessionOpenOutcome.ioError;
    }
  }

  Future<void> createVault(String password) async {
    if (password.trim().isEmpty) {
      throw VaultPasswordRequiredException();
    }
    final store = _store;
    if (store == null) {
      throw StateError('VaultSession is not initialized');
    }
    final payload = VaultPayload();
    switch (await store.save(payload, password)) {
      case VaultSaved(:final envelope):
        _applyUnlocked(
          payload,
          secret: password,
          quickUnlock: false,
          envelope: envelope,
        );
      case VaultSavePasswordRequired():
        throw VaultPasswordRequiredException();
      case VaultSaveInvalidPayload():
        throw VaultFormatException();
      case VaultSaveIoError():
        throw FileSystemException('Unable to save vault', store.vaultPath);
    }
  }

  Future<SessionUnlockOutcome> unlock(String password) async {
    final store = _store;
    if (store == null || _phase != VaultPhase.locked) {
      return SessionUnlockOutcome.notLocked;
    }
    switch (await store.unlock(password)) {
      case VaultUnlocked(:final payload, :final envelope, :final isQuickUnlock):
        _applyUnlocked(
          payload,
          secret: isQuickUnlock ? '' : password,
          quickUnlock: isQuickUnlock,
          envelope: envelope,
        );
        return SessionUnlockOutcome.unlocked;
      case VaultUnlockWrongPassword():
        return SessionUnlockOutcome.wrongPassword;
      case VaultUnlockCorrupt():
        return SessionUnlockOutcome.corrupt;
      case VaultUnlockMissing():
        _resetLockedState(VaultPhase.noVault);
        return SessionUnlockOutcome.missing;
      case VaultUnlockIoError():
        return SessionUnlockOutcome.ioError;
    }
  }

  bool lock() {
    if (_phase != VaultPhase.unlocked) {
      return false;
    }
    _clearUnlockedMemory();
    _phase = _store?.exists == true ? VaultPhase.locked : VaultPhase.noVault;
    return true;
  }

  Future<void> resetVault() async {
    _clearUnlockedMemory();
    await _store?.delete();
    _quickUnlockVault = false;
    _envelope = null;
    _phase = VaultPhase.noVault;
  }

  Future<void> changeMasterPassword(String newPassword) async {
    if (newPassword.trim().isEmpty) {
      throw VaultPasswordRequiredException();
    }
    final store = _store;
    if (store == null || _phase != VaultPhase.unlocked) {
      throw StateError('Vault is locked');
    }
    switch (await store.save(_payload, newPassword)) {
      case VaultSaved(:final envelope):
        if (_phase == VaultPhase.unlocked) {
          _saveSecret = newPassword;
          _quickUnlockVault = false;
          _envelope = envelope;
          _sessionLock.registerUserActivity();
        }
      case VaultSavePasswordRequired():
        throw VaultPasswordRequiredException();
      case VaultSaveInvalidPayload():
        throw VaultFormatException();
      case VaultSaveIoError():
        throw FileSystemException('Unable to save vault', store.vaultPath);
    }
  }

  Future<SessionEntryWriteResult> addEntry(TotpEntry entry) async {
    if (_phase != VaultPhase.unlocked) {
      return const SessionEntrySaveFailed();
    }
    switch (_payload.addEntry(entry)) {
      case EntryAdded(:final payload, entry: final added):
        final saved = await _commitPayload(payload);
        return saved
            ? SessionEntrySaved(added)
            : const SessionEntrySaveFailed();
      case EntryAddDuplicate(:final existing):
        return SessionEntryDuplicate(existing);
      case EntryAddInvalid(:final issue):
        return SessionEntryInvalid(issue);
    }
  }

  Future<SessionEntryWriteResult> importOtpAuthUri(String uri) async {
    if (_phase != VaultPhase.unlocked) {
      return const SessionEntrySaveFailed();
    }
    switch (_payload.importOtpAuthUri(uri)) {
      case EntryAdded(:final payload, entry: final parsed):
        final saved = await _commitPayload(payload);
        return saved
            ? SessionEntrySaved(parsed)
            : const SessionEntrySaveFailed();
      case EntryAddDuplicate(:final existing):
        return SessionEntryDuplicate(existing);
      case EntryAddInvalid(:final issue):
        return SessionEntryInvalid(issue);
    }
  }

  Future<SessionEntryWriteResult> editEntryLabel(
    String id, {
    required String issuer,
    required String accountName,
  }) async {
    if (_phase != VaultPhase.unlocked) {
      return const SessionEntrySaveFailed();
    }
    switch (_payload.editEntryLabel(
      id,
      issuer: issuer,
      accountName: accountName,
    )) {
      case EntryEdited(:final payload, entry: final updated):
        final saved = await _commitPayload(payload);
        return saved
            ? SessionEntrySaved(updated)
            : const SessionEntrySaveFailed();
      case EntryEditNotFound():
        return const SessionEntryNotFound();
      case EntryEditDuplicate(:final existing):
        return SessionEntryDuplicate(existing);
      case EntryEditInvalid(:final issue):
        return SessionEntryInvalid(issue);
    }
  }

  Future<SessionEntryDeleteResult> deleteEntry(String id) async {
    if (_phase != VaultPhase.unlocked) {
      return const SessionEntryDeleteSaveFailed();
    }
    switch (_payload.deleteEntry(id)) {
      case EntryDeleted(:final payload, :final removed):
        final saved = await _commitPayload(payload);
        return saved
            ? SessionEntryDeleted(removed)
            : const SessionEntryDeleteSaveFailed();
      case EntryDeleteNotFound():
        return const SessionEntryDeleteNotFound();
    }
  }

  Future<SessionClearOutcome> clearEntries() async {
    if (_phase != VaultPhase.unlocked) {
      return SessionClearOutcome.saveFailed;
    }
    final next = _payload.clearEntries();
    if (next == null) {
      return SessionClearOutcome.empty;
    }
    final saved = await _commitPayload(next);
    return saved
        ? SessionClearOutcome.cleared
        : SessionClearOutcome.saveFailed;
  }

  Future<SessionReorderOutcome> reorderSubset(
    List<String> orderedIds, {
    void Function()? onOptimisticUpdate,
  }) async {
    if (_phase != VaultPhase.unlocked) {
      return SessionReorderOutcome.noChange;
    }
    final next = _payload.reorderSubset(orderedIds);
    if (next == null) {
      return SessionReorderOutcome.noChange;
    }
    final saved = await _commitPayload(
      next,
      optimistic: true,
      onOptimisticUpdate: onOptimisticUpdate,
    );
    return saved
        ? SessionReorderOutcome.reordered
        : SessionReorderOutcome.saveFailed;
  }

  Future<SessionImportResult> importBackup(
    Uint8List sourceBytes, {
    String? sourcePassword,
  }) async {
    final store = _store;
    if (store == null || _phase != VaultPhase.unlocked) {
      return const SessionImportFailed();
    }
    switch (await store.importBackup(
      sourceBytes,
      targetSecret: _saveSecret,
      sourcePassword: sourcePassword,
      allowExistingQuickUnlockTarget: _quickUnlockVault,
    )) {
      case VaultImported(
          :final payload,
          :final envelope,
          :final recoveryCopyPath,
        ):
        if (_phase == VaultPhase.unlocked) {
          _payload = payload;
          _envelope = envelope;
          _sessionLock.registerUserActivity();
        }
        return SessionImported(recoveryCopyPath: recoveryCopyPath);
      case VaultImportPasswordRequired():
        return const SessionImportPasswordRequired();
      case VaultImportWrongPassword():
        return const SessionImportWrongPassword();
      case VaultImportCorruptFormat():
        return const SessionImportInvalidFormat();
      case VaultImportTargetPasswordRequired():
      case VaultImportRecoveryFailed():
      case VaultImportWriteFailed():
        return const SessionImportFailed();
    }
  }

  Future<BackupExportResult> exportBackup(String backupPassword) async {
    final store = _store;
    if (store == null || _phase != VaultPhase.unlocked) {
      return const BackupExportInvalidPayload();
    }
    return store.exportBackup(_payload, backupPassword);
  }

  Future<T> runExternalFlow<T>(Future<T> Function() action) async {
    _sessionLock.beginExternalFlow();
    try {
      return await action();
    } finally {
      _sessionLock.endExternalFlow();
    }
  }

  void registerUserActivity() {
    _sessionLock.registerUserActivity();
  }

  AutoLockReason? onBackgrounded({required int backgroundLockMinutes}) {
    return _applyAutoLock(
      _sessionLock.onBackgrounded(
        backgroundLockMinutes: backgroundLockMinutes,
      ),
    );
  }

  AutoLockReason? onResumed({required int backgroundLockMinutes}) {
    return _applyAutoLock(
      _sessionLock.onResumed(
        backgroundLockMinutes: backgroundLockMinutes,
      ),
    );
  }

  AutoLockReason? onScreenOff() {
    return _applyAutoLock(_sessionLock.onScreenOff());
  }

  AutoLockReason? evaluateForegroundIdle() {
    return _applyAutoLock(_sessionLock.evaluateForegroundIdle());
  }

  AutoLockReason? _applyAutoLock(AutoLockReason? reason) {
    if (reason == null) {
      return null;
    }
    lock();
    return reason;
  }

  void _applyUnlocked(
    VaultPayload payload, {
    required String secret,
    required bool quickUnlock,
    VaultEnvelope? envelope,
  }) {
    _payload = payload;
    _saveSecret = secret;
    _quickUnlockVault = quickUnlock;
    _envelope = envelope;
    _phase = VaultPhase.unlocked;
    _sessionLock.markUnlocked();
  }

  void _resetLockedState(VaultPhase targetPhase, {VaultEnvelope? envelope}) {
    _clearUnlockedMemory();
    _quickUnlockVault = false;
    _envelope = envelope;
    _phase = targetPhase;
  }

  void _clearUnlockedMemory() {
    _payload = VaultPayload();
    _saveSecret = '';
    _sessionLock.markLocked();
  }

  Future<bool> _commitPayload(
    VaultPayload next, {
    bool optimistic = false,
    void Function()? onOptimisticUpdate,
  }) async {
    final store = _store;
    if (store == null || _phase != VaultPhase.unlocked) {
      return false;
    }
    final previous = _payload;
    if (optimistic) {
      _payload = next;
      onOptimisticUpdate?.call();
    }
    try {
      switch (await store.save(
        next,
        _saveSecret,
        allowExistingQuickUnlock: _quickUnlockVault,
      )) {
        case VaultSaved(:final envelope):
          if (_phase != VaultPhase.unlocked) {
            return false;
          }
          _payload = next;
          _envelope = envelope;
          _sessionLock.registerUserActivity();
          return true;
        case VaultSavePasswordRequired():
        case VaultSaveInvalidPayload():
        case VaultSaveIoError():
          if (optimistic && _phase == VaultPhase.unlocked) {
            _payload = previous;
          }
          return false;
      }
    } catch (_) {
      if (optimistic && _phase == VaultPhase.unlocked) {
        _payload = previous;
      }
      return false;
    }
  }
}

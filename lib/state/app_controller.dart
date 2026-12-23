import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../core/errors.dart';
import '../core/models.dart';
import '../core/session_lock.dart';
import '../core/vault_crypto.dart';
import '../core/vault_session.dart';
import '../core/vault_store.dart';
import '../l10n/strings.dart';
import '../platform/file_exchange.dart';
import '../platform/platform_bridge.dart';
import '../platform/qr_image_decoder.dart';
import 'app_settings.dart';

export '../core/vault_session.dart' show VaultPhase;

enum EntryAddOutcome { added, duplicate, invalid, failed }

enum ImportOutcome { added, duplicate, notFound, invalid, failed }

enum VaultImportStatus {
  imported,
  passwordRequired,
  wrongPassword,
  invalidFormat,
  failed,
}

class AppController extends ChangeNotifier with WidgetsBindingObserver {
  AppController({
    PlatformBridge? bridge,
    FileExchange? fileExchange,
    QrImageDecoder? qrImageDecoder,
    VaultCrypto? vaultCrypto,
    SettingsStore? settingsStore,
    Future<Directory> Function()? supportDirectoryProvider,
    DateTime Function()? clock,
  })  : _bridge = bridge ?? MethodChannelPlatformBridge(),
        _fileExchange = fileExchange ?? FilePickerExchange(),
        _qrImageDecoder = qrImageDecoder ?? const QrImageDecoder(),
        _vaultCrypto = vaultCrypto ?? VaultCrypto(),
        _settingsStore = settingsStore ?? SettingsStore(),
        _supportDirectoryProvider =
            supportDirectoryProvider ?? getApplicationSupportDirectory,
        _session = VaultSession(
          foregroundIdleTimeout: foregroundIdleTimeout,
          clock: clock,
        ) {
    _bridge.onScreenOff = _handleScreenOff;
  }

  static const Duration foregroundIdleTimeout =
      SessionLock.defaultForegroundIdleTimeout;
  static const Duration clipboardClearDelay = Duration(seconds: 20);

  final PlatformBridge _bridge;
  final FileExchange _fileExchange;
  final QrImageDecoder _qrImageDecoder;
  final VaultCrypto _vaultCrypto;
  final SettingsStore _settingsStore;
  final Future<Directory> Function() _supportDirectoryProvider;
  final VaultSession _session;

  AppSettings _settings = AppSettings();
  int _busyCount = 0;
  String? _unlockErrorKey;
  BiometricAvailability _biometricAvailability =
      BiometricAvailability.notSupported;
  bool _hasBiometricEnrollment = false;

  String? _statusKey;
  List<Object?> _statusArgs = const <Object?>[];
  int _statusSerial = 0;

  Timer? _foregroundTimer;
  Timer? _clipboardTimer;
  bool _initialized = false;
  bool _disposed = false;

  AppSettings get settings => _settings;
  VaultPhase get phase => _session.phase;
  String get vaultPath => _session.vaultPath;
  String get recoveryDirectory => _session.recoveryDirectory;
  List<TotpEntry> get pinnedEntries {
    final rawEntries = _session.rawEntries;
    if (rawEntries.isEmpty || _settings.pinnedEntryIds.isEmpty) {
      return const <TotpEntry>[];
    }
    final byId = <String, TotpEntry>{
      for (final entry in rawEntries) entry.id: entry,
    };
    return List<TotpEntry>.unmodifiable(<TotpEntry>[
      for (final id in _settings.pinnedEntryIds) ?byId[id],
    ]);
  }

  List<TotpEntry> get unpinnedEntries {
    final rawEntries = _session.rawEntries;
    if (rawEntries.isEmpty) {
      return const <TotpEntry>[];
    }
    if (_settings.pinnedEntryIds.isEmpty) {
      return rawEntries;
    }
    final pinnedSet = _settings.pinnedEntryIds.toSet();
    return List<TotpEntry>.unmodifiable(<TotpEntry>[
      for (final entry in rawEntries)
        if (!pinnedSet.contains(entry.id)) entry,
    ]);
  }

  List<TotpEntry> get entries {
    if (_settings.pinnedEntryIds.isEmpty) {
      return _session.rawEntries;
    }
    return List<TotpEntry>.unmodifiable(<TotpEntry>[
      ...pinnedEntries,
      ...unpinnedEntries,
    ]);
  }

  bool isEntryPinned(String id) {
    if (!_settings.pinnedEntryIds.contains(id)) {
      return false;
    }
    return _session.rawEntries.any((entry) => entry.id == id);
  }

  bool get busy => _busyCount > 0;
  String? get unlockErrorKey => _unlockErrorKey;
  bool get quickUnlockVault => _session.quickUnlockVault;
  BiometricAvailability get biometricAvailability => _biometricAvailability;
  bool get hasBiometricEnrollment => _hasBiometricEnrollment;

  bool get initialized => _initialized;
  bool get isUnlocked => _session.isUnlocked;
  bool get requiresPassword => _session.requiresPassword;
  String? get statusKey => _statusKey;
  List<Object?> get statusArgs => _statusArgs;
  int get statusSerial => _statusSerial;
  VaultEnvelope? get envelope => _session.envelope;

  bool get shouldPromptBiometric =>
      _session.isUnlocked &&
      !_session.quickUnlockVault &&
      _biometricAvailability == BiometricAvailability.available &&
      !_hasBiometricEnrollment &&
      !_settings.biometricPrompted;

  bool get canUseBiometricUnlock =>
      _session.isUnlocked &&
      !_session.quickUnlockVault &&
      _biometricAvailability == BiometricAvailability.available &&
      requiresPassword;

  bool get biometricUnlockReady =>
      _session.phase == VaultPhase.locked &&
      _hasBiometricEnrollment &&
      _biometricAvailability == BiometricAvailability.available;

  String get resolvedLanguageCode {
    switch (_settings.language) {
      case AppLanguage.zh:
        return 'zh';
      case AppLanguage.en:
        return 'en';
      case AppLanguage.system:
        final code = PlatformDispatcher.instance.locale.languageCode.toLowerCase();
        return code == 'zh' ? 'zh' : 'en';
    }
  }

  AppText get text => AppText(resolvedLanguageCode);

  Future<void> init() async {
    if (_initialized) {
      return;
    }
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    _settings = await _settingsStore.load();

    final supportDir = await _supportDirectoryProvider();
    final base = supportDir.path;
    final store = VaultStore(
      vaultPath: '$base${Platform.pathSeparator}vault.2fav',
      recoveryDirectory: '$base${Platform.pathSeparator}recovery',
      vaultCrypto: _vaultCrypto,
    );

    await _refreshBiometricState();
    switch (await _session.open(store)) {
      case SessionOpenOutcome.quickUnlocked:
        _onSessionUnlocked(refreshBiometric: false);
      case SessionOpenOutcome.corrupt:
        _unlockErrorKey = 'errorVaultFormat';
      case SessionOpenOutcome.missing:
      case SessionOpenOutcome.locked:
      case SessionOpenOutcome.ioError:
        break;
    }
    _safeNotify();
  }

  Future<void> _refreshBiometricState() async {
    _biometricAvailability = await _bridge.biometricAvailability();
    _hasBiometricEnrollment = await _bridge.biometricHasEnrollment();
  }

  Future<void> createVault(String password) async {
    if (password.trim().isEmpty) {
      throw VaultPasswordRequiredException();
    }
    await _runBusy(() async {
      await _session.createVault(password);
      await _clearPinnedEntries();
      _onSessionUnlocked(refreshBiometric: false);
    });
  }

  Future<bool> unlockWithPassword(String password) async {
    if (_session.phase != VaultPhase.locked) {
      return false;
    }
    _unlockErrorKey = null;
    return _runBusy(() async {
      switch (await _session.unlock(password)) {
        case SessionUnlockOutcome.unlocked:
          _onSessionUnlocked(refreshBiometric: true);
          return true;
        case SessionUnlockOutcome.wrongPassword:
        case SessionUnlockOutcome.ioError:
          _unlockErrorKey = 'errorUnlockFailed';
          return false;
        case SessionUnlockOutcome.corrupt:
          _unlockErrorKey = 'errorVaultFormat';
          return false;
        case SessionUnlockOutcome.missing:
        case SessionUnlockOutcome.notLocked:
          return false;
      }
    });
  }

  void _onSessionUnlocked({required bool refreshBiometric}) {
    _unlockErrorKey = null;
    _startForegroundTimer();
    if (refreshBiometric) {
      unawaited(_refreshBiometricState().then((_) => _safeNotify()));
    }
    _safeNotify();
  }

  Future<void> lock({String? statusKey}) async {
    if (!_session.lock()) {
      return;
    }
    _stopForegroundTimer();
    _setStatus(statusKey ?? 'lockedStatus');
    _safeNotify();
  }

  Future<void> resetVault() async {
    _stopForegroundTimer();
    await _session.resetVault();
    await _clearPinnedEntries();
    await _bridge.biometricDisable();
    _hasBiometricEnrollment = false;
    _unlockErrorKey = null;
    _safeNotify();
  }

  Future<void> changeMasterPassword(String newPassword) async {
    if (newPassword.trim().isEmpty) {
      throw VaultPasswordRequiredException();
    }
    if (!_session.isUnlocked) {
      throw StateError('Vault is locked');
    }
    await _runBusy(() async {
      await _session.changeMasterPassword(newPassword);
      final hadEnrollment = _hasBiometricEnrollment;
      await _bridge.biometricDisable();
      _hasBiometricEnrollment = false;
      _setStatus(
        hadEnrollment ? 'biometricDisabledByChange' : 'masterPasswordUpdated',
      );
    });
  }

  Future<bool> enableBiometricUnlock() async {
    if (!canUseBiometricUnlock) {
      return false;
    }
    final secretBytes = _session.copySecretUtf8();
    if (secretBytes == null) {
      return false;
    }
    final t = text;
    final bool enabled;
    try {
      enabled = await _session.runExternalFlow(
        () => _bridge.biometricEnable(
          secretBytes,
          title: t['biometricPromptTitle'],
          cancel: t['cancel'],
        ),
      );
    } finally {
      secretBytes.fillRange(0, secretBytes.length, 0);
    }
    if (enabled) {
      _hasBiometricEnrollment = true;
      _setStatus('biometricEnabledStatus');
      _safeNotify();
      return true;
    }
    _setStatus('biometricEnableCancelled');
    _safeNotify();
    return false;
  }

  Future<void> disableBiometricUnlock() async {
    await _bridge.biometricDisable();
    _hasBiometricEnrollment = false;
    _setStatus('biometricDisabledStatus');
    _safeNotify();
  }

  Future<bool> unlockWithBiometric() async {
    if (_session.phase != VaultPhase.locked) {
      return false;
    }
    final t = text;
    _unlockErrorKey = null;
    return _runBusy(() async {
      try {
        final result = await _session.runExternalFlow(
          () => _bridge.biometricUnlock(
            title: t['biometricPromptTitle'],
            cancel: t['cancel'],
          ),
        );
        switch (result.status) {
          case BiometricUnlockStatus.success:
            final secret = result.secret!;
            try {
              final password = utf8.decode(secret);
              switch (await _session.unlock(password)) {
                case SessionUnlockOutcome.unlocked:
                  _onSessionUnlocked(refreshBiometric: true);
                  return true;
                case SessionUnlockOutcome.wrongPassword:
                  await _invalidateEnrollment();
                  _unlockErrorKey = 'biometricInvalidated';
                  return false;
                case SessionUnlockOutcome.corrupt:
                  _unlockErrorKey = 'errorVaultFormat';
                  return false;
                case SessionUnlockOutcome.missing:
                  return false;
                case SessionUnlockOutcome.ioError:
                case SessionUnlockOutcome.notLocked:
                  _unlockErrorKey = 'biometricFailed';
                  return false;
              }
            } on FormatException {
              await _invalidateEnrollment();
              _unlockErrorKey = 'biometricInvalidated';
              return false;
            } finally {
              secret.fillRange(0, secret.length, 0);
            }
          case BiometricUnlockStatus.cancelled:
            return false;
          case BiometricUnlockStatus.invalidated:
            await _invalidateEnrollment();
            _unlockErrorKey = 'biometricInvalidated';
            return false;
          case BiometricUnlockStatus.unavailable:
            await _invalidateEnrollment();
            _unlockErrorKey = 'biometricUnavailable';
            return false;
          case BiometricUnlockStatus.failed:
            _unlockErrorKey = 'biometricFailed';
            return false;
        }
      } catch (_) {
        _unlockErrorKey = 'biometricFailed';
        return false;
      }
    });
  }

  Future<void> _invalidateEnrollment() async {
    await _bridge.biometricDisable();
    _hasBiometricEnrollment = false;
  }

  Future<void> markBiometricPromptHandled() async {
    if (_settings.biometricPrompted) {
      return;
    }
    _settings.biometricPrompted = true;
    await _settingsStore.save(_settings);
  }

  Future<void> updateSettings(AppSettings newSettings) async {
    _settings = newSettings;
    await _settingsStore.save(_settings);
    _safeNotify();
  }

  Future<void> updateLanguage(AppLanguage language) async {
    _settings.language = language;
    await _settingsStore.save(_settings);
    _safeNotify();
  }

  Future<void> updateThemeMode(AppThemeMode mode) async {
    _settings.themeMode = mode;
    await _settingsStore.save(_settings);
    _safeNotify();
  }

  Future<void> updateBackgroundLockMinutes(int minutes) async {
    _settings.backgroundLockMinutes = minutes;
    await _settingsStore.save(_settings);
    _safeNotify();
  }

  String _validationStatusKey(EntryValidationIssue issue) {
    return switch (issue) {
      EntryValidationIssue.accountNameRequired => 'accountRequired',
      EntryValidationIssue.secretRequired ||
      EntryValidationIssue.invalidSecret =>
        'secretInvalid',
      EntryValidationIssue.idRequired ||
      EntryValidationIssue.digitsOutOfRange ||
      EntryValidationIssue.periodOutOfRange =>
        'errorInvalidEntry',
      EntryValidationIssue.invalidOtpAuthUri => 'errorInvalidOtpAuth',
    };
  }

  EntryAddOutcome _handleEntryWriteResult(
    SessionEntryWriteResult result, {
    required String savedStatusKey,
    String? invalidStatusKeyOverride,
  }) {
    switch (result) {
      case SessionEntrySaved(:final entry):
        _setStatus(savedStatusKey, [entry.issuer, entry.accountName]);
        return EntryAddOutcome.added;
      case SessionEntryDuplicate():
        _setStatus('duplicateEntry');
        return EntryAddOutcome.duplicate;
      case SessionEntryInvalid(:final issue):
        _setStatus(invalidStatusKeyOverride ?? _validationStatusKey(issue));
        return EntryAddOutcome.invalid;
      case SessionEntryNotFound():
        return EntryAddOutcome.failed;
      case SessionEntrySaveFailed():
        _setStatus('saveFailed');
        return EntryAddOutcome.failed;
    }
  }

  Future<EntryAddOutcome> addEntry(TotpEntry entry) {
    return _runBusy(() async {
      final result = await _session.addEntry(entry);
      return _handleEntryWriteResult(result, savedStatusKey: 'entryAdded');
    });
  }

  Future<EntryAddOutcome> editEntryLabel(
    String id, {
    required String issuer,
    required String accountName,
  }) {
    return _runBusy(() async {
      final result = await _session.editEntryLabel(
        id,
        issuer: issuer,
        accountName: accountName,
      );
      return _handleEntryWriteResult(result, savedStatusKey: 'entryUpdated');
    });
  }

  Future<bool> deleteEntry(String id) {
    return _runBusy(() async {
      switch (await _session.deleteEntry(id)) {
        case SessionEntryDeleted(:final removed):
          await _removePinnedEntry(id);
          _setStatus('entryDeleted', [removed.issuer, removed.accountName]);
          return true;
        case SessionEntryDeleteNotFound():
          return false;
        case SessionEntryDeleteSaveFailed():
          _setStatus('saveFailed');
          return false;
      }
    });
  }

  Future<bool> togglePinEntry(String id) {
    return setEntryPinned(id, pinned: !isEntryPinned(id));
  }

  Future<bool> setEntryPinned(String id, {required bool pinned}) async {
    if (!_session.isUnlocked || busy) {
      return false;
    }
    if (!_session.rawEntries.any((entry) => entry.id == id)) {
      return false;
    }
    final next = _activePinnedIds();
    final alreadyPinned = next.contains(id);
    if (pinned == alreadyPinned) {
      return false;
    }
    if (pinned) {
      next.insert(0, id);
    } else {
      next.remove(id);
    }
    return _savePinnedEntryIds(next);
  }

  Future<bool> reorderPinnedEntry(int oldIndex, int targetIndex) async {
    if (!_session.isUnlocked || busy) {
      return false;
    }
    final next = _activePinnedIds();
    if (oldIndex < 0 ||
        oldIndex >= next.length ||
        targetIndex < 0 ||
        targetIndex >= next.length ||
        oldIndex == targetIndex) {
      return false;
    }
    final moved = next.removeAt(oldIndex);
    next.insert(targetIndex, moved);
    return _savePinnedEntryIds(next);
  }

  Future<bool> reorderUnpinnedEntry(int oldIndex, int targetIndex) async {
    if (!_session.isUnlocked || busy) {
      return false;
    }
    final unpinned = unpinnedEntries;
    if (oldIndex < 0 ||
        oldIndex >= unpinned.length ||
        targetIndex < 0 ||
        targetIndex >= unpinned.length ||
        oldIndex == targetIndex) {
      return false;
    }
    final orderedIds = unpinned.map((entry) => entry.id).toList();
    final movedId = orderedIds.removeAt(oldIndex);
    orderedIds.insert(targetIndex, movedId);

    var startedSave = false;
    try {
      switch (await _session.reorderSubset(
        orderedIds,
        onOptimisticUpdate: () {
          startedSave = true;
          _setBusy(true);
        },
      )) {
        case SessionReorderOutcome.reordered:
          return true;
        case SessionReorderOutcome.noChange:
          return false;
        case SessionReorderOutcome.saveFailed:
          if (_session.isUnlocked) {
            _setStatus('saveFailed');
          }
          return false;
      }
    } finally {
      if (startedSave) {
        _setBusy(false);
      }
    }
  }

  List<String> _activePinnedIds() {
    final validIds = <String>{
      for (final entry in _session.rawEntries) entry.id,
    };
    return <String>[
      for (final id in _settings.pinnedEntryIds)
        if (validIds.contains(id)) id,
    ];
  }

  Future<bool> _savePinnedEntryIds(List<String> next) async {
    final previous = List<String>.of(_settings.pinnedEntryIds);
    _settings.pinnedEntryIds = next;
    _session.registerUserActivity();
    _safeNotify();
    try {
      await _settingsStore.save(_settings);
      return true;
    } catch (_) {
      _settings.pinnedEntryIds = previous;
      _setStatus('saveFailed');
      _safeNotify();
      return false;
    }
  }

  Future<void> _removePinnedEntry(String id) async {
    if (!_settings.pinnedEntryIds.contains(id)) {
      return;
    }
    _settings.pinnedEntryIds =
        _settings.pinnedEntryIds.where((item) => item != id).toList();
    try {
      await _settingsStore.save(_settings);
    } catch (_) {
      // Non-fatal: in-memory state is already updated.
    }
  }

  Future<void> _clearPinnedEntries() async {
    if (_settings.pinnedEntryIds.isEmpty) {
      return;
    }
    _settings.pinnedEntryIds = <String>[];
    try {
      await _settingsStore.save(_settings);
    } catch (_) {
      // Non-fatal: in-memory state is already cleared.
    }
  }

  Future<bool> clearAllEntries() {
    return _runBusy(() async {
      switch (await _session.clearEntries()) {
        case SessionClearOutcome.cleared:
          await _clearPinnedEntries();
          _setStatus('clearVaultDone');
          return true;
        case SessionClearOutcome.empty:
          _setStatus('clearVaultNoEntries');
          return false;
        case SessionClearOutcome.saveFailed:
          _setStatus('saveFailed');
          return false;
      }
    });
  }

  Future<EntryAddOutcome> importOtpAuthUri(
    String uri, {
    String addedStatusKey = 'importedUriEntry',
  }) {
    return _runBusy(() async {
      final result = await _session.importOtpAuthUri(uri);
      return _handleEntryWriteResult(
        result,
        savedStatusKey: addedStatusKey,
        invalidStatusKeyOverride: 'errorInvalidOtpAuth',
      );
    });
  }

  Future<ImportOutcome> importQrImage(PickedFileData file) async {
    String? decoded;
    try {
      decoded = await _session.runExternalFlow(
        () => _qrImageDecoder.decode(file.bytes, existingPath: file.path),
      );
    } catch (_) {
      decoded = null;
    }
    if (decoded == null || decoded.trim().isEmpty) {
      _setStatus('qrNotFound');
      _safeNotify();
      return ImportOutcome.notFound;
    }
    final result = await importOtpAuthUri(
      decoded,
      addedStatusKey: 'importedImageEntry',
    );
    switch (result) {
      case EntryAddOutcome.added:
        return ImportOutcome.added;
      case EntryAddOutcome.duplicate:
        return ImportOutcome.duplicate;
      case EntryAddOutcome.invalid:
        _setStatus('invalidQrContent');
        _safeNotify();
        return ImportOutcome.invalid;
      case EntryAddOutcome.failed:
        return ImportOutcome.failed;
    }
  }

  Future<PickedFileData?> pickImportFile() async {
    try {
      return await _session.runExternalFlow(() => _fileExchange.pickVaultFile());
    } catch (_) {
      _setStatus('pickFileFailed');
      _safeNotify();
      return null;
    }
  }

  Future<PickedFileData?> pickQrImageFile() async {
    try {
      return await _session.runExternalFlow(() => _fileExchange.pickImageFile());
    } catch (_) {
      _setStatus('pickFileFailed');
      _safeNotify();
      return null;
    }
  }

  Future<VaultImportStatus> importBackup(
    PickedFileData file, {
    String? sourcePassword,
  }) async {
    if (!_session.isUnlocked) {
      return VaultImportStatus.failed;
    }
    return _runBusy(() async {
      switch (await _session.importBackup(
        file.bytes,
        sourcePassword: sourcePassword,
      )) {
        case SessionImported(:final recoveryCopyPath):
          await _clearPinnedEntries();
          _setStatus('importVaultDoneWithRecovery', [file.name, recoveryCopyPath]);
          return VaultImportStatus.imported;
        case SessionImportPasswordRequired():
          return VaultImportStatus.passwordRequired;
        case SessionImportWrongPassword():
          _setStatus('errorUnlockFailed');
          return VaultImportStatus.wrongPassword;
        case SessionImportInvalidFormat():
          return VaultImportStatus.invalidFormat;
        case SessionImportFailed():
          _setStatus('importFailed');
          return VaultImportStatus.failed;
      }
    });
  }

  Future<bool> exportBackup(String backupPassword, String fileName) async {
    if (!_session.isUnlocked) {
      return false;
    }
    if (entries.isEmpty) {
      _setStatus('exportVaultNoEntries');
      _safeNotify();
      return false;
    }
    return _runBusy(() async {
      try {
        switch (await _session.exportBackup(backupPassword)) {
          case BackupExported(:final bytes):
            final saved = await _session.runExternalFlow(
              () => _fileExchange.saveFile(
                fileName: fileName,
                bytes: bytes,
              ),
            );
            if (saved) {
              _setStatus('exportVaultDone', [fileName]);
              return true;
            }
            return false;
          case BackupExportPasswordRequired():
            _setStatus('passwordRequired');
            return false;
          case BackupExportInvalidPayload():
            _setStatus('exportFailed');
            return false;
        }
      } catch (_) {
        _setStatus('exportFailed');
        return false;
      }
    });
  }

  Future<void> copySensitiveText(
    String text, {
    required String copiedStatusKey,
  }) async {
    try {
      await _bridge.copySensitive(text);
      _setStatus(copiedStatusKey);
      _safeNotify();
      _clipboardTimer?.cancel();
      final expected = text;
      _clipboardTimer = Timer(clipboardClearDelay, () async {
        try {
          await _bridge.clearClipboardIfMatches(expected);
        } catch (_) {
          // The clipboard is cleared silently; no extra notification is shown.
        }
      });
    } catch (_) {
      _setStatus('clipboardFailed');
      _safeNotify();
    }
  }

  void registerUserActivity() {
    _session.registerUserActivity();
  }

  void _applyAutoLock(AutoLockReason? reason) {
    if (reason == null) {
      return;
    }
    _stopForegroundTimer();
    final key = switch (reason) {
      AutoLockReason.foregroundIdle => 'autoLockedTimeout',
      AutoLockReason.backgroundTimeout => 'autoLockedBackground',
      AutoLockReason.screenOff => 'autoLockedScreenOff',
    };
    _setStatus(key);
    _safeNotify();
  }

  void _startForegroundTimer() {
    _stopForegroundTimer();
    _foregroundTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _applyAutoLock(_session.evaluateForegroundIdle()),
    );
  }

  void _stopForegroundTimer() {
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
  }

  void _handleScreenOff() {
    _applyAutoLock(_session.onScreenOff());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _applyAutoLock(
        _session.onBackgrounded(
          backgroundLockMinutes: _settings.backgroundLockMinutes,
        ),
      );
      return;
    }
    if (state == AppLifecycleState.resumed) {
      _applyAutoLock(
        _session.onResumed(
          backgroundLockMinutes: _settings.backgroundLockMinutes,
        ),
      );
    }
  }

  Future<T> _runBusy<T>(Future<T> Function() action) async {
    _setBusy(true);
    try {
      return await action();
    } finally {
      _setBusy(false);
    }
  }

  void _setBusy(bool value) {
    if (value) {
      _busyCount++;
    } else if (_busyCount > 0) {
      _busyCount--;
    }
    _safeNotify();
  }

  void _setStatus(String key, [List<Object?> args = const <Object?>[]]) {
    _statusKey = key;
    _statusArgs = args;
    _statusSerial++;
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _stopForegroundTimer();
    _clipboardTimer?.cancel();
    _bridge.onScreenOff = null;
    super.dispose();
  }
}

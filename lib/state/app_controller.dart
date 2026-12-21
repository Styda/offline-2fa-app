import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../core/errors.dart';
import '../core/models.dart';
import '../core/session_lock.dart';
import '../core/vault_crypto.dart';
import '../core/vault_store.dart';
import '../l10n/strings.dart';
import '../platform/file_exchange.dart';
import '../platform/platform_bridge.dart';
import '../platform/qr_image_decoder.dart';
import 'app_settings.dart';

enum VaultPhase { loading, noVault, locked, unlocked }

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
        _sessionLock = SessionLock(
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
  final SessionLock _sessionLock;

  AppSettings _settings = AppSettings();
  VaultPhase _phase = VaultPhase.loading;
  String _vaultPath = '';
  String _recoveryDirectory = '';
  VaultPayload _payload = VaultPayload();
  bool _busy = false;
  String? _unlockErrorKey;
  bool _quickUnlockVault = false;
  BiometricAvailability _biometricAvailability =
      BiometricAvailability.notSupported;
  bool _hasBiometricEnrollment = false;

  String? _statusKey;
  List<Object?> _statusArgs = const <Object?>[];
  int _statusSerial = 0;

  String _saveSecret = '';
  VaultStore? _vaultStore;
  VaultEnvelope? _envelope;
  Timer? _foregroundTimer;
  Timer? _clipboardTimer;
  bool _initialized = false;
  bool _disposed = false;

  AppSettings get settings => _settings;
  VaultPhase get phase => _phase;
  String get vaultPath => _vaultPath;
  String get recoveryDirectory => _recoveryDirectory;
  List<TotpEntry> get entries => _payload.entries;
  bool get busy => _busy;
  String? get unlockErrorKey => _unlockErrorKey;
  bool get quickUnlockVault => _quickUnlockVault;
  BiometricAvailability get biometricAvailability => _biometricAvailability;
  bool get hasBiometricEnrollment => _hasBiometricEnrollment;

  bool get initialized => _initialized;
  bool get isUnlocked => _phase == VaultPhase.unlocked;
  bool get requiresPassword => _saveSecret.isNotEmpty;
  String? get statusKey => _statusKey;
  List<Object?> get statusArgs => _statusArgs;
  int get statusSerial => _statusSerial;
  VaultEnvelope? get envelope => _envelope;

  bool get shouldPromptBiometric =>
      _phase == VaultPhase.unlocked &&
      !_quickUnlockVault &&
      _biometricAvailability == BiometricAvailability.available &&
      !_hasBiometricEnrollment &&
      !_settings.biometricPrompted;

  bool get canUseBiometricUnlock =>
      _phase == VaultPhase.unlocked &&
      !_quickUnlockVault &&
      _biometricAvailability == BiometricAvailability.available &&
      requiresPassword;

  bool get biometricUnlockReady =>
      _phase == VaultPhase.locked &&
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
    _vaultPath = '$base${Platform.pathSeparator}vault.2fav';
    _recoveryDirectory = '$base${Platform.pathSeparator}recovery';
    _vaultStore = VaultStore(
      vaultPath: _vaultPath,
      recoveryDirectory: _recoveryDirectory,
      vaultCrypto: _vaultCrypto,
    );

    await _refreshBiometricState();
    await _loadInitialState();
    _safeNotify();
  }

  Future<void> _refreshBiometricState() async {
    _biometricAvailability = await _bridge.biometricAvailability();
    _hasBiometricEnrollment = await _bridge.biometricHasEnrollment();
  }

  Future<void> _loadInitialState() async {
    switch (await _vaultStore!.openInitial()) {
      case VaultOpenMissing():
        _phase = VaultPhase.noVault;
        _payload = VaultPayload();
        _envelope = null;
      case VaultOpenLocked(:final envelope):
        _phase = VaultPhase.locked;
        _payload = VaultPayload();
        _envelope = envelope;
        _saveSecret = '';
      case VaultOpenQuickUnlocked(:final payload, :final envelope):
        _applyUnlocked(
          payload,
          secret: '',
          quickUnlock: true,
          envelope: envelope,
          announceUnlock: false,
        );
      case VaultOpenCorrupt():
        _phase = VaultPhase.locked;
        _payload = VaultPayload();
        _envelope = null;
        _unlockErrorKey = 'errorVaultFormat';
      case VaultOpenIoError():
        _phase = VaultPhase.locked;
        _payload = VaultPayload();
        _envelope = null;
    }
  }

  Future<void> createVault(String password) async {
    if (password.trim().isEmpty) {
      throw VaultPasswordRequiredException();
    }
    _setBusy(true);
    try {
      final store = _vaultStore!;
      final payload = VaultPayload();
      switch (await store.save(payload, password)) {
        case VaultSaved(:final envelope):
          _applyUnlocked(
            payload,
            secret: password,
            quickUnlock: false,
            envelope: envelope,
            announceUnlock: false,
          );
        case VaultSavePasswordRequired():
          throw VaultPasswordRequiredException();
        case VaultSaveInvalidPayload():
          throw VaultFormatException();
        case VaultSaveIoError():
          throw FileSystemException('Unable to save vault', _vaultPath);
      }
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> unlockWithPassword(String password) async {
    final store = _vaultStore;
    if (store == null || _phase != VaultPhase.locked) {
      return false;
    }
    _setBusy(true);
    _unlockErrorKey = null;
    try {
      switch (await store.unlock(password)) {
        case VaultUnlocked(:final payload, :final envelope, :final isQuickUnlock):
          _applyUnlocked(
            payload,
            secret: isQuickUnlock ? '' : password,
            quickUnlock: isQuickUnlock,
            envelope: envelope,
            announceUnlock: true,
          );
          return true;
        case VaultUnlockWrongPassword():
        case VaultUnlockIoError():
          _unlockErrorKey = 'errorUnlockFailed';
          return false;
        case VaultUnlockCorrupt():
          _unlockErrorKey = 'errorVaultFormat';
          return false;
        case VaultUnlockMissing():
          _phase = VaultPhase.noVault;
          _payload = VaultPayload();
          _envelope = null;
          return false;
      }
    } finally {
      _setBusy(false);
    }
  }

  void _applyUnlocked(
    VaultPayload payload, {
    required String secret,
    required bool quickUnlock,
    VaultEnvelope? envelope,
    required bool announceUnlock,
  }) {
    _payload = payload;
    _saveSecret = secret;
    _quickUnlockVault = quickUnlock;
    _envelope = envelope;
    _phase = VaultPhase.unlocked;
    _unlockErrorKey = null;
    _sessionLock.markUnlocked();
    _startForegroundTimer();
    if (announceUnlock) {
      unawaited(_refreshBiometricState().then((_) => _safeNotify()));
    }
    _safeNotify();
  }

  Future<void> lock({String? statusKey}) async {
    if (_phase != VaultPhase.unlocked) {
      return;
    }
    _clearSession();
    _phase = _vaultStore?.exists == true ? VaultPhase.locked : VaultPhase.noVault;
    if (statusKey != null) {
      _setStatus(statusKey);
    } else {
      _setStatus('lockedStatus');
    }
    _safeNotify();
  }

  void _clearSession() {
    _payload = VaultPayload();
    _saveSecret = '';
    _sessionLock.markLocked();
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
  }

  Future<void> resetVault() async {
    _clearSession();
    await _vaultStore?.delete();
    await _bridge.biometricDisable();
    _hasBiometricEnrollment = false;
    _envelope = null;
    _unlockErrorKey = null;
    _phase = VaultPhase.noVault;
    _safeNotify();
  }

  Future<void> changeMasterPassword(String newPassword) async {
    if (newPassword.trim().isEmpty) {
      throw VaultPasswordRequiredException();
    }
    if (_phase != VaultPhase.unlocked) {
      throw StateError('Vault is locked');
    }
    _setBusy(true);
    try {
      final store = _vaultStore!;
      switch (await store.save(_payload, newPassword)) {
        case VaultSaved(:final envelope):
          final hadEnrollment = _hasBiometricEnrollment;
          _saveSecret = newPassword;
          _quickUnlockVault = false;
          _envelope = envelope;
          await _bridge.biometricDisable();
          _hasBiometricEnrollment = false;
          _setStatus(
            hadEnrollment ? 'biometricDisabledByChange' : 'masterPasswordUpdated',
          );
        case VaultSavePasswordRequired():
          throw VaultPasswordRequiredException();
        case VaultSaveInvalidPayload():
          throw VaultFormatException();
        case VaultSaveIoError():
          throw FileSystemException('Unable to save vault', _vaultPath);
      }
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> enableBiometricUnlock() async {
    if (!canUseBiometricUnlock) {
      return false;
    }
    final t = text;
    final enabled = await _runExternalFlow(
      () => _bridge.biometricEnable(
        Uint8List.fromList(utf8.encode(_saveSecret)),
        title: t['biometricPromptTitle'],
        cancel: t['cancel'],
      ),
    );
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
    if (_phase != VaultPhase.locked) {
      return false;
    }
    final t = text;
    _setBusy(true);
    _unlockErrorKey = null;
    try {
      final result = await _runExternalFlow(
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
            switch (await _vaultStore!.unlock(password)) {
              case VaultUnlocked(
                  :final payload,
                  :final envelope,
                  :final isQuickUnlock,
                ):
                _applyUnlocked(
                  payload,
                  secret: isQuickUnlock ? '' : password,
                  quickUnlock: isQuickUnlock,
                  envelope: envelope,
                  announceUnlock: true,
                );
                return true;
              case VaultUnlockWrongPassword():
                await _invalidateEnrollment();
                _unlockErrorKey = 'biometricInvalidated';
                return false;
              case VaultUnlockCorrupt():
                _unlockErrorKey = 'errorVaultFormat';
                return false;
              case VaultUnlockMissing():
                _phase = VaultPhase.noVault;
                _payload = VaultPayload();
                _envelope = null;
                return false;
              case VaultUnlockIoError():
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
    } finally {
      _setBusy(false);
    }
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

  Future<bool> _commitPayload(VaultPayload next) async {
    if (_phase != VaultPhase.unlocked) {
      return false;
    }
    _setBusy(true);
    try {
      switch (await _vaultStore!.save(
        next,
        _saveSecret,
        allowExistingQuickUnlock: _quickUnlockVault,
      )) {
        case VaultSaved(:final envelope):
          _payload = next;
          _envelope = envelope;
          _sessionLock.registerUserActivity();
          return true;
        case VaultSavePasswordRequired():
        case VaultSaveInvalidPayload():
        case VaultSaveIoError():
          _setStatus('saveFailed');
          return false;
      }
    } finally {
      _setBusy(false);
    }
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

  Future<EntryAddOutcome> addEntry(TotpEntry entry) async {
    switch (_payload.addEntry(entry)) {
      case EntryAdded(:final payload, entry: final added):
        final saved = await _commitPayload(payload);
        if (!saved) {
          return EntryAddOutcome.failed;
        }
        _setStatus('entryAdded', [added.issuer, added.accountName]);
        _safeNotify();
        return EntryAddOutcome.added;
      case EntryAddDuplicate():
        _setStatus('duplicateEntry');
        _safeNotify();
        return EntryAddOutcome.duplicate;
      case EntryAddInvalid(:final issue):
        _setStatus(_validationStatusKey(issue));
        _safeNotify();
        return EntryAddOutcome.invalid;
    }
  }

  Future<EntryAddOutcome> editEntryLabel(
    String id, {
    required String issuer,
    required String accountName,
  }) async {
    switch (_payload.editEntryLabel(
      id,
      issuer: issuer,
      accountName: accountName,
    )) {
      case EntryEdited(:final payload, entry: final updated):
        final saved = await _commitPayload(payload);
        if (!saved) {
          return EntryAddOutcome.failed;
        }
        _setStatus('entryUpdated', [updated.issuer, updated.accountName]);
        _safeNotify();
        return EntryAddOutcome.added;
      case EntryEditNotFound():
        return EntryAddOutcome.failed;
      case EntryEditDuplicate():
        _setStatus('duplicateEntry');
        _safeNotify();
        return EntryAddOutcome.duplicate;
      case EntryEditInvalid(:final issue):
        _setStatus(_validationStatusKey(issue));
        _safeNotify();
        return EntryAddOutcome.invalid;
    }
  }

  Future<bool> deleteEntry(String id) async {
    switch (_payload.deleteEntry(id)) {
      case EntryDeleted(:final payload, :final removed):
        final saved = await _commitPayload(payload);
        if (saved) {
          _setStatus('entryDeleted', [removed.issuer, removed.accountName]);
          _safeNotify();
        }
        return saved;
      case EntryDeleteNotFound():
        return false;
    }
  }

  Future<bool> moveEntry(String id, int offset) async {
    final next = _payload.moveEntry(id, offset);
    if (next == null) {
      return false;
    }
    final saved = await _commitPayload(next);
    if (saved) {
      _setStatus('entryMoved');
      _safeNotify();
    }
    return saved;
  }

  Future<bool> clearAllEntries() async {
    final next = _payload.clearEntries();
    if (next == null) {
      _setStatus('clearVaultNoEntries');
      _safeNotify();
      return false;
    }
    final cleared = await _commitPayload(next);
    if (cleared) {
      _setStatus('clearVaultDone');
      _safeNotify();
    }
    return cleared;
  }

  Future<EntryAddOutcome> importOtpAuthUri(
    String uri, {
    String addedStatusKey = 'importedUriEntry',
  }) async {
    switch (_payload.importOtpAuthUri(uri)) {
      case EntryAdded(:final payload, entry: final parsed):
        final saved = await _commitPayload(payload);
        if (!saved) {
          return EntryAddOutcome.failed;
        }
        _setStatus(addedStatusKey, [parsed.issuer, parsed.accountName]);
        _safeNotify();
        return EntryAddOutcome.added;
      case EntryAddDuplicate():
        _setStatus('duplicateEntry');
        _safeNotify();
        return EntryAddOutcome.duplicate;
      case EntryAddInvalid():
        _setStatus('errorInvalidOtpAuth');
        _safeNotify();
        return EntryAddOutcome.invalid;
    }
  }

  Future<ImportOutcome> importQrImage(PickedFileData file) async {
    String? decoded;
    try {
      decoded = await _runExternalFlow(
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
      return await _runExternalFlow(() => _fileExchange.pickVaultFile());
    } catch (_) {
      _setStatus('pickFileFailed');
      _safeNotify();
      return null;
    }
  }

  Future<PickedFileData?> pickQrImageFile() async {
    try {
      return await _runExternalFlow(() => _fileExchange.pickImageFile());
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
    if (_phase != VaultPhase.unlocked) {
      return VaultImportStatus.failed;
    }
    _setBusy(true);
    try {
      switch (await _vaultStore!.importBackup(
        file.bytes,
        targetSecret: _saveSecret,
        sourcePassword: sourcePassword,
        allowExistingQuickUnlockTarget: _quickUnlockVault,
      )) {
        case VaultImported(
            :final payload,
            :final envelope,
            :final recoveryCopyPath,
          ):
          _payload = payload;
          _envelope = envelope;
          _setStatus('importVaultDoneWithRecovery', [file.name, recoveryCopyPath]);
          return VaultImportStatus.imported;
        case VaultImportPasswordRequired():
          return VaultImportStatus.passwordRequired;
        case VaultImportWrongPassword():
          _setStatus('errorUnlockFailed');
          return VaultImportStatus.wrongPassword;
        case VaultImportCorruptFormat():
          return VaultImportStatus.invalidFormat;
        case VaultImportTargetPasswordRequired():
        case VaultImportRecoveryFailed():
        case VaultImportWriteFailed():
          _setStatus('importFailed');
          return VaultImportStatus.failed;
      }
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> exportBackup(String backupPassword, String fileName) async {
    if (_phase != VaultPhase.unlocked) {
      return false;
    }
    if (entries.isEmpty) {
      _setStatus('exportVaultNoEntries');
      _safeNotify();
      return false;
    }
    _setBusy(true);
    try {
      switch (await _vaultStore!.exportBackup(_payload, backupPassword)) {
        case BackupExported(:final bytes):
          final saved = await _runExternalFlow(
            () => _fileExchange.saveFile(
              fileName: fileName,
              bytes: bytes,
            ),
          );
          if (saved) {
            _setStatus('exportVaultDone', [fileName]);
            _safeNotify();
            return true;
          }
          return false;
        case BackupExportPasswordRequired():
          _setStatus('passwordRequired');
          _safeNotify();
          return false;
        case BackupExportInvalidPayload():
          _setStatus('exportFailed');
          _safeNotify();
          return false;
      }
    } catch (_) {
      _setStatus('exportFailed');
      _safeNotify();
      return false;
    } finally {
      _setBusy(false);
    }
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

  Future<T> _runExternalFlow<T>(Future<T> Function() action) async {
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

  void _applyAutoLock(AutoLockReason? reason) {
    if (reason == null) {
      return;
    }
    final key = switch (reason) {
      AutoLockReason.foregroundIdle => 'autoLockedTimeout',
      AutoLockReason.backgroundTimeout => 'autoLockedBackground',
      AutoLockReason.screenOff => 'autoLockedScreenOff',
    };
    unawaited(lock(statusKey: key));
  }

  void _startForegroundTimer() {
    _foregroundTimer?.cancel();
    _foregroundTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _applyAutoLock(_sessionLock.evaluateForegroundIdle()),
    );
  }

  void _handleScreenOff() {
    _applyAutoLock(_sessionLock.onScreenOff());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _applyAutoLock(
        _sessionLock.onBackgrounded(
          backgroundLockMinutes: _settings.backgroundLockMinutes,
        ),
      );
      return;
    }
    if (state == AppLifecycleState.resumed) {
      _applyAutoLock(
        _sessionLock.onResumed(
          backgroundLockMinutes: _settings.backgroundLockMinutes,
        ),
      );
    }
  }

  void _setBusy(bool value) {
    _busy = value;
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
    _foregroundTimer?.cancel();
    _clipboardTimer?.cancel();
    _bridge.onScreenOff = null;
    super.dispose();
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../core/backup_service.dart';
import '../core/entry_rules.dart';
import '../core/errors.dart';
import '../core/models.dart';
import '../core/otpauth.dart';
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

class AppController extends ChangeNotifier with WidgetsBindingObserver {
  AppController({
    PlatformBridge? bridge,
    FileExchange? fileExchange,
    QrImageDecoder? qrImageDecoder,
    VaultCrypto? vaultCrypto,
    SettingsStore? settingsStore,
    Future<Directory> Function()? supportDirectoryProvider,
  })  : _bridge = bridge ?? PlatformBridge(),
        _fileExchange = fileExchange ?? FilePickerExchange(),
        _qrImageDecoder = qrImageDecoder ?? const QrImageDecoder(),
        _vaultCrypto = vaultCrypto ?? VaultCrypto(),
        _settingsStore = settingsStore ?? SettingsStore(),
        _supportDirectoryProvider =
            supportDirectoryProvider ?? getApplicationSupportDirectory,
        _backupService = BackupService(vaultCrypto: vaultCrypto) {
    _bridge.onScreenOff = _handleScreenOff;
  }

  static const Duration foregroundIdleTimeout = Duration(minutes: 30);
  static const Duration clipboardClearDelay = Duration(seconds: 20);

  final PlatformBridge _bridge;
  final FileExchange _fileExchange;
  final QrImageDecoder _qrImageDecoder;
  final VaultCrypto _vaultCrypto;
  final SettingsStore _settingsStore;
  final Future<Directory> Function() _supportDirectoryProvider;
  final BackupService _backupService;

  AppSettings settings = AppSettings();
  VaultPhase phase = VaultPhase.loading;
  String vaultPath = '';
  String recoveryDirectory = '';
  List<TotpEntry> entries = <TotpEntry>[];
  bool busy = false;
  String? unlockErrorKey;
  bool quickUnlockVault = false;
  BiometricAvailability biometricAvailability = BiometricAvailability.notSupported;
  bool hasBiometricEnrollment = false;

  String? _statusKey;
  List<Object?> _statusArgs = const <Object?>[];
  int _statusSerial = 0;

  String _saveSecret = '';
  VaultStore? _vaultStore;
  VaultEnvelope? _envelope;
  DateTime? _lastActivity;
  DateTime? _backgroundSince;
  Timer? _foregroundTimer;
  Timer? _clipboardTimer;
  int _externalFlowDepth = 0;
  bool _initialized = false;
  bool _disposed = false;

  bool get initialized => _initialized;
  bool get isUnlocked => phase == VaultPhase.unlocked;
  bool get requiresPassword => _saveSecret.isNotEmpty;
  String? get statusKey => _statusKey;
  List<Object?> get statusArgs => _statusArgs;
  int get statusSerial => _statusSerial;
  VaultEnvelope? get envelope => _envelope;

  bool get shouldPromptBiometric =>
      phase == VaultPhase.unlocked &&
      !quickUnlockVault &&
      biometricAvailability == BiometricAvailability.available &&
      !hasBiometricEnrollment &&
      !settings.biometricPrompted;

  bool get canUseBiometricUnlock =>
      phase == VaultPhase.unlocked &&
      !quickUnlockVault &&
      biometricAvailability == BiometricAvailability.available &&
      requiresPassword;

  bool get biometricUnlockReady =>
      phase == VaultPhase.locked &&
      hasBiometricEnrollment &&
      biometricAvailability == BiometricAvailability.available;

  String get resolvedLanguageCode {
    switch (settings.language) {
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
    settings = await _settingsStore.load();

    final supportDir = await _supportDirectoryProvider();
    final base = supportDir.path;
    vaultPath = '$base${Platform.pathSeparator}vault.2fav';
    recoveryDirectory = '$base${Platform.pathSeparator}recovery';
    _vaultStore = VaultStore(vaultPath, vaultCrypto: _vaultCrypto);

    await _refreshBiometricState();
    await _loadInitialState();
    _safeNotify();
  }

  Future<void> _refreshBiometricState() async {
    biometricAvailability = await _bridge.biometricAvailability();
    hasBiometricEnrollment = await _bridge.biometricHasEnrollment();
  }

  Future<void> _loadInitialState() async {
    final store = _vaultStore!;
    if (!store.exists) {
      phase = VaultPhase.noVault;
      entries = <TotpEntry>[];
      _envelope = null;
      return;
    }

    try {
      final snapshot = await store.readSnapshot();
      _envelope = snapshot.envelope;
      if (!snapshot.envelope.requiresPassword) {
        final payload = await store.load('');
        _applyUnlocked(
          payload,
          secret: '',
          quickUnlock: true,
          envelope: snapshot.envelope,
          announceUnlock: false,
        );
        return;
      }
      phase = VaultPhase.locked;
      entries = <TotpEntry>[];
      _saveSecret = '';
    } on VaultFormatException {
      phase = VaultPhase.locked;
      entries = <TotpEntry>[];
      _envelope = null;
      unlockErrorKey = 'errorVaultFormat';
    } catch (_) {
      phase = VaultPhase.locked;
      entries = <TotpEntry>[];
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
      await store.save(payload, password);
      final snapshot = await store.readSnapshot();
      _applyUnlocked(
        payload,
        secret: password,
        quickUnlock: false,
        envelope: snapshot.envelope,
        announceUnlock: false,
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> unlockWithPassword(String password) async {
    final store = _vaultStore;
    if (store == null || phase != VaultPhase.locked) {
      return false;
    }
    _setBusy(true);
    unlockErrorKey = null;
    try {
      final payload = await store.load(password);
      final snapshotEnvelope = _envelope ?? await _readEnvelopeSafely();
      _applyUnlocked(
        payload,
        secret: password,
        quickUnlock: !requiresPasswordMode(snapshotEnvelope),
        envelope: snapshotEnvelope,
        announceUnlock: true,
      );
      return true;
    } on VaultUnlockException {
      unlockErrorKey = 'errorUnlockFailed';
      return false;
    } on VaultFormatException {
      unlockErrorKey = 'errorVaultFormat';
      return false;
    } catch (_) {
      unlockErrorKey = 'errorUnlockFailed';
      return false;
    } finally {
      _setBusy(false);
    }
  }

  bool requiresPasswordMode(VaultEnvelope? envelope) {
    return envelope?.requiresPassword ?? true;
  }

  Future<VaultEnvelope?> _readEnvelopeSafely() async {
    try {
      final snapshot = await _vaultStore!.readSnapshot();
      return snapshot.envelope;
    } catch (_) {
      return _envelope;
    }
  }

  void _applyUnlocked(
    VaultPayload payload, {
    required String secret,
    required bool quickUnlock,
    VaultEnvelope? envelope,
    required bool announceUnlock,
  }) {
    entries = payload.entries.map(_cloneEntry).toList();
    _saveSecret = secret;
    quickUnlockVault = quickUnlock;
    _envelope = envelope;
    phase = VaultPhase.unlocked;
    unlockErrorKey = null;
    _lastActivity = DateTime.now();
    _backgroundSince = null;
    _startForegroundTimer();
    if (announceUnlock) {
      unawaited(_refreshBiometricState().then((_) => _safeNotify()));
    }
    _safeNotify();
  }

  TotpEntry _cloneEntry(TotpEntry entry) {
    return TotpEntry(
      id: entry.id,
      issuer: entry.issuer,
      accountName: entry.accountName,
      secret: entry.secret,
      digits: entry.digits,
      period: entry.period,
      algorithm: entry.algorithm,
      createdAtUtc: entry.createdAtUtc,
    );
  }

  Future<void> lock({String? statusKey}) async {
    if (phase != VaultPhase.unlocked) {
      return;
    }
    _clearSession();
    phase = _vaultStore?.exists == true ? VaultPhase.locked : VaultPhase.noVault;
    if (statusKey != null) {
      _setStatus(statusKey);
    } else {
      _setStatus('lockedStatus');
    }
    _safeNotify();
  }

  void _clearSession() {
    entries = <TotpEntry>[];
    _saveSecret = '';
    _lastActivity = null;
    _backgroundSince = null;
    _foregroundTimer?.cancel();
    _foregroundTimer = null;
  }

  Future<void> resetVault() async {
    _clearSession();
    try {
      await _vaultStore?.delete();
    } catch (_) {
      // Ignore missing file.
    }
    await _bridge.biometricDisable();
    hasBiometricEnrollment = false;
    settings.biometricEnabled = false;
    await _settingsStore.save(settings);
    _envelope = null;
    unlockErrorKey = null;
    phase = VaultPhase.noVault;
    _safeNotify();
  }

  Future<void> changeMasterPassword(String newPassword) async {
    if (newPassword.trim().isEmpty) {
      throw VaultPasswordRequiredException();
    }
    if (phase != VaultPhase.unlocked) {
      throw StateError('Vault is locked');
    }
    _setBusy(true);
    try {
      final store = _vaultStore!;
      final payload = VaultPayload(entries: entries.map(_cloneEntry).toList());
      await store.save(payload, newPassword);
      final hadEnrollment = hasBiometricEnrollment;
      _saveSecret = newPassword;
      quickUnlockVault = false;
      _envelope = await _readEnvelopeSafely();
      await _bridge.biometricDisable();
      hasBiometricEnrollment = false;
      settings.biometricEnabled = false;
      await _settingsStore.save(settings);
      _setStatus(hadEnrollment ? 'biometricDisabledByChange' : 'masterPasswordUpdated');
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
      hasBiometricEnrollment = true;
      settings.biometricEnabled = true;
      await _settingsStore.save(settings);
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
    hasBiometricEnrollment = false;
    settings.biometricEnabled = false;
    await _settingsStore.save(settings);
    _setStatus('biometricDisabledStatus');
    _safeNotify();
  }

  Future<bool> unlockWithBiometric() async {
    if (phase != VaultPhase.locked) {
      return false;
    }
    final t = text;
    _setBusy(true);
    unlockErrorKey = null;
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
            final payload = await _vaultStore!.load(password);
            final envelope = _envelope ?? await _readEnvelopeSafely();
            _applyUnlocked(
              payload,
              secret: password,
              quickUnlock: !requiresPasswordMode(envelope),
              envelope: envelope,
              announceUnlock: true,
            );
            return true;
          } on VaultUnlockException {
            await _invalidateEnrollment();
            unlockErrorKey = 'biometricInvalidated';
            return false;
          } on FormatException {
            await _invalidateEnrollment();
            unlockErrorKey = 'biometricInvalidated';
            return false;
          } finally {
            secret.fillRange(0, secret.length, 0);
          }
        case BiometricUnlockStatus.cancelled:
          return false;
        case BiometricUnlockStatus.invalidated:
          await _invalidateEnrollment();
          unlockErrorKey = 'biometricInvalidated';
          return false;
        case BiometricUnlockStatus.unavailable:
          await _invalidateEnrollment();
          unlockErrorKey = 'biometricUnavailable';
          return false;
        case BiometricUnlockStatus.failed:
          unlockErrorKey = 'biometricFailed';
          return false;
      }
    } catch (_) {
      unlockErrorKey = 'biometricFailed';
      return false;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _invalidateEnrollment() async {
    await _bridge.biometricDisable();
    hasBiometricEnrollment = false;
    settings.biometricEnabled = false;
    await _settingsStore.save(settings);
  }

  Future<void> markBiometricPromptHandled() async {
    if (settings.biometricPrompted) {
      return;
    }
    settings.biometricPrompted = true;
    await _settingsStore.save(settings);
  }

  Future<void> updateSettings(AppSettings newSettings) async {
    settings = newSettings;
    await _settingsStore.save(settings);
    _safeNotify();
  }

  Future<void> updateLanguage(AppLanguage language) async {
    settings.language = language;
    await _settingsStore.save(settings);
    _safeNotify();
  }

  Future<void> updateThemeMode(AppThemeMode mode) async {
    settings.themeMode = mode;
    await _settingsStore.save(settings);
    _safeNotify();
  }

  Future<void> updateBackgroundLockMinutes(int minutes) async {
    settings.backgroundLockMinutes = minutes;
    await _settingsStore.save(settings);
    _safeNotify();
  }

  Future<bool> _commitMutation(bool Function(List<TotpEntry> candidate) mutation) async {
    if (phase != VaultPhase.unlocked) {
      return false;
    }
    final candidate = entries.map(_cloneEntry).toList();
    if (!mutation(candidate)) {
      return false;
    }
    _setBusy(true);
    try {
      await _vaultStore!.save(
        VaultPayload(entries: candidate),
        _saveSecret,
      );
      entries = candidate;
      _lastActivity = DateTime.now();
      return true;
    } catch (_) {
      _setStatus('saveFailed');
      return false;
    } finally {
      _setBusy(false);
    }
  }

  Future<EntryAddOutcome> addEntry(TotpEntry entry) async {
    try {
      final normalized = _cloneEntry(entry)
        ..issuer = entry.issuer.trim()
        ..accountName = entry.accountName.trim()
        ..secret = entry.secret.trim();
      EntryRules.validate(normalized);
      if (EntryRules.findDuplicate(entries, normalized) != null) {
        _setStatus('duplicateEntry');
        _safeNotify();
        return EntryAddOutcome.duplicate;
      }
      final saved = await _commitMutation((candidate) {
        candidate.add(normalized);
        return true;
      });
      if (!saved) {
        return EntryAddOutcome.failed;
      }
      _setStatus('entryAdded', [normalized.issuer, normalized.accountName]);
      _safeNotify();
      return EntryAddOutcome.added;
    } on EntryValidationException {
      _setStatus('errorInvalidEntry');
      _safeNotify();
      return EntryAddOutcome.invalid;
    }
  }

  Future<EntryAddOutcome> updateEntry(TotpEntry updated) async {
    try {
      final normalized = _cloneEntry(updated)
        ..issuer = updated.issuer.trim()
        ..accountName = updated.accountName.trim();
      EntryRules.validate(normalized);
      if (EntryRules.findDuplicate(entries, normalized, excludeId: normalized.id) != null) {
        _setStatus('duplicateEntry');
        _safeNotify();
        return EntryAddOutcome.duplicate;
      }
      final saved = await _commitMutation((candidate) {
        final index = candidate.indexWhere((item) => item.id == normalized.id);
        if (index < 0) {
          return false;
        }
        candidate[index] = normalized;
        return true;
      });
      if (!saved) {
        return EntryAddOutcome.failed;
      }
      _setStatus('entryUpdated', [normalized.issuer, normalized.accountName]);
      _safeNotify();
      return EntryAddOutcome.added;
    } on EntryValidationException {
      _setStatus('errorInvalidEntry');
      _safeNotify();
      return EntryAddOutcome.invalid;
    }
  }

  Future<bool> deleteEntry(String id) async {
    final target = entries.where((entry) => entry.id == id).firstOrNull;
    if (target == null) {
      return false;
    }
    final removed = await _commitMutation((candidate) {
      final before = candidate.length;
      candidate.removeWhere((entry) => entry.id == id);
      return candidate.length != before;
    });
    if (removed) {
      _setStatus('entryDeleted', [target.issuer, target.accountName]);
      _safeNotify();
    }
    return removed;
  }

  Future<bool> moveEntry(String id, int offset) async {
    final saved = await _commitMutation((candidate) {
      final index = candidate.indexWhere((entry) => entry.id == id);
      if (index < 0) {
        return false;
      }
      final target = index + offset;
      if (target < 0 || target >= candidate.length) {
        return false;
      }
      final item = candidate.removeAt(index);
      candidate.insert(target, item);
      return true;
    });
    if (saved) {
      _setStatus('entryMoved');
      _safeNotify();
    }
    return saved;
  }

  Future<bool> clearAllEntries() async {
    if (entries.isEmpty) {
      _setStatus('clearVaultNoEntries');
      _safeNotify();
      return false;
    }
    final cleared = await _commitMutation((candidate) {
      if (candidate.isEmpty) {
        return false;
      }
      candidate.clear();
      return true;
    });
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
    try {
      final parsed = OtpAuthParser.parse(uri.trim());
      EntryRules.validate(parsed);
      if (EntryRules.findDuplicate(entries, parsed) != null) {
        _setStatus('duplicateEntry');
        _safeNotify();
        return EntryAddOutcome.duplicate;
      }
      final saved = await _commitMutation((candidate) {
        candidate.add(_cloneEntry(parsed));
        return true;
      });
      if (!saved) {
        return EntryAddOutcome.failed;
      }
      _setStatus(addedStatusKey, [parsed.issuer, parsed.accountName]);
      _safeNotify();
      return EntryAddOutcome.added;
    } on FormatException {
      _setStatus('errorInvalidOtpAuth');
      _safeNotify();
      return EntryAddOutcome.invalid;
    } on EntryValidationException {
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

  VaultSnapshot parseSnapshotFromBytes(PickedFileData file) {
    String encrypted;
    try {
      encrypted = utf8.decode(file.bytes);
    } on FormatException {
      throw VaultFormatException();
    }
    if (utf8.encode(encrypted).length > VaultCrypto.maximumEncryptedDocumentBytes) {
      throw VaultFormatException();
    }
    final envelope = _vaultCrypto.parseEnvelope(encrypted);
    return VaultSnapshot(encrypted, envelope);
  }

  Future<bool> applyImportedSnapshot(
    PickedFileData file,
    VaultSnapshot snapshot,
    String sourcePassword,
  ) async {
    if (phase != VaultPhase.unlocked) {
      return false;
    }
    _setBusy(true);
    try {
      final imported = await _backupService.importSnapshot(snapshot, sourcePassword);
      final recoveryPath = await _backupService.createRecoveryCopy(
        vaultPath,
        recoveryDirectory,
        'pre-import-recovery',
      );
      await _vaultStore!.save(imported, _saveSecret);
      entries = imported.entries.map(_cloneEntry).toList();
      _envelope = await _readEnvelopeSafely();
      _setStatus('importVaultDoneWithRecovery', [file.name, recoveryPath]);
      return true;
    } on VaultUnlockException {
      _setStatus('errorUnlockFailed');
      return false;
    } on VaultFormatException {
      _setStatus('errorVaultFormat');
      return false;
    } catch (_) {
      _setStatus('importFailed');
      return false;
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> exportBackup(String backupPassword, String fileName) async {
    if (phase != VaultPhase.unlocked) {
      return false;
    }
    if (entries.isEmpty) {
      _setStatus('exportVaultNoEntries');
      _safeNotify();
      return false;
    }
    _setBusy(true);
    try {
      final payload = VaultPayload(entries: entries.map(_cloneEntry).toList());
      final encrypted = await _vaultCrypto.encrypt(payload, backupPassword);
      final saved = await _runExternalFlow(
        () => _fileExchange.saveFile(
          fileName: fileName,
          bytes: Uint8List.fromList(utf8.encode(encrypted)),
        ),
      );
      if (saved) {
        _setStatus('exportVaultDone', [fileName]);
        _safeNotify();
        return true;
      }
      return false;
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
    _externalFlowDepth++;
    try {
      return await action();
    } finally {
      _externalFlowDepth--;
    }
  }

  void registerUserActivity() {
    if (phase != VaultPhase.unlocked) {
      return;
    }
    if (_backgroundSince != null) {
      return;
    }
    _lastActivity = DateTime.now();
  }

  void _startForegroundTimer() {
    _foregroundTimer?.cancel();
    _foregroundTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (phase != VaultPhase.unlocked || _backgroundSince != null) {
        return;
      }
      final last = _lastActivity;
      if (last != null &&
          DateTime.now().difference(last) >= foregroundIdleTimeout) {
        unawaited(lock(statusKey: 'autoLockedTimeout'));
      }
    });
  }

  bool _handleScreenOff() {
    if (phase == VaultPhase.unlocked) {
      unawaited(lock(statusKey: 'autoLockedScreenOff'));
    }
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (phase != VaultPhase.unlocked) {
      return;
    }
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (_externalFlowDepth > 0) {
        return;
      }
      if (_backgroundSince != null) {
        return;
      }
      _backgroundSince = DateTime.now();
      if (settings.backgroundLockMinutes <= 0) {
        unawaited(lock(statusKey: 'autoLockedBackground'));
      }
      return;
    }
    if (state == AppLifecycleState.resumed) {
      final since = _backgroundSince;
      if (since == null) {
        return;
      }
      _backgroundSince = null;
      final minutes = settings.backgroundLockMinutes;
      if (minutes > 0 &&
          DateTime.now().difference(since) >= Duration(minutes: minutes)) {
        unawaited(lock(statusKey: 'autoLockedBackground'));
      }
    }
  }

  void _setBusy(bool value) {
    busy = value;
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

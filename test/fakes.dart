import 'dart:typed_data';

import 'package:offline_2fa_app/platform/file_exchange.dart';
import 'package:offline_2fa_app/platform/platform_bridge.dart';

class FakeFileExchange implements FileExchange {
  PickedFileData? nextVaultFile;
  PickedFileData? nextImageFile;
  bool saveResult = true;
  Future<PickedFileData?> Function()? onPickVaultFile;
  final List<({String fileName, Uint8List bytes})> saved = [];

  @override
  Future<PickedFileData?> pickVaultFile() async {
    if (onPickVaultFile != null) {
      return onPickVaultFile!();
    }
    return nextVaultFile;
  }

  @override
  Future<PickedFileData?> pickImageFile() async => nextImageFile;

  @override
  Future<bool> saveFile({required String fileName, required Uint8List bytes}) async {
    saved.add((fileName: fileName, bytes: bytes));
    return saveResult;
  }
}

class InMemoryPlatformBridge implements PlatformBridge {
  InMemoryPlatformBridge({
    this.availability = BiometricAvailability.notSupported,
    this.enableResult = true,
    this.unlockStatusOverride,
    Uint8List? enrolledSecret,
  }) : _enrolledSecret = enrolledSecret == null
            ? null
            : Uint8List.fromList(enrolledSecret);

  BiometricAvailability availability;
  bool enableResult;
  BiometricUnlockStatus? unlockStatusOverride;
  Uint8List? _enrolledSecret;

  int unlockCalls = 0;
  int disableCalls = 0;
  final List<String> copied = <String>[];
  final List<String> cleared = <String>[];

  @override
  void Function()? onScreenOff;

  bool get hasStoredSecret => _enrolledSecret != null;

  void triggerScreenOff() {
    onScreenOff?.call();
  }

  @override
  Future<BiometricAvailability> biometricAvailability() async => availability;

  @override
  Future<bool> biometricHasEnrollment() async => _enrolledSecret != null;

  @override
  Future<bool> biometricEnable(
    Uint8List secret, {
    required String title,
    required String cancel,
  }) async {
    if (!enableResult) {
      return false;
    }
    _enrolledSecret = Uint8List.fromList(secret);
    return true;
  }

  @override
  Future<BiometricUnlockResult> biometricUnlock({
    required String title,
    required String cancel,
  }) async {
    unlockCalls++;
    final override = unlockStatusOverride;
    if (override != null && override != BiometricUnlockStatus.success) {
      if (override == BiometricUnlockStatus.invalidated ||
          override == BiometricUnlockStatus.unavailable) {
        _enrolledSecret = null;
      }
      return BiometricUnlockResult(override);
    }
    final stored = _enrolledSecret;
    if (stored == null) {
      return const BiometricUnlockResult(BiometricUnlockStatus.unavailable);
    }
    return BiometricUnlockResult(
      BiometricUnlockStatus.success,
      Uint8List.fromList(stored),
    );
  }

  @override
  Future<void> biometricDisable() async {
    disableCalls++;
    _enrolledSecret = null;
  }

  @override
  Future<void> copySensitive(String text) async {
    copied.add(text);
  }

  @override
  Future<bool> clearClipboardIfMatches(String text) async {
    cleared.add(text);
    return true;
  }
}

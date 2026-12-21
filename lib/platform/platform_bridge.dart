import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

enum BiometricAvailability { available, notEnrolled, unavailable, notSupported }

enum BiometricUnlockStatus { success, cancelled, failed, unavailable, invalidated }

class BiometricUnlockResult {
  const BiometricUnlockResult(this.status, [this.secret]);

  final BiometricUnlockStatus status;
  final Uint8List? secret;
}

abstract class PlatformBridge {
  void Function()? get onScreenOff;
  set onScreenOff(void Function()? handler);

  Future<BiometricAvailability> biometricAvailability();

  Future<bool> biometricHasEnrollment();

  Future<bool> biometricEnable(
    Uint8List secret, {
    required String title,
    required String cancel,
  });

  Future<BiometricUnlockResult> biometricUnlock({
    required String title,
    required String cancel,
  });

  Future<void> biometricDisable();

  Future<void> copySensitive(String text);

  Future<bool> clearClipboardIfMatches(String text);
}

class MethodChannelPlatformBridge implements PlatformBridge {
  MethodChannelPlatformBridge() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'screenOff') {
        onScreenOff?.call();
      }
      return null;
    });
  }

  static const MethodChannel _channel =
      MethodChannel('io.github.styda.authenticator/platform');

  @override
  void Function()? onScreenOff;

  @override
  Future<BiometricAvailability> biometricAvailability() async {
    try {
      final value = await _channel.invokeMethod<String>('biometricAvailability');
      switch (value) {
        case 'available':
          return BiometricAvailability.available;
        case 'notEnrolled':
          return BiometricAvailability.notEnrolled;
        case 'noHardware':
          return BiometricAvailability.notSupported;
        default:
          return BiometricAvailability.unavailable;
      }
    } on MissingPluginException {
      return BiometricAvailability.notSupported;
    } catch (_) {
      return BiometricAvailability.unavailable;
    }
  }

  @override
  Future<bool> biometricHasEnrollment() async {
    try {
      return await _channel.invokeMethod<bool>('biometricHasEnrollment') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> biometricEnable(
    Uint8List secret, {
    required String title,
    required String cancel,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('biometricEnable', {
            'secret': base64Encode(secret),
            'title': title,
            'cancel': cancel,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<BiometricUnlockResult> biometricUnlock({
    required String title,
    required String cancel,
  }) async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'biometricUnlock',
        {'title': title, 'cancel': cancel},
      );
      final status = map?['status'] as String?;
      switch (status) {
        case 'success':
          final secret = map?['secret'] as String?;
          if (secret == null || secret.isEmpty) {
            return const BiometricUnlockResult(BiometricUnlockStatus.failed);
          }
          return BiometricUnlockResult(
            BiometricUnlockStatus.success,
            Uint8List.fromList(base64Decode(secret)),
          );
        case 'cancelled':
          return const BiometricUnlockResult(BiometricUnlockStatus.cancelled);
        case 'invalidated':
          return const BiometricUnlockResult(BiometricUnlockStatus.invalidated);
        case 'unavailable':
          return const BiometricUnlockResult(BiometricUnlockStatus.unavailable);
        default:
          return const BiometricUnlockResult(BiometricUnlockStatus.failed);
      }
    } on MissingPluginException {
      return const BiometricUnlockResult(BiometricUnlockStatus.unavailable);
    } catch (_) {
      return const BiometricUnlockResult(BiometricUnlockStatus.failed);
    }
  }

  @override
  Future<void> biometricDisable() async {
    try {
      await _channel.invokeMethod<bool>('biometricDisable');
    } catch (_) {
      // Ignore; on non-Android platforms there is nothing to disable.
    }
  }

  @override
  Future<void> copySensitive(String text) async {
    try {
      await _channel.invokeMethod<bool>('copySensitive', {'text': text});
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
    }
  }

  @override
  Future<bool> clearClipboardIfMatches(String text) async {
    try {
      return await _channel.invokeMethod<bool>(
            'clearClipboardIfMatches',
            {'text': text},
          ) ??
          false;
    } catch (_) {
      try {
        final data = await Clipboard.getData(Clipboard.kTextPlain);
        if (data?.text == text) {
          await Clipboard.setData(const ClipboardData(text: ''));
          return true;
        }
      } catch (_) {
        // Ignore fallback failure.
      }
      return false;
    }
  }
}

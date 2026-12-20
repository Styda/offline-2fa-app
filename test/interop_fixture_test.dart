import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/core/vault_crypto.dart';

void main() {
  final crypto = VaultCrypto();

  String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

  group('Android-generated fixtures (verified against Windows Authenticator.Core)', () {
    test('password-protected fixture decrypts', () async {
      final payload =
          await crypto.decrypt(fixture('android_generated_password.2fav'), 'P@ssw0rd!测试');
      expect(payload.entries.length, 2);
      expect(payload.entries.first.id, 'android-vector-1');
      expect(payload.entries.last.algorithm, TotpAlgorithm.sha256);
    });

    test('quick-unlock fixture decrypts', () async {
      final envelope = crypto.parseEnvelope(fixture('android_generated_quick.2fav'));
      expect(envelope.protectionMode, 'quick-unlock-v1');
      final payload = await crypto.decrypt(fixture('android_generated_quick.2fav'), '');
      expect(payload.entries.length, 2);
    });

    test('custom Argon2 parameter fixture decrypts', () async {
      final envelope = crypto.parseEnvelope(fixture('android_generated_custom.2fav'));
      expect(envelope.memorySizeKb, 16384);
      expect(envelope.iterations, 2);
      expect(envelope.parallelism, 2);
      final payload =
          await crypto.decrypt(fixture('android_generated_custom.2fav'), 'custom-pass');
      expect(payload.entries.length, 2);
    });
  });
}

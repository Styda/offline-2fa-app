import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/argon2_native.dart';
import 'package:offline_2fa_app/core/errors.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/core/vault_crypto.dart';

String _fixture(String name) =>
    File('test/fixtures/$name').readAsStringSync();

void main() {
  final crypto = VaultCrypto();
  const windowsPassword = 'P@ssw0rd!测试';

  group('VaultCrypto cross-platform compatibility', () {
    test('decrypts the Windows password-protected fixture', () async {
      final payload = await crypto.decrypt(
        _fixture('windows_default_password.2fav'),
        windowsPassword,
      );

      expect(payload.version, 1);
      expect(payload.entries.length, 3);

      final first = payload.entries[0];
      expect(first.id, 'win-vector-1');
      expect(first.issuer, 'Microsoft');
      expect(first.accountName, 'alice@example.com');
      expect(first.secret, 'JBSWY3DPEHPK3PXP');
      expect(first.digits, 6);
      expect(first.period, 30);
      expect(first.algorithm, TotpAlgorithm.sha1);
      expect(first.createdAtUtc.toIso8601String(), '2025-01-02T03:04:05.000Z');

      final second = payload.entries[1];
      expect(second.id, 'win-vector-2');
      expect(second.issuer, 'GitHub');
      expect(second.accountName, 'bob');
      expect(second.secret, 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
      expect(second.digits, 8);
      expect(second.period, 30);
      expect(second.algorithm, TotpAlgorithm.sha256);

      final third = payload.entries[2];
      expect(third.id, 'win-vector-3');
      expect(third.issuer, '');
      expect(third.accountName, 'plain@example.org');
      expect(third.secret, 'MFRGGZDFMZTWQ2LK');
      expect(third.digits, 6);
      expect(third.period, 60);
      expect(third.algorithm, TotpAlgorithm.sha512);
    });

    test('parses the Windows fixture envelope with default Argon2 parameters', () {
      final envelope = crypto.parseEnvelope(_fixture('windows_default_password.2fav'));
      expect(envelope.version, 1);
      expect(envelope.requiresPassword, isTrue);
      expect(envelope.protectionMode, 'password');
      expect(envelope.memorySizeKb, 65536);
      expect(envelope.iterations, 3);
      expect(envelope.parallelism, 4);
    });

    test('decrypts the Windows quick-unlock fixture without a password', () async {
      final envelope = crypto.parseEnvelope(_fixture('windows_quick_unlock.2fav'));
      expect(envelope.requiresPassword, isFalse);
      expect(envelope.protectionMode, 'quick-unlock-v1');

      final payload = await crypto.decrypt(_fixture('windows_quick_unlock.2fav'), '');
      expect(payload.entries.length, 3);
      expect(payload.entries[0].issuer, 'Microsoft');
    });

    test('decrypts the Windows empty vault fixture', () async {
      final payload = await crypto.decrypt(
        _fixture('windows_empty_vault.2fav'),
        windowsPassword,
      );
      expect(payload.entries, isEmpty);
    });

    test('rejects the wrong master password', () async {
      await expectLater(
        crypto.decrypt(_fixture('windows_default_password.2fav'), 'wrong-password'),
        throwsA(isA<VaultUnlockException>()),
      );
    });

    test('rejects an empty password for a password-protected vault', () async {
      await expectLater(
        crypto.decrypt(_fixture('windows_default_password.2fav'), ''),
        throwsA(isA<VaultUnlockException>()),
      );
    });
  });

  group('VaultCrypto round trips', () {
    test('encrypts and decrypts password-protected payloads', () async {
      final payload = VaultPayload(
        entries: [
          TotpEntry(
            issuer: 'Example',
            accountName: 'user@example.com',
            secret: 'JBSWY3DPEHPK3PXP',
            digits: 8,
            period: 60,
            algorithm: TotpAlgorithm.sha512,
            createdAtUtc: DateTime.utc(2026, 1, 2, 3, 4, 5),
          ),
        ],
      );

      final encrypted = await crypto.encrypt(payload, 'correct horse battery staple');
      final envelope = crypto.parseEnvelope(encrypted);
      expect(envelope.requiresPassword, isTrue);
      expect(envelope.protectionMode, 'password');
      expect(envelope.memorySizeKb, 65536);
      expect(envelope.iterations, 3);
      expect(envelope.parallelism, 4);

      final decrypted = await crypto.decrypt(encrypted, 'correct horse battery staple');
      expect(decrypted.entries.length, 1);
      final entry = decrypted.entries.single;
      expect(entry.issuer, 'Example');
      expect(entry.accountName, 'user@example.com');
      expect(entry.secret, 'JBSWY3DPEHPK3PXP');
      expect(entry.digits, 8);
      expect(entry.period, 60);
      expect(entry.algorithm, TotpAlgorithm.sha512);
      expect(entry.createdAtUtc, DateTime.utc(2026, 1, 2, 3, 4, 5));
    });

    test('creates and opens Windows-compatible quick-unlock vaults', () async {
      final payload = VaultPayload(
        entries: [
          TotpEntry(issuer: 'Quick', accountName: 'demo', secret: 'JBSWY3DPEHPK3PXP'),
        ],
      );
      final encrypted = await crypto.encrypt(payload, '');
      final envelope = crypto.parseEnvelope(encrypted);
      expect(envelope.requiresPassword, isFalse);
      expect(envelope.protectionMode, 'quick-unlock-v1');

      final decrypted = await crypto.decrypt(encrypted, '');
      expect(decrypted.entries.single.issuer, 'Quick');
    });

    test('accepts non-default Argon2 parameters inside the allowed ranges', () async {
      final payload = VaultPayload(
        entries: [
          TotpEntry(issuer: 'Custom', accountName: 'params', secret: 'MFRGGZDFMZTWQ2LK'),
        ],
      );
      for (final params in [
        (memory: 8192, iterations: 1, parallelism: 1),
        (memory: 16384, iterations: 2, parallelism: 2),
      ]) {
        final encrypted = await _encryptWithParams(
          payload,
          'custom-password',
          memorySizeKb: params.memory,
          iterations: params.iterations,
          parallelism: params.parallelism,
        );
        final decrypted = await crypto.decrypt(encrypted, 'custom-password');
        expect(decrypted.entries.single.issuer, 'Custom');
      }
    });
  });

  group('VaultCrypto validation', () {
    Map<String, dynamic> originalEnvelope() =>
        jsonDecode(_fixture('windows_default_password.2fav')) as Map<String, dynamic>;

    test('rejects malformed documents', () async {
      await expectLater(crypto.decrypt('not json', 'x'), throwsA(isA<VaultFormatException>()));
      await expectLater(crypto.decrypt('[]', 'x'), throwsA(isA<VaultFormatException>()));
      await expectLater(crypto.decrypt('{}', 'x'), throwsA(isA<VaultFormatException>()));
    });

    test('rejects unsupported envelope versions', () async {
      final json = originalEnvelope()..['Version'] = 2;
      await expectLater(
        crypto.decrypt(jsonEncode(json), windowsPassword),
        throwsA(isA<VaultFormatException>()),
      );
    });

    test('rejects out-of-range Argon2 parameters and mismatched protection mode', () async {
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (json) => json['MemorySizeKb'] = 4096,
        (json) => json['MemorySizeKb'] = 300000,
        (json) => json['Iterations'] = 0,
        (json) => json['Iterations'] = 11,
        (json) => json['Parallelism'] = 0,
        (json) => json['Parallelism'] = 17,
        (json) => json['ProtectionMode'] = 'quick-unlock-v1',
        (json) => json['RequiresPassword'] = false,
        (json) => json['Version'] = 'one',
        (json) => json['RequiresPassword'] = 'yes',
      ]) {
        final json = originalEnvelope();
        mutate(json);
        await expectLater(
          crypto.decrypt(jsonEncode(json), windowsPassword),
          throwsA(isA<VaultFormatException>()),
        );
      }
    });

    test('rejects invalid base64 and lengths', () async {
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (json) => json['Salt'] = 'AAAA',
        (json) => json['Nonce'] = 'AAAA',
        (json) => json['Tag'] = 'AAAA',
        (json) => json['Salt'] = '***not-base64***',
        (json) => json['Ciphertext'] = '',
        (json) => json['Tag'] = '',
      ]) {
        final json = originalEnvelope();
        mutate(json);
        await expectLater(
          crypto.decrypt(jsonEncode(json), windowsPassword),
          throwsA(isA<VaultFormatException>()),
        );
      }
    });

    test('tampering with ciphertext or tag fails authentication', () async {
      final tagJson = originalEnvelope();
      tagJson['Tag'] = base64Encode(List<int>.filled(16, 7));
      await expectLater(
        crypto.decrypt(jsonEncode(tagJson), windowsPassword),
        throwsA(isA<VaultUnlockException>()),
      );

      final cipherJson = originalEnvelope();
      final cipher = base64Decode(cipherJson['Ciphertext'] as String);
      cipher[0] ^= 0xFF;
      cipherJson['Ciphertext'] = base64Encode(cipher);
      await expectLater(
        crypto.decrypt(jsonEncode(cipherJson), windowsPassword),
        throwsA(isA<VaultUnlockException>()),
      );
    });

    test('refuses to encrypt payloads that violate vault rules', () async {
      for (final entry in [
        TotpEntry(accountName: '', secret: 'JBSWY3DPEHPK3PXP'),
        TotpEntry(accountName: 'a', secret: 'JBSWY3DPEHPK3PXP', digits: 5),
        TotpEntry(accountName: 'a', secret: 'JBSWY3DPEHPK3PXP', period: 0),
        TotpEntry(accountName: 'a', secret: 'not-base32!'),
      ]) {
        await expectLater(
          crypto.encrypt(VaultPayload(entries: [entry]), 'pw'),
          throwsA(isA<VaultFormatException>()),
        );
      }
    });
  });
}

Future<String> _encryptWithParams(
  VaultPayload payload,
  String password, {
  required int memorySizeKb,
  required int iterations,
  required int parallelism,
}) async {
  final plaintext = Uint8List.fromList(
    utf8.encode(
      const JsonEncoder.withIndent('  ').convert({
        'Version': payload.version,
        'Entries': payload.entries.map((entry) => entry.toJson()).toList(),
      }),
    ),
  );
  final salt = Uint8List.fromList(List<int>.generate(16, (index) => index + 1));
  final nonce = Uint8List.fromList(List<int>.generate(12, (index) => index + 10));
  final passwordUtf8 = utf8.encode(password);
  final material = Uint8List(passwordUtf8.length + 1)
    ..[0] = 1
    ..setRange(1, passwordUtf8.length + 1, passwordUtf8);

  final key = Argon2Native.deriveKey(
    passwordMaterial: material,
    salt: salt,
    memorySizeKb: memorySizeKb,
    iterations: iterations,
    parallelism: parallelism,
  );
  final box = await AesGcm.with256bits().encrypt(
    plaintext,
    secretKey: SecretKey(key),
    nonce: nonce,
  );

  final envelope = VaultEnvelope(
    requiresPassword: true,
    protectionMode: 'password',
    salt: base64Encode(salt),
    nonce: base64Encode(nonce),
    ciphertext: base64Encode(box.cipherText),
    tag: base64Encode(box.mac.bytes),
    memorySizeKb: memorySizeKb,
    iterations: iterations,
    parallelism: parallelism,
  );
  return const JsonEncoder.withIndent('  ').convert(envelope.toJson());
}

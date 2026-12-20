import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:offline_2fa_app/core/argon2_native.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/core/vault_crypto.dart';

Future<void> main() async {
  final crypto = VaultCrypto();
  final payload = VaultPayload(
    entries: [
      TotpEntry(
        id: 'android-vector-1',
        issuer: 'Android',
        accountName: 'mobile@example.com',
        secret: 'JBSWY3DPEHPK3PXP',
        digits: 6,
        period: 30,
        algorithm: TotpAlgorithm.sha1,
        createdAtUtc: DateTime.utc(2026, 3, 4, 5, 6, 7),
      ),
      TotpEntry(
        id: 'android-vector-2',
        issuer: 'GitHub',
        accountName: 'android-user',
        secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
        digits: 8,
        period: 60,
        algorithm: TotpAlgorithm.sha256,
        createdAtUtc: DateTime.utc(2026, 7, 8, 9, 10, 11),
      ),
    ],
  );

  const password = 'P@ssw0rd!测试';
  await File('test/fixtures/android_generated_password.2fav')
      .writeAsString(await crypto.encrypt(payload, password));
  await File('test/fixtures/android_generated_quick.2fav')
      .writeAsString(await crypto.encrypt(payload, ''));
  await File('test/fixtures/android_generated_custom.2fav').writeAsString(
    await _encryptWithParams(
      payload,
      'custom-pass',
      memorySizeKb: 16384,
      iterations: 2,
      parallelism: 2,
    ),
  );
  stdout.writeln('generated Android interop fixtures in test/fixtures');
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
  final salt = Uint8List.fromList(List<int>.generate(16, (index) => 0x40 + index));
  final nonce = Uint8List.fromList(List<int>.generate(12, (index) => 0x70 + index));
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

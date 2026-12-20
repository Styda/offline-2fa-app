import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import 'argon2_native.dart';
import 'base32.dart';
import 'errors.dart';
import 'models.dart';
import 'vault_protection.dart';

class VaultCrypto {
  static const int maximumEncryptedDocumentBytes = 16 * 1024 * 1024;

  static const int _currentVersion = 1;
  static const int _saltLength = 16;
  static const int _nonceLength = 12;
  static const int _tagLength = 16;
  static const int _minimumMemorySizeKb = 8 * 1024;
  static const int _maximumMemorySizeKb = 256 * 1024;
  static const int _minimumIterations = 1;
  static const int _maximumIterations = 10;
  static const int _minimumParallelism = 1;
  static const int _maximumParallelism = 16;
  static const int _maximumEntries = 10000;
  static const int _maximumPlaintextBytes = 10 * 1024 * 1024;
  static const int defaultMemorySizeKb = 65536;
  static const int defaultIterations = 3;
  static const int defaultParallelism = 4;

  static const List<int> _quickUnlockPepperLeft = [
    0x34, 0x35, 0x35, 0x3A, 0x35, 0x3B, 0x30, 0x67, 0x13, 0x14, 0x7B,
  ];
  static const List<int> _quickUnlockPepperRight = [
    0x14, 0x33, 0x33, 0x39, 0x3C, 0x3B, 0x30, 0x67, 0x27, 0x24, 0x3C, 0x36, 0x3E,
  ];

  static final AesGcm _aes = AesGcm.with256bits();
  static final JsonEncoder _prettyEncoder = const JsonEncoder.withIndent('  ');

  Future<String> encrypt(VaultPayload payload, String password) async {
    _validatePayload(payload);

    final plaintext = Uint8List.fromList(
      utf8.encode(_prettyEncoder.convert(_payloadToJson(payload))),
    );
    if (plaintext.length > _maximumPlaintextBytes) {
      _zero(plaintext);
      throw VaultFormatException('Vault payload is too large');
    }

    final salt = _randomBytes(_saltLength);
    final nonce = _randomBytes(_nonceLength);
    final requiresPassword = VaultProtection.requiresPassword(password);
    final envelope = VaultEnvelope(
      requiresPassword: requiresPassword,
      protectionMode: VaultProtection.protectionModeFor(requiresPassword),
      nonce: base64Encode(nonce),
    );
    Uint8List? key;

    try {
      key = await _deriveKey(password, salt, nonce, envelope);
      final secretBox = await _aes.encrypt(
        plaintext,
        secretKey: SecretKey(key),
        nonce: nonce,
      );

      envelope.salt = base64Encode(salt);
      envelope.ciphertext = base64Encode(secretBox.cipherText);
      envelope.tag = base64Encode(secretBox.mac.bytes);

      return _prettyEncoder.convert(envelope.toJson());
    } finally {
      if (key != null) {
        _zero(key);
      }
      _zero(plaintext);
    }
  }

  Future<VaultPayload> decrypt(String encryptedJson, String password) async {
    try {
      if (utf8.encode(encryptedJson).length > maximumEncryptedDocumentBytes) {
        throw VaultFormatException();
      }

      final envelope = readEnvelope(encryptedJson);
      final salt = _decodeBase64(envelope.salt, _saltLength);
      final nonce = _decodeBase64(envelope.nonce, _nonceLength);
      final ciphertext = _decodeCiphertext(envelope.ciphertext);
      final tag = _decodeBase64(envelope.tag, _tagLength);
      final key = await _deriveKey(password, salt, nonce, envelope);
      Uint8List? plaintext;

      try {
        final List<int> clearText;
        try {
          clearText = await _aes.decrypt(
            SecretBox(ciphertext, nonce: nonce, mac: Mac(tag)),
            secretKey: SecretKey(key),
          );
        } on SecretBoxAuthenticationError {
          throw VaultUnlockException();
        }
        plaintext = Uint8List.fromList(clearText);

        Object? decoded;
        try {
          decoded = jsonDecode(utf8.decode(plaintext));
        } on FormatException {
          throw VaultFormatException();
        }
        final payload = _parsePayload(decoded);
        _validatePayload(payload);
        return payload;
      } finally {
        _zero(key);
        if (plaintext != null) {
          _zero(plaintext);
        }
      }
    } on VaultFormatException {
      rethrow;
    } on VaultUnlockException {
      rethrow;
    } on FormatException {
      throw VaultFormatException();
    } on ArgumentError {
      throw VaultFormatException();
    }
  }

  VaultEnvelope parseEnvelope(String encryptedJson) {
    try {
      return readEnvelope(encryptedJson);
    } on VaultFormatException {
      rethrow;
    } on FormatException {
      throw VaultFormatException();
    } on ArgumentError {
      throw VaultFormatException();
    }
  }

  VaultEnvelope readEnvelope(String encryptedJson) {
    final decoded = jsonDecode(encryptedJson);
    if (decoded is! Map<String, dynamic>) {
      throw VaultFormatException();
    }
    final raw = decoded.cast<String, Object?>();

    final envelope = VaultEnvelope(
      version: _readInt(raw, 'Version', defaultValue: 1),
      requiresPassword: _readBool(raw, 'RequiresPassword', defaultValue: true),
      protectionMode: _readString(raw, 'ProtectionMode'),
      salt: _readString(raw, 'Salt'),
      nonce: _readString(raw, 'Nonce'),
      ciphertext: _readString(raw, 'Ciphertext'),
      tag: _readString(raw, 'Tag'),
      memorySizeKb: _readInt(raw, 'MemorySizeKb', defaultValue: defaultMemorySizeKb),
      iterations: _readInt(raw, 'Iterations', defaultValue: defaultIterations),
      parallelism: _readInt(raw, 'Parallelism', defaultValue: defaultParallelism),
    );
    _validateEnvelope(envelope);
    return envelope;
  }

  void _validateEnvelope(VaultEnvelope envelope) {
    if (envelope.version != _currentVersion ||
        envelope.memorySizeKb < _minimumMemorySizeKb ||
        envelope.memorySizeKb > _maximumMemorySizeKb ||
        envelope.iterations < _minimumIterations ||
        envelope.iterations > _maximumIterations ||
        envelope.parallelism < _minimumParallelism ||
        envelope.parallelism > _maximumParallelism) {
      throw VaultFormatException();
    }

    final expectedProtectionMode =
        VaultProtection.protectionModeFor(envelope.requiresPassword);
    if (envelope.protectionMode != expectedProtectionMode) {
      throw VaultFormatException();
    }
  }

  Uint8List _decodeBase64(String value, int expectedLength) {
    final List<int> bytes;
    try {
      bytes = base64Decode(value);
    } on FormatException {
      throw VaultFormatException();
    }
    if (bytes.length != expectedLength) {
      throw VaultFormatException();
    }
    return Uint8List.fromList(bytes);
  }

  Uint8List _decodeCiphertext(String value) {
    final maximumBase64Length =
        ((maximumEncryptedDocumentBytes + 2) ~/ 3) * 4;
    if (value.isEmpty || value.length > maximumBase64Length) {
      throw VaultFormatException();
    }
    final List<int> bytes;
    try {
      bytes = base64Decode(value);
    } on FormatException {
      throw VaultFormatException();
    }
    if (bytes.isEmpty || bytes.length > maximumEncryptedDocumentBytes) {
      throw VaultFormatException();
    }
    return Uint8List.fromList(bytes);
  }

  Map<String, Object?> _payloadToJson(VaultPayload payload) {
    return <String, Object?>{
      'Version': payload.version,
      'Entries': payload.entries.map((entry) => entry.toJson()).toList(),
    };
  }

  VaultPayload _parsePayload(Object? decoded) {
    if (decoded is! Map<String, dynamic>) {
      throw VaultFormatException();
    }
    final raw = decoded.cast<String, Object?>();
    final version = _readInt(raw, 'Version', defaultValue: 1);
    final rawEntries = raw['Entries'];
    if (rawEntries == null) {
      return VaultPayload(version: version);
    }
    if (rawEntries is! List) {
      throw VaultFormatException();
    }
    if (rawEntries.length > _maximumEntries) {
      throw VaultFormatException();
    }

    final entries = <TotpEntry>[];
    for (final item in rawEntries) {
      if (item is! Map<String, dynamic>) {
        throw VaultFormatException();
      }
      final map = item.cast<String, Object?>();
      final algorithmValue = _readInt(map, 'Algorithm', defaultValue: 0);
      final algorithm = TotpAlgorithm.fromWireValue(algorithmValue);
      if (algorithm == null) {
        throw VaultFormatException();
      }
      final createdAtValue = _readOptionalString(map, 'CreatedAtUtc');
      final createdAt = createdAtValue == null
          ? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)
          : (DateTime.tryParse(createdAtValue)?.toUtc() ??
              (throw VaultFormatException()));
      entries.add(
        TotpEntry(
          id: _readString(map, 'Id'),
          issuer: _readString(map, 'Issuer'),
          accountName: _readString(map, 'AccountName'),
          secret: _readString(map, 'Secret'),
          digits: _readInt(map, 'Digits', defaultValue: 6),
          period: _readInt(map, 'Period', defaultValue: 30),
          algorithm: algorithm,
          createdAtUtc: createdAt,
        ),
      );
    }
    return VaultPayload(version: version, entries: entries);
  }

  void _validatePayload(VaultPayload payload) {
    if (payload.version != _currentVersion ||
        payload.entries.length > _maximumEntries) {
      throw VaultFormatException();
    }

    for (final entry in payload.entries) {
      if (entry.id.trim().isEmpty ||
          entry.accountName.trim().isEmpty ||
          entry.digits < 6 ||
          entry.digits > 8 ||
          entry.period <= 0) {
        throw VaultFormatException();
      }
      if (TotpAlgorithm.fromWireValue(entry.algorithm.wireValue) == null) {
        throw VaultFormatException();
      }
      try {
        Base32.decode(entry.secret);
      } on FormatException {
        throw VaultFormatException();
      }
    }
  }

  Future<Uint8List> _deriveKey(
    String password,
    List<int> salt,
    List<int> nonce,
    VaultEnvelope envelope,
  ) async {
    final passwordMaterial = _createKeyMaterial(password, salt, nonce, envelope);
    try {
      return Argon2Native.deriveKey(
        passwordMaterial: passwordMaterial,
        salt: Uint8List.fromList(salt),
        memorySizeKb: envelope.memorySizeKb,
        iterations: envelope.iterations,
        parallelism: envelope.parallelism,
      );
    } finally {
      _zero(passwordMaterial);
    }
  }

  bool _isQuickUnlockEnvelope(VaultEnvelope envelope) {
    return !envelope.requiresPassword &&
        envelope.protectionMode == VaultProtection.protectionModeFor(false);
  }

  Uint8List _createKeyMaterial(
    String password,
    List<int> salt,
    List<int> nonce,
    VaultEnvelope envelope,
  ) {
    if (_isQuickUnlockEnvelope(envelope)) {
      return _getQuickUnlockBytes(salt, nonce);
    }
    return _getPasswordBytes(password);
  }

  Uint8List _getPasswordBytes(String password) {
    if (VaultProtection.isQuickUnlock(password)) {
      return Uint8List.fromList([0]);
    }
    final passwordUtf8 = utf8.encode(password);
    final bytes = Uint8List(passwordUtf8.length + 1);
    bytes[0] = 1;
    bytes.setRange(1, bytes.length, passwordUtf8);
    return bytes;
  }

  Uint8List _getQuickUnlockBytes(List<int> salt, List<int> nonce) {
    final pepper = _buildQuickUnlockPepper();
    final material = Uint8List(1 + pepper.length + salt.length + nonce.length);
    try {
      material[0] = 0x51;
      material.setRange(1, 1 + pepper.length, pepper);
      material.setRange(1 + pepper.length, 1 + pepper.length + salt.length, salt);
      material.setRange(
        1 + pepper.length + salt.length,
        material.length,
        nonce,
      );
      return Uint8List.fromList(crypto.sha256.convert(material).bytes);
    } finally {
      _zero(pepper);
      _zero(material);
    }
  }

  Uint8List _buildQuickUnlockPepper() {
    final pepper = Uint8List(
      _quickUnlockPepperLeft.length + _quickUnlockPepperRight.length + 1,
    );
    for (var index = 0; index < _quickUnlockPepperLeft.length; index++) {
      pepper[index] = _quickUnlockPepperLeft[index] ^ 0x5B;
    }
    pepper[_quickUnlockPepperLeft.length] = 0x2E;
    for (var index = 0; index < _quickUnlockPepperRight.length; index++) {
      pepper[_quickUnlockPepperLeft.length + 1 + index] =
          _quickUnlockPepperRight[index] ^ 0x5B;
    }
    return pepper;
  }

  static Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(List<int>.generate(length, (_) => random.nextInt(256)));
  }

  static void _zero(Uint8List bytes) {
    bytes.fillRange(0, bytes.length, 0);
  }

  static int _readInt(Map<String, Object?> map, String key, {required int defaultValue}) {
    final value = map[key];
    if (value == null) {
      return defaultValue;
    }
    if (value is int) {
      return value;
    }
    throw VaultFormatException();
  }

  static bool _readBool(Map<String, Object?> map, String key, {required bool defaultValue}) {
    final value = map[key];
    if (value == null) {
      return defaultValue;
    }
    if (value is bool) {
      return value;
    }
    throw VaultFormatException();
  }

  static String _readString(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value == null) {
      return '';
    }
    if (value is String) {
      return value;
    }
    throw VaultFormatException();
  }

  static String? _readOptionalString(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value == null) {
      return null;
    }
    if (value is String) {
      return value;
    }
    throw VaultFormatException();
  }
}

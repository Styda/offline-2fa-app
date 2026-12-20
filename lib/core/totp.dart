import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'base32.dart';
import 'models.dart';

class TotpResult {
  const TotpResult({
    required this.code,
    required this.remainingSeconds,
    required this.timestamp,
  });

  final String code;
  final int remainingSeconds;
  final DateTime timestamp;
}

class TotpService {
  const TotpService();

  TotpResult generate(TotpEntry entry, DateTime utcNow) {
    if (entry.digits < 6 || entry.digits > 8) {
      throw RangeError('Digits must be between 6 and 8');
    }
    if (entry.period <= 0) {
      throw RangeError('Period must be greater than zero');
    }

    final secret = Base32.decode(entry.secret);
    final utc = utcNow.toUtc();
    final unixSeconds = utc.millisecondsSinceEpoch ~/ 1000;
    var counter = unixSeconds ~/ entry.period;
    final remainingSeconds = entry.period - (unixSeconds % entry.period);

    final counterBytes = Uint8List(8);
    for (var index = 7; index >= 0; index--) {
      counterBytes[index] = counter & 0xFF;
      counter >>= 8;
    }

    final hash = _computeHash(entry.algorithm, secret, counterBytes);
    final offset = hash[hash.length - 1] & 0x0F;
    final binaryCode = ((hash[offset] & 0x7F) << 24) |
        ((hash[offset + 1] & 0xFF) << 16) |
        ((hash[offset + 2] & 0xFF) << 8) |
        (hash[offset + 3] & 0xFF);

    final modulus = _pow10(entry.digits);
    final code = binaryCode % modulus;
    return TotpResult(
      code: code.toString().padLeft(entry.digits, '0'),
      remainingSeconds: remainingSeconds,
      timestamp: utc,
    );
  }

  static int _pow10(int exponent) {
    var value = 1;
    for (var i = 0; i < exponent; i++) {
      value *= 10;
    }
    return value;
  }

  static Uint8List _computeHash(
    TotpAlgorithm algorithm,
    List<int> secret,
    List<int> counterBytes,
  ) {
    final crypto.Hash hashAlgorithm;
    switch (algorithm) {
      case TotpAlgorithm.sha1:
        hashAlgorithm = crypto.sha1;
      case TotpAlgorithm.sha256:
        hashAlgorithm = crypto.sha256;
      case TotpAlgorithm.sha512:
        hashAlgorithm = crypto.sha512;
    }
    final hmac = crypto.Hmac(hashAlgorithm, secret);
    return Uint8List.fromList(hmac.convert(counterBytes).bytes);
  }
}

// Kept for symmetry with Windows CoreText-free call sites that need UTF-8.
List<int> utf8Bytes(String value) => utf8.encode(value);

import 'dart:math';

import 'base32.dart';

export 'vault_payload.dart';

enum EntryValidationIssue {
  idRequired,
  accountNameRequired,
  secretRequired,
  invalidSecret,
  digitsOutOfRange,
  periodOutOfRange,
  invalidOtpAuthUri,
}

enum TotpAlgorithm {
  sha1(0, 'SHA1'),
  sha256(1, 'SHA256'),
  sha512(2, 'SHA512');

  const TotpAlgorithm(this.wireValue, this.protocolName);

  final int wireValue;
  final String protocolName;

  static TotpAlgorithm? fromWireValue(int? value) {
    for (final algorithm in TotpAlgorithm.values) {
      if (algorithm.wireValue == value) {
        return algorithm;
      }
    }
    return null;
  }

  static TotpAlgorithm? fromProtocolName(String? value) {
    final normalized = value?.trim();
    if (normalized == null) {
      return null;
    }
    for (final algorithm in TotpAlgorithm.values) {
      if (algorithm.protocolName.toLowerCase() == normalized.toLowerCase()) {
        return algorithm;
      }
    }
    return null;
  }
}

class TotpEntry {
  TotpEntry({
    String? id,
    this.issuer = '',
    this.accountName = '',
    this.secret = '',
    this.digits = 6,
    this.period = 30,
    this.algorithm = TotpAlgorithm.sha1,
    DateTime? createdAtUtc,
  })  : id = id ?? generateId(),
        createdAtUtc = (createdAtUtc ?? DateTime.now().toUtc()).toUtc();

  final String id;
  final String issuer;
  final String accountName;
  final String secret;
  final int digits;
  final int period;
  final TotpAlgorithm algorithm;
  final DateTime createdAtUtc;

  static String generateId() {
    final random = Random.secure();
    return List<int>.generate(16, (_) => random.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  EntryValidationIssue? validate({bool requireId = false}) {
    if (requireId && id.trim().isEmpty) {
      return EntryValidationIssue.idRequired;
    }
    if (accountName.trim().isEmpty) {
      return EntryValidationIssue.accountNameRequired;
    }
    if (digits < 6 || digits > 8) {
      return EntryValidationIssue.digitsOutOfRange;
    }
    if (period <= 0) {
      return EntryValidationIssue.periodOutOfRange;
    }
    if (secret.trim().isEmpty) {
      return EntryValidationIssue.secretRequired;
    }
    try {
      Base32.decode(secret);
    } on FormatException {
      return EntryValidationIssue.invalidSecret;
    }
    return null;
  }

  TotpEntry copyWith({
    String? id,
    String? issuer,
    String? accountName,
    String? secret,
    int? digits,
    int? period,
    TotpAlgorithm? algorithm,
    DateTime? createdAtUtc,
  }) {
    return TotpEntry(
      id: id ?? this.id,
      issuer: issuer ?? this.issuer,
      accountName: accountName ?? this.accountName,
      secret: secret ?? this.secret,
      digits: digits ?? this.digits,
      period: period ?? this.period,
      algorithm: algorithm ?? this.algorithm,
      createdAtUtc: createdAtUtc ?? this.createdAtUtc,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'Id': id,
      'Issuer': issuer,
      'AccountName': accountName,
      'Secret': secret,
      'Digits': digits,
      'Period': period,
      'Algorithm': algorithm.wireValue,
      'CreatedAtUtc': createdAtUtc.toUtc().toIso8601String(),
    };
  }
}

class VaultEnvelope {
  VaultEnvelope({
    this.version = 1,
    this.requiresPassword = true,
    this.protectionMode = '',
    this.salt = '',
    this.nonce = '',
    this.ciphertext = '',
    this.tag = '',
    this.memorySizeKb = 65536,
    this.iterations = 3,
    this.parallelism = 4,
  });

  int version;
  bool requiresPassword;
  String protectionMode;
  String salt;
  String nonce;
  String ciphertext;
  String tag;
  int memorySizeKb;
  int iterations;
  int parallelism;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'Version': version,
      'RequiresPassword': requiresPassword,
      'ProtectionMode': protectionMode,
      'Salt': salt,
      'Nonce': nonce,
      'Ciphertext': ciphertext,
      'Tag': tag,
      'MemorySizeKb': memorySizeKb,
      'Iterations': iterations,
      'Parallelism': parallelism,
    };
  }
}

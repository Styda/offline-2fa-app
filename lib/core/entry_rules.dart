import 'base32.dart';
import 'errors.dart';
import 'models.dart';

class EntryRules {
  static void validate(TotpEntry entry) {
    if (entry.accountName.trim().isEmpty) {
      throw EntryValidationException('Account name is required');
    }
    if (entry.digits < 6 || entry.digits > 8) {
      throw EntryValidationException('Digits must be between 6 and 8');
    }
    if (entry.period <= 0) {
      throw EntryValidationException('Period must be greater than 0');
    }
    if (entry.secret.trim().isEmpty) {
      throw EntryValidationException('Secret is required');
    }
    try {
      Base32.decode(entry.secret);
    } on FormatException {
      throw EntryValidationException('Secret must be valid Base32');
    }
    if (TotpAlgorithm.fromWireValue(entry.algorithm.wireValue) == null) {
      throw EntryValidationException('Unsupported TOTP algorithm');
    }
  }

  static String normalizeSecret(String secret) {
    return secret
        .trim()
        .replaceAll('=', '')
        .replaceAll(' ', '')
        .replaceAll('-', '')
        .toUpperCase();
  }

  static bool isDuplicate(TotpEntry existing, TotpEntry candidate) {
    return existing.issuer.trim() == candidate.issuer.trim() &&
        existing.accountName.trim() == candidate.accountName.trim() &&
        normalizeSecret(existing.secret) == normalizeSecret(candidate.secret);
  }

  static TotpEntry? findDuplicate(
    Iterable<TotpEntry> entries,
    TotpEntry candidate, {
    String? excludeId,
  }) {
    for (final entry in entries) {
      if (excludeId != null && entry.id == excludeId) {
        continue;
      }
      if (isDuplicate(entry, candidate)) {
        return entry;
      }
    }
    return null;
  }
}

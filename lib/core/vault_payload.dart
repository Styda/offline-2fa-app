import 'models.dart';
import 'otpauth.dart';

sealed class EntryAddResult {
  const EntryAddResult();
}

final class EntryAdded extends EntryAddResult {
  const EntryAdded({required this.payload, required this.entry});

  final VaultPayload payload;
  final TotpEntry entry;
}

final class EntryAddDuplicate extends EntryAddResult {
  const EntryAddDuplicate(this.existing);

  final TotpEntry existing;
}

final class EntryAddInvalid extends EntryAddResult {
  const EntryAddInvalid(this.issue);

  final EntryValidationIssue issue;
}

sealed class EntryEditResult {
  const EntryEditResult();
}

final class EntryEdited extends EntryEditResult {
  const EntryEdited({required this.payload, required this.entry});

  final VaultPayload payload;
  final TotpEntry entry;
}

final class EntryEditNotFound extends EntryEditResult {
  const EntryEditNotFound();
}

final class EntryEditDuplicate extends EntryEditResult {
  const EntryEditDuplicate(this.existing);

  final TotpEntry existing;
}

final class EntryEditInvalid extends EntryEditResult {
  const EntryEditInvalid(this.issue);

  final EntryValidationIssue issue;
}

sealed class EntryDeleteResult {
  const EntryDeleteResult();
}

final class EntryDeleted extends EntryDeleteResult {
  const EntryDeleted({required this.payload, required this.removed});

  final VaultPayload payload;
  final TotpEntry removed;
}

final class EntryDeleteNotFound extends EntryDeleteResult {
  const EntryDeleteNotFound();
}

class VaultPayload {
  VaultPayload({this.version = 1, Iterable<TotpEntry>? entries})
      : entries = List<TotpEntry>.unmodifiable(entries ?? const <TotpEntry>[]);

  final int version;
  final List<TotpEntry> entries;

  EntryAddResult addEntry(TotpEntry entry) {
    final normalized = entry.copyWith(
      issuer: entry.issuer.trim(),
      accountName: entry.accountName.trim(),
      secret: entry.secret.trim(),
    );
    final issue = normalized.validate();
    if (issue != null) {
      return EntryAddInvalid(issue);
    }
    final duplicate = _findDuplicate(normalized);
    if (duplicate != null) {
      return EntryAddDuplicate(duplicate);
    }
    return EntryAdded(
      payload: VaultPayload(
        version: version,
        entries: <TotpEntry>[...entries, normalized],
      ),
      entry: normalized,
    );
  }

  EntryAddResult importOtpAuthUri(String uri) {
    final TotpEntry parsed;
    try {
      parsed = OtpAuthParser.parse(uri.trim());
    } on FormatException {
      return const EntryAddInvalid(EntryValidationIssue.invalidOtpAuthUri);
    }
    return addEntry(parsed);
  }

  EntryEditResult editEntryLabel(
    String id, {
    required String issuer,
    required String accountName,
  }) {
    final index = entries.indexWhere((item) => item.id == id);
    if (index < 0) {
      return const EntryEditNotFound();
    }
    final updated = entries[index].copyWith(
      issuer: issuer.trim(),
      accountName: accountName.trim(),
    );
    final issue = updated.validate();
    if (issue != null) {
      return EntryEditInvalid(issue);
    }
    final duplicate = _findDuplicate(updated, excludeId: id);
    if (duplicate != null) {
      return EntryEditDuplicate(duplicate);
    }
    final nextEntries = List<TotpEntry>.of(entries);
    nextEntries[index] = updated;
    return EntryEdited(
      payload: VaultPayload(version: version, entries: nextEntries),
      entry: updated,
    );
  }

  EntryDeleteResult deleteEntry(String id) {
    final index = entries.indexWhere((item) => item.id == id);
    if (index < 0) {
      return const EntryDeleteNotFound();
    }
    final nextEntries = List<TotpEntry>.of(entries);
    final removed = nextEntries.removeAt(index);
    return EntryDeleted(
      payload: VaultPayload(version: version, entries: nextEntries),
      removed: removed,
    );
  }

  VaultPayload? moveEntry(String id, int offset) {
    if (offset == 0) {
      return null;
    }
    final index = entries.indexWhere((item) => item.id == id);
    if (index < 0) {
      return null;
    }
    final target = index + offset;
    if (target < 0 || target >= entries.length) {
      return null;
    }
    final nextEntries = List<TotpEntry>.of(entries);
    final item = nextEntries.removeAt(index);
    nextEntries.insert(target, item);
    return VaultPayload(version: version, entries: nextEntries);
  }

  VaultPayload? clearEntries() {
    if (entries.isEmpty) {
      return null;
    }
    return VaultPayload(version: version);
  }

  TotpEntry? _findDuplicate(TotpEntry candidate, {String? excludeId}) {
    final candidateIssuer = candidate.issuer.trim();
    final candidateAccount = candidate.accountName.trim();
    final candidateSecret = _normalizeSecret(candidate.secret);
    for (final existing in entries) {
      if (excludeId != null && existing.id == excludeId) {
        continue;
      }
      if (existing.issuer.trim() == candidateIssuer &&
          existing.accountName.trim() == candidateAccount &&
          _normalizeSecret(existing.secret) == candidateSecret) {
        return existing;
      }
    }
    return null;
  }

  static String _normalizeSecret(String secret) {
    return secret
        .trim()
        .replaceAll('=', '')
        .replaceAll(' ', '')
        .replaceAll('-', '')
        .toUpperCase();
  }
}

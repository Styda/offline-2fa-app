import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/models.dart';

void main() {
  group('TotpEntry.validate', () {
    test('accepts a valid entry and reports exact validation issues', () {
      expect(
        TotpEntry(
          issuer: 'GitHub',
          accountName: 'alice',
          secret: 'JBSWY3DPEHPK3PXP',
        ).validate(requireId: true),
        isNull,
      );

      expect(
        TotpEntry(
          id: '  ',
          accountName: 'alice',
          secret: 'JBSWY3DPEHPK3PXP',
        ).validate(requireId: true),
        EntryValidationIssue.idRequired,
      );
      expect(
        TotpEntry(accountName: '  ', secret: 'JBSWY3DPEHPK3PXP').validate(),
        EntryValidationIssue.accountNameRequired,
      );
      expect(
        TotpEntry(accountName: 'a', secret: '  ').validate(),
        EntryValidationIssue.secretRequired,
      );
      expect(
        TotpEntry(accountName: 'a', secret: 'not-base32!').validate(),
        EntryValidationIssue.invalidSecret,
      );
      expect(
        TotpEntry(accountName: 'a', secret: 'JBSWY3DPEHPK3PXP', digits: 5).validate(),
        EntryValidationIssue.digitsOutOfRange,
      );
      expect(
        TotpEntry(accountName: 'a', secret: 'JBSWY3DPEHPK3PXP', digits: 9).validate(),
        EntryValidationIssue.digitsOutOfRange,
      );
      expect(
        TotpEntry(accountName: 'a', secret: 'JBSWY3DPEHPK3PXP', period: 0).validate(),
        EntryValidationIssue.periodOutOfRange,
      );
    });
  });

  group('VaultPayload.addEntry & duplicate detection', () {
    test('normalizes fields, returns immutable next payload, and rejects duplicates', () {
      final initial = VaultPayload();
      final addResult = initial.addEntry(
        TotpEntry(
          id: 'entry-1',
          issuer: ' GitHub ',
          accountName: ' alice ',
          secret: ' JBSWY3DPEHPK3PXP ',
        ),
      );
      expect(addResult, isA<EntryAdded>());
      final added = addResult as EntryAdded;
      expect(initial.entries, isEmpty);
      expect(added.entry.issuer, 'GitHub');
      expect(added.entry.accountName, 'alice');
      expect(added.entry.secret, 'JBSWY3DPEHPK3PXP');
      expect(() => added.payload.entries.add(added.entry), throwsUnsupportedError);

      final dupResult = added.payload.addEntry(
        TotpEntry(
          issuer: 'GitHub ',
          accountName: ' alice',
          secret: 'jbsw y3dp-ehpk=3pxp',
        ),
      );
      expect(dupResult, isA<EntryAddDuplicate>());
      expect((dupResult as EntryAddDuplicate).existing.id, 'entry-1');

      // Different secret, account, or issuer is not a duplicate.
      expect(
        added.payload.addEntry(
          TotpEntry(
            issuer: 'GitHub',
            accountName: 'alice',
            secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
          ),
        ),
        isA<EntryAdded>(),
      );
      expect(
        added.payload.addEntry(
          TotpEntry(
            issuer: 'GitHub',
            accountName: 'bob',
            secret: 'JBSWY3DPEHPK3PXP',
          ),
        ),
        isA<EntryAdded>(),
      );
      expect(
        added.payload.addEntry(
          TotpEntry(
            issuer: 'GitLab',
            accountName: 'alice',
            secret: 'JBSWY3DPEHPK3PXP',
          ),
        ),
        isA<EntryAdded>(),
      );
    });

    test('returns EntryAddInvalid with exact issue for invalid input', () {
      final payload = VaultPayload();
      final missingAccount = payload.addEntry(
        TotpEntry(accountName: ' ', secret: 'JBSWY3DPEHPK3PXP'),
      );
      expect(missingAccount, isA<EntryAddInvalid>());
      expect(
        (missingAccount as EntryAddInvalid).issue,
        EntryValidationIssue.accountNameRequired,
      );

      final badSecret = payload.addEntry(
        TotpEntry(accountName: 'alice', secret: 'invalid!'),
      );
      expect(badSecret, isA<EntryAddInvalid>());
      expect(
        (badSecret as EntryAddInvalid).issue,
        EntryValidationIssue.invalidSecret,
      );
    });
  });

  group('VaultPayload.importOtpAuthUri', () {
    test('parses, trims, deduplicates, and rejects invalid URIs', () {
      final payload = VaultPayload();
      final first = payload.importOtpAuthUri(
        '  otpauth://totp/ACME:carol?secret=JBSWY3DPEHPK3PXP&issuer=%20ACME%20  ',
      );
      expect(first, isA<EntryAdded>());
      final added = first as EntryAdded;
      expect(added.entry.issuer, 'ACME');
      expect(added.entry.accountName, 'carol');

      expect(
        added.payload.importOtpAuthUri(
          'otpauth://totp/ACME:carol?secret=jbsw-y3dp-ehpk-3pxp',
        ),
        isA<EntryAddDuplicate>(),
      );

      final invalid = added.payload.importOtpAuthUri('https://example.com');
      expect(invalid, isA<EntryAddInvalid>());
      expect(
        (invalid as EntryAddInvalid).issue,
        EntryValidationIssue.invalidOtpAuthUri,
      );
    });
  });

  group('VaultPayload.editEntryLabel / deleteEntry / reorderSubset / clearEntries', () {
    final first = TotpEntry(
      id: 'first',
      issuer: 'GitHub',
      accountName: 'alice',
      secret: 'JBSWY3DPEHPK3PXP',
      digits: 7,
      period: 45,
      algorithm: TotpAlgorithm.sha256,
    );
    final second = TotpEntry(
      id: 'second',
      issuer: 'Example',
      accountName: 'bob',
      secret: 'JBSWY3DPEHPK3PXP',
    );
    final third = TotpEntry(
      id: 'third',
      issuer: 'Cloud',
      accountName: 'carol',
      secret: 'JBSWY3DPEHPK3PXP',
    );
    final fourth = TotpEntry(
      id: 'fourth',
      issuer: 'Mail',
      accountName: 'dave',
      secret: 'JBSWY3DPEHPK3PXP',
    );
    final base = VaultPayload(entries: [first, second]);

    test('edits issuer and accountName while preserving secret and TOTP params', () {
      final result = base.editEntryLabel(
        'first',
        issuer: ' GitHub ',
        accountName: ' alice-renamed ',
      );
      expect(result, isA<EntryEdited>());
      final edited = result as EntryEdited;
      expect(edited.entry.issuer, 'GitHub');
      expect(edited.entry.accountName, 'alice-renamed');
      expect(edited.entry.secret, first.secret);
      expect(edited.entry.digits, 7);
      expect(edited.entry.period, 45);
      expect(edited.entry.algorithm, TotpAlgorithm.sha256);

      // Editing an entry to keep its own label does not flag itself as duplicate.
      expect(
        base.editEntryLabel('first', issuer: 'GitHub', accountName: 'alice'),
        isA<EntryEdited>(),
      );

      // Colliding with another entry is rejected as duplicate.
      expect(
        base.editEntryLabel('first', issuer: 'Example', accountName: 'bob'),
        isA<EntryEditDuplicate>(),
      );

      // Empty accountName is invalid; unknown id is not found.
      final invalid = base.editEntryLabel('first', issuer: 'GitHub', accountName: '  ');
      expect(invalid, isA<EntryEditInvalid>());
      expect(
        (invalid as EntryEditInvalid).issue,
        EntryValidationIssue.accountNameRequired,
      );
      expect(
        base.editEntryLabel('missing', issuer: 'A', accountName: 'B'),
        isA<EntryEditNotFound>(),
      );
    });

    test('reorders, deletes, and clears entries immutably', () {
      final reordered = base.reorderSubset(['second', 'first']);
      expect(reordered, isNotNull);
      expect(reordered!.entries.map((e) => e.id).toList(), ['second', 'first']);
      expect(base.reorderSubset(['first', 'second']), isNull);
      expect(base.reorderSubset(['first']), isNull);
      expect(base.reorderSubset(['first', 'first']), isNull);
      expect(base.reorderSubset(['first', 'missing']), isNull);

      // Subset reorder preserves the exact slots of entries outside the subset.
      final four = VaultPayload(entries: [first, second, third, fourth]);
      final subsetMoved = four.reorderSubset(['fourth', 'first', 'third']);
      expect(subsetMoved, isNotNull);
      expect(
        subsetMoved!.entries.map((e) => e.id).toList(),
        ['fourth', 'second', 'first', 'third'],
      );

      final deleted = reordered.deleteEntry('second');
      expect(deleted, isA<EntryDeleted>());
      final afterDelete = deleted as EntryDeleted;
      expect(afterDelete.removed.id, 'second');
      expect(afterDelete.payload.entries.map((e) => e.id).toList(), ['first']);
      expect(afterDelete.payload.deleteEntry('missing'), isA<EntryDeleteNotFound>());

      final cleared = afterDelete.payload.clearEntries();
      expect(cleared, isNotNull);
      expect(cleared!.entries, isEmpty);
      expect(cleared.clearEntries(), isNull);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/entry_rules.dart';
import 'package:offline_2fa_app/core/errors.dart';
import 'package:offline_2fa_app/core/models.dart';

void main() {
  group('EntryRules.validate', () {
    test('accepts a valid entry', () {
      EntryRules.validate(
        TotpEntry(issuer: 'GitHub', accountName: 'alice', secret: 'JBSWY3DPEHPK3PXP'),
      );
    });

    test('rejects invalid fields', () {
      final invalid = [
        TotpEntry(accountName: '  ', secret: 'JBSWY3DPEHPK3PXP'),
        TotpEntry(accountName: 'a', secret: ''),
        TotpEntry(accountName: 'a', secret: 'not-base32!'),
        TotpEntry(accountName: 'a', secret: 'JBSWY3DPEHPK3PXP', digits: 5),
        TotpEntry(accountName: 'a', secret: 'JBSWY3DPEHPK3PXP', digits: 9),
        TotpEntry(accountName: 'a', secret: 'JBSWY3DPEHPK3PXP', period: 0),
      ];
      for (final entry in invalid) {
        expect(
          () => EntryRules.validate(entry),
          throwsA(isA<EntryValidationException>()),
        );
      }
    });
  });

  group('EntryRules duplicates', () {
    final existing = TotpEntry(
      id: 'existing',
      issuer: 'GitHub',
      accountName: 'alice',
      secret: 'JBSWY3DPEHPK3PXP',
    );

    test('detects duplicates on issuer, account name and secret', () {
      final same = TotpEntry(
        issuer: ' GitHub ',
        accountName: 'alice ',
        secret: 'jbsw y3dp ehpk 3pxp',
      );
      expect(EntryRules.isDuplicate(existing, same), isTrue);
      expect(EntryRules.findDuplicate([existing], same), existing);
    });

    test('does not treat different secret or account as duplicate', () {
      final differentSecret = TotpEntry(
        issuer: 'GitHub',
        accountName: 'alice',
        secret: 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
      );
      final differentAccount = TotpEntry(
        issuer: 'GitHub',
        accountName: 'bob',
        secret: 'JBSWY3DPEHPK3PXP',
      );
      final differentIssuer = TotpEntry(
        issuer: 'GitLab',
        accountName: 'alice',
        secret: 'JBSWY3DPEHPK3PXP',
      );
      expect(EntryRules.findDuplicate([existing], differentSecret), isNull);
      expect(EntryRules.findDuplicate([existing], differentAccount), isNull);
      expect(EntryRules.findDuplicate([existing], differentIssuer), isNull);
    });

    test('can exclude the entry being edited', () {
      final edited = TotpEntry(
        id: 'existing',
        issuer: 'GitHub',
        accountName: 'alice',
        secret: 'JBSWY3DPEHPK3PXP',
        digits: 8,
      );
      expect(
        EntryRules.findDuplicate([existing], edited, excludeId: 'existing'),
        isNull,
      );
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/core/otpauth.dart';

void main() {
  group('OtpAuthParser', () {
    test('parses a standard Key URI', () {
      final entry = OtpAuthParser.parse(
        'otpauth://totp/ACME%20Co:john.doe@email.com?secret=HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ&issuer=ACME%20Co&algorithm=SHA1&digits=6&period=30',
      );

      expect(entry.issuer, 'ACME Co');
      expect(entry.accountName, 'john.doe@email.com');
      expect(entry.secret, 'HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ');
      expect(entry.digits, 6);
      expect(entry.period, 30);
      expect(entry.algorithm, TotpAlgorithm.sha1);
    });

    test('derives issuer from the label and defaults optional values', () {
      final entry = OtpAuthParser.parse(
        'otpauth://totp/GitHub:alice?secret=JBSWY3DPEHPK3PXP',
      );

      expect(entry.issuer, 'GitHub');
      expect(entry.accountName, 'alice');
      expect(entry.digits, 6);
      expect(entry.period, 30);
      expect(entry.algorithm, TotpAlgorithm.sha1);
    });

    test('query issuer overrides the label issuer and keys are case-insensitive', () {
      final entry = OtpAuthParser.parse(
        'otpauth://totp/Old:alice@example.com?SECRET=JBSWY3DPEHPK3PXP&Issuer=New&DIGITS=8&Period=60&Algorithm=sha512',
      );

      expect(entry.issuer, 'New');
      expect(entry.accountName, 'alice@example.com');
      expect(entry.digits, 8);
      expect(entry.period, 60);
      expect(entry.algorithm, TotpAlgorithm.sha512);
    });

    test('rejects non-totp URIs, missing secret and invalid values', () {
      expect(() => OtpAuthParser.parse(''), throwsFormatException);
      expect(
        () => OtpAuthParser.parse('https://example.com/totp?secret=JBSWY3DPEHPK3PXP'),
        throwsFormatException,
      );
      expect(
        () => OtpAuthParser.parse('otpauth://hotp/alice?secret=JBSWY3DPEHPK3PXP'),
        throwsFormatException,
      );
      expect(
        () => OtpAuthParser.parse('otpauth://totp/alice?issuer=Test'),
        throwsFormatException,
      );
      expect(
        () => OtpAuthParser.parse('otpauth://totp/alice?secret=JBSWY3DPEHPK3PXP&algorithm=MD5'),
        throwsFormatException,
      );
      expect(
        () => OtpAuthParser.parse('otpauth://totp/alice?secret=JBSWY3DPEHPK3PXP&digits=5'),
        throwsFormatException,
      );
      expect(
        () => OtpAuthParser.parse('otpauth://totp/?secret=JBSWY3DPEHPK3PXP'),
        throwsFormatException,
      );
    });
  });

  group('OtpAuthFormatter', () {
    test('round-trips through the parser', () {
      final entry = TotpEntry(
        issuer: 'ACME Co',
        accountName: 'john.doe@email.com',
        secret: 'HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ',
        digits: 8,
        period: 60,
        algorithm: TotpAlgorithm.sha256,
      );

      final uri = OtpAuthFormatter.format(entry);
      expect(uri, startsWith('otpauth://totp/ACME%20Co%3Ajohn.doe%40email.com?secret='));

      final parsed = OtpAuthParser.parse(uri);
      expect(parsed.issuer, entry.issuer);
      expect(parsed.accountName, entry.accountName);
      expect(parsed.secret, entry.secret);
      expect(parsed.digits, entry.digits);
      expect(parsed.period, entry.period);
      expect(parsed.algorithm, entry.algorithm);
    });

    test('omits the issuer query when issuer is blank', () {
      final uri = OtpAuthFormatter.format(
        TotpEntry(accountName: 'plain@example.org', secret: 'JBSWY3DPEHPK3PXP'),
      );
      expect(uri, 'otpauth://totp/plain%40example.org?secret=JBSWY3DPEHPK3PXP&digits=6&period=30&algorithm=SHA1');
    });
  });
}

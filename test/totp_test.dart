import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/models.dart';
import 'package:offline_2fa_app/core/totp.dart';

void main() {
  const service = TotpService();
  final secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';

  group('TotpService', () {
    test('matches the Windows Authenticator.Core vectors at unix 59', () {
      final at = DateTime.fromMillisecondsSinceEpoch(59000, isUtc: true);
      final sha1 = service.generate(
        TotpEntry(secret: secret, digits: 8, algorithm: TotpAlgorithm.sha1),
        at,
      );
      final sha256 = service.generate(
        TotpEntry(secret: secret, digits: 8, algorithm: TotpAlgorithm.sha256),
        at,
      );
      final sha512 = service.generate(
        TotpEntry(secret: secret, digits: 8, algorithm: TotpAlgorithm.sha512),
        at,
      );

      expect(sha1.code, '94287082');
      expect(sha256.code, '32247374');
      expect(sha512.code, '69342147');
      expect(sha1.remainingSeconds, 1);
    });

    test('pads codes to the configured digit count', () {
      final result = service.generate(
        TotpEntry(secret: 'JBSWY3DPEHPK3PXP', digits: 6),
        DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true),
      );
      expect(result.code.length, 6);
      expect(RegExp(r'^\d{6}$').hasMatch(result.code), isTrue);
      expect(result.remainingSeconds, 30 - (1700000000 % 30));
    });

    test('changes code after the period boundary', () {
      final before = service.generate(
        TotpEntry(secret: secret, digits: 6),
        DateTime.fromMillisecondsSinceEpoch(29 * 1000, isUtc: true),
      );
      final after = service.generate(
        TotpEntry(secret: secret, digits: 6),
        DateTime.fromMillisecondsSinceEpoch(30 * 1000, isUtc: true),
      );
      expect(before.remainingSeconds, 1);
      expect(after.remainingSeconds, 30);
    });

    test('rejects invalid digits and periods', () {
      expect(
        () => service.generate(
          TotpEntry(secret: secret, digits: 5),
          DateTime.now().toUtc(),
        ),
        throwsRangeError,
      );
      expect(
        () => service.generate(
          TotpEntry(secret: secret, period: 0),
          DateTime.now().toUtc(),
        ),
        throwsRangeError,
      );
    });
  });
}

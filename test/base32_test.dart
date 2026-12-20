import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:offline_2fa_app/core/base32.dart';

void main() {
  group('Base32', () {
    test('decodes standard RFC 4648 values', () {
      expect(utf8.decode(Base32.decode('MZXW6===')), 'foo');
      expect(
        utf8.decode(Base32.decode('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ')),
        '12345678901234567890',
      );
    });

    test('normalizes spaces, hyphens, padding and lowercase', () {
      expect(
        utf8.decode(Base32.decode('  gezd gnbv-gy3t qojq gezd gnbv gy3t qojq== ')),
        '12345678901234567890',
      );
    });

    test('rejects empty input', () {
      expect(() => Base32.decode('   '), throwsFormatException);
    });

    test('rejects invalid characters', () {
      expect(() => Base32.decode('ABC1'), throwsFormatException);
    });

    test('encodes back to the original bytes', () {
      final bytes = Uint8List.fromList(utf8.encode('12345678901234567890'));
      expect(Base32.encode(bytes), 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
      expect(Base32.encode(const []), '');
    });
  });
}

import 'dart:typed_data';

const String _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

class Base32 {
  static Uint8List decode(String value) {
    if (value.trim().isEmpty) {
      throw const FormatException('TOTP secret is empty');
    }

    final normalized = value
        .trim()
        .replaceAll('=', '')
        .replaceAll(' ', '')
        .replaceAll('-', '')
        .toUpperCase();

    final output = <int>[];
    var bitBuffer = 0;
    var bitCount = 0;

    for (final rune in normalized.codeUnits) {
      final index = _alphabet.indexOf(String.fromCharCode(rune));
      if (index < 0 || rune > 0x7F) {
        throw FormatException('Invalid Base32 character: ${String.fromCharCode(rune)}');
      }

      bitBuffer = ((bitBuffer << 5) | index) & 0xFFFF;
      bitCount += 5;

      if (bitCount < 8) {
        continue;
      }

      bitCount -= 8;
      output.add((bitBuffer >> bitCount) & 0xFF);
    }

    return Uint8List.fromList(output);
  }

  static String encode(List<int> bytes) {
    if (bytes.isEmpty) {
      return '';
    }

    final builder = StringBuffer();
    var bitBuffer = bytes[0];
    var next = 1;
    var bitsLeft = 8;

    while (bitsLeft > 0 || next < bytes.length) {
      if (bitsLeft < 5) {
        if (next < bytes.length) {
          bitBuffer = (bitBuffer << 8) | (bytes[next++] & 0xFF);
          bitsLeft += 8;
        } else {
          final pad = 5 - bitsLeft;
          bitBuffer <<= pad;
          bitsLeft += pad;
        }
      }

      final index = 0x1F & (bitBuffer >> (bitsLeft - 5));
      bitsLeft -= 5;
      builder.write(_alphabet[index]);
    }

    return builder.toString();
  }
}

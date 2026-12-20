import 'base32.dart';
import 'models.dart';

class OtpAuthParser {
  static TotpEntry parse(String uri) {
    if (uri.trim().isEmpty) {
      throw const FormatException('otpauth URI is empty');
    }

    final parsed = Uri.tryParse(uri);
    if (parsed == null || !parsed.hasScheme) {
      throw const FormatException('Only otpauth:// URIs are supported');
    }
    if (parsed.scheme.toLowerCase() != 'otpauth') {
      throw const FormatException('Only otpauth:// URIs are supported');
    }
    if (parsed.host.toLowerCase() != 'totp') {
      throw const FormatException('Only TOTP entries are supported');
    }

    var rawPath = parsed.path;
    while (rawPath.startsWith('/')) {
      rawPath = rawPath.substring(1);
    }
    while (rawPath.endsWith('/')) {
      rawPath = rawPath.substring(0, rawPath.length - 1);
    }
    final label = _decode(rawPath);
    final query = _parseQuery(parsed.query);
    final secret = _requiredValue(query, 'secret');
    var issuer = _queryValue(query, 'issuer') ?? '';
    final digits = _parseInt(_queryValue(query, 'digits'), 6);
    final period = _parseInt(_queryValue(query, 'period'), 30);
    final algorithm = _parseAlgorithm(_queryValue(query, 'algorithm'));
    var accountName = label;

    if (label.contains(':')) {
      final separator = label.indexOf(':');
      final left = label.substring(0, separator).trim();
      final right = label.substring(separator + 1).trim();
      if (issuer.trim().isEmpty) {
        issuer = left;
      }
      accountName = right;
    }

    Base32.decode(secret);

    if (accountName.trim().isEmpty) {
      throw const FormatException('Account label is missing');
    }
    if (digits < 6 || digits > 8) {
      throw FormatException('Digits out of range: $digits');
    }
    if (period <= 0) {
      throw FormatException('Period out of range: $period');
    }

    return TotpEntry(
      issuer: issuer,
      accountName: accountName,
      secret: secret,
      digits: digits,
      period: period,
      algorithm: algorithm,
    );
  }

  static Map<String, String> _parseQuery(String query) {
    final result = <String, String>{};
    final trimmed = query.startsWith('?') ? query.substring(1) : query;
    if (trimmed.trim().isEmpty) {
      return result;
    }

    for (final pair in trimmed.split('&')) {
      if (pair.isEmpty) {
        continue;
      }
      final splitIndex = pair.indexOf('=');
      if (splitIndex < 0) {
        result[_decode(pair).toLowerCase()] = '';
        continue;
      }
      final key = _decode(pair.substring(0, splitIndex)).toLowerCase();
      final value = _decode(pair.substring(splitIndex + 1));
      result[key] = value;
    }
    return result;
  }

  static String _decode(String value) {
    try {
      return Uri.decodeComponent(value);
    } on ArgumentError {
      throw const FormatException('Invalid percent-encoding in otpauth URI');
    } on FormatException {
      throw const FormatException('Invalid percent-encoding in otpauth URI');
    }
  }

  static String _requiredValue(Map<String, String> query, String key) {
    return _queryValue(query, key) ?? (throw FormatException('Missing query value: $key'));
  }

  static String? _queryValue(Map<String, String> query, String key) {
    return query[key.toLowerCase()];
  }

  static int _parseInt(String? value, int defaultValue) {
    if (value == null || value.trim().isEmpty) {
      return defaultValue;
    }
    final parsed = int.tryParse(value.trim());
    if (parsed == null) {
      throw FormatException('Invalid numeric value: $value');
    }
    return parsed;
  }

  static TotpAlgorithm _parseAlgorithm(String? value) {
    if (value == null || value.trim().isEmpty) {
      return TotpAlgorithm.sha1;
    }
    return TotpAlgorithm.fromProtocolName(value) ??
        (throw FormatException('Unsupported TOTP algorithm: $value'));
  }
}

class OtpAuthFormatter {
  static String format(TotpEntry entry) {
    final issuer = entry.issuer.trim();
    final accountName = entry.accountName.trim();
    final label = issuer.isEmpty ? accountName : '$issuer:$accountName';

    final builder = StringBuffer()
      ..write('otpauth://totp/')
      ..write(Uri.encodeComponent(label))
      ..write('?secret=')
      ..write(Uri.encodeComponent(entry.secret.trim()));

    if (issuer.isNotEmpty) {
      builder
        ..write('&issuer=')
        ..write(Uri.encodeComponent(issuer));
    }

    builder
      ..write('&digits=')
      ..write(entry.digits)
      ..write('&period=')
      ..write(entry.period)
      ..write('&algorithm=')
      ..write(entry.algorithm.protocolName);

    return builder.toString();
  }
}

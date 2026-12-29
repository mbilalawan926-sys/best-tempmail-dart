import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'errors.dart';

/// The header that carries the signature.
const String signatureHeader = 'X-BTM-Signature';

/// The header that carries the timestamp.
const String timestampHeader = 'X-BTM-Timestamp';

/// Verifies a webhook delivery and returns the decoded event. [body] MUST be
/// the raw body exactly as received, as a String or bytes. A [tolerance] of
/// zero skips the replay check (tests only); the default is five minutes.
Map<String, Object?> verifyWebhook(
  String secret,
  String? timestamp,
  String? signature,
  Object body, {
  Duration tolerance = const Duration(minutes: 5),
}) {
  if (secret.isEmpty) {
    throw ArgumentError.value(secret, 'secret', 'a signing secret is required');
  }
  if (timestamp == null ||
      timestamp.isEmpty ||
      signature == null ||
      signature.isEmpty) {
    throw InvalidSignatureException(
        'best-tempmail: missing timestamp or signature');
  }
  final List<int> bytes;
  if (body is String) {
    bytes = utf8.encode(body);
  } else if (body is List<int>) {
    bytes = body;
  } else {
    throw ArgumentError.value(body, 'body', 'must be a String or bytes');
  }
  final mac = Hmac(sha256, utf8.encode(secret));
  final expected =
      base64.encode(mac.convert([...utf8.encode('$timestamp.'), ...bytes]).bytes);
  final comma = signature.indexOf(',');
  final provided =
      (comma >= 0 ? signature.substring(comma + 1) : signature).trim();
  // Constant time once the lengths match.
  var diff = expected.length == provided.length ? 0 : 1;
  if (diff == 0) {
    for (var i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ provided.codeUnitAt(i);
    }
  }
  if (diff != 0) {
    throw InvalidSignatureException(
        'best-tempmail: webhook signature does not match');
  }
  if (tolerance > Duration.zero) {
    final t = int.tryParse(timestamp.trim());
    if (t == null) {
      throw InvalidSignatureException(
          'best-tempmail: timestamp is not a unix time');
    }
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if ((now - t).abs() > tolerance.inSeconds) {
      throw InvalidSignatureException(
          'best-tempmail: timestamp outside the tolerance');
    }
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw InvalidSignatureException('best-tempmail: body is not JSON');
  }
  if (decoded is Map<String, Object?>) return decoded;
  throw InvalidSignatureException('best-tempmail: body is not a JSON object');
}

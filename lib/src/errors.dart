/// Base class of every error this library throws.
class TempMailException implements Exception {
  /// Creates an error with [message].
  TempMailException(this.message);

  /// What went wrong.
  final String message;

  @override
  String toString() => message;
}

/// The API answered with a non-2xx status.
class ApiException extends TempMailException {
  /// Creates an API error.
  ApiException(this.status, this.serverMessage,
      {this.requestId, this.retryAfter, this.upgrade})
      : super(_describe(status, serverMessage, requestId, retryAfter, upgrade));

  /// The HTTP status.
  final int status;

  /// The server's own message.
  final String serverMessage;

  /// The request id, for support.
  final String? requestId;

  /// Seconds, from the Retry-After header.
  final int? retryAfter;

  /// Where to upgrade, when a plan limit was hit.
  final String? upgrade;

  /// True for 404.
  bool get isNotFound => status == 404;

  /// True for 429.
  bool get isRateLimited => status == 429;

  static String _describe(
      int status, String msg, String? rid, int? retry, String? upgrade) {
    final sb = StringBuffer('best-tempmail: $status');
    if (msg.isNotEmpty) sb.write(': $msg');
    if (retry != null) sb.write(' (retry after ${retry}s)');
    if (upgrade != null) sb.write(' (see $upgrade)');
    if (rid != null) sb.write(' [request $rid]');
    return sb.toString();
  }
}

/// No matching message arrived within the timeout.
class NoMessageException extends TempMailException {
  /// Creates the error.
  NoMessageException(super.message);
}

/// A message arrived, but no code or action link could be found in it.
class ExtractionException extends TempMailException {
  /// Creates the error.
  ExtractionException(super.message, {this.messageId, this.confidence});

  /// The message that was read.
  final String? messageId;

  /// The extractor's confidence.
  final String? confidence;
}

/// A webhook delivery failed verification.
class InvalidSignatureException extends TempMailException {
  /// Creates the error.
  InvalidSignatureException(super.message);
}

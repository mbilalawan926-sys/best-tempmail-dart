import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'errors.dart';
import 'models.dart';

/// The library version, sent in the User-Agent.
const String version = '1.0.0';

/// The production API.
const String defaultBaseUrl = 'https://api.best-tempmail.com/v1';

const int _maxServerWait = 50;
const Duration _pollInterval = Duration(seconds: 2);
const int _defaultBackoff = 5; // seconds, when a 429 inside a wait gives no Retry-After
const int _maxBackoff = 30; // a longer Retry-After is a real limit: it is thrown

/// Percent-encodes all but unreserved characters, so `@` and `+` survive a path.
String esc(String value) {
  const hex = '0123456789ABCDEF';
  final sb = StringBuffer();
  for (final b in utf8.encode(value)) {
    final isUnreserved = (b >= 0x41 && b <= 0x5A) ||
        (b >= 0x61 && b <= 0x7A) ||
        (b >= 0x30 && b <= 0x39) ||
        b == 0x2D ||
        b == 0x2E ||
        b == 0x5F ||
        b == 0x7E;
    if (isUnreserved) {
      sb.writeCharCode(b);
    } else {
      sb
        ..write('%')
        ..write(hex[b >> 4])
        ..write(hex[b & 15]);
    }
  }
  return sb.toString();
}

/// One HTTP answer: status, headers and raw body.
class RawResponse {
  /// Creates a response.
  RawResponse(this.status, this.body, this.headers);

  /// The HTTP status.
  final int status;

  /// The body as received.
  final List<int> body;

  /// Response headers, lower-cased names.
  final Map<String, String> headers;
}

/// Client for the best-tempmail API.
///
/// ```dart
/// final client = TempMailClient(apiKey: Platform.environment['BTM_API_KEY']);
/// await client.withInbox((inbox) async {
///   await signUp(inbox.address);
///   final code = await client.waitForCode(inbox.address,
///       filters: const Filters(subject: 'verify'));
/// });
/// ```
class TempMailClient {
  /// Creates a client. Without [apiKey] the free tier applies. [requestTimeout]
  /// is one HTTP request; keep it above 55 seconds, the longest a long poll holds.
  TempMailClient({
    String? apiKey,
    String baseUrl = defaultBaseUrl,
    this.requestTimeout = const Duration(seconds: 90),
    HttpClient? httpClient,
  })  : _apiKey = (apiKey == null || apiKey.isEmpty) ? null : apiKey,
        baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _http = httpClient ?? HttpClient() {
    _http.connectionTimeout ??= const Duration(seconds: 30);
  }

  final String? _apiKey;
  final HttpClient _http;

  /// The API base URL, without a trailing slash.
  final String baseUrl;

  /// Timeout for one HTTP request.
  final Duration requestTimeout;

  /// Never contains the key: test output and CI logs are not private.
  @override
  String toString() =>
      'TempMailClient($baseUrl, key=${_apiKey == null ? 'none' : 'set'})';

  /// Closes the underlying HTTP client.
  void close() => _http.close(force: true);

  // ------------------------------------------------------------------- http

  /// The plain HTTP layer. Throws [ApiException] for any non-2xx answer.
  Future<RawResponse> request(
    String method,
    String path, {
    List<MapEntry<String, String>> query = const [],
    Map<String, Object?>? body,
  }) async {
    var url = baseUrl + path;
    if (query.isNotEmpty) {
      url += '?${query.map((e) => '${esc(e.key)}=${esc(e.value)}').join('&')}';
    }
    RawResponse res;
    try {
      res = await _send(method, Uri.parse(url), body).timeout(requestTimeout);
    } on TimeoutException {
      throw TempMailException(
          'best-tempmail: $method $path: no answer within ${requestTimeout.inSeconds}s');
    } on SocketException catch (e) {
      throw TempMailException('best-tempmail: $method $path: ${e.message}');
    } on HttpException catch (e) {
      throw TempMailException('best-tempmail: $method $path: ${e.message}');
    }
    if (res.status < 200 || res.status > 299) {
      final raw = utf8.decode(res.body, allowMalformed: true);
      Map<String, Object?>? p;
      try {
        final j = jsonDecode(raw);
        if (j is Map<String, Object?>) p = j;
      } on FormatException {
        p = null;
      }
      var msg = _str(p, 'error') ?? _str(p, 'message');
      if (msg == null) {
        msg = raw.trim();
        if (msg.length > 200) msg = '${msg.substring(0, 200)}...';
      }
      final rid = _str(p, 'request_id') ?? res.headers['x-request-id'];
      final ra = res.headers['retry-after']?.trim();
      final retry =
          (ra != null && RegExp(r'^\d+$').hasMatch(ra)) ? int.parse(ra) : null;
      throw ApiException(res.status, msg,
          requestId: rid, retryAfter: retry, upgrade: _str(p, 'upgrade'));
    }
    return res;
  }

  Future<RawResponse> _send(
      String method, Uri uri, Map<String, Object?>? body) async {
    final req = await _http.openUrl(method, uri);
    req.followRedirects = false;
    req.headers.set('accept', 'application/json');
    req.headers.set('user-agent', 'best-tempmail-dart/$version');
    final key = _apiKey;
    if (key != null) req.headers.set('x-api-key', key);
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      req.headers.contentType = ContentType.json;
      req.contentLength = bytes.length;
      req.add(bytes);
    } else {
      req.contentLength = 0;
    }
    final res = await req.close();
    final collected = BytesBuilder(copy: false);
    await for (final chunk in res) {
      collected.add(chunk);
    }
    final headers = <String, String>{};
    res.headers.forEach((name, values) {
      headers[name.toLowerCase()] = values.join(', ');
    });
    return RawResponse(res.statusCode, collected.takeBytes(), headers);
  }

  Future<Map<String, Object?>> _call(
    String method,
    String path, {
    List<MapEntry<String, String>> query = const [],
    Map<String, Object?>? body,
  }) async {
    final res = await request(method, path, query: query, body: body);
    final raw = utf8.decode(res.body, allowMalformed: true);
    if (raw.trim().isEmpty) return <String, Object?>{};
    Object? v;
    try {
      v = jsonDecode(raw);
    } on FormatException {
      throw TempMailException(
          'best-tempmail: $method $path returned something that is not JSON');
    }
    if (v is Map<String, Object?>) return v;
    throw TempMailException(
        'best-tempmail: $method $path did not return an object');
  }

  // ---------------------------------------------------------------- inboxes

  /// Creates an inbox. Every option is optional.
  Future<Inbox> createInbox(
      {String? username, String? domain, int? lifetimeMinutes}) async {
    final body = <String, Object?>{};
    if (username != null && username.isNotEmpty) body['username'] = username;
    if (domain != null && domain.isNotEmpty) body['domain'] = domain;
    if (lifetimeMinutes != null && lifetimeMinutes > 0) {
      body['lifetime_minutes'] = lifetimeMinutes;
    }
    final j =
        await _call('POST', '/inboxes', body: body.isEmpty ? null : body);
    final inbox = Inbox.fromJson(j);
    if (inbox == null) {
      throw TempMailException(
          'best-tempmail: inbox created but the response carried no address');
    }
    return inbox;
  }

  /// Creates up to 50 inboxes at once (paid plans).
  Future<Map<String, Object?>> createInboxes(int count, {String? domain}) {
    if (count < 1 || count > 50) {
      throw RangeError.range(count, 1, 50, 'count');
    }
    final body = <String, Object?>{'count': count};
    if (domain != null && domain.isNotEmpty) body['domain'] = domain;
    return _call('POST', '/inboxes/bulk', body: body);
  }

  /// An inbox's details.
  Future<Map<String, Object?>> getInbox(String address) =>
      _call('GET', '/inboxes/${esc(address)}');

  /// Deleting an inbox that is already gone is not an error.
  Future<void> deleteInbox(String address) async {
    try {
      await _call('DELETE', '/inboxes/${esc(address)}');
    } on ApiException catch (e) {
      if (e.status != 404) rethrow;
    }
  }

  /// The domains new inboxes can use.
  Future<List<String>> getDomains() async {
    final d = (await _call('GET', '/domains'))['domains'];
    if (d is List) return d.whereType<String>().toList();
    return <String>[];
  }

  /// Creates an inbox, runs [fn], and deletes the inbox afterwards even if [fn] throws.
  Future<T> withInbox<T>(FutureOr<T> Function(Inbox inbox) fn,
      {String? username, String? domain}) async {
    final inbox = await createInbox(username: username, domain: domain);
    try {
      return await fn(inbox);
    } finally {
      try {
        await deleteInbox(inbox.address);
      } on Object {
        // best effort
      }
    }
  }

  // --------------------------------------------------------------- messages

  /// Lists messages. Filters run on the server and combine with AND.
  Future<MessageList> listMessages(
    String address, {
    Filters filters = const Filters(),
    int? limit,
    int? offset,
    String? order,
  }) async {
    final q = <MapEntry<String, String>>[];
    if (limit != null) {
      if (limit < 1 || limit > 200) throw RangeError.range(limit, 1, 200, 'limit');
      q.add(MapEntry('limit', '$limit'));
    }
    if (offset != null) {
      if (offset < 0 || offset > 5000) {
        throw RangeError.range(offset, 0, 5000, 'offset');
      }
      q.add(MapEntry('offset', '$offset'));
    }
    if (order != null && order.isNotEmpty) {
      if (order != 'newest' && order != 'oldest') {
        throw ArgumentError.value(order, 'order', 'must be newest or oldest');
      }
      q.add(MapEntry('order', order));
    }
    q.addAll(filters.toQuery());
    return MessageList.fromJson(
        await _call('GET', '/inboxes/${esc(address)}/messages', query: q));
  }

  /// The full message: text, html, headers, attachments.
  Future<Map<String, Object?>> getMessage(String address, String id) async {
    final j = await _call('GET', '/inboxes/${esc(address)}/messages/${esc(id)}');
    final m = j['message'];
    return m is Map<String, Object?> ? m : j;
  }

  /// The verification code found in a message: code, confidence, candidates.
  Future<Map<String, Object?>> getOtp(String address, String id) =>
      _call('GET', '/inboxes/${esc(address)}/messages/${esc(id)}/otp');

  /// The links found in a message, with the call-to-action as `action_url`.
  Future<Map<String, Object?>> getLinks(String address, String id) =>
      _call('GET', '/inboxes/${esc(address)}/messages/${esc(id)}/links');

  /// One attachment's bytes.
  Future<List<int>> downloadAttachment(
      String address, String id, int index) async {
    if (index < 0) throw RangeError.value(index, 'index', 'must not be negative');
    final res = await request(
        'GET', '/inboxes/${esc(address)}/messages/${esc(id)}/attachments/$index');
    return res.body;
  }

  // ------------------------------------------------------------------ waits

  /// Waits for a message. Looks at mail that ALREADY arrived first: the long
  /// poll signals mail arriving and cannot see a message that landed before
  /// the call. With a filter it polls the listing, because the long poll cannot
  /// filter. The timeout is the caller's, across as many requests as it takes.
  Future<MessageSummary> waitForMessage(
    String address, {
    Duration timeout = const Duration(seconds: 60),
    Filters filters = const Filters(),
  }) async {
    final q = filters.toQuery();
    final filtered = q.isNotEmpty;
    q.add(const MapEntry('limit', '1'));
    final path = '/inboxes/${esc(address)}';
    final clock = Stopwatch()..start();
    int leftMs() => timeout.inMilliseconds - clock.elapsedMilliseconds;

    // A short 429 inside a wait (for example too many waits open on one key)
    // means "try again in a moment", not "give up". Longer limits still throw.
    // Null after pausing when the server said it was busy.
    Future<Map<String, Object?>?> attempt(
        String p, List<MapEntry<String, String>> query) async {
      try {
        return await _call('GET', p, query: query);
      } on ApiException catch (e) {
        final pause = e.retryAfter ?? _defaultBackoff;
        if (e.status != 429 || pause > _maxBackoff) rethrow;
        final left = leftMs();
        if (left > 0) {
          await Future<void>.delayed(
              Duration(milliseconds: left < pause * 1000 ? left : pause * 1000));
        }
        return null;
      }
    }

    final first = await attempt('$path/messages', q);
    if (first != null) {
      final page = MessageList.fromJson(first);
      if (page.messages.isNotEmpty) return page.messages.first;
    }

    while (leftMs() > 0) {
      final left = leftMs();
      if (filtered) {
        await Future<void>.delayed(left < _pollInterval.inMilliseconds
            ? Duration(milliseconds: left)
            : _pollInterval);
        final j = await attempt('$path/messages', q);
        if (j != null) {
          final page = MessageList.fromJson(j);
          if (page.messages.isNotEmpty) return page.messages.first;
        }
      } else {
        var secs = (left / 1000).ceil();
        if (secs > _maxServerWait) secs = _maxServerWait;
        if (secs < 1) secs = 1;
        final w = await attempt('$path/wait', [MapEntry('timeout', '$secs')]);
        if (w == null || w['timed_out'] == true) continue;
        final m = w['message'];
        if (m is Map<String, Object?>) {
          final s = MessageSummary.fromJson(m);
          if (s != null) return s;
        }
      }
    }
    final waited = (clock.elapsedMilliseconds / 1000).toStringAsFixed(1);
    throw NoMessageException(
        'best-tempmail: no matching message arrived at $address within ${waited}s');
  }

  /// Waits for a message and returns the full code extraction.
  Future<Map<String, Object?>> waitForOtp(String address,
      {Duration timeout = const Duration(seconds: 60),
      Filters filters = const Filters()}) async {
    final m = await waitForMessage(address, timeout: timeout, filters: filters);
    return getOtp(address, m.id);
  }

  /// Throws [ExtractionException] rather than returning an empty code.
  Future<String> waitForCode(String address,
      {Duration timeout = const Duration(seconds: 60),
      Filters filters = const Filters()}) async {
    final r = await waitForOtp(address, timeout: timeout, filters: filters);
    final code = _str(r, 'code');
    if (code != null && code.isNotEmpty) return code;
    final id = _str(r, 'message_id');
    throw ExtractionException(
        'best-tempmail: message $id arrived but no verification code could be extracted from it',
        messageId: id,
        confidence: _str(r, 'confidence'));
  }

  /// Waits for a message and returns its main call-to-action link.
  Future<String> waitForActionUrl(String address,
      {Duration timeout = const Duration(seconds: 60),
      Filters filters = const Filters()}) async {
    final m = await waitForMessage(address, timeout: timeout, filters: filters);
    final l = await getLinks(address, m.id);
    final url = _str(l, 'action_url');
    if (url != null && url.isNotEmpty) return url;
    final id = _str(l, 'message_id');
    throw ExtractionException(
        'best-tempmail: message $id arrived but no clear call-to-action link was found in it',
        messageId: id,
        confidence: _str(l, 'confidence'));
  }

  /// The key's plan and remaining quota.
  Future<Map<String, Object?>> getUsage() => _call('GET', '/usage');

  /// Whether the API is up.
  Future<Map<String, Object?>> getHealth() => _call('GET', '/health');
}

String? _str(Map<String, Object?>? o, String k) {
  final v = o?[k];
  return v is String ? v : null;
}

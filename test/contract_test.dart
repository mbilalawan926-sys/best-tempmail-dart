// Contract tests against tool/mock_server.py (start it first):
//   python3 tool/mock_server.py 8765 &
//   dart test
import 'dart:convert';
import 'dart:io';

import 'package:best_tempmail/best_tempmail.dart';
import 'package:test/test.dart';

final mock = Platform.environment['BTM_MOCK_URL'] ?? 'http://127.0.0.1:8765';
const addr = 'nepu+signup@linsal.site';
const key = 'test-key-0000';
final raw = HttpClient();
final c = TempMailClient(apiKey: key, baseUrl: '$mock/v1');

Future<String> _http(String method, String url, [String? body]) async {
  final req = await raw.openUrl(method, Uri.parse(url));
  if (body != null) {
    final b = utf8.encode(body);
    req.headers.contentType = ContentType.json;
    req.contentLength = b.length;
    req.add(b);
  }
  final res = await req.close();
  return utf8.decodeStream(res);
}

Future<void> reset(List<Map<String, Object?>> routes) async {
  await _http('POST', '$mock/__mock/reset', jsonEncode({'routes': routes}));
}

Future<List<Map<String, Object?>>> requests() async {
  final j = jsonDecode(await _http('GET', '$mock/__mock/requests')) as List;
  return j.cast<Map<String, Object?>>();
}

Map<String, Object?> q(Map<String, Object?> r) =>
    (r['query'] as Map).cast<String, Object?>();
Map<String, Object?> h(Map<String, Object?> r) =>
    (r['headers'] as Map).cast<String, Object?>();

Future<int> waits() async =>
    (await requests()).where((r) => (r['path'] as String).endsWith('/wait')).length;

Map<String, Object?> resp(int status,
    {Object? json, String? text, Map<String, String>? headers}) {
  final m = <String, Object?>{'status': status};
  if (json != null) m['json'] = json;
  if (text != null) m['text'] = text;
  if (headers != null) m['headers'] = headers;
  return m;
}

Map<String, Object?> route(
        String method, String suffix, List<Map<String, Object?>> responses) =>
    {'method': method, 'path_suffix': suffix, 'responses': responses};

const summary = <String, Object?>{
  'id': 'm1',
  'from': 'Shop <no@shop.com>',
  'subject': 'Your code',
  'date': '2026-12-27T10:00:00.000Z',
  'has_attachments': false,
  'to': addr,
};

Map<String, Object?> listing(List<Map<String, Object?>> msgs) => resp(200, json: {
      'messages': msgs,
      'has_more': false,
      'scanned': msgs.length,
      'scan_limit_reached': false,
    });

Future<void> refuse(List<Map<String, Object?>> msgs) => reset([
      route('GET', '/wait', [resp(500, text: 'this mock refuses the long poll')]),
      route('GET', '/otp', [
        resp(200, json: {'message_id': 'm1', 'code': '482913', 'confidence': 'high'})
      ]),
      route('GET', '/messages', [listing(msgs)]),
    ]);

Future<E> throwsOf<E extends Object>(Future<Object?> Function() fn) async {
  try {
    await fn();
  } on E catch (e) {
    return e;
  } catch (e) {
    fail('expected $E, got ${e.runtimeType}: $e');
  }
  fail('expected $E, nothing was thrown');
}

void main() {
  test('1 createInbox sends no body when nothing is set, only set fields otherwise',
      () async {
    await reset([
      route('POST', '/inboxes', [
        resp(201, json: {'address': 'a@b.site'})
      ])
    ]);
    expect((await c.createInbox()).address, 'a@b.site');
    await c.createInbox(domain: 'linsal.site', lifetimeMinutes: 60);
    final r = await requests();
    expect(r[0]['body'], '');
    expect(jsonDecode(r[1]['body'] as String),
        {'domain': 'linsal.site', 'lifetime_minutes': 60});
  });

  test('2 plus-addressed address survives the path', () async {
    await reset([
      route('GET', '', [
        resp(200, json: {'address': addr})
      ])
    ]);
    await c.getInbox(addr);
    expect((await requests())[0]['raw_path'], '/v1/inboxes/nepu%2Bsignup%40linsal.site');
  });

  test('3 delete: 404 is success, 500 is not', () async {
    await reset([
      route('DELETE', '', [
        resp(404, json: {'error': 'gone'})
      ])
    ]);
    await c.deleteInbox(addr);
    await reset([
      route('DELETE', '', [
        resp(500, json: {'error': 'boom'})
      ])
    ]);
    await throwsOf<ApiException>(() => c.deleteInbox(addr));
  });

  test('4 list sends every filter and nothing else', () async {
    await reset([route('GET', '/messages', [listing([])])]);
    await c.listMessages(addr,
        filters: const Filters(
          from: 'github',
          subject: 'verify',
          q: 'confirm',
          to: '+signup',
          body: 'click',
          excludeFrom: 'news',
          excludeSubject: 'welcome',
          attachmentName: 'invoice',
          attachmentType: 'pdf',
          hasAttachments: false,
          hasCode: true,
          hasLink: false,
          since: '2026-12-27T10:00:00Z',
          until: '2026-12-28T00:00:00Z',
        ),
        limit: 20,
        offset: 40,
        order: 'oldest');
    expect(q((await requests())[0]), {
      'limit': '20',
      'offset': '40',
      'order': 'oldest',
      'from': 'github',
      'subject': 'verify',
      'q': 'confirm',
      'to': '+signup',
      'body': 'click',
      'exclude_from': 'news',
      'exclude_subject': 'welcome',
      'attachment_name': 'invoice',
      'attachment_type': 'pdf',
      'has_attachments': 'false',
      'has_code': 'true',
      'has_link': 'false',
      'since': '2026-12-27T10:00:00Z',
      'until': '2026-12-28T00:00:00Z',
    });
    await throwsOf<RangeError>(() => c.listMessages(addr, limit: 0));
    await throwsOf<ArgumentError>(() => c.listMessages(addr, order: 'sideways'));
    await reset([route('GET', '/messages', [listing([])])]);
    await c.listMessages(addr, filters: const Filters(subject: ''));
    expect(q((await requests())[0]), isEmpty);
  });

  test('5 getMessage reads the nested message and attachment shape', () async {
    await reset([
      route('GET', '/m1', [
        resp(200, json: {
          'success': true,
          'message': {
            'id': 'm1',
            'text': 'hi',
            'attachments': [
              {
                'index': 0,
                'filename': 'a.pdf',
                'mime': 'application/pdf',
                'size': 1234,
                'downloadable': false,
                'requires_plan': 'pro',
              }
            ],
          },
        })
      ])
    ]);
    final m = await c.getMessage(addr, 'm1');
    expect(m['text'], 'hi');
    expect(((m['attachments'] as List)[0] as Map)['mime'], 'application/pdf');
  });

  test('6 guard: the mock really refuses the long poll', () async {
    await refuse([]);
    await throwsOf<ApiException>(
        () => c.waitForMessage(addr, timeout: const Duration(seconds: 1)));
  });

  test('7 REGRESSION waitForMessage finds mail that had already arrived', () async {
    await refuse([summary]);
    expect((await c.waitForMessage(addr, timeout: const Duration(seconds: 5))).id,
        'm1');
    expect(await waits(), 0);
  });

  test('8 REGRESSION waitForCode finds mail that had already arrived', () async {
    await refuse([summary]);
    expect(await c.waitForCode(addr, timeout: const Duration(seconds: 5)), '482913');
    expect(await waits(), 0);
  });

  test('9 unfiltered wait long-polls when the inbox is empty', () async {
    await reset([
      route('GET', '/wait', [
        resp(200, json: {'message': summary})
      ]),
      route('GET', '/messages', [listing([])]),
    ]);
    expect((await c.waitForMessage(addr, timeout: const Duration(seconds: 5))).id,
        'm1');
    final w = (await requests())
        .where((r) => (r['path'] as String).endsWith('/wait'))
        .toList();
    expect(w, hasLength(1));
    expect(q(w[0])['timeout'], '5');
  });

  test('10 filtered wait never long-polls', () async {
    await reset([
      route('GET', '/wait', [resp(500, text: 'no')]),
      route('GET', '/messages', [
        listing([]),
        listing([summary])
      ]),
    ]);
    final m = await c.waitForMessage(addr,
        timeout: const Duration(seconds: 10),
        filters: const Filters(subject: 'code', hasCode: true));
    expect(m.id, 'm1');
    final last = q((await requests()).last);
    expect(last['subject'], 'code');
    expect(last['has_code'], 'true');
    expect(last['limit'], '1');
    expect(await waits(), 0);
  });

  test('11 honours the timeout across several long polls', () async {
    await reset([
      route('GET', '/wait', [
        resp(200, json: {'message': null, 'timed_out': true})
      ]),
      route('GET', '/messages', [listing([])]),
    ]);
    final sw = Stopwatch()..start();
    await throwsOf<NoMessageException>(
        () => c.waitForMessage(addr, timeout: const Duration(milliseconds: 2500)));
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(2400));
    expect(await waits(), greaterThan(1));
  });

  test('12 waitForCode throws when no code could be extracted', () async {
    await reset([
      route('GET', '/otp', [
        resp(200, json: {'message_id': 'm1', 'code': null, 'confidence': 'none'})
      ]),
      route('GET', '/messages', [
        listing([summary])
      ]),
    ]);
    final e = await throwsOf<ExtractionException>(
        () => c.waitForCode(addr, timeout: const Duration(seconds: 2)));
    expect(e.messageId, 'm1');
  });

  test('13 API error carries status, message, request id and retry-after',
      () async {
    await reset([
      route('GET', '/usage', [
        resp(429,
            json: {'error': 'Slow down.', 'request_id': 'req_1'},
            headers: {'Retry-After': '30'})
      ])
    ]);
    var e = await throwsOf<ApiException>(c.getUsage);
    expect(e.status, 429);
    expect(e.retryAfter, 30);
    expect(e.requestId, 'req_1');
    expect(e.toString(), contains('429: Slow down.'));
    await reset([
      route('GET', '/health', [
        resp(502,
            text: '<html>Bad Gateway</html>', headers: {'X-Request-ID': 'edge-9'})
      ])
    ]);
    e = await throwsOf<ApiException>(c.getHealth);
    expect(e.toString(), contains('Bad Gateway'));
    expect(e.requestId, 'edge-9');
  });

  test('14 sends the key, keyless sends none, the key is never printable',
      () async {
    await reset([
      route('GET', '/usage', [
        resp(200, json: {'plan': 'free'})
      ])
    ]);
    await c.getUsage();
    await TempMailClient(baseUrl: '$mock/v1').getUsage();
    final r = await requests();
    expect(h(r[0])['x-api-key'], key);
    expect(h(r[1]).containsKey('x-api-key'), isFalse);
    expect(h(r[0])['user-agent'] as String, startsWith('best-tempmail-dart/'));
    expect(c.toString(), isNot(contains(key)));
  });

  test('16 a short 429 during a wait pauses and keeps waiting; a long one throws',
      () async {
    await reset([
      route('GET', '/wait', [
        resp(429,
            json: {'error': 'Too many concurrent wait requests.'},
            headers: {'Retry-After': '1'}),
        resp(200, json: {'message': summary}),
      ]),
      route('GET', '/messages', [listing([])]),
    ]);
    final sw = Stopwatch()..start();
    expect((await c.waitForMessage(addr, timeout: const Duration(seconds: 10))).id,
        'm1');
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(900));
    expect(await waits(), 2);
    await reset([
      route('GET', '/wait', [
        resp(429,
            json: {'error': 'Daily limit reached.'},
            headers: {'Retry-After': '3600'})
      ]),
      route('GET', '/messages', [listing([])]),
    ]);
    sw
      ..reset()
      ..start();
    final e = await throwsOf<ApiException>(
        () => c.waitForMessage(addr, timeout: const Duration(seconds: 10)));
    expect(e.status, 429);
    expect(sw.elapsedMilliseconds, lessThan(2000));
  });

  test('15 verifies webhook signatures', () {
    const body =
        '{"event":"message.received","timestamp":1766829600,"address":"a@b.site","message":{"id":"m1","subject":"Hi"}}';
    const sig = 'v1,EQb7/NtzC0YwoxYyuSJqowVb4/YJYDvErWCVykNThJM=';
    final ev = verifyWebhook('whsec_test', '1766829600', sig, body,
        tolerance: Duration.zero);
    expect((ev['message'] as Map)['subject'], 'Hi');
    verifyWebhook('whsec_test', '1766829600', sig.substring(3), utf8.encode(body),
        tolerance: Duration.zero);
    expect(
        () => verifyWebhook(
            'whsec_test', '1766829600', sig, body.replaceAll('Hi', 'Ho'),
            tolerance: Duration.zero),
        throwsA(isA<InvalidSignatureException>()));
    expect(() => verifyWebhook('whsec_test', '1766829600', sig, body),
        throwsA(isA<InvalidSignatureException>()));
    expect(
        () => verifyWebhook('other', '1766829600', sig, body,
            tolerance: Duration.zero),
        throwsA(isA<InvalidSignatureException>()));
  });
}

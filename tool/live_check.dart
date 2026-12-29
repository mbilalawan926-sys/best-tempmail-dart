// Checks this package against the real API. Needs BTM_API_KEY. Exits 1 on any failure.
//   dart run tool/live_check.dart
import 'dart:io';

import 'package:best_tempmail/best_tempmail.dart';

var fails = 0;

Future<void> check(String name, Future<String?> Function() fn) async {
  try {
    final d = await fn();
    stdout.writeln('PASS  $name${d != null ? '  ($d)' : ''}');
  } catch (e) {
    fails++;
    stdout.writeln('FAIL  $name: $e');
  }
}

Future<void> timesOut(Future<Object?> f) async {
  try {
    await f;
  } on NoMessageException {
    return;
  }
  throw StateError('no timeout');
}

Future<void> main() async {
  final key = Platform.environment['BTM_API_KEY'] ?? '';
  if (key.isEmpty) {
    stderr.writeln(
        'BTM_API_KEY is not set; refusing to run a live check that would test nothing.');
    exit(1);
  }
  final c = TempMailClient(apiKey: key);
  await check('usage', () async => 'plan ${(await c.getUsage())['plan']}');
  await check('key not printable', () async {
    if (c.toString().contains(key)) throw StateError('leaked');
    return null;
  });
  final addr = (await c.createInbox()).address;
  await check('create inbox', () async => addr);
  await check('domains', () async {
    if ((await c.getDomains()).isEmpty) throw StateError('empty');
    return null;
  });
  await check('every filter accepted', () async {
    await c.listMessages(addr,
        filters: const Filters(from: 'a', to: '+x', hasCode: true),
        limit: 5,
        order: 'oldest');
    return null;
  });
  await check('filtered wait times out', () async {
    await timesOut(c.waitForMessage(addr,
        timeout: const Duration(seconds: 3),
        filters: const Filters(subject: 'never')));
    return null;
  });
  await check('unfiltered wait honours 60s', () async {
    final sw = Stopwatch()..start();
    await timesOut(c.waitForMessage(addr, timeout: const Duration(seconds: 60)));
    final s = sw.elapsedMilliseconds / 1000;
    if (s < 59) throw StateError('gave up early');
    return 'waited ${s.toStringAsFixed(0)}s';
  });
  await check('delete', () async {
    await c.deleteInbox(addr);
    return null;
  });
  await check('delete again', () async {
    await c.deleteInbox(addr);
    return null;
  });
  c.close();
  stdout.writeln(fails > 0 ? '\n$fails FAILED' : '\nALL PASSED');
  exit(fails > 0 ? 1 : 0);
}

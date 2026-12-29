// Creates an inbox, waits for a verification code, and cleans up.
//   BTM_API_KEY=... dart run example/best_tempmail_example.dart
import 'dart:io';

import 'package:best_tempmail/best_tempmail.dart';

Future<void> main() async {
  final client = TempMailClient(apiKey: Platform.environment['BTM_API_KEY']);
  try {
    await client.withInbox((inbox) async {
      stdout.writeln('Sign up with ${inbox.address}, then send the code there.');
      final code = await client.waitForCode(inbox.address,
          timeout: const Duration(seconds: 120),
          filters: const Filters(hasCode: true));
      stdout.writeln('Code: $code');
    });
  } on NoMessageException {
    stdout.writeln('Nothing arrived in time.');
  } finally {
    client.close();
  }
}

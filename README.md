# best_tempmail

Disposable email inboxes for automated tests. Create a throwaway address, wait for the email, and get the verification code or the link to click.

Dart 3, on the VM (Flutter integration tests, server code, scripts). Uses `dart:io`, so not for the web.

## Install

```sh
dart pub add dev:best_tempmail
```

## Use

```dart
import 'dart:io';
import 'package:best_tempmail/best_tempmail.dart';

final client = TempMailClient(apiKey: Platform.environment['BTM_API_KEY']);

await client.withInbox((inbox) async {      // deleted afterwards, even if this throws
  await signUp(inbox.address);
  final code = await client.waitForCode(inbox.address,
      filters: const Filters(subject: 'verify'));
  await submitCode(code);
});
```

Get a key at [best-tempmail.com/api](https://best-tempmail.com/api). Without one the free tier applies.

These are real addresses on real domains that receive genuine internet mail, so a test can sign up to a third-party service and get through its email verification. Not an SMTP sandbox.

## Waiting for mail

```dart
final msg = await client.waitForMessage(address,
    timeout: const Duration(seconds: 90),
    filters: const Filters(from: 'github', hasCode: true));
final code = await client.waitForCode(address);
final url = await client.waitForActionUrl(address,
    filters: const Filters(subject: 'confirm'));
```

What the waits do right:

1. **They look at mail that already arrived before waiting.** The long-poll endpoint signals mail *arriving* and cannot see a message that landed before the call. The tests use a mock that refuses the long poll and fail if this check is removed.
2. **With a filter they poll the listing instead**, because the long poll cannot filter.
3. **The timeout is yours.** A 120-second timeout makes as many 50-second polls as it takes.
4. **A brief "too busy" (429 with a short Retry-After) pauses and keeps waiting.** A long Retry-After, such as a daily limit, is thrown at once.

`waitForCode` throws `ExtractionException` if the mail held no code, rather than returning an empty string.

## Searching an inbox

```dart
final page = await client.listMessages(address,
    filters: const Filters(
      from: 'github', subject: 'verify', q: 'confirm your email',
      to: '+signup', body: 'click below',
      excludeFrom: 'newsletter', excludeSubject: 'welcome',
      attachmentName: 'invoice', attachmentType: 'pdf',
      hasAttachments: true, hasCode: true, hasLink: true,
      since: '2026-12-27T10:00:00Z',
    ),
    limit: 50,
    order: 'oldest');
```

Filters run on the server and combine with AND. Empty values are left out.

## Everything else

```dart
await client.createInbox(domain: 'linsal.site', lifetimeMinutes: 120);
await client.createInboxes(20);                 // paid plans, one per parallel test
await client.getInbox(address);
await client.deleteInbox(address);              // safe to call twice
await client.getDomains();
await client.getMessage(address, id);           // text, html, attachments
await client.downloadAttachment(address, id, 0);
await client.getOtp(address, id);               // code, confidence, candidates
await client.getLinks(address, id);
await client.getUsage();
client.close();
```

Typed results keep every field the API sent in `raw`.

## Webhooks

```dart
final event = verifyWebhook(secret,
    request.headers.value(timestampHeader),
    request.headers.value(signatureHeader),
    rawBodyBytes);
```

Pass the raw body exactly as received. It throws `InvalidSignatureException` on a bad signature or a timestamp more than five minutes off.

## Errors

All implement `TempMailException`. `ApiException` has `status`, `serverMessage`, `requestId`, `retryAfter`, `isNotFound` and `isRateLimited`. `NoMessageException` means nothing matched in time. Printing the client never shows your key.

## Development

```sh
python3 tool/mock_server.py 8765 &
dart test                         # against the mock
dart run tool/live_check.dart     # real API, needs BTM_API_KEY
```

MIT licensed.

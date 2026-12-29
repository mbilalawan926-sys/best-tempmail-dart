/// Disposable email inboxes for automated tests: create a real address, wait
/// for the signup email, and get the verification code or the link to click.
library;

export 'src/client.dart'
    show TempMailClient, RawResponse, version, defaultBaseUrl, esc;
export 'src/errors.dart';
export 'src/models.dart';
export 'src/webhooks.dart';

/// Search filters, all optional. Strings match case-insensitively; empty
/// strings are left out.
class Filters {
  /// Creates filters.
  const Filters({
    this.from,
    this.subject,
    this.q,
    this.to,
    this.body,
    this.excludeFrom,
    this.excludeSubject,
    this.attachmentName,
    this.attachmentType,
    this.hasAttachments,
    this.hasCode,
    this.hasLink,
    this.since,
    this.until,
  });

  /// Sender contains.
  final String? from;

  /// Subject contains.
  final String? subject;

  /// Anywhere in the message.
  final String? q;

  /// Recipient contains, for example `+signup`.
  final String? to;

  /// Body contains.
  final String? body;

  /// Sender does not contain.
  final String? excludeFrom;

  /// Subject does not contain.
  final String? excludeSubject;

  /// An attachment's file name contains.
  final String? attachmentName;

  /// An attachment's type contains, for example `pdf`.
  final String? attachmentType;

  /// Has, or has no, attachments.
  final bool? hasAttachments;

  /// A verification code was found, or not.
  final bool? hasCode;

  /// A link was found, or not.
  final bool? hasLink;

  /// ISO 8601 time, or a message id: only mail newer than it.
  final String? since;

  /// ISO 8601 time: only mail older than it.
  final String? until;

  /// The query pairs these filters send.
  List<MapEntry<String, String>> toQuery() {
    final out = <MapEntry<String, String>>[];
    void text(String k, String? v) {
      if (v == null || v.isEmpty) return;
      if (v.length > 200) {
        throw ArgumentError.value(v, k, 'longer than 200 characters');
      }
      out.add(MapEntry(k, v));
    }

    void flag(String k, bool? v) {
      if (v != null) out.add(MapEntry(k, v ? 'true' : 'false'));
    }

    text('from', from);
    text('subject', subject);
    text('q', q);
    text('to', to);
    text('body', body);
    text('exclude_from', excludeFrom);
    text('exclude_subject', excludeSubject);
    text('attachment_name', attachmentName);
    text('attachment_type', attachmentType);
    flag('has_attachments', hasAttachments);
    flag('has_code', hasCode);
    flag('has_link', hasLink);
    text('since', since);
    text('until', until);
    return out;
  }
}

String? _s(Map<String, Object?> m, String k) {
  final v = m[k];
  return v is String ? v : null;
}

/// An inbox. [raw] holds every field the API returned.
class Inbox {
  /// Creates an inbox.
  const Inbox(this.address, this.createdAt, this.expiresAt, this.raw);

  /// The email address.
  final String address;

  /// When it was created (ISO 8601).
  final String? createdAt;

  /// When it expires (ISO 8601).
  final String? expiresAt;

  /// Every field the API returned.
  final Map<String, Object?> raw;

  /// Null when the JSON carries no address.
  static Inbox? fromJson(Map<String, Object?> j) {
    final a = _s(j, 'address');
    if (a == null || a.isEmpty) return null;
    return Inbox(a, _s(j, 'created_at'), _s(j, 'expires_at'), j);
  }

  @override
  String toString() => 'Inbox($address)';
}

/// One message in a listing. [raw] holds every field the API returned.
class MessageSummary {
  /// Creates a summary.
  const MessageSummary(this.id, this.from, this.to, this.subject, this.date,
      this.hasAttachments, this.raw);

  /// The message id.
  final String id;

  /// The sender.
  final String? from;

  /// The recipient.
  final String? to;

  /// The subject.
  final String? subject;

  /// When it arrived (ISO 8601).
  final String? date;

  /// Whether it carries attachments.
  final bool hasAttachments;

  /// Every field the API returned.
  final Map<String, Object?> raw;

  /// Null when the JSON carries no id.
  static MessageSummary? fromJson(Map<String, Object?> m) {
    final id = _s(m, 'id');
    if (id == null) return null;
    return MessageSummary(id, _s(m, 'from'), _s(m, 'to'), _s(m, 'subject'),
        _s(m, 'date'), m['has_attachments'] == true, m);
  }

  @override
  String toString() => 'MessageSummary($id, $subject)';
}

/// A page of messages.
class MessageList {
  /// Creates a page.
  const MessageList(this.messages, this.hasMore, this.raw);

  /// The messages on this page.
  final List<MessageSummary> messages;

  /// Whether more messages follow.
  final bool hasMore;

  /// Every field the API returned.
  final Map<String, Object?> raw;

  /// Reads a listing.
  static MessageList fromJson(Map<String, Object?> j) {
    final out = <MessageSummary>[];
    final arr = j['messages'];
    if (arr is List) {
      for (final x in arr) {
        if (x is Map<String, Object?>) {
          final s = MessageSummary.fromJson(x);
          if (s != null) out.add(s);
        }
      }
    }
    return MessageList(out, j['has_more'] == true, j);
  }
}

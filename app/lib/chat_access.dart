part of 'services.dart';

/// Short-lived read authority. It is deliberately separate from the
/// persisted transcript and from the permission to propose changes.
class ChatReadSession {
  ChatReadSession(this.book, this.thread, this.destination, this.epoch)
    : _day = today;
  final LedgerBook book;
  final String thread, destination;
  final int epoch;
  final DateTime _day;
  final _grants = <ChatGrant>[];
  ChatFocus? focus;

  bool matches(
    LedgerBook ledger,
    String conversation,
    String scope,
    int privacyEpoch,
  ) =>
      identical(book, ledger) &&
      thread == conversation &&
      destination == scope &&
      epoch == privacyEpoch &&
      _day == today;

  void clear() {
    _grants.clear();
    focus = null;
  }

  Iterable<ChatGrant> grantsFor(ChatRequest request) =>
      _grants.reversed.where((grant) => grant.covers(book.revision, request));

  void allow({
    required DaySpan? period,
    required Set<ChatField> fields,
    required ChatDetails? details,
    required int limit,
    required bool conversation,
  }) {
    if (fields.isEmpty || limit < 1 || limit > maxChatDetails) {
      throw ArgumentError('Invalid ledger access scope');
    }
    if (_grants.length >= 12) _grants.removeAt(0);
    _grants.add(
      ChatGrant._(
        book.revision,
        period,
        Set.unmodifiable(fields),
        fields.contains(ChatField.details) ? details : null,
        limit,
        conversation,
      ),
    );
  }
}

class ChatGrant {
  ChatGrant._(
    this.revision,
    this.period,
    this.fields,
    this.details,
    this.limit,
    this.conversation,
  );
  final int revision, limit;
  final DaySpan? period;
  final Set<ChatField> fields;
  final ChatDetails? details;
  final bool conversation;

  bool coversRows(ChatDetails? next) {
    if (next == null) return true;
    final prior = details;
    if (prior == null ||
        (prior.subject != next.subject &&
            (prior.subject.isNotEmpty || prior.rows.length < prior.count)) ||
        prior.count < next.count) {
      return false;
    }
    final seen = prior.rows.toSet();
    if (prior.notes && !next.notes) {
      for (final row in prior.rows) {
        seen.add(row.split(' · 备注：').first);
      }
    }
    return next.rows.every(seen.contains);
  }

  bool covers(int currentRevision, ChatRequest request) =>
      conversation ||
      (revision == currentRevision &&
          fields.containsAll(request.fields) &&
          (request.period == null ||
              period != null &&
                  period!.contains(request.period!.start) &&
                  period!.contains(request.period!.end)));
}

part of 'services.dart';

/// A saved message only participates in the thread and endpoint the user
/// sent it to. Legacy messages and local answers have no destination stamp.
String conversationScope(OnlineServices service, {String? modelId}) {
  final a = service.assistant;
  if (modelId == null) return a.consent;
  return (
    providerId: a.providerId,
    title: a.title,
    root: a.root,
    model: modelId,
  ).consent;
}

// Display history is separated from permission to include a turn in a prompt.
// A local answer offered in an online conversation stays visible there but
// never receives an audience stamp. Old books store only source / audience.
class ChatArchive {
  ChatArchive(Iterable<Json> records) {
    for (final row in records) {
      final online = isOnline(row);
      final id = row['conversation'];
      // Older local queries shared one conversation. Give each a stable
      // identity for browsing without changing the user's stored records.
      final single = !online && row['online'] == null;
      _rows.add(
        single || id is! String
            ? {
                ...row,
                'online': online,
                'conversation': single ? 'local:legacy:${_rows.length}' : '',
              }
            : row,
      );
    }
  }
  final _rows = <Json>[];
  static bool isOnline(Json row) {
    final explicit = row['online'];
    if (explicit is bool) return explicit;
    final source = row['source'];
    return row['audience'] != null ||
        source is String && source.isNotEmpty && source != '本机';
  }

  Iterable<Json> inMode(bool online) =>
      _rows.where((row) => isOnline(row) == online);

  void clear({bool? online}) {
    _rows.removeWhere((row) => online == null || isOnline(row) == online);
  }

  void add(Json row) {
    final online = isOnline(row);
    _rows.add(row);
    var excess = inMode(online).length - 100;
    if (excess > 0) {
      _rows.removeWhere((item) {
        if (excess <= 0 || isOnline(item) != online) return false;
        excess--;
        return true;
      });
    }
  }

  List<Json> snapshot() => List<Json>.of(_rows);
}

List<String> conversationTurns(
  Iterable<Json> rows,
  String thread,
  String scope,
) {
  String excerpt(String s, int limit) {
    final chars = s.runes.take(limit + 1).toList();
    return chars.length > limit
        ? '${String.fromCharCodes(chars.take(limit))}…'
        : s;
  }

  final candidates = rows
      .where(
        (e) =>
            ChatArchive.isOnline(e) &&
            e['conversation'] == thread &&
            e['audience'] == scope &&
            e['ask'] is String &&
            e['reply'] is String &&
            !resemblesApiKey(e['ask']) &&
            !resemblesApiKey(e['reply']),
      )
      .toList();
  return [
    for (final e in candidates.skip(math.max(0, candidates.length - 10)))
      '问 · ${excerpt(e['ask'], 200)}\n答 · ${excerpt(e['reply'], 440)}',
  ];
}

const detailLimits = [25, 100, 300];

/// Resolve subjects locally, never let a model supply a new search term.
/// Only the selected rows are materialised for transmission.
class ChatDetails {
  const ChatDetails(this.rows, this.count, this.subject);
  final List<String> rows;
  final int count;
  final String subject;

  String get label => [
    subject.isEmpty ? '期间收支' : '筛选：$subject',
    '共 $count 笔',
    if (count > rows.length) '仅最近 ${rows.length} 笔',
  ].join(' · ');

  static ChatDetails select(
    LedgerBook book,
    String question,
    SpendingIndex stats,
    DaySpan span, {
    int limit = 25,
  }) {
    final s = question.toLowerCase();
    final (account, cat) = book.questionTargets(s);
    final shop = book.questionMerchant(s, account, cat);
    final subject = [
      if (account != null) account.name,
      if (shop.isNotEmpty) shop else if (cat != null) cat.name,
    ].join(' · ');
    final cap = detailLimits.contains(limit) ? limit : 25;
    final rows = <String>[];
    int count = 0;
    for (final e in stats.rows(span)) {
      if (!e.counts || !book.matchesSubject(e, account, cat, shop)) continue;
      count++;
      if (rows.length < cap) {
        rows.add(
          '${stamp(dateAt(e.day))} · ${book.labelOf(e)} · ${e.title} · ${e.amount(false)}',
        );
      }
    }
    return ChatDetails(rows, count, subject);
  }
}

List<String> sharedRows(
  LedgerBook book,
  String question,
  SpendingIndex stats, {
  DaySpan? requested,
}) {
  final span = requested ?? book.questionPeriodIfValid(question);
  return span == null
      ? const []
      : ChatDetails.select(book, question, stats, span).rows;
}

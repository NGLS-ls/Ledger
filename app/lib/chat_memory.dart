part of 'services.dart';

/// A saved message only participates in the thread and endpoint the user
/// sent it to. Legacy messages and local answers have no destination stamp.
String conversationScope(OnlineServices service) => sha256
    .convert(
      utf8.encode(
        jsonEncode([service.providerId, service.scope, service.model]),
      ),
    )
    .toString();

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

List<String> sharedRows(
  LedgerBook book,
  String question,
  SpendingIndex stats, {
  DaySpan? requested,
}) {
  final span = requested ?? book.questionPeriodIfValid(question);
  if (span == null) return const [];
  return [
    for (final e in stats.rows(span).where((e) => e.counts).take(25))
      '${stamp(dateAt(e.day))} · ${book.labelOf(e)} · ${e.title} · ${e.amount(false)}',
  ];
}

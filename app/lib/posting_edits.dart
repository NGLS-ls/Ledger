part of 'book.dart';

typedef ReviewRow = ({Entry before, Entry after});

/// Shared accounting boundary for search selection and agent suggestions.
/// Each caller retains its own authorization and selection policy.
class PostingEdits {
  PostingEdits(this.book);
  final LedgerBook book;
  int _indexVersion = -1;
  final _advances = <String>{};
  bool eligible(Entry e) {
    if (_indexVersion != book.revision) {
      _advances.clear();
      for (final row in book.records.values) {
        if (row._origin case final source?) _advances.add(source.id);
      }
      _indexVersion = book.revision;
    }
    return e.counts &&
        e.occurrence.isEmpty &&
        e.link.isEmpty &&
        !book.hasRefunds(e) &&
        !_advances.contains(e.id);
  }

  bool visible(Category c) =>
      !c.hidden &&
      (c.parent.isEmpty || book.category(c.parent)?.hidden == false);

  Entry changed(Entry e, {String? categoryId, bool? exclude}) {
    if (!eligible(e) || book.records[e.id] != e) {
      throw const FormatException('流水已变化或有关联记录');
    }
    var next = e;
    if (categoryId != null) {
      final c = book.category(categoryId);
      if (c == null || !visible(c) || c.income != e.income) {
        throw const FormatException('分类与收支不符');
      }
      if (book.categoryKey(e) != categoryId) {
        next = e.copy(kind: c.icon, categoryId: c.id, subtype: c.name);
      }
    }
    if (exclude != null) {
      if (e.income) throw const FormatException('收入不占用预算');
      if (e.excludeBudget != exclude) next = next.copy(excludeBudget: exclude);
    }
    return next;
  }

  List<ReviewRow> preview(
    Iterable<Entry> rows, {
    String? categoryId,
    bool? exclude,
  }) {
    final changes = <ReviewRow>[];
    for (final row in rows) {
      final next = changed(row, categoryId: categoryId, exclude: exclude);
      if (!identical(row, next)) changes.add((before: row, after: next));
    }
    return changes;
  }

  void commit(List<ReviewRow> pending, int version) {
    if (pending.isEmpty || version != book.revision) {
      throw const FormatException('账本已变动');
    }
    for (final row in pending) {
      if (row.before.id != row.after.id || !eligible(row.before)) {
        throw const FormatException('记录已失效');
      }
    }
    final before = pending.map((r) => r.before).toList();
    final after = pending.map((r) => r.after).toList();
    book._checkBatch(after, remove: before, historical: true);
    for (final e in before) {
      book._detach(e);
    }
    for (final e in after) {
      book._insert(e);
    }
  }
}

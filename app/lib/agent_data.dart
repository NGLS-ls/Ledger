part of 'book.dart';

typedef ReviewRow = ({Entry before, Entry after});

/// Capabilities are scoped to one foreground connection and one book instance.
class LedgerReview {
  LedgerReview(this.book, {required this.details});
  final LedgerBook book;
  final bool details;
  final _seen = <String, Entry>{};
  List<ReviewRow> _pending = const [];
  List<ReviewRow> get pending => _pending;
  int _version = -1;
  String state = 'idle';

  Never _invalid() => throw const FormatException('请核对请求参数和权限');
  int _indexVersion = -1;
  final _advances = <String>{};
  bool _eligible(Entry e) {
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

  bool _visible(Category c) =>
      !c.hidden &&
      (c.parent.isEmpty || book.category(c.parent)?.hidden == false);

  Map<String, dynamic> request(String method, Map<String, dynamic> args) {
    if (method == 'status' && args.isEmpty) {
      return {'state': state, 'pending': pending.length, 'details': details};
    }
    if (method == 'categories' && args.isEmpty && details) {
      return {
        'categories': [
          for (final c in book.categories)
            if (_visible(c))
              {
                'id': c.id,
                'name': c.name,
                'parent': c.parent,
                'flow': c.income ? 'income' : 'expense',
              },
        ],
      };
    }
    if (method == 'propose' && details) {
      if (args.length != 1 || pending.isNotEmpty || state == 'saving') {
        _invalid();
      }
      final edits = args['changes'];
      if (edits is! List || edits.isEmpty || edits.length > 20) _invalid();
      final seen = <String>{};
      final result = <ReviewRow>[];
      for (final edit in edits) {
        if (edit is! Map<String, dynamic> ||
            edit.keys.any(
              (k) => !const {'id', 'category', 'excludeBudget'}.contains(k),
            )) {
          _invalid();
        }
        final e = _seen[edit['id']];
        if (e == null ||
            !identical(book.records[e.id], e) ||
            !seen.add(e.id) ||
            !_eligible(e)) {
          _invalid();
        }
        var next = e;
        if (edit.containsKey('category')) {
          final id = edit['category'];
          if (id is! String) _invalid();
          final c = book.category(id);
          if (c == null || !_visible(c) || c.income != e.income) _invalid();
          if (book.categoryKey(e) != id) {
            next = e.copy(kind: c.icon, categoryId: id, subtype: c.name);
          }
        }
        if (edit.containsKey('excludeBudget')) {
          final value = edit['excludeBudget'];
          if (value is! bool || e.income) _invalid();
          if (value != e.excludeBudget) next = next.copy(excludeBudget: value);
        }
        if (identical(e, next)) _invalid();
        result.add((before: e, after: next));
      }
      _pending = List.unmodifiable(result);
      _version = book.revision;
      state = 'awaiting_phone';
      return {'state': state, 'pending': pending.length};
    }
    final list = method == 'entries' && details;
    if (!list && method != 'summary') _invalid();
    if (args.keys.any(
      (k) => k != 'start' && k != 'end' && !(list && k == 'offset'),
    )) {
      _invalid();
    }
    int date(String key) {
      final value = args[key];
      if (value is! String) _invalid();
      return parseDate(value) ?? _invalid();
    }

    final start = date('start'), end = date('end');
    if (end < start || end - start > 366) _invalid();
    final rows = book.all.where(
      (e) => e.counts && e.day >= start && e.day <= end,
    );
    if (list) {
      final offset = args.containsKey('offset') ? args['offset'] : 0;
      if (offset is! int || offset < 0 || offset > 150000) _invalid();
      final page = rows.skip(offset).take(31).toList();
      final result = <Map<String, dynamic>>[];
      for (final e in page.take(30)) {
        final editable = _eligible(e);
        if (editable) {
          if (_seen.length >= 600) _seen.remove(_seen.keys.first);
          _seen[e.id] = e;
        }
        result.add({
          'id': e.id,
          'date': stamp(dateAt(e.day)),
          'title': e.title,
          'flow': e.flow.name,
          if (e.isRefund) 'refundOf': e.refundOf,
          'category': book.categoryKey(e),
          'label': book.labelOf(e),
          'nativeMinor': e.raw,
          'unit': e.unit,
          'editable': editable,
          'excludeBudget': e.excludeBudget,
        });
      }
      return {'entries': result, 'next': page.length > 30 ? offset + 30 : null};
    }
    final income = <Entry>[],
        expenses = <Entry>[],
        groups = <String, List<Entry>>{};
    int missing = 0, estimated = 0;
    for (final e in rows) {
      if (book.postedValue(e) == null) {
        missing++;
        continue;
      }
      if (book.estimatesPosted(e)) estimated++;
      (e.income ? income : expenses).add(e);
      if (!e.income) (groups[book.rootLabel(e)] ??= []).add(e);
    }
    return {
      'unit': book.base,
      'incomeMinor': book.postedTotal(income),
      'expenseMinor': book.postedTotal(expenses),
      'byCategoryMinor': groups.map((k, v) => MapEntry(k, book.postedTotal(v))),
      'unpriced': missing,
      'estimated': estimated,
    };
  }

  void reject() {
    _pending = const [];
    state = 'rejected';
  }

  // No call from request() can reach this path. Validate the entire batch
  // before touching any indexes, keeping exact amounts and booked rates.
  void acceptOnPhone() {
    if (pending.isEmpty || _version != book.revision) {
      throw const FormatException('账本已变动');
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
    _pending = const [];
    _seen.clear();
    state = 'saving';
  }
}

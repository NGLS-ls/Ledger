import 'dart:math' as math;

import 'book.dart';
import 'period.dart';

/// A stable group key is independent of its rank, its colour and its current
/// label. In particular, two accounts with the same display name stay apart.
class StudioGroup {
  StudioGroup(
    this.id,
    this.name,
    this.rows,
    this.value, {
    this.more = const [],
  });
  static const rest = '*:other';
  final String id, name;
  final Entries rows;
  final int value;
  final List<StudioGroup> more;
  bool get aggregate => id == rest;
}

class StudioBin {
  const StudioBin(this.span, this.paid, this.received, this.net);
  final DaySpan span;
  final int paid, received, net;
  int amount(int view) => view == 2
      ? net
      : view == 1
      ? received
      : paid;
}

DaySpan? previousStudioSpan(DaySpan span, int mode) {
  int shift(int d, int months) {
    final original = dateAt(d);
    final dest = DateTime(original.year, original.month + months);
    final last = DateTime(dest.year, dest.month + 1, 0).day;
    return dayOffset(
      DateTime(dest.year, dest.month, math.min(original.day, last)),
    );
  }

  if (mode == 0) return span.previous.start < firstDay ? null : span.previous;
  final months = mode == 1 ? -1 : -12;
  final a = shift(span.start, months), b = shift(span.end, months);
  return a < firstDay || b >= span.start ? null : DaySpan(a, b);
}

/// Group small slices without ever losing the selected category when the
/// window moves and its rank falls. The combined side is valued once.
List<StudioGroup> visibleStudioGroups(
  LedgerBook book,
  List<StudioGroup> all,
  String? selected, {
  int limit = 5,
}) {
  if (all.length <= limit) return all;
  final chosen = all.indexWhere((g) => g.id == selected);
  final major = all.take(limit - 1).toList();
  if (chosen >= limit - 1) major[limit - 2] = all[chosen];
  final ids = major.map((g) => g.id).toSet();
  final tail = all.where((g) => !ids.contains(g.id)).toList();
  final rows = tail.expand((g) => g.rows).toList();
  major.add(
    StudioGroup(
      StudioGroup.rest,
      '其他',
      rows,
      book.postedTotal(rows),
      more: tail,
    ),
  );
  return major;
}

class StudioComparison {
  const StudioComparison(
    this.previous,
    this.value,
    this.difference,
    this.missing,
    this.estimates,
    this.count,
  );
  final DaySpan? previous;
  final int value, difference, missing, estimates, count;
}

/// Bounded lazily computed results for one revision and one settled period.
/// There are no futures that can repaint the previous window after a drag.
class StudioSeries {
  StudioSeries(this.book, SpendingIndex numbers, this.days, this.view)
    : stats = numbers.forBook(book);
  final LedgerBook book;
  final SpendingIndex stats;
  final DaySpan days;
  final int view;
  Flow? get flow => view == 2
      ? null
      : view == 0
      ? Flow.expense
      : Flow.income;
  late final Entries rows = stats.rows(days, flow: flow);
  late final int total = value(days);
  int value(DaySpan span) =>
      view == 2 ? stats.net(span) : stats.sum(span, view);
  late final PriceCoverage prices = stats.coverage(days, flow: flow);
  int get missing => prices.missing;
  int get estimates => prices.estimated;
  final _compares = <int, StudioComparison>{};
  final _groups = <int, List<StudioGroup>>{};
  final _buckets = <int, List<StudioBin>>{};

  StudioComparison comparison(int mode) => _compares.putIfAbsent(mode, () {
    final previous = previousStudioSpan(days, mode);
    if (previous == null) return const StudioComparison(null, 0, 0, 0, 0, 0);
    final values = stats.rows(previous, flow: flow);
    final oldPrices = stats.coverage(previous, flow: flow);
    final difference = view == 2
        ? stats
              .change(days, previous, flow: Flow.income)
              .minus(stats.change(days, previous, flow: Flow.expense))
              .value
        : stats.change(days, previous, flow: flow!).value;
    return StudioComparison(
      previous,
      value(previous),
      difference,
      oldPrices.missing,
      oldPrices.estimated,
      values.length,
    );
  });

  String categoryOf(Entry item) {
    final key = book.categoryKey(item);
    final category = book.category(key);
    return category != null && category.parent.isNotEmpty
        ? category.parent
        : key;
  }

  String groupId(Entry e, int dimension) {
    if (dimension == 2) return 'a:${e.account}';
    if (dimension == 1) {
      // This ledger has no merchant UUID. Use the actual title and its
      // category rather than silently merging homonyms in unrelated trades.
      final label = e.title.trim();
      return 'm:${label.length}:$label:${categoryOf(e)}';
    }
    return 'c:${categoryOf(e)}';
  }

  String groupName(Entry e, int dimension) {
    if (dimension == 2) return book.nameOf(e.account);
    if (dimension == 1) return e.title.trim().isEmpty ? '未填商户' : e.title.trim();
    return book.rootLabel(e);
  }

  List<StudioGroup> groups(int dimension) => _groups.putIfAbsent(dimension, () {
    if (view == 2) return const [];
    final record = <String, Entries>{};
    for (final item in rows) {
      (record[groupId(item, dimension)] ??= []).add(item);
    }
    final labels = <String, int>{};
    for (final group in record.values) {
      final name = groupName(group.first, dimension);
      labels[name] = (labels[name] ?? 0) + 1;
    }
    final result = <StudioGroup>[];
    for (final pair in record.entries) {
      final e = pair.value.first;
      final name = groupName(e, dimension);
      final duplicate = labels[name]! > 1;
      final suffix = dimension == 1
          ? book.rootLabel(e)
          : dimension == 2
          ? book.card(e.account)?.tail ?? ''
          : book.labelOf(e);
      final distinct = duplicate
          ? '$name · ${suffix.isNotEmpty ? suffix : 1 + result.length}'
          : name;
      result.add(
        StudioGroup(
          pair.key,
          distinct,
          pair.value,
          book.postedTotal(pair.value),
        ),
      );
    }
    result.sort((a, b) {
      final v = b.value.compareTo(a.value);
      return v == 0 ? a.id.compareTo(b.id) : v;
    });
    return result;
  });

  /// Keep partial first/last buckets, e.g. an accounting year filtered
  /// from a payroll date. Every day belongs to exactly one bar.
  List<StudioBin> bins({int columns = 32}) => _buckets.putIfAbsent(columns, () {
    final list = <StudioBin>[];
    final start = dateAt(days.start), end = dateAt(days.end);
    final months = (end.year - start.year) * 12 + end.month - start.month + 1;
    final useMonths = columns <= 32 && days.length > columns && months >= 5;
    final stride = math.max(
      1,
      ((useMonths ? months : days.length) / columns).ceil(),
    );
    int d = days.start;
    while (d <= days.end) {
      final next = useMonths ? dayOffset(monthOf(d, stride)) : d + stride;
      final range = DaySpan(d, math.min(days.end, next - 1));
      list.add(
        StudioBin(
          range,
          stats.sum(range, 0),
          stats.sum(range, 1),
          stats.net(range),
        ),
      );
      d = next;
    }
    return list;
  });

  /// Show change of mix using the leading categories plus all remaining
  /// entries. Values are never inferred from the painting of the bars.
  late final List<StudioGroup> stackedGroups = visibleStudioGroups(
    book,
    groups(0),
    null,
    limit: 4,
  );
  late final List<List<int>> stacks = _stack();
  List<List<int>> _stack() {
    if (view == 2) return const [];
    final units = bins();
    final sections = stackedGroups;
    final result = List.generate(
      units.length,
      (_) => List.generate(sections.length, (_) => FenTotal()),
    );
    for (int j = 0; j < sections.length; j++) {
      int i = units.length - 1;
      // The Other section concatenates several individually ordered lists.
      // A binary search also handles out-of-order items in that section.
      for (final e in sections[j].rows) {
        if (!units[i].span.contains(e.day)) {
          int a = 0, b = units.length - 1;
          while (a < b) {
            final m = (a + b) >>> 1;
            if (units[m].span.end < e.day) {
              a = m + 1;
            } else {
              b = m;
            }
          }
          i = a;
        }
        result[i][j].add(e, reporting: book);
      }
    }
    return result.map((v) => v.map((n) => n.value).toList()).toList();
  }
}

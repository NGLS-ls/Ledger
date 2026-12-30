part of 'main.dart';

/// The original due occurrence is used for editing. Keep a separate annual
/// amount in its original currency so the entire group is rounded only once.
typedef ProjectedBill = ({Entry due, int annual, int nativeYear, bool priced});

extension _ProjectionAmounts on Iterable<ProjectedBill> {
  Iterable<Entry> get annualInputs => map(
    (p) =>
        p.due.copy(nativeAmount: p.nativeYear, fen: p.annual, quoted: p.priced),
  );
}

/// The classic calendar and receipts can send an arbitrary interval. Keep
/// that exact range until the reader explicitly chooses week, month or year.
class ClassicStatement {
  ClassicStatement(
    this.book,
    SpendingIndex source,
    this.span, {
    this.flow = Flow.expense,
  }) : stats = source.forBook(book);
  final LedgerBook book;
  final SpendingIndex stats;
  final DaySpan span;
  final Flow flow;

  late final Period? period = _kind();
  late final DateTime start = dateAt(span.start);
  late final DateTime end = dateAt(span.end);
  bool get incoming => flow == Flow.income;
  String get direction => incoming ? '收入' : '支出';
  String get noun => switch (period) {
    Period.week => '周',
    Period.year => '年',
    Period.month => '月',
    _ => '期',
  };
  late final int paid = stats.sum(span, 0);
  late final int received = stats.sum(span, 1);
  late final int net = stats.net(span);
  int get total => incoming ? received : paid;
  late final Entries rows = stats.rows(span, flow: flow);
  late final Entries transfers = stats.rows(span, flow: Flow.transfer);
  late final List<SpendingGroup> categories = book.groupSpending(
    rows,
    book.rootLabel,
    posted: true,
  );
  late final List<SpendingGroup> shops = book.groupSpending(
    rows,
    (e) => e.title,
    posted: true,
  );
  late final List<CurrencyTotal> units = book.byUnit(rows, posted: true);
  late final int covered = _covered();
  int get daily => (total / covered).round();
  late final List<TrendBin> bins = _bins();
  late final DaySpan? previous = _previous();
  late final Entries before = previous == null
      ? <Entry>[]
      : stats.rows(previous!, flow: flow);
  late final int prior = previous == null
      ? 0
      : stats.sum(previous!, incoming ? 1 : 0);
  late final FenTotal difference = stats.change(span, previous, flow: flow);
  late final List<Comparison> changes = book.changes(
    rows,
    before,
    posted: true,
  );
  late final BudgetStatus budget = book.postedBudget(
    weekly: period == Period.week,
    anchor: span.contains(0) ? 0 : span.start,
  );
  late final Map<String, int> capSpending = book.allocations(
    budget.span,
    posted: true,
  );
  late final List<ProjectedBill> fixed = _fixed();
  bool get missingPrices => fixed.any((p) => !p.priced);
  late final int annual = book.costOf(fixed.annualInputs, target: book.base);
  late final int monthly = book.costOf(
    fixed.annualInputs,
    divisor: 12,
    target: book.base,
  );
  bool get regularMonth => span == Period.month.at(span.start);
  int get anchor => span.contains(0) ? 0 : span.start;

  Period? _kind() {
    for (final p in [Period.year, Period.month, Period.week]) {
      if (span ==
          book.rangeFor(p, anchor: span.start).within(firstDay, lastDay)) {
        return p;
      }
    }
    if (regularMonth) return Period.month;
    return null;
  }

  int _covered() {
    // Do not charge a new book for the empty days before its first entry.
    final oldest = stats.source.reversed.where((e) => e.counts).firstOrNull;
    final first = math.max(span.start, oldest?.day ?? span.start);
    final last = math.min(0, span.end);
    return math.max(1, last - first + 1);
  }

  String get label {
    if (period == Period.year) return '${start.year}年';
    if (period == Period.month && regularMonth) {
      return '${start.year == today.year ? '' : '${start.year}年'}${start.month}月';
    }
    if (period == Period.week || period == Period.month) {
      if (start.year == end.year && start.month == end.month) {
        return span.label;
      }
      final years = start.year != end.year;
      return '${years || start.year != today.year ? '${start.year}年' : ''}${shortDate(start)} – ${years ? '${end.year}年' : ''}${shortDate(end)}';
    }
    return span.label;
  }

  String get comparisonName =>
      '上$noun${span.contains(0) && span.end > 0 ? '同期' : ''}';

  String get headline {
    if (period == Period.month && regularMonth || period == Period.year) {
      return '$label$direction';
    }
    if (period == Period.week) {
      if (span.contains(0)) return '本周$direction';
      if (span == book.rangeFor(Period.week, shift: -1)) return '上周$direction';
      if (span == book.rangeFor(Period.week, shift: 1)) return '下周$direction';
      return '该周$direction';
    }
    return '本期$direction';
  }

  DaySpan? shifted(int delta) {
    if (delta < 0 && span.start <= firstDay ||
        delta > 0 && span.end >= lastDay) {
      return null;
    }
    final result = switch (period) {
      Period.month when regularMonth => Period.month.at(
        span.start,
        shift: delta,
      ),
      final Period p => book.rangeFor(p, anchor: span.start, shift: delta),
      _ => DaySpan(
        span.start + delta * span.length,
        span.end + delta * span.length,
      ),
    };
    if (result.end < firstDay || result.start > lastDay) return null;
    return result.within(firstDay, lastDay);
  }

  DaySpan? _previous() {
    final preceding = shifted(-1);
    if (preceding == null || !span.contains(0)) return preceding;
    // Match elapsed days only. A prior month may be shorter than this one.
    return DaySpan(
      preceding.start,
      math.min(preceding.end, preceding.start - span.start),
    );
  }

  List<TrendBin> _bins() {
    if (period == null) return book.trend(span, stats, target: book.base);
    final domains = <(DaySpan, String)>[];
    if (period == Period.week) {
      for (int i = span.start; i <= span.end; i++) {
        domains.add((
          DaySpan(i, i),
          i == 0 ? '今天' : week(dateAt(i)).substring(1),
        ));
      }
    } else if (period == Period.year) {
      for (int j = 1; j <= 12; j++) {
        domains.add((
          Period.month.at(dayOffset(DateTime(start.year, j))),
          '$j月',
        ));
      }
    } else {
      for (int i = -5; i <= 0; i++) {
        final d = shifted(i);
        if (d != null) domains.add((d, '${dateAt(d.start).month}月'));
      }
    }
    return [
      for (final (range, label) in domains)
        (
          label: label,
          range: range,
          paid: stats.sum(range, 0),
          received: stats.sum(range, 1),
          due: range.end < 0
              ? 0
              : book.scheduledExpense(
                  math.max(range.start, 0),
                  range.end,
                  target: book.base,
                ),
        ),
    ];
  }

  static final _annualCache =
      Expando<({int revision, DateTime epoch, List<ProjectedBill> items})>();

  List<ProjectedBill> _fixed() {
    final old = _annualCache[book];
    if (old != null && old.revision == book.revision && old.epoch == today) {
      return old.items;
    }
    final active = <ProjectedBill>[];
    // Compare complete months. A subscription that was just paid would
    // otherwise have only eleven debits left in a rolling 365-day window.
    final from = dayOffset(DateTime(today.year, today.month + 1));
    final end = math.min(
      lastDay,
      dayOffset(DateTime(today.year + 1, today.month + 1)) - 1,
    );
    if (from > end) return active;
    for (final p in book.plans.values) {
      if (p.paused || p.intent != Flow.expense || p.repeat == Repeat.once) {
        continue;
      }
      final due = book.nextDue(p);
      if (due == null) continue;
      var fallback = 0, nativeYear = 0;
      for (final e in book.occurrences(p, from, end)) {
        fallback += e.fen;
        nativeYear += e.raw;
      }
      if (nativeYear > 0) {
        final estimate = book.convert(nativeYear, p.unit);
        active.add((
          due: due,
          annual: estimate ?? fallback,
          nativeYear: nativeYear,
          priced: estimate != null,
        ));
      }
    }
    active.sort((a, b) => b.annual.compareTo(a.annual));
    final items = List<ProjectedBill>.unmodifiable(active);
    _annualCache[book] = (revision: book.revision, epoch: today, items: items);
    return items;
  }
}

extension _ClassicReport on _OverviewState {
  Widget classicReport() => _StatementPage(this);
}

class _StatementPage extends StatefulWidget {
  const _StatementPage(this.owner);
  final _OverviewState owner;
  @override
  State<_StatementPage> createState() => _StatementPageState();
}

class _StatementPageState extends State<_StatementPage> {
  _OverviewState get host => widget.owner;
  LedgerBook get book => host.book;
  _ReportSelection get window => host.window;
  bool get hidden => host.hidden;
  bool get still => host.reduce;
  bool get night => context.dark;
  Color get purple => night ? const Color(0xff868bf5) : const Color(0xff5e62d3);
  Color get green => night ? const Color(0xff55c58e) : const Color(0xff47af78);
  Color get good => night ? const Color(0xff56cc96) : const Color(0xff147849);
  Color get orange => night ? const Color(0xffff985b) : const Color(0xffba480c);
  Color get quiet => context.secondary;
  Color get outline => context.text.withValues(alpha: night ? .092 : .06);
  String money(int n) => hidden ? '••••' : cash(n, book.base);
  bool get byShop => window.dimension == 1;
  ClassicStatement? _snapshot;
  StudioSeries? _analysis;
  void updateStatement(VoidCallback change) => setState(change);
  int _revision = -1;

  // The report can be covered by several sheets when a receipt is edited.
  // A modal has its own route and does not rebuild along with the tab.
  final _sheetRevision = ValueNotifier(0);
  @override
  void didUpdateWidget(_StatementPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_revision == book.revision && identical(_snapshot?.book, book)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sheetRevision.value++;
    });
  }

  @override
  void dispose() {
    _sheetRevision.dispose();
    super.dispose();
  }

  ClassicStatement get report {
    final old = _snapshot;
    if (old == null ||
        old.span != window.span ||
        old.flow != window.flow ||
        _revision != book.revision ||
        !identical(old.book, book)) {
      _revision = book.revision;
      _analysis = null;
      return _snapshot = ClassicStatement(
        book,
        host.stats,
        window.span,
        flow: window.flow,
      );
    }
    return old;
  }

  void showSpan(DaySpan? span, {bool top = false}) {
    if (span == null || !mounted) return;
    host.change(() => window.reset(span.start, span.end, window.flow));
    if (top) host.toTop(3);
  }

  void choosePeriod(Period pick) {
    host.press();
    final current = report;
    final key = current.period == pick ? 0 : current.anchor;
    showSpan(book.rangeFor(pick, anchor: key).within(firstDay, lastDay));
  }

  Widget action(
    Widget child,
    VoidCallback? tap, {
    String? key,
    String? label,
    VoidCallback? hold,
  }) => Semantics(
    label: label,
    button: tap != null,
    child: GestureDetector(
      key: key == null ? null : Key(key),
      behavior: HitTestBehavior.opaque,
      onTap: tap,
      onLongPress: hold,
      child: child,
    ),
  );

  Widget text(
    String value,
    double size, {
    Color? color,
    FontWeight weight = FontWeight.w500,
    bool end = false,
    bool middle = false,
  }) => fitText(
    value,
    type(size, color: color, weight: weight),
    alignment: middle
        ? Alignment.center
        : end
        ? Alignment.centerRight
        : Alignment.centerLeft,
  );

  Widget paper(
    Widget child, {
    String? key,
    EdgeInsetsGeometry pad = const EdgeInsets.all(16),
    double gap = 14,
  }) => Padding(
    key: key == null ? null : Key(key),
    padding: EdgeInsets.fromLTRB(16, 0, 16, gap),
    child: CustomPaint(
      painter: night
          ? null
          : const _PaperShadows(
              24,
              BoxShadow(
                color: Color(0x0d28253d),
                blurRadius: 15,
                offset: Offset(0, 4),
              ),
              BoxShadow(
                color: Color(0x05000000),
                blurRadius: 2,
                offset: Offset(0, 1),
              ),
            ),
      child: Container(
        width: double.infinity,
        padding: pad,
        decoration: BoxDecoration(
          color: context.surface,
          borderRadius: BorderRadius.circular(24),
        ),
        child: child,
      ),
    ),
  );

  Widget rule() => CustomPaint(
    size: const Size(double.infinity, 1),
    painter: _StatementRule(quiet.withValues(alpha: .36)),
  );
  Widget iconFrame(IconData icon, Color color) => Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: color.withValues(alpha: night ? .17 : .12),
      borderRadius: BorderRadius.circular(13),
    ),
    child: Icon(icon, size: 21, color: color),
  );
  Widget next() => Icon(
    Icons.chevron_right_rounded,
    size: 19,
    color: quiet.withValues(alpha: .72),
  );
  Widget more(String caption, VoidCallback open, {String? key}) => action(
    Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: outline,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(child: text(caption, 14.5, weight: strong, middle: true)),
          const SizedBox(width: 3),
          next(),
        ],
      ),
    ),
    open,
    key: key,
  );

  @override
  Widget build(BuildContext context) {
    final r = report;
    final top = night ? const Color(0xff231f37) : const Color(0xffe4e2f6);
    final body = night ? const Color(0xff0c0c0e) : const Color(0xfff2f2f6);
    final ideas = hidden ? const <ClassicInsight>[] : host._ideas.items;
    final seeking = _revealAdvice[host] == true;
    if (seeking) {
      _revealAdvice[host] = null;
      if (ideas.isNotEmpty) _focusAdvice();
    }
    if (host.studio) return studioReport(ideas, seeking);
    final layout = <Widget Function()>[
      header,
      summary,
      if (!window.custom && !r.incoming && r.period == Period.month)
        monthlyBudget,
      trend,
      breakdown,
      if (r.units.length > 1 ||
          r.units.any((e) => e.code != book.base || e.notQuoted > 0))
        currenciesCard,
      if (r.transfers.isNotEmpty) transfers,
      if (!r.incoming && r.fixed.isNotEmpty) fixed,
      if (ideas.isNotEmpty) ...[
        _adviceTitle,
        for (final idea in ideas) () => _adviceCard(idea),
        _adviceFooter,
      ],
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, body, body],
          stops: const [0, .72, 1],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: ListView.builder(
          key: const PageStorageKey('classic-report'),
          controller: host.pages[3],
          // Build the target for one frame only. Keep both normal scrolling
          // and large books lazy, even with hundreds of future renewals.
          scrollCacheExtent: seeking
              ? const ScrollCacheExtent.pixels(4200)
              : null,
          padding: EdgeInsets.only(
            bottom: 104 + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: layout.length,
          itemBuilder: (ctx, index) => layout[index](),
        ),
      ),
    );
  }

  Widget header() {
    final r = report;
    final periods = [Period.week, Period.month, Period.year];
    final custom = window.custom || r.period == null;
    final before = r.shifted(-1), after = r.shifted(1);
    double drag = 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        children: [
          Row(
            children: [
              const SizedBox(width: 7),
              Expanded(child: text('报告', 34, weight: FontWeight.w800)),
              _StatementChoice(
                ['自选', '周', '月', '年'],
                custom ? 0 : periods.indexOf(r.period ?? Period.quarter) + 1,
                (i) {
                  if (i != 0) {
                    choosePeriod(periods[i - 1]);
                    return;
                  }
                  if (custom) {
                    chooseStudioPeriod();
                    return;
                  }
                  host.tick();
                  updateStatement(() {
                    window.custom = true;
                    window.chosenPeriod = null;
                  });
                },
                width: math.min(213, MediaQuery.sizeOf(context).width * .59),
                reduce: still,
                tag: 'report',
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (custom)
            Container(
              decoration: BoxDecoration(
                color: context.surface,
                borderRadius: BorderRadius.circular(23),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: _StudioWindow(
                key: const Key('g-window'),
                host: host,
                choice: window.currentRange,
                reset: window.openingRange,
                revision: window.revision,
                changed: commitRange,
                open: chooseStudioPeriod,
                view: window.view,
              ),
            )
          else
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) => drag = 0,
              onHorizontalDragUpdate: (d) => drag += d.delta.dx,
              onHorizontalDragEnd: (d) {
                final v = d.velocity.pixelsPerSecond.dx;
                if (drag.abs() > 40 || v.abs() > 340) {
                  showSpan((v.abs() > 340 ? v : drag) < 0 ? after : before);
                }
              },
              child: Row(
                children: [
                  ActionIcon(
                    Icons.chevron_left_rounded,
                    '上一${r.noun}',
                    () => showSpan(before),
                    key: const Key('classic-prev'),
                    fg: before == null ? outline : quiet,
                    size: 24,
                  ),
                  Expanded(
                    child: action(
                      SizedBox(
                        height: 48,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (r.label.length <= 8) const SizedBox(width: 19),
                            Flexible(
                              child: AnimatedSwitcher(
                                duration: Duration(
                                  milliseconds: still ? 0 : 210,
                                ),
                                child: KeyedSubtree(
                                  key: ValueKey(r.label),
                                  child: text(
                                    r.label,
                                    r.label.length > 14 ? 13 : 17.5,
                                    weight: strong,
                                    middle: true,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.expand_more_rounded,
                              size: 17,
                              color: quiet.withValues(alpha: .75),
                            ),
                          ],
                        ),
                      ),
                      pickPeriod,
                      key: 'classic-period',
                    ),
                  ),
                  ActionIcon(
                    Icons.chevron_right_rounded,
                    '下一${r.noun}',
                    () => showSpan(after),
                    key: const Key('classic-next'),
                    fg: after == null ? outline : quiet,
                    size: 24,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<T?> sheet<T>(WidgetBuilder build, {bool subdued = false}) =>
      showModalBottomSheet<T>(
        routeSettings: const RouteSettings(name: 'report-detail'),
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: subdued ? context.sheet : context.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(31)),
        ),
        sheetAnimationStyle: still ? AnimationStyle.noAnimation : null,
        builder: (ctx) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * .85,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  label: '关闭',
                  button: true,
                  child: GestureDetector(
                    key: const Key('classic-sheet-close'),
                    onTap: () => Navigator.maybePop(ctx),
                    behavior: HitTestBehavior.opaque,
                    child: SizedBox(
                      width: double.infinity,
                      height: 47,
                      child: Center(
                        child: Container(
                          width: 32,
                          height: 4,
                          decoration: BoxDecoration(
                            color: ctx.secondary,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Flexible(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _sheetRevision,
                    builder: (ctx, _, _) =>
                        mounted ? build(ctx) : const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget sheetHead(String title, int value, {int? count, int missing = 0}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 2, 22, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(flex: 3, child: text(title, 18, weight: strong)),
                const SizedBox(width: 10),
                Flexible(
                  flex: 2,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: text(
                      !hidden && missing > 0 && count == missing
                          ? '未折算'
                          : money(value),
                      15.5,
                      weight: semibold,
                      end: true,
                    ),
                  ),
                ),
              ],
            ),
            if (count != null) ...[
              const SizedBox(height: 6),
              Text(
                missing > 0 && !hidden
                    ? '$count 笔 · $missing 笔缺少报价，未计入折合'
                    : '$count 笔',
                style: type(13, color: quiet),
              ),
            ],
          ],
        ),
      );

  Future<void> detailSheet(
    String label,
    Entries Function() read, {
    bool net = false,
  }) async {
    await sheet<void>((ctx) {
      final rows = read();
      final total = book.postedTotal(rows, net: net);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          sheetHead(
            label,
            total,
            count: rows.length,
            missing: rows
                .where((e) => !e.hasQuote && e.unit != book.base)
                .length,
          ),
          Flexible(
            child: rows.isEmpty
                ? host.emptyMessage('没有记录')
                : ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(top: 2, bottom: 22),
                    itemCount: rows.length,
                    itemBuilder: (ctx, i) => host.voucher(rows[i], page: 3),
                  ),
          ),
        ],
      );
    }, subdued: true);
  }

  Future<void> groupSheet(
    SpendingGroup group, {
    bool merchant = false,
    ClassicStatement Function()? source,
  }) {
    ClassicStatement selection() => source?.call() ?? report;
    final flow = group.rows.first.flow;
    return detailSheet(
      '${group.label} · ${selection().label}',
      () => host.stats
          .rows(selection().span, flow: flow)
          .where((e) => (merchant ? e.title : book.rootLabel(e)) == group.label)
          .toList(),
    );
  }

  String percent(int n, int total) {
    if (hidden || total <= 0) return '';
    if (n > 0 && n <= (total - 1) ~/ 100) return '<1%';
    return '${(100 * n / total).round()}%';
  }

  Future<void> ranks({
    bool merchants = false,
    Flow? direction,
    ClassicStatement Function()? source,
  }) async {
    await sheet<void>((ctx) {
      final r = source?.call() ?? report;
      final flow = direction ?? r.flow;
      final rows = host.stats.rows(r.span, flow: flow);
      final groups = merchants
          ? r.shops
          : book.groupSpending(rows, book.rootLabel, posted: true);
      final total = book.postedTotal(rows);
      final title = merchants
          ? '全部商户'
          : flow == Flow.income
          ? '收入来源'
          : '全部分类';
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          sheetHead('${r.label} · $title', total),
          Flexible(
            child: groups.isEmpty
                ? host.emptyMessage('没有记录')
                : ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 21),
                    itemCount: groups.length,
                    itemBuilder: (ctx, i) => ranking(
                      groups[i],
                      groups.first.sum,
                      i,
                      merchants: merchants,
                      base: total,
                      source: source,
                    ),
                  ),
          ),
        ],
      );
    });
  }

  Widget _periodAmount(ClassicStatement r, bool unavailable) {
    if (unavailable) {
      return fitText(
        '待折合',
        type(28, color: context.text, weight: strong),
        alignment: Alignment.centerLeft,
      );
    }
    Widget ink(int n) => Amount(
      n,
      unit: book.base,
      hidden: hidden,
      size: 39,
      align: Alignment.centerLeft,
    );
    // The semantic headline always reads the settled total. Only the
    // printed figure changes with the period. Never tween between books,
    // currencies or edits, or through a privacy or accessibility change.
    if (hidden || still) return ink(hidden ? 0 : r.total);
    return RepaintBoundary(
      child: TweenAnimationBuilder<int>(
        key: ValueKey((book, book.revision, book.base, r.incoming)),
        tween: IntTween(end: r.total),
        duration: const Duration(milliseconds: 625),
        curve: Curves.easeOutQuart,
        builder: (ctx, n, _) => ink(n),
      ),
    );
  }

  Widget mini(
    String label,
    String value,
    VoidCallback tap, {
    Color? color,
    bool chevron = false,
    String? key,
  }) => Expanded(
    child: action(
      SizedBox(
        height: 42,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 17,
              child: Row(
                children: [
                  Flexible(child: text(label, 12.5, color: quiet)),
                  if (chevron)
                    Icon(Icons.chevron_right_rounded, color: quiet, size: 14),
                ],
              ),
            ),
            const SizedBox(height: 3),
            SizedBox(
              height: 22,
              child: text(value, 15, weight: semibold, color: color),
            ),
          ],
        ),
      ),
      tap,
      key: key,
    ),
  );

  Widget summary() {
    final r = report;
    final delta = r.difference.value;
    final prices = r.stats.coverage(r.span);
    final primary = r.stats.coverage(r.span, flow: r.flow);
    final unavailable = !hidden && r.total == 0 && primary.missing > 0;
    final secondary = r.stats.coverage(
      r.span,
      flow: r.incoming ? Flow.expense : Flow.income,
    );
    String quoted(PriceCoverage c, int n) =>
        hidden ? money(n) : c.describe(money(n));
    final priorMissing =
        r.previous != null &&
        r.stats.coverage(r.previous!, flow: r.flow).missing > 0;
    final compared =
        !hidden &&
        prices.missing == 0 &&
        !priorMissing &&
        r.prior > 0 &&
        delta != 0;
    final changeLabel = compared ? cash(delta.abs(), book.base) : '';
    final pending =
        (!r.incoming && r.period != Period.year && r.span.contains(0))
        ? book.scheduledExpense(0, r.span.end, target: book.base)
        : 0;
    final tone = (delta > 0) == r.incoming ? good : orange;
    final spoken = [
      r.headline,
      hidden
          ? '金额已隐藏'
          : unavailable
          ? '待折合'
          : money(r.total),
      if (compared) '比${r.comparisonName}${delta > 0 ? '多' : '少'} $changeLabel',
    ].join('，');
    final second = r.incoming ? '支出' : '收入';
    return paper(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            excludeSemantics: true,
            label: spoken,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: compared ? 24 : 20,
                  child: Row(
                    children: [
                      Expanded(child: text(r.headline, 14, color: quiet)),
                      if (compared)
                        Flexible(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: action(
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: tone.withValues(
                                    alpha: night ? .16 : .095,
                                  ),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        delta < 0
                                            ? Icons.trending_down_rounded
                                            : Icons.trending_up_rounded,
                                        color: tone,
                                        size: 15,
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        '$changeLabel  较${r.comparisonName}',
                                        style: type(
                                          12.5,
                                          color: tone,
                                          weight: strong,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              null,
                              key: 'classic-compare',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                action(
                  SizedBox(height: 45, child: _periodAmount(r, unavailable)),
                  null,
                  key: 'classic-total',
                ),
              ],
            ),
          ),
          if (!hidden && prices.missing > 0)
            Text(
              '${prices.missing} 笔未折合，合计只含已折合记录',
              style: type(12.5, color: orange, height: 1.45),
            ),
          if (!hidden && prices.estimated > 0)
            Text(
              '部分旧账无历史汇率，按当前汇率估算',
              style: type(12.5, color: quiet, height: 1.45),
            ),
          if (pending > 0 && !hidden && prices.missing == 0) ...[
            const SizedBox(height: 3),
            SizedBox(
              height: 18,
              child: text(
                '还有 ${money(pending)} 周期账单要扣，预计共 ${money(pending + r.paid)}',
                12.5,
                color: quiet,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              mini(
                second,
                quoted(secondary, r.incoming ? r.paid : r.received),
                () => ranks(direction: r.incoming ? Flow.expense : Flow.income),
                chevron: true,
                color: r.incoming ? context.text : good,
                key: 'classic-counter-flow',
              ),
              const SizedBox(width: 10),
              mini(
                '结余',
                quoted(prices, r.net),
                () => detailSheet(
                  '${r.label} · 结余',
                  () => host.stats.rows(report.span),
                  net: true,
                ),
                color: !hidden && prices.missing == 0 && r.net < 0
                    ? orange
                    : null,
              ),
              const SizedBox(width: 10),
              mini(
                '日均${r.direction}',
                quoted(primary, r.daily),
                () => detailSheet(
                  '${r.label} · ${r.direction}',
                  () => report.rows,
                ),
              ),
            ],
          ),
          if (!window.custom && r.period == Period.week && !r.incoming) ...[
            const SizedBox(height: 12),
            rule(),
            if (!r.budget.enabled)
              action(
                SizedBox(
                  height: 50,
                  child: Row(
                    children: [
                      Icon(
                        Icons.track_changes_rounded,
                        color: purple,
                        size: 18,
                      ),
                      const SizedBox(width: 9),
                      Expanded(child: text('设一个每周预算', 14.5, weight: semibold)),
                      next(),
                    ],
                  ),
                ),
                () => setBudget(weekly: true),
                key: 'classic-budget',
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 14),
                child: budgetProgress(weekly: true),
              ),
          ],
        ],
      ),
      key: 'classic-summary',
      pad: EdgeInsets.fromLTRB(
        18,
        16,
        18,
        r.period == Period.week && !r.incoming ? 0 : 15,
      ),
    );
  }

  Future<void> compare({
    Comparison? group,
    ClassicStatement Function()? source,
  }) async {
    ClassicStatement selection() => source?.call() ?? report;
    final old = selection().previous;
    if (old == null) return;
    Entries read(bool prior) {
      final rows = prior ? selection().before : selection().rows;
      if (group == null) return rows;
      return rows.where((e) => book.rootLabel(e) == group.label).toList();
    }

    await sheet<void>((ctx) {
      final r = selection();
      final a = book.postedTotal(read(false)), b = book.postedTotal(read(true));
      Widget periodLine(String label, int value, bool prior, Color tone) =>
          action(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(child: text(label, 14)),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: text(
                            money(value),
                            15,
                            weight: semibold,
                            end: true,
                          ),
                        ),
                      ),
                      next(),
                    ],
                  ),
                  const SizedBox(height: 10),
                  track(value / math.max(1, math.max(a, b)), tone, 8),
                ],
              ),
            ),
            () => detailSheet(label, () => read(prior)),
          );
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 26),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            text('${group?.label ?? r.direction} · 同期对比', 18, weight: strong),
            const SizedBox(height: 12),
            periodLine(
              DaySpan(r.span.start, r.span.contains(0) ? 0 : r.span.end).label,
              a,
              false,
              purple,
            ),
            periodLine(old.label, b, true, quiet.withValues(alpha: .55)),
          ],
        ),
      );
    });
  }

  Future<void> setBudget({required bool weekly}) async {
    if (!weekly) {
      await host.budget();
      return;
    }
    final old = book.weekBudget;
    final next = await host.budgetInput(
      '每周预算',
      initial: old > 0 ? old : null,
      clear: old > 0,
    );
    if (mounted && next != null) host.mutate(() => book.weekBudget = next);
  }

  Widget track(
    double progress,
    Color color,
    double h, {
    bool squareEnd = false,
  }) => TweenAnimationBuilder<double>(
    duration: Duration(milliseconds: still || hidden ? 0 : 275),
    curve: Curves.easeOutCubic,
    tween: Tween(end: hidden ? 0.0 : unit(progress)),
    builder: (ctx, v, _) => ClipRRect(
      borderRadius: BorderRadius.circular(h),
      child: Container(
        height: h,
        color: outline,
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: hidden ? 0 : v,
          child: Container(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(squareEnd ? 0 : h),
            ),
          ),
        ),
      ),
    ),
  );

  Widget budgetProgress({required bool weekly}) {
    final b = report.budget;
    final prices = host.budgetIndex.coverage(b.span, flow: Flow.expense);
    final partial = prices.missing > 0;
    final color = hidden || partial
        ? quiet
        : b.over
        ? orange
        : purple;
    final isOffset = !weekly && report.span != b.span;
    final label = weekly
        ? '每周预算'
        : isOffset
        ? '${dateAt(b.span.start).month}月预算'
        : '预算';
    final remains = partial
        ? prices.note
        : b.over
        ? '已超出 ${prices.describe(money(-b.left))}'
        : '剩余 ${prices.describe(money(b.left))}';
    return action(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 20,
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Row(
                    children: [
                      Flexible(child: text(label, 16, weight: strong)),
                      const SizedBox(width: 8),
                      Flexible(
                        flex: 2,
                        child: text(
                          '${money(b.limit)}/${weekly ? '周' : '月'}',
                          13,
                          color: quiet,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: text(
                      hidden
                          ? '••••'
                          : prices.describe(percent(b.spent, b.limit)),
                      16,
                      color: color,
                      weight: strong,
                      end: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 11),
          if (!hidden && partial)
            const SizedBox(height: 10)
          else
            track(b.ratio, color, 10),
          const SizedBox(height: 9),
          SizedBox(
            height: 17,
            child: Row(
              children: [
                Expanded(
                  child: text(
                    hidden ? '••••' : remains,
                    13,
                    color: b.over && !hidden && !partial ? orange : quiet,
                  ),
                ),
                if (b.perDay != null && !b.over && !hidden && prices.exact)
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: text(
                        '每天可用 ${money(b.perDay!)}',
                        13,
                        color: quiet,
                        end: true,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      () => setBudget(weekly: weekly),
      key: 'classic-budget',
    );
  }

  Widget monthlyBudget() {
    final b = report.budget;
    final caps = book.categories
        .where((c) => (book.caps[c.id] ?? 0) > 0)
        .toList();
    return paper(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (b.enabled)
            budgetProgress(weekly: false)
          else
            action(
              Row(
                children: [
                  iconFrame(Icons.track_changes_rounded, purple),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        text('设一个每月预算', 15.5, weight: strong),
                        const SizedBox(height: 5),
                        Text(
                          '设好后能看到还剩多少、每天能花多少',
                          style: type(13, color: quiet, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                  next(),
                ],
              ),
              host.budget,
              key: 'classic-budget',
            ),
          const SizedBox(height: 16),
          rule(),
          action(
            SizedBox(
              height: 46,
              child: Row(
                children: [
                  if (caps.isEmpty) ...[
                    Icon(Icons.grid_view_outlined, color: purple, size: 17),
                    const SizedBox(width: 9),
                  ],
                  Expanded(
                    child: text(
                      caps.isEmpty ? '按分类设预算' : '分类预算',
                      14.5,
                      weight: semibold,
                    ),
                  ),
                  if (caps.isNotEmpty) text('调整', 13, color: quiet),
                  next(),
                ],
              ),
            ),
            host.classicCategoryBudgets,
            key: 'classic-cap-list',
          ),
          if (caps.isNotEmpty) ...[
            for (final c in caps)
              action(
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: _CategoryAllowance(
                    c,
                    book.inBase(book.caps[c.id]!),
                    report.capSpending[c.id] ?? 0,
                    host,
                    summary: true,
                  ),
                ),
                () => host.classicChangeCap(c, report.capSpending[c.id] ?? 0),
              ),
            const SizedBox(height: 9),
          ],
        ],
      ),
      key: 'classic-month-budget',
      pad: const EdgeInsets.fromLTRB(16, 16, 16, 1),
    );
  }

  Future<void> pickPeriod() async {
    host.press();
    final r = report;
    if (r.period == null) {
      final span = await host.exactRange(r.span);
      if (mounted) showSpan(span);
      return;
    }
    final year = r.period == Period.year;
    final weekly = r.period == Period.week;
    final transactions = host.stats.source;
    int low = math.min(0, r.span.start), high = math.max(0, r.span.start);
    for (final e in transactions.reversed) {
      if (e.counts) {
        low = math.min(low, e.day);
        break;
      }
    }
    for (final e in transactions) {
      if (e.counts) {
        high = math.max(high, e.day);
        break;
      }
    }
    final oldest = dateAt(low), latest = dateAt(high);
    int calendarIndex(DateTime d) => d.year * 12 + d.month - 1;
    // A January payday can still belong to the statement that began in
    // December. Open the picker at the year containing that selected cell.
    var focus = r.period == Period.month ? r.start : dateAt(r.anchor);
    final selected = await sheet<DaySpan>(
      (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final months = calendarIndex(focus);
          final earlier = weekly
              ? months > calendarIndex(oldest)
              : focus.year > oldest.year;
          final later = weekly
              ? months < calendarIndex(latest)
              : focus.year < latest.year;
          void move(int delta) {
            if (delta < 0 && !earlier || delta > 0 && !later) return;
            host.tick();
            update(
              () => focus = weekly
                  ? DateTime(focus.year, focus.month + delta)
                  : DateTime(focus.year + delta),
            );
          }

          final ranges = <DaySpan>[];
          if (year) {
            for (int y = latest.year; y >= oldest.year; y--) {
              ranges.add(Period.year.at(dayOffset(DateTime(y))));
            }
          } else if (weekly) {
            final bounds = Period.month.at(dayOffset(focus));
            int wk = book.rangeFor(Period.week, anchor: bounds.start).start;
            for (; wk <= bounds.end; wk += 7) {
              ranges.add(DaySpan(wk, wk + 6).within(firstDay, lastDay));
            }
          } else {
            for (int m = 1; m <= 12; m++) {
              ranges.add(book.summaryMonth(DateTime(focus.year, m)));
            }
          }
          final sums = [
            for (final d in ranges) r.stats.sum(d, r.incoming ? 1 : 0),
          ];
          final maxValue = sums.fold<int>(1, math.max);
          Widget item(int i) {
            final d = ranges[i],
                selected = d == r.span,
                now = d.contains(0),
                v = sums[i];
            final isList = weekly || year;
            final first = dateAt(d.start), last = dateAt(d.end);
            final title = year
                ? '${first.year}年'
                : weekly
                ? (first.year != last.year
                      ? '${first.year}年${shortDate(first)} – ${last.year}年${shortDate(last)}'
                      : '${shortDate(first)} – ${first.month == last.month ? '${last.day}日' : shortDate(last)}')
                : '${i + 1}月';
            final color = selected
                ? ctx.surface
                : v == 0
                ? quiet
                : ctx.text;
            final digits = places(book.base);
            final amount = hidden
                ? '••••'
                : v == 0
                ? ''
                : '${symbolOf(book.base)}${rawUnits((v / math.pow(10, digits)).round(), 0, group: true)}';
            final balance = Row(
              children: [
                if (now && isList)
                  Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: Icon(Icons.circle, size: 6, color: color),
                  ),
                Expanded(
                  child: text(
                    amount,
                    11.5,
                    color: selected ? ctx.surface.withValues(alpha: .8) : quiet,
                    weight: semibold,
                    end: isList,
                  ),
                ),
                if (now && !isList) Icon(Icons.circle, size: 6, color: color),
              ],
            );
            return action(
              AnimatedContainer(
                duration: Duration(milliseconds: still ? 0 : 190),
                height: isList ? 54 : 67,
                padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
                decoration: BoxDecoration(
                  color: selected ? ctx.text : outline,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isList)
                      Expanded(
                        child: Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: text(
                                title,
                                14.5,
                                weight: strong,
                                color: color,
                              ),
                            ),
                            const SizedBox(width: 7),
                            SizedBox(
                              width: math.min(
                                80.0,
                                MediaQuery.sizeOf(ctx).width * .19,
                              ),
                              child: balance,
                            ),
                          ],
                        ),
                      )
                    else ...[
                      SizedBox(
                        height: 19,
                        child: text(title, 14.5, color: color, weight: strong),
                      ),
                      SizedBox(height: 15, child: balance),
                      const Spacer(),
                    ],
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        height: 4,
                        color: selected
                            ? ctx.surface.withValues(alpha: .16)
                            : outline,
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: hidden ? 0 : unit(v / maxValue),
                          child: ColoredBox(
                            color: selected ? ctx.surface : purple,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              () => Navigator.pop(ctx, d),
              label: now ? '今天在这里' : null,
              key: 'classic-slot-${d.start}',
            );
          }

          Widget arrow(int delta) {
            final back = delta < 0;
            final enabled = back ? earlier : later;
            final icon = back
                ? Icons.chevron_left_rounded
                : Icons.chevron_right_rounded;
            final title = weekly
                ? (back ? '前一个月' : '后一个月')
                : (back ? '前一年' : '后一年');
            if (enabled) {
              return ActionIcon(icon, title, () => move(delta), fg: ctx.text);
            }
            return Semantics(
              label: title,
              enabled: false,
              button: true,
              child: SizedBox.square(
                dimension: 48,
                child: Icon(
                  icon,
                  size: 23,
                  color: quiet.withValues(alpha: .32),
                ),
              ),
            );
          }

          final heading = year
              ? '看哪一年'
              : weekly
              ? '${focus.year}年${focus.month}月'
              : '${focus.year}年';
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (year)
                Padding(
                  padding: const EdgeInsets.only(bottom: 17, top: 3),
                  child: text(heading, 18, weight: strong, middle: true),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      arrow(-1),
                      Expanded(
                        child: text(
                          heading,
                          19.5,
                          weight: FontWeight.w800,
                          middle: true,
                        ),
                      ),
                      arrow(1),
                    ],
                  ),
                ),
              Flexible(
                child: ListView.builder(
                  key: ValueKey('${r.period}-$months'),
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 5, 16, 6),
                  itemCount: weekly || year ? ranges.length : 4,
                  itemBuilder: (ctx, i) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: weekly || year
                        ? item(i)
                        : Row(
                            children: [
                              for (int m = 0; m < 3; m++) ...[
                                if (m > 0) const SizedBox(width: 8),
                                Expanded(child: item(3 * i + m)),
                              ],
                            ],
                          ),
                  ),
                ),
              ),
              if (!year && !weekly)
                Padding(
                  padding: const EdgeInsets.fromLTRB(31, 0, 31, 10),
                  child: Column(
                    children: [
                      rule(),
                      action(
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Row(
                            children: [
                              Icon(
                                Icons.calendar_today_outlined,
                                size: 17,
                                color: quiet,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    text('每月从几号算起', 14.5, weight: semibold),
                                    const SizedBox(height: 4),
                                    text('比如从发工资那天', 12.5, color: quiet),
                                  ],
                                ),
                              ),
                              text(
                                '${book.statementDay} 号',
                                15,
                                weight: strong,
                              ),
                              next(),
                            ],
                          ),
                        ),
                        () async {
                          final old = book.statementDay;
                          await host.setStart(week: false);
                          if (ctx.mounted &&
                              mounted &&
                              old != book.statementDay) {
                            Navigator.pop(
                              ctx,
                              r.span.contains(0)
                                  ? book
                                        .rangeFor(Period.month)
                                        .within(firstDay, lastDay)
                                  : book.summaryMonth(r.start),
                            );
                          }
                        },
                        key: 'classic-statement-start',
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
    if (mounted) showSpan(selected);
  }

  Widget legend(String label, Color tone, {bool hatch = false}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: SizedBox.square(
          dimension: 10,
          child: hatch
              ? CustomPaint(painter: _ForecastInk(tone))
              : ColoredBox(color: tone),
        ),
      ),
      const SizedBox(width: 4),
      Text(label, style: type(12, color: quiet)),
    ],
  );

  String shortValue(int n) {
    final value = n / math.pow(10, places(book.base));
    if (value >= 100000000) return '${(value / 100000000).toStringAsFixed(1)}亿';
    if (value >= 10000) return '${(value / 10000).toStringAsFixed(1)}万';
    if (value > 0 && value < 1) return '<1';
    return rawUnits(value.round(), 0, group: true);
  }

  Widget trend() {
    final r = report, bins = report.bins;
    final annual = r.period == Period.year;
    final heading = switch (r.period) {
      Period.week => '每天收支',
      Period.month => '近 ${bins.length} 个月',
      Period.year => '每月收支',
      _ => '收支变化',
    };
    final maxValue = bins.fold<int>(
      1,
      (value, b) => math.max(value, math.max(b.paid + b.due, b.received)),
    );
    Widget bin(TrendBin b) {
      final current = b.range == r.span || b.range.contains(0);
      final emphasis = r.period != Period.month || b.range == r.span;
      final label = b.label;
      final amount = b.paid + b.due;
      final tint = emphasis ? purple : purple.withValues(alpha: .56);
      final value = amount == 0 || hidden ? '' : shortValue(amount);
      final info = hidden
          ? label
          : '$label，支出${money(b.paid)}，预计${money(b.due)}，收入${money(b.received)}';
      return Expanded(
        child: Semantics(
          label: info,
          excludeSemantics: true,
          child: LayoutBuilder(
            builder: (ctx, box) {
              final w = box.maxWidth;
              final width = w * .42, narrow = w * .15, space = w * .056;
              final x = (w - width - narrow - space) / 2;
              const height = 134.0;
              return Column(
                children: [
                  SizedBox(
                    height: height + 21,
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey((b.range, amount, b.received, hidden)),
                      duration: Duration(
                        milliseconds: still || hidden ? 0 : 370,
                      ),
                      curve: Curves.easeOutQuart,
                      tween: Tween(begin: still ? 1.0 : 0.0, end: 1.0),
                      builder: (ctx, v, _) {
                        double size(int n) => n <= 0 || hidden
                            ? 0
                            : math.max(2.0, n / maxValue * height) * v;
                        final paid = size(b.paid),
                            total = size(amount),
                            received = size(b.received);
                        return Stack(
                          children: [
                            Positioned(
                              left: x,
                              bottom: 0,
                              width: width,
                              height: height,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: context.text.withValues(
                                    alpha: night ? .055 : .034,
                                  ),
                                  borderRadius: BorderRadius.circular(7),
                                ),
                              ),
                            ),
                            if (total > 0)
                              Positioned(
                                left: x,
                                bottom: 0,
                                width: width,
                                height: total,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(7),
                                  child: Column(
                                    children: [
                                      if (b.due > 0)
                                        Expanded(
                                          child: CustomPaint(
                                            painter: _ForecastInk(
                                              night
                                                  ? purple
                                                  : const Color(0xff8caaff),
                                            ),
                                            size: Size.infinite,
                                          ),
                                        ),
                                      SizedBox(
                                        height: paid,
                                        width: width,
                                        child: ColoredBox(color: tint),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (received > 0)
                              Positioned(
                                left: x + width + space,
                                bottom: 0,
                                width: narrow,
                                height: received,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: emphasis
                                        ? green
                                        : green.withValues(alpha: .54),
                                    borderRadius: BorderRadius.circular(narrow),
                                  ),
                                ),
                              ),
                            if (value.isNotEmpty && !annual)
                              Positioned(
                                left: 0,
                                bottom: total + 4,
                                width: w - narrow - space,
                                height: 15,
                                child: text(
                                  value,
                                  11.4,
                                  weight: semibold,
                                  middle: true,
                                  color: emphasis ? context.text : quiet,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 5),
                  SizedBox(
                    height: 16,
                    child: text(
                      label,
                      annual ? 11.7 : 12.5,
                      weight: current && !annual ? strong : FontWeight.w500,
                      middle: true,
                      color: current && !annual ? context.text : quiet,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    }

    return paper(
      Column(
        children: [
          SizedBox(
            height: 22,
            child: Row(
              children: [
                Expanded(flex: 4, child: text(heading, 16.5, weight: strong)),
                const SizedBox(width: 6),
                Flexible(
                  flex: 6,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          legend('支出', purple),
                          const SizedBox(width: 10),
                          legend('预计', const Color(0xff8caaff), hatch: true),
                          const SizedBox(width: 10),
                          legend('收入', green),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(children: [for (final b in bins) bin(b)]),
        ],
      ),
      key: 'classic-trend',
      pad: const EdgeInsets.fromLTRB(16, 16, 16, 12),
    );
  }

  Category? rootOf(Entry e) {
    final raw = book.category(book.categoryKey(e));
    return raw == null || raw.parent.isEmpty
        ? raw
        : book.category(raw.parent) ?? raw;
  }

  Color groupColor(SpendingGroup group, {bool merchant = false}) {
    final e = group.rows.first;
    if (merchant) return _entryStyle(book, e).$1;
    final source = rootOf(e);
    return source == null ? e.kind.tone : _classicCategoryColor(source);
  }

  Widget ranking(
    SpendingGroup group,
    int largest,
    int index, {
    required bool merchants,
    int? base,
    ClassicStatement Function()? source,
  }) {
    final sample = group.rows.first;
    final category = rootOf(sample);
    final color = groupColor(group, merchant: merchants);
    final share = base == null || hidden || base <= 0
        ? ''
        : '  ·  ${percent(group.sum, base)}';
    return action(
      SizedBox(
        height: 54,
        child: Row(
          children: [
            SizedBox(
              width: 38,
              child: Center(
                child: merchants || category == null
                    ? _EntryIcon(book, sample, size: 35)
                    : _CategoryMark(category, 33),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    height: 22,
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: text(group.label, 14.5, weight: semibold),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: text(
                              '${group.rows.length} 笔$share',
                              12.5,
                              color: quiet,
                              end: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          flex: 3,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: text(
                              money(group.sum),
                              14,
                              weight: semibold,
                              end: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  track(
                    group.sum / math.max(1, largest),
                    night ? color : mix(color, Colors.black, .17),
                    5,
                    squareEnd: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      () => groupSheet(group, merchant: merchants, source: source),
      key: 'classic-${base == null ? 'merchant' : 'rank'}-$index',
    );
  }

  void selectCategory(int index) {
    if (!mounted) return;
    final label = report.categories[index].label;
    if (window.selected == label) return;
    host.tick();
    host.change(() => window.selected = label);
  }

  Widget categoryGraph() {
    final r = report, list = r.categories;
    final shares = [for (final g in list) r.total > 0 ? g.sum / r.total : 0.0];
    final chosen = math.max(
      0,
      list.indexWhere((g) => g.label == window.selected),
    );
    final selected = list[chosen];
    final tones = [for (final g in list) groupColor(g)];
    return LayoutBuilder(
      builder: (ctx, box) {
        final width = math.min(132.0, box.maxWidth * .42);
        final ringCenter = Offset(width / 2, width / 2);
        int? hit(Offset p) {
          final d = p - ringCenter;
          if (d.distance < width * .30 || d.distance > width * .53) return null;
          var t = ((d.direction + math.pi / 2) % (2 * math.pi)) / (2 * math.pi);
          for (int i = 0; i < shares.length; i++) {
            if (t <= shares[i]) return i;
            t -= shares[i];
          }
          return shares.length - 1;
        }

        return SizedBox(
          height: 150,
          child: Row(
            children: [
              Semantics(
                button: true,
                label: '${selected.label}明细',
                child: GestureDetector(
                  key: const Key('classic-donut'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) {
                    final index = hit(d.localPosition);
                    if (index == null || hidden || index == chosen) {
                      groupSheet(selected);
                    } else {
                      selectCategory(index);
                    }
                  },
                  onHorizontalDragUpdate: (d) {
                    final index = hit(d.localPosition);
                    if (index != null && !hidden) selectCategory(index);
                  },
                  child: RepaintBoundary(
                    child: SizedBox.square(
                      dimension: width,
                      child: CustomPaint(
                        painter: _RingShare(shares, tones, hidden, outline),
                        child: Center(
                          child: SizedBox(
                            width: width * .57,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  height: 27,
                                  child: text(
                                    hidden
                                        ? '••••'
                                        : r.total == 0
                                        ? '—'
                                        : percent(selected.sum, r.total),
                                    22,
                                    weight: strong,
                                    middle: true,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                SizedBox(
                                  height: 18,
                                  child: text(
                                    selected.label,
                                    12.5,
                                    color: quiet,
                                    middle: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 17),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (int i = 0; i < math.min(3, list.length); i++)
                      action(
                        SizedBox(
                          height: 50,
                          child: Row(
                            children: [
                              Icon(Icons.circle, color: tones[i], size: 10),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      height: 17,
                                      child: text(
                                        list[i].label,
                                        13.5,
                                        color: quiet,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    SizedBox(
                                      height: 20,
                                      child: text(
                                        money(list[i].sum),
                                        14,
                                        weight: semibold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: quiet.withValues(alpha: .8),
                                size: 17,
                              ),
                            ],
                          ),
                        ),
                        () => groupSheet(list[i]),
                        hold: () => selectCategory(i),
                        key: 'classic-category-$i',
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget breakdown() {
    final r = report;
    final groups = byShop ? r.shops : r.categories;
    return paper(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: text(r.incoming ? '收入来源' : '支出去向', 16.5, weight: strong),
              ),
              const SizedBox(width: 10),
              _StatementChoice(
                ['分类', '商户'],
                byShop ? 1 : 0,
                (i) {
                  host.tick();
                  host.change(() => window.dimension = i);
                },
                width: 128,
                reduce: still,
                tag: 'kind',
              ),
            ],
          ),
          const SizedBox(height: 10),
          AnimatedSize(
            duration: Duration(milliseconds: still ? 0 : 245),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: groups.isEmpty
                ? host.emptyMessage('这段时间没有${r.direction}')
                : byShop
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      text('未选商户的${r.direction}按名称汇总', 12.5, color: quiet),
                      const SizedBox(height: 7),
                      for (int i = 0; i < math.min(5, groups.length); i++)
                        ranking(
                          groups[i],
                          groups.first.sum,
                          i,
                          merchants: true,
                        ),
                    ],
                  )
                : categoryGraph(),
          ),
          if (groups.isNotEmpty) ...[
            const SizedBox(height: 10),
            more(
              '查看全部 ${groups.length} ${byShop ? '项' : '个分类'}',
              () => ranks(merchants: byShop),
              key: 'classic-all-groups',
            ),
          ],
        ],
      ),
      key: 'classic-breakdown',
    );
  }

  Widget currenciesCard() {
    final units = report.units;
    final colors = [
      purple,
      const Color(0xffe48b54),
      const Color(0xff2ba674),
      const Color(0xff448ddd),
      const Color(0xffc482af),
      const Color(0xffb08a47),
    ];
    final total = units.fold<int>(0, (sum, u) => sum + u.converted);
    final missing = units.fold<int>(0, (sum, u) => sum + u.notQuoted);
    final sources = <Quote>[
      for (final unit in units) ?book.rates[unit.code],
      ?book.rates[book.base],
    ];
    final origin = sources.map((q) => q.from).toSet();
    final name = origin.length == 1
        ? origin.first
        : origin.length > 1
        ? '多来源'
        : '入账时折算';
    final dates =
        sources
            .map((q) => DateTime.tryParse(q.date))
            .whereType<DateTime>()
            .toList()
          ..sort();
    final date = dates.isEmpty ? '' : ' · ${shortDate(dates.last)}';
    Widget line(int i) {
      final unit = units[i];
      final title = currencies[unit.code] ?? unit.code;
      return action(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              Icon(Icons.circle, color: colors[i % colors.length], size: 10),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(height: 19, child: text(title, 13.5)),
                    if (unit.code != book.base || unit.notQuoted > 0)
                      SizedBox(
                        height: 17,
                        child: text(
                          hidden ? '••••' : cash(unit.original, unit.code),
                          12.5,
                          color: quiet,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: text(
                    unit.notQuoted == unit.rows.length
                        ? '未折算'
                        : money(unit.converted),
                    14.5,
                    weight: semibold,
                    end: true,
                  ),
                ),
              ),
            ],
          ),
        ),
        () => detailSheet(
          '$title · ${report.label}',
          () => report.rows.where((e) => e.unit == unit.code).toList(),
        ),
        key: 'classic-unit-${unit.code}',
      );
    }

    return paper(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          text('币种', 16.5, weight: strong),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(
              height: 12,
              color: outline,
              child: hidden || total == 0
                  ? null
                  : Row(
                      children: [
                        for (int i = 0; i < units.length; i++)
                          if (units[i].converted > 0)
                            Expanded(
                              flex: math.max(
                                1,
                                (units[i].converted / total * 100000).round(),
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors[i % colors.length],
                                  border: i == 0
                                      ? null
                                      : Border(
                                          left: BorderSide(
                                            width: 1.5,
                                            color: context.surface,
                                          ),
                                        ),
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 10),
          for (int i = 0; i < units.length; i++) line(i),
          if (missing > 0) text('$missing 笔缺少报价，未计入折合', 12.5, color: orange),
          const SizedBox(height: 7),
          action(
            SizedBox(
              height: 24,
              child: text('汇率 · $name$date', 12.5, color: quiet),
            ),
            host.ratesPage,
          ),
          if (units.any(
                (u) => !coinIds.containsKey(u.code) && u.code != 'CNY',
              ) ||
              book.base != 'CNY' && !coinIds.containsKey(book.base))
            action(
              SizedBox(
                height: 27,
                child: text(
                  '在线汇率   ExchangeRate-API ↗',
                  13,
                  color: quiet,
                  weight: semibold,
                ),
              ),
              () => host.sourcePage('https://www.exchangerate-api.com/'),
            ),
          if (units.any((u) => coinIds.containsKey(u.code)) ||
              coinIds.containsKey(book.base))
            action(
              SizedBox(
                height: 27,
                child: text(
                  '在线币价   CoinGecko ↗',
                  13,
                  color: quiet,
                  weight: semibold,
                ),
              ),
              () => host.sourcePage('https://www.coingecko.com/'),
            ),
        ],
      ),
      key: 'classic-currencies',
    );
  }

  Widget transfers() {
    final entries = report.transfers;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(21, 10, 21, 9),
          child: Row(
            children: [
              Expanded(child: text('转账与还款', 17.5, weight: strong)),
              text('不计入收支', 14, color: quiet),
            ],
          ),
        ),
        for (final e in entries.take(3)) host.voucher(e, page: 3),
        if (entries.length > 3)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: more(
              '查看全部 ${entries.length} 笔',
              () => detailSheet('转账与还款', () => report.transfers),
              key: 'classic-transfers',
            ),
          ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget marks(Iterable<Entry> source, {bool overlap = false}) {
    final entries = source.toList();
    if (entries.isEmpty) return const SizedBox.shrink();
    final seen = <String>{};
    final icons = entries.where((e) => seen.add(e.title)).take(3).toList();
    final x = overlap ? 14.0 : 31.0;
    return SizedBox(
      height: 30,
      width: 30 + x * (icons.length - 1),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (int i = icons.length - 1; i >= 0; i--)
            Positioned(
              left: i * x,
              top: 0,
              child: _EntryIcon(
                book,
                icons[i],
                size: overlap ? 30 : 26,
                stacked: overlap && icons.length > 1,
                behind: overlap && i > 0,
              ),
            ),
        ],
      ),
    );
  }

  String get annualText {
    final r = report;
    final monthly = r.stats.sum(Period.month.at(r.anchor), 0);
    if (r.missingPrices && !hidden) return '部分账单缺少汇率，点开查看原币金额';
    final suffix = '一年 ${money(r.annual)}';
    return monthly > 0 && !hidden
        ? '约占月支出的 ${percent(r.monthly, monthly)}，$suffix'
        : suffix;
  }

  Widget fixed() {
    final r = report;
    return action(
      paper(
        Row(
          children: [
            marks(r.fixed.map((e) => e.due), overlap: true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.missingPrices && !hidden
                        ? '固定支出 ${r.fixed.length} 个'
                        : '固定支出 ${r.fixed.length} 个 · 每月 ${money(r.monthly)}',
                    style: type(15.5, weight: strong, height: 1.35),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    annualText,
                    style: type(13.5, color: quiet, height: 1.42),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            next(),
          ],
        ),
      ),
      host.plansPage,
      key: 'classic-recurring',
    );
  }

  final _adviceHeading = GlobalKey();

  void _focusAdvice() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || host.tab != 3) return;
      // PageStorage may restore an offset far below the heading in a long
      // list of upcoming renewals. Relayout the first screen before finding
      // that heading, keeping the rest of the tips virtualized.
      final scroll = host.pages[3]!;
      if (_adviceHeading.currentContext == null &&
          scroll.hasClients &&
          scroll.offset > 0) {
        scroll.jumpTo(0);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || host.tab != 3) return;
      }
      final target = _adviceHeading.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(
          target,
          alignment: .015,
          duration: still ? Duration.zero : const Duration(milliseconds: 315),
          curve: Curves.easeOutCubic,
        );
      }
      if (mounted && host.tab == 3) setState(() {});
    });
  }

  Widget _adviceTitle() => Padding(
    key: _adviceHeading,
    padding: const EdgeInsets.fromLTRB(21, 12, 21, 12),
    child: KeyedSubtree(
      key: const Key('classic-insights'),
      child: text('洞察与建议', 17.5, weight: strong),
    ),
  );

  Widget _adviceFooter() => Padding(
    padding: const EdgeInsets.fromLTRB(22, 4, 22, 22),
    child: Text(
      '洞察根据你记下的账和周期账单生成。节省金额按各项条件单独试算，实际以服务商为准。',
      style: type(12.5, color: quiet, height: 1.45),
      textAlign: TextAlign.center,
    ),
  );

  void _openIdea(ClassicInsight idea) {
    final current = host._ideas;
    switch (idea.kind) {
      case InsightKind.budget:
        ranks(source: () => host._ideas.budgetStatement);
      case InsightKind.change:
        compare(group: idea.comparison, source: () => host._ideas.current);
      case InsightKind.drinks:
      case InsightKind.delivery:
        final name = idea.kind == InsightKind.drinks ? '咖啡奶茶' : '外卖';
        detailSheet(
          '$name · ${current.current.label}',
          () => host._ideas.find(idea.id)?.rows ?? const [],
        );
      case InsightKind.shortage:
        final account = book.card(idea.target);
        if (account != null) host.forecastPage(account);
      case InsightKind.renewal:
        host.plannedDetail(idea.rows.first);
      case InsightKind.recurring:
      case InsightKind.assistants:
      case InsightKind.music:
      case InsightKind.storefront:
      case InsightKind.annual:
        _ideaPlans(idea);
    }
  }

  Future<void> _ideaPlans(ClassicInsight idea) async {
    await sheet<void>((ctx) {
      final active = host._ideas.find(idea.id);
      if (hidden || active == null) return host.emptyMessage('这条建议已更新');
      final rows = active.rows;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
            child: Text(active.title, style: type(18, weight: strong)),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
              itemCount: rows.length + 1,
              itemBuilder: (c, index) {
                if (index == 0) {
                  final annual = active.yearlySaving;
                  final basis = switch (active.kind) {
                    InsightKind.assistants ||
                    InsightKind.music => '只保留其中年费用最低的一项，按未来 12 个完整月的待扣金额试算。',
                    InsightKind.recurring => '按未来 12 个完整月的待扣金额估算，外币按当前汇率折算。',
                    _ => active.note,
                  };
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      annual == null ? basis : '$basis 每年约省 ${money(annual)}。',
                      style: type(13.5, color: quiet, height: 1.5),
                    ),
                  );
                }
                final e = rows[index - 1];
                return action(
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        _EntryIcon(book, e, size: 38),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 6,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              text(e.title, 15.5, weight: semibold),
                              const SizedBox(height: 4),
                              text(
                                '${e.cycleLabel} · ${shortDate(dateAt(e.day))}',
                                12.5,
                                color: quiet,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          flex: 4,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: text(
                              cash(e.raw, e.unit),
                              15,
                              weight: strong,
                              end: true,
                            ),
                          ),
                        ),
                        next(),
                      ],
                    ),
                  ),
                  () => host.plannedDetail(e),
                  key: 'idea-bill-${e.id}',
                );
              },
            ),
          ),
        ],
      );
    });
  }

  Widget _adviceSamples(ClassicInsight idea) {
    final account = idea.kind == InsightKind.shortage
        ? book.card(idea.target)
        : null;
    final amount = idea.yearlySaving;
    final issuer = account != null && account.icon < 16 && book.demo
        ? _issuerMatch(account.name)
        : -1;
    final icons = account == null
        ? marks(idea.rows)
        : _Mark(
            issuer >= 0 ? issuer : account.icon,
            25,
            ring: false,
            photo: account.emblem,
            brandName: account.name,
          );
    if (amount == null || amount <= 0) return icons;
    // A two-line wrap keeps the amount readable on small displays.
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 5,
        runSpacing: 5,
        children: [
          icons,
          Container(
            padding: const EdgeInsets.fromLTRB(9, 4, 9, 4),
            decoration: BoxDecoration(
              color: good.withValues(alpha: night ? .16 : .105),
              borderRadius: BorderRadius.circular(18),
            ),
            child: fitText(
              '每年省 ${money(amount)}',
              type(13.2, color: good, weight: strong),
            ),
          ),
        ],
      ),
    );
  }

  Widget _adviceCard(ClassicInsight idea) {
    final (icon, color) = switch (idea.kind) {
      InsightKind.budget => (Icons.adjust_rounded, purple),
      InsightKind.change => (Icons.trending_up_rounded, orange),
      InsightKind.drinks || InsightKind.delivery => (
        Icons.local_cafe_outlined,
        night ? const Color(0xffd09975) : const Color(0xff905334),
      ),
      InsightKind.recurring => (Icons.event_repeat_rounded, orange),
      InsightKind.assistants || InsightKind.music => (
        Icons.content_copy_rounded,
        night ? const Color(0xffb1a6ff) : const Color(0xff6451c9),
      ),
      InsightKind.storefront => (
        Icons.apps_rounded,
        night ? const Color(0xff72afff) : const Color(0xff2068d5),
      ),
      InsightKind.annual => (Icons.edit_calendar_outlined, good),
      InsightKind.renewal => (
        Icons.notifications_active_outlined,
        night ? const Color(0xffffb65a) : const Color(0xffb06b06),
      ),
      InsightKind.shortage => (Icons.warning_amber_rounded, orange),
    };
    return action(
      paper(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            iconFrame(icon, color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    idea.title,
                    style: type(15.8, weight: strong, height: 1.35),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    idea.note,
                    style: type(13.5, color: quiet, height: 1.42),
                  ),
                  if (idea.kind != InsightKind.budget &&
                      idea.kind != InsightKind.change) ...[
                    const SizedBox(height: 10),
                    _adviceSamples(idea),
                  ],
                ],
              ),
            ),
          ],
        ),
        gap: 10,
        pad: const EdgeInsets.all(14),
      ),
      () => _openIdea(idea),
      key: switch (idea.kind) {
        InsightKind.budget => 'classic-over',
        InsightKind.change => 'classic-change',
        _ => 'classic-idea-${idea.id}',
      },
    );
  }
}

/// One hue per category in the classic sheet, ranking, budget and chart.
/// Locally selected colours override the built-in palette.
Color _classicCategoryColor(Category c) {
  if (c.color >= 0) return _catColor(c);
  return Color(switch (c.id) {
    'home' => 0xff0d9ba3,
    'food' => 0xfff17e2a,
    'market' => 0xffe4487d,
    'cloud' => 0xffdb784f,
    'daily' => 0xff239c65,
    'music' => 0xff9164ed,
    'train' => 0xff3887ed,
    'coffee' => 0xff9f6d51,
    'phone' => 0xff5774e6,
    'learning' => 0xff119aba,
    'trip' => 0xff8769db,
    'game' => 0xffa462c4,
    'pay' => 0xff25af5a,
    'bonus' => 0xffce971e,
    'refund' => 0xff78869a,
    'interest' => 0xff9668fd,
    'gift' || 'cash' => 0xffff6069,
    _ => c.icon.tone.toARGB32(),
  });
}

class _CategoryMark extends StatelessWidget {
  const _CategoryMark(this.category, this.size);
  final Category category;
  final double size;
  @override
  Widget build(BuildContext context) {
    final color = _classicCategoryColor(category);
    final icon = _receiptLook(category).$2;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * .22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            mix(color, Colors.white, .11),
            color,
            mix(color, Colors.black, .07),
          ],
        ),
      ),
      child: Icon(icon, size: size * .51, color: Colors.white),
    );
  }
}

class _CategoryAllowance extends StatelessWidget {
  const _CategoryAllowance(
    this.c,
    this.limit,
    this.paid,
    this.host, {
    this.summary = false,
    this.usual,
  });
  final Category c;
  final int limit, paid;
  final _OverviewState host;
  final bool summary;
  final String? usual;

  @override
  Widget build(BuildContext context) {
    final hidden = host.hidden;
    final over = !hidden && limit > 0 && paid > limit;
    final tint = over
        ? (context.dark ? const Color(0xffff965b) : const Color(0xffbf4c08))
        : _classicCategoryColor(c);
    String amount(int n, {bool compact = false}) =>
        hidden ? '••••' : host.book.displayUnits(n, compact: compact);
    final rest = hidden
        ? '••••'
        : over
        ? '超出 ${amount(paid - limit)}'
        : '剩余 ${amount(limit - paid)}';
    final current = hidden
        ? '••••'
        : summary
        ? '${amount(paid)} / ${amount(limit, compact: true)}'
        : limit > 0
        ? '花了 ${amount(paid)}'
        : paid > 0
        ? '本月 ${amount(paid)}'
        : '本月还没花';
    final used = !hidden && !summary && limit == 0 && usual != null
        ? '$current · 平时约 $usual'
        : current;
    Widget right(String label, TextStyle style) => Flexible(
      child: Align(
        alignment: Alignment.centerRight,
        child: fitText(label, style, alignment: Alignment.centerRight),
      ),
    );
    Widget track() => ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Container(
        height: 5.5,
        color: context.text.withValues(alpha: .075),
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: hidden || limit <= 0 ? 0 : unit(paid / limit),
          child: Container(
            decoration: BoxDecoration(
              color: tint,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        ),
      ),
    );
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: context.dark ? const Color(0xff343438) : Colors.white,
            boxShadow: const [
              BoxShadow(
                color: Colors.black12,
                offset: Offset(0, 2),
                blurRadius: 7,
              ),
            ],
          ),
          child: _CategoryMark(c, 35),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: fitText(
                      _receiptLabel(c),
                      type(15.5, weight: semibold),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  if (limit > 0 && summary)
                    right(
                      rest,
                      type(
                        14.5,
                        weight: strong,
                        color: over ? tint : context.secondary,
                      ),
                    )
                  else if (limit > 0) ...[
                    right(
                      amount(limit, compact: true),
                      type(15.5, weight: strong),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: context.secondary,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              if (limit > 0 && !summary) ...[
                track(),
                const SizedBox(height: 6),
              ],
              Row(
                children: [
                  Expanded(
                    child: fitText(
                      used,
                      type(12.5, color: context.secondary),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  if (limit > 0 && !summary && !hidden)
                    right(
                      rest,
                      type(12.5, color: over ? tint : context.secondary),
                    ),
                ],
              ),
              if (limit > 0 && summary) ...[const SizedBox(height: 7), track()],
            ],
          ),
        ),
        if (limit == 0) ...[
          const SizedBox(width: 10),
          CircleAvatar(
            radius: 15,
            backgroundColor: context.text.withValues(alpha: .07),
            child: Icon(Icons.add_rounded, color: context.secondary, size: 20),
          ),
        ],
      ],
    );
  }
}

/// The two side notches are holes in the ticket, so they retain the correct
/// background on both surfaces and during route transitions.
class _AllowanceTicketCut extends CustomClipper<Path> {
  const _AllowanceTicketCut();
  @override
  Path getClip(Size size) {
    final center = size.height / 2;
    final body = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(13)),
      );
    final cuts = Path()
      ..addOval(Rect.fromCircle(center: Offset(0, center), radius: 6.5))
      ..addOval(
        Rect.fromCircle(center: Offset(size.width, center), radius: 6.5),
      );
    return Path.combine(PathOperation.difference, body, cuts);
  }

  @override
  bool shouldReclip(_AllowanceTicketCut old) => false;
}

class _AllowanceEdge extends CustomClipper<Path> {
  const _AllowanceEdge();
  @override
  Path getClip(Size size) {
    final edge = math.min(size.width / 2, 3.4);
    final line = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0);
    const count = 8;
    for (int i = 0; i < count; i++) {
      line
        ..lineTo(size.width - edge, (i + .5) * size.height / count)
        ..lineTo(size.width, (i + 1) * size.height / count);
    }
    return line
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(_AllowanceEdge old) => false;
}

extension _ClassicCaps on _OverviewState {
  // Approximate a typical month from up to three prior calendar months.
  // Include quiet months, but never count months before the book started.
  Map<String, String> _usualSpending() {
    if (hidden) return const {};
    final first = book.all.reversed.where((e) => e.counts).firstOrNull;
    if (first == null) return const {};
    final begin = dateAt(first.day);
    final months = ((today.year - begin.year) * 12 + today.month - begin.month)
        .clamp(0, 3);
    if (months == 0) return const {};
    final totals = book.allocations(
      DaySpan(
        Period.month.at(0, shift: -months).start,
        Period.month.at(0).start - 1,
      ),
      posted: true,
    );
    final scale = months * math.pow(10, places(book.base)).toInt();
    final result = <String, String>{};
    for (final entry in totals.entries) {
      final units = entry.value;
      final major =
          units ~/ scale + (units.remainder(scale) * 2 >= scale ? 1 : 0);
      if (major > 0) {
        result[entry.key] =
            '${symbolOf(book.base)}${rawUnits(major, 0, group: true)}';
      }
    }
    return result;
  }

  Future<void> classicChangeCap(Category c, int paid) async {
    final current = book.caps[c.id];
    final n = await budgetInput(
      '${c.name}预算',
      initial: current,
      clear: current != null,
      note: hidden ? null : '本月已花 ${cash(paid, book.base)}',
    );
    if (!mounted || n == null) return;
    mutate(() {
      if (n == 0) {
        book.caps.remove(c.id);
      } else {
        book.caps[c.id] = n;
      }
    });
  }

  Future<void> classicCategoryBudgets() =>
      preferenceScreen('分类预算', (ctx, refresh) {
        final all = _receiptCategories(book, false, all: true);
        final assigned = all.where((c) => (book.caps[c.id] ?? 0) > 0).toList();
        final open = all.where((c) => !c.hidden && !assigned.contains(c));
        final paid = book.allocations(Period.month.at(0), posted: true);
        final usual = _usualSpending();
        final total = book.budget,
            remaining = book.unallocated,
            spent = total - remaining;
        final width = math.max(1, math.max(total, spent));
        String money(int n) =>
            hidden ? '••••' : book.showTotal(n, compact: true);
        final note = hidden
            ? '••••'
            : remaining >= 0
            ? '还有 ${money(remaining)} 没分'
            : '超出 ${money(-remaining)}';
        Widget cap(Category c) => GestureDetector(
          key: Key('classic-cap-${c.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () async {
            await classicChangeCap(c, paid[c.id] ?? 0);
            refresh();
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10.5, 16, 10.5),
            child: _CategoryAllowance(
              c,
              book.inBase(book.caps[c.id] ?? 0),
              paid[c.id] ?? 0,
              this,
              usual: usual[c.id],
            ),
          ),
        );
        return [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: ctx.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  key: const Key('classic-cap-total'),
                  onTap: () async {
                    await budget();
                    refresh();
                  },
                  child: Row(
                    children: [
                      Expanded(
                        child: fitText(
                          '每月总预算',
                          type(14.5, color: ctx.secondary),
                          alignment: Alignment.centerLeft,
                        ),
                      ),
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: fitText(
                            total > 0 ? money(total) : '设置',
                            type(17, weight: strong),
                            alignment: Alignment.centerRight,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 19,
                        color: ctx.secondary,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 15),
                ClipPath(
                  clipper: const _AllowanceTicketCut(),
                  child: SizedBox(
                    height: 52,
                    child: LayoutBuilder(
                      builder: (ctx, box) {
                        final bars = <Widget>[];
                        var x = 0.0;
                        if (!hidden) {
                          for (final c in assigned) {
                            final w = book.caps[c.id]! / width * box.maxWidth;
                            final last = x + w >= box.maxWidth - .1;
                            final child = ColoredBox(
                              color: _classicCategoryColor(c),
                              child: Center(
                                child: w < 21
                                    ? null
                                    : Icon(
                                        _receiptLook(c).$2,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                              ),
                            );
                            bars.add(
                              Positioned(
                                left: x,
                                top: 0,
                                bottom: 0,
                                width: w + (last ? 0 : 1.7),
                                child: last
                                    ? child
                                    : ClipPath(
                                        clipper: const _AllowanceEdge(),
                                        child: child,
                                      ),
                              ),
                            );
                            x += w;
                          }
                        }
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(
                              color: ctx.text.withValues(alpha: .05),
                              child: CustomPaint(
                                painter: _ForecastInk(
                                  ctx.secondary.withValues(alpha: .29),
                                  gap: 7,
                                ),
                              ),
                            ),
                            ...bars.reversed,
                          ],
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 11),
                Row(
                  children: [
                    Expanded(
                      child: fitText(
                        assigned.isEmpty ? '还没分到分类里' : '分类加起来 ${money(spent)}',
                        type(13, color: ctx.secondary),
                        alignment: Alignment.centerLeft,
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (assigned.isNotEmpty)
                      Expanded(
                        child: fitText(
                          note,
                          type(
                            13,
                            color: remaining < 0 && !hidden
                                ? ctx.accent
                                : ctx.secondary,
                          ),
                          alignment: Alignment.centerRight,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: ctx.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              children: [
                for (final c in assigned) cap(c),
                for (final c in open) cap(c),
              ],
            ),
          ),
        ];
      });
}

class _StatementChoice extends StatelessWidget {
  const _StatementChoice(
    this.labels,
    this.selected,
    this.pick, {
    required this.width,
    required this.reduce,
    required this.tag,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> pick;
  final double width;
  final bool reduce;
  final String tag;
  @override
  Widget build(BuildContext context) {
    final night = context.dark;
    final duration = Duration(milliseconds: reduce ? 0 : 235);
    return Container(
      width: width,
      height: 46,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: Colors.white.withValues(alpha: night ? .21 : .73),
          width: .7,
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: night
              ? const [Color(0xff41414a), Color(0xff2b2b30), Color(0xff36363f)]
              : const [Color(0xfffdfdfd), Color(0xeefafafa), Color(0xfffdfdfd)],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: night ? .21 : .10),
            blurRadius: 19,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (ctx, box) {
          final w = box.maxWidth / labels.length;
          return GestureDetector(
            // Each segment provides its own tap target. The enclosing drag
            // surface must not add a second offset to the semantic bounds.
            excludeFromSemantics: true,
            behavior: HitTestBehavior.opaque,
            onHorizontalDragUpdate: (d) {
              final i = (d.localPosition.dx / w).floor().clamp(
                0,
                labels.length - 1,
              );
              if (i != selected) pick(i);
            },
            child: Stack(
              children: [
                if (selected >= 0)
                  AnimatedPositioned(
                    duration: duration,
                    curve: Curves.easeOutQuart,
                    left: w * selected,
                    width: w,
                    top: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: night ? const Color(0xff3b3b41) : Colors.white,
                        borderRadius: BorderRadius.circular(25),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: night ? .36 : .12,
                            ),
                            blurRadius: 11,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                    ),
                  ),
                Row(
                  children: [
                    for (int i = 0; i < labels.length; i++)
                      Expanded(
                        child: Semantics(
                          container: true,
                          label: labels[i],
                          excludeSemantics: true,
                          selected: i == selected,
                          button: true,
                          onTap: () => pick(i),
                          child: GestureDetector(
                            key: Key(
                              tag == 'report'
                                  ? (i == 0
                                        ? 'classic-custom'
                                        : 'classic-report-${i - 1}')
                                  : 'classic-$tag-$i',
                            ),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => pick(i),
                            child: Center(
                              child: fitText(
                                labels[i],
                                type(
                                  14.8,
                                  weight: i == selected ? strong : semibold,
                                  color: i == selected
                                      ? ctx.text
                                      : ctx.secondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StatementRule extends CustomPainter {
  _StatementRule(this.tint);
  final Color tint;
  @override
  void paint(Canvas c, Size size) {
    final p = Paint()
      ..color = tint
      ..strokeWidth = .9;
    for (double x = 0; x < size.width; x += 8) {
      c.drawLine(Offset(x, .5), Offset(math.min(size.width, x + 4), .5), p);
    }
  }

  @override
  bool shouldRepaint(_StatementRule old) => old.tint != tint;
}

class _ForecastInk extends CustomPainter {
  _ForecastInk(this.tone, {this.gap = 4});
  final Color tone;
  final double gap;
  @override
  void paint(Canvas c, Size size) {
    final bounds = Offset.zero & size;
    c.save();
    c.clipRect(bounds);
    c.drawRect(bounds, Paint()..color = tone.withValues(alpha: tone.a * .14));
    final line = Paint()
      ..color = tone
      ..strokeWidth = 1.5;
    for (double x = -size.height; x < size.width; x += gap) {
      c.drawLine(Offset(x, size.height), Offset(x + size.height, 0), line);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_ForecastInk old) => old.tone != tone || old.gap != gap;
}

class _RingShare extends CustomPainter {
  _RingShare(this.shares, this.colors, this.hidden, this.background);
  final List<double> shares;
  final List<Color> colors;
  final bool hidden;
  final Color background;
  @override
  void paint(Canvas c, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * .42;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.shortestSide * .16;
    final circle = Rect.fromCircle(center: center, radius: radius);
    if (hidden || !shares.any((v) => v > 0)) {
      c.drawCircle(center, radius, p..color = background);
      return;
    }
    double start = -math.pi / 2;
    for (int i = 0; i < shares.length; i++) {
      final angle = 2 * math.pi * shares[i];
      if (angle <= 0) continue;
      final space = shares.length <= 1 ? 0.0 : math.min(.032, angle * .19);
      c.drawArc(
        circle,
        start + space / 2,
        angle - space,
        false,
        p..color = colors[i],
      );
      start += angle;
    }
  }

  @override
  bool shouldRepaint(_RingShare old) =>
      old.hidden != hidden ||
      old.background != background ||
      old.colors != colors ||
      old.shares != shares;
}

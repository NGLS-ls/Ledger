part of 'main.dart';

/// Common calendar for the calendar page, report and single-date fields.
/// Painting bands behind a whole row avoids seams between adjacent days.
class _Month extends StatefulWidget {
  const _Month({
    required this.month,
    required this.pick,
    required this.turn,
    required this.tick,
    required this.hidden,
    this.book,
    this.focus,
    this.span,
    this.drag,
    this.dragEnd,
    this.water = false,
    this.small = false,
    this.prefix = 'date',
    this.startOfWeek = 1,
    this.onCancel,
  });
  final DateTime month;
  final SampleBook? book;
  final int? focus;
  final int startOfWeek;
  final DaySpan? span;
  final bool hidden, small, water;
  final String prefix;
  final ValueChanged<int> pick, turn;
  final void Function(int anchor, int extent)? drag;
  final VoidCallback tick;
  final VoidCallback? dragEnd, onCancel;
  @override
  State<_Month> createState() => _MonthState();
}

class _MonthState extends State<_Month> {
  Timer? edge;
  int? anchor, extent;
  int side = 0;
  double width = 0;
  Offset current = Offset.zero;
  int get skip =>
      (DateTime(widget.month.year, widget.month.month).weekday -
          widget.startOfWeek) %
      7;
  int get first =>
      dayOffset(DateTime(widget.month.year, widget.month.month)) - skip;
  int get count =>
      (DateTime(widget.month.year, widget.month.month + 1, 0).day + skip + 6) ~/
      7;
  double get h => widget.small ? 39 : 46;
  int at(Offset p) =>
      (first +
              (p.dx * 7 / width).floor().clamp(0, 6) +
              (p.dy / h).floor().clamp(0, count - 1) * 7)
          .clamp(firstDay, lastDay);
  @override
  void dispose() {
    edge?.cancel();
    super.dispose();
  }

  void finish({bool cancel = false}) {
    edge?.cancel();
    side = 0;
    if (anchor == null) return;
    anchor = extent = null;
    if (cancel) {
      widget.onCancel?.call();
    } else {
      widget.dragEnd?.call();
    }
  }

  void update(Offset p) {
    if (anchor == null) return;
    current = p;
    final d = at(p);
    if (extent != d) {
      extent = d;
      widget.tick();
      widget.drag?.call(anchor!, d);
    }
    final sideNow = p.dx < 8 || p.dy < 0
        ? -1
        : p.dx > width - 8 || p.dy > count * h
        ? 1
        : 0;
    if (sideNow == side) return;
    side = sideNow;
    edge?.cancel();
    if (side == 0) return;
    edge = Timer.periodic(const Duration(milliseconds: 615), (_) {
      if (!mounted || anchor == null) return;
      widget.turn(side);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && anchor != null) update(current);
      });
    });
  }

  String shortAmount(int v) {
    if (widget.book != null) {
      v =
          (widget.book!.inBase(v) /
                  math.pow(10, places(widget.book!.base)) *
                  100)
              .round();
    }
    if (v >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}万';
    if (v >= 100000) return '${(v / 100000).toStringAsFixed(1)}k';
    return v < 100 ? '‹1' : '${(v / 100).round()}';
  }

  Widget cell(BuildContext ctx, int d) {
    final date = dateAt(d);
    final off = date.month != widget.month.month;
    final selected = widget.span;
    final cap = selected != null && (d == selected.start || d == selected.end);
    final focus = selected == null && widget.focus == d;
    final inside = selected?.contains(d) ?? false;
    final active = cap || focus;
    final rows = widget.book?.on(d) ?? const <Entry>[];
    final expense = rows.sum(Flow.expense), income = rows.sum(Flow.income);
    final pending = !widget.hidden && rows.any((e) => e.planned);
    final fg = active
        ? ctx.sheet
        : off && !inside
        ? ctx.text.withValues(alpha: .29)
        : d == 0
        ? ctx.accent
        : ctx.text;
    final text = expense > 0
        ? shortAmount(expense)
        : income > 0
        ? '+${shortAmount(income)}'
        : '';
    final color = active
        ? fg
        : expense > 0
        ? ctx.secondary
        : ctx.positive;
    final show = !widget.small && !widget.hidden && text.isNotEmpty;
    return Expanded(
      child: Semantics(
        selected: active || inside,
        button: true,
        label:
            '${date.year}年${shortDate(date)} ${week(date)}${show ? ", $text" : ""}${pending ? ", 待扣" : ""}',
        child: ExcludeSemantics(
          child: GestureDetector(
            key: ValueKey('${widget.prefix}-$d'),
            behavior: HitTestBehavior.opaque,
            onTap: d < firstDay || d > lastDay ? null : () => widget.pick(d),
            child: SizedBox(
              height: h,
              child: Center(
                child: AnimatedContainer(
                  duration: Duration(
                    milliseconds:
                        anchor != null || MediaQuery.disableAnimationsOf(ctx)
                        ? 0
                        : 120,
                  ),
                  curve: Curves.easeOutCubic,
                  height: widget.small ? 33 : 41,
                  width: widget.small ? 33 : 39,
                  decoration: BoxDecoration(
                    color: cap
                        ? (ctx.dark
                              ? const Color(0xffffa08d)
                              : const Color(0xffbe402b))
                        : focus
                        ? ctx.text
                        : widget.water && !off && !inside
                        ? ctx.surface.withValues(alpha: show ? .64 : .28)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(widget.small ? 18 : 14),
                    border: !active && d == 0
                        ? Border.all(
                            color: ctx.accent.withValues(alpha: .56),
                            width: .9,
                          )
                        : null,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        height: widget.small ? 21 : 20,
                        child: fitText(
                          '${date.day}',
                          type(
                            widget.small ? 14 : 15.5,
                            color: fg,
                            weight: active || d == 0 || inside
                                ? strong
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (!widget.small)
                        SizedBox(
                          height: 11,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (show)
                                Flexible(
                                  child: fitText(
                                    text,
                                    type(
                                      9.5,
                                      color: color.withValues(
                                        alpha: off && !active ? .53 : .94,
                                      ),
                                      weight: semibold,
                                    ),
                                  ),
                                ),
                              if (pending)
                                Padding(
                                  padding: EdgeInsets.only(left: show ? 2 : 0),
                                  child: Icon(
                                    Icons.circle_outlined,
                                    size: 7,
                                    color: active ? fg : ctx.positive,
                                  ),
                                ),
                            ],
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
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (ctx, box) {
      width = box.maxWidth;
      final selected = widget.span;
      final track = mix(ctx.surface, ctx.accent, ctx.dark ? .19 : .135);
      final rangeHeight = widget.small ? 33.0 : 39.0;
      Widget row(int start) {
        final end = start + 6;
        final has =
            selected != null &&
            selected.length > 1 &&
            selected.start <= end &&
            selected.end >= start;
        final left = has ? (selected.start - start).clamp(0, 6) : 0;
        final right = has ? (end - selected.end).clamp(0, 6) : 0;
        final cw = width / 7;
        return SizedBox(
          height: h,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (has)
                Positioned(
                  left: left * cw + (selected.start >= start ? cw / 2 : 0),
                  right: right * cw + (selected.end <= end ? cw / 2 : 0),
                  height: rangeHeight,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: track,
                      borderRadius: BorderRadius.horizontal(
                        left: Radius.circular(selected.start < start ? 10 : 0),
                        right: Radius.circular(selected.end > end ? 10 : 0),
                      ),
                    ),
                  ),
                ),
              Row(children: [for (int i = 0; i < 7; i++) cell(ctx, start + i)]),
            ],
          ),
        );
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 29,
            child: Row(
              children: [
                for (int i = 0; i < 7; i++)
                  Expanded(
                    child: Center(
                      child: fitText(
                        '一二三四五六日'[(i + widget.startOfWeek - 1) % 7],
                        type(12, color: ctx.secondary, weight: semibold),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Listener(
            onPointerCancel: (_) => finish(cancel: true),
            onPointerDown: (e) {
              if (anchor != null) finish(cancel: true);
            },
            child: GestureDetector(
              onLongPressStart: widget.drag == null
                  ? null
                  : (v) {
                      anchor = at(v.localPosition);
                      update(v.localPosition);
                    },
              onLongPressMoveUpdate: widget.drag == null
                  ? null
                  : (v) => update(v.localPosition),
              onLongPressEnd: widget.drag == null ? null : (v) => finish(),
              onLongPressCancel: widget.drag == null
                  ? null
                  : () => finish(cancel: true),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [for (int i = 0; i < count; i++) row(first + i * 7)],
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Month heading with a compact shortcut to a year of month names.
class _MonthBrowser extends StatefulWidget {
  const _MonthBrowser({
    required this.month,
    required this.visit,
    required this.content,
    required this.reduce,
    this.prefix = 'browse',
  });
  final DateTime month;
  final ValueChanged<DateTime> visit;
  final Widget content;
  final String prefix;
  final bool reduce;
  @override
  State<_MonthBrowser> createState() => _MonthBrowserState();
}

class _MonthBrowserState extends State<_MonthBrowser> {
  int? year;
  int dir = 1;
  void flip(int n) {
    if (year != null) {
      setState(() => year = (year! + n).clamp(1900, 2199));
    } else {
      final d = DateTime(widget.month.year, widget.month.month + n);
      if (d.year < 1900 || d.year > 2199) return;
      dir = n;
      widget.visit(d);
    }
  }

  double travel = 0;
  @override
  Widget build(BuildContext context) {
    final d = widget.month;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => travel = 0,
      onHorizontalDragUpdate: (e) => travel += e.delta.dx,
      onHorizontalDragEnd: (e) {
        final v = e.velocity.pixelsPerSecond.dx;
        if (travel.abs() > 42 || v.abs() > 390) {
          flip((v.abs() > 390 ? v : travel) > 0 ? -1 : 1);
        }
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  key: Key('${widget.prefix}-heading'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () =>
                      setState(() => year = year == null ? d.year : null),
                  child: SizedBox(
                    height: 46,
                    child: Row(
                      children: [
                        const SizedBox(width: 6),
                        Flexible(
                          child: fitText(
                            year == null
                                ? '${d.year} 年 ${d.month} 月'
                                : '$year 年',
                            type(17, weight: strong),
                          ),
                        ),
                        const SizedBox(width: 5),
                        AnimatedRotation(
                          turns: year == null ? 0 : .5,
                          duration: Duration(
                            milliseconds: widget.reduce ? 0 : 175,
                          ),
                          child: Icon(
                            Icons.expand_more_rounded,
                            color: context.secondary,
                            size: 17,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              ActionIcon(
                Icons.chevron_left_rounded,
                year == null ? '上个月' : '上一年',
                () => flip(-1),
              ),
              ActionIcon(
                Icons.chevron_right_rounded,
                year == null ? '下个月' : '下一年',
                () => flip(1),
              ),
            ],
          ),
          AnimatedSize(
            duration: Duration(milliseconds: widget.reduce ? 0 : 215),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: year != null
                ? _YearChoices(
                    year: year!,
                    selected: d,
                    pick: (m) {
                      setState(() => year = null);
                      widget.visit(m);
                    },
                  )
                : TweenAnimationBuilder<double>(
                    duration: Duration(milliseconds: widget.reduce ? 0 : 205),
                    tween: Tween(begin: 0, end: 1),
                    curve: Curves.easeOutCubic,
                    child: widget.content,
                    builder: (_, v, c) => Opacity(
                      opacity: .55 + .45 * v,
                      child: Transform.translate(
                        offset: Offset(dir * (1 - v) * 15, 0),
                        child: c,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _YearChoices extends StatelessWidget {
  const _YearChoices({
    required this.year,
    required this.selected,
    required this.pick,
  });
  final int year;
  final DateTime selected;
  final ValueChanged<DateTime> pick;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (int i = 0; i < 4; i++)
        Row(
          children: [
            for (int j = 1; j <= 3; j++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: _Button(
                    '${i * 3 + j} 月',
                    () => pick(DateTime(year, i * 3 + j)),
                    fill: true,
                    primary:
                        year == selected.year && i * 3 + j == selected.month,
                  ),
                ),
              ),
          ],
        ),
    ],
  );
}

// Month-relative dates have no weekday alignment. Share the seven-column
// layout across statement settings and monthly repayment dates.
class _MonthDays extends StatelessWidget {
  const _MonthDays(this.day);
  final Widget Function(int) day;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (int row = 0; row < 5; row++)
        Row(
          children: [
            for (int i = row * 7 + 1; i <= row * 7 + 7; i++)
              Expanded(child: i <= 31 ? day(i) : const SizedBox.shrink()),
          ],
        ),
    ],
  );
}

class _DateNumber extends StatelessWidget {
  const _DateNumber(
    this.day, {
    super.key,
    required this.selected,
    required this.onPick,
  });
  final int day;
  final bool selected;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    label: '$day 号',
    button: true,
    onTap: onPick,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPick,
      child: SizedBox(
        height: 48,
        child: Center(
          child: Container(
            width: 40,
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: selected ? context.link : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: fitText(
              '$day',
              type(
                17,
                weight: selected ? strong : FontWeight.w500,
                color: selected ? Colors.white : context.text,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

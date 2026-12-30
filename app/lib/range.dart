part of 'main.dart';

/// A range has one source of truth. The calendar opens immediately under
/// the same scrubber. Either control can change either endpoint.
extension _ReportDates on _OverviewState {
  Widget reportDates() {
    final w = window;
    final d = w.span;
    final active = Period.values.indexWhere((p) => book.rangeFor(p) == d);
    final a = dateAt(d.start), b = dateAt(d.end);
    void apply(DaySpan span, {bool zoom = true}) {
      change(() => w.select(span, zoom: zoom));
    }

    void open() {
      tick();
      change(() {
        w.expanded = !w.expanded;
        w.pending = null;
        w.edge = 0;
        w.month = monthOf(w.start);
      });
    }

    void step(int by) {
      tick();
      apply(d.adjust(w.edge, by, first, last), zoom: false);
      w.month = monthOf(w.edge > 0 ? w.end : w.start);
    }

    void toggle(int dir) {
      tick();
      change(() {
        w.pending = null;
        w.edge = w.edge == dir ? 0 : dir;
        w.month = monthOf(dir > 0 ? w.end : w.start);
      });
    }

    void tap(int value) {
      tick();
      change(() {
        if (w.edge != 0) {
          final span = w.edge < 0
              ? DaySpan(value, math.max(value, w.end))
              : DaySpan(math.min(value, w.start), value);
          w.select(span);
          w.month = monthOf(value);
        } else if (w.pending == null) {
          w.pending = value;
          w.month = monthOf(value);
          w.span = DaySpan(value, value);
          w.revision++;
        } else {
          w.select(DaySpan.between(w.pending!, value));
          w.month = monthOf(value);
        }
      });
    }

    Widget edge(int dir, DateTime day) => Expanded(
      child: Semantics(
        button: true,
        label: dir < 0 ? '开始日' : '结束日',
        selected: w.edge == dir,
        child: GestureDetector(
          key: Key(dir < 0 ? 'from-day' : 'to-day'),
          behavior: HitTestBehavior.opaque,
          onTap: () => toggle(dir),
          child: AnimatedContainer(
            duration: Duration(milliseconds: reduce ? 0 : 150),
            height: 38,
            decoration: BoxDecoration(
              color: w.edge == dir
                  ? context.accent.withValues(alpha: .14)
                  : context.text.withValues(alpha: .054),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: fitText(
              stamp(day).replaceAll('-', '.'),
              type(
                14,
                color: w.edge == dir ? context.accent : context.text,
                weight: semibold,
              ),
            ),
          ),
        ),
      ),
    );
    return panelPaper(
      Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  label: '选择报告区间',
                  button: true,
                  expanded: w.expanded,
                  child: GestureDetector(
                    key: const Key('period-open'),
                    behavior: HitTestBehavior.opaque,
                    onTap: open,
                    child: SizedBox(
                      height: 43,
                      child: Row(
                        children: [
                          const SizedBox(width: 5),
                          Flexible(
                            child: fitText(
                              d.label,
                              type(20, weight: strong, spacing: -.35),
                              alignment: Alignment.centerLeft,
                            ),
                          ),
                          const SizedBox(width: 6),
                          AnimatedRotation(
                            turns: w.expanded ? .5 : 0,
                            duration: Duration(milliseconds: reduce ? 0 : 235),
                            child: Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 19,
                              color: context.secondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${d.length} 天',
                style: type(13, color: context.secondary, weight: semibold),
              ),
              const SizedBox(width: 5),
            ],
          ),
          _PeriodTrack(
            span: d,
            revision: w.revision,
            index: stats,
            book: book,
            view: w.view,
            hidden: hidden,
            reduce: reduce,
            tick: tick,
            reset: () => apply(w.initial),
            changed: (span, part) {
              change(() {
                w.select(span, zoom: false);
                final visible = Period.month.at(dayOffset(w.month));
                final focus = part < 0
                    ? span.start
                    : part > 0
                    ? span.end
                    : span.start;
                if (!visible.contains(focus)) w.month = monthOf(focus);
              });
            },
          ),
          const SizedBox(height: 4),
          _Fold(
            open: !w.expanded,
            reduce: reduce,
            child: _Segments(
              [for (final p in Period.values) p.label],
              active,
              (i) {
                tick();
                apply(book.rangeFor(Period.values[i]));
              },
              flat: true,
              height: 39,
              reduce: reduce,
              key: const Key('presets'),
            ),
          ),
          _Fold(
            open: w.expanded,
            reduce: reduce,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 7),
                _rule(context, indent: 4),
                _MonthBrowser(
                  month: w.month,
                  visit: (v) => change(() => w.month = v),
                  reduce: reduce,
                  prefix: 'period',
                  content: _Month(
                    month: w.month,
                    prefix: 'range',
                    startOfWeek: book.weekStart,
                    small: true,
                    hidden: hidden,
                    span: d,
                    pick: tap,
                    tick: tick,
                    drag: (a, b) {
                      w.dragOrigin ??= d;
                      change(
                        () => w.select(DaySpan.between(a, b), zoom: false),
                      );
                    },
                    dragEnd: () => change(() {
                      w.dragOrigin = null;
                      w.revision++;
                    }),
                    onCancel: () => change(() {
                      if (w.dragOrigin != null) w.select(w.dragOrigin!);
                      w.dragOrigin = null;
                    }),
                    turn: (dir) => change(() {
                      final m = DateTime(w.month.year, w.month.month + dir);
                      if (m.year >= 1900 && m.year <= 2199) w.month = m;
                    }),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    edge(-1, a),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 7),
                      child: Text(
                        '—',
                        style: type(12, color: context.secondary),
                      ),
                    ),
                    edge(1, b),
                    ActionIcon(Icons.edit_calendar_outlined, '输入起止日', () async {
                      final v = await exactRange(d);
                      if (v != null && mounted) apply(v);
                    }, size: 20),
                  ],
                ),
                Row(
                  children: [
                    ActionIcon(
                      Icons.remove_rounded,
                      '前移一天',
                      () => step(-1),
                      size: 18,
                    ),
                    Expanded(
                      child: fitText(
                        w.pending != null
                            ? '点选结束日'
                            : w.edge == 0
                            ? '整段平移'
                            : w.edge < 0
                            ? '调整开始日'
                            : '调整结束日',
                        type(13, color: context.secondary, weight: semibold),
                      ),
                    ),
                    ActionIcon(
                      Icons.add_rounded,
                      '后移一天',
                      () => step(1),
                      size: 18,
                    ),
                    const SizedBox(width: 12),
                    _Button('收起', open, small: true, primary: true),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      pad: 12,
    );
  }

  Future<DaySpan?> exactRange(DaySpan d) async {
    String a = stamp(dateAt(d.start)), b = stamp(dateAt(d.end));
    String? error;
    return panel<DaySpan>(
      '起止日期',
      (ctx) => StatefulBuilder(
        builder: (ctx, update) => Column(
          children: [
            for (final left in [true, false])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextFormField(
                  initialValue: left ? a : b,
                  key: Key(left ? 'exact-first' : 'exact-last'),
                  textInputAction: left
                      ? TextInputAction.next
                      : TextInputAction.done,
                  keyboardType: TextInputType.datetime,
                  style: type(18, weight: semibold),
                  onChanged: (s) {
                    if (left) {
                      a = s;
                    } else {
                      b = s;
                    }
                  },
                  decoration: InputDecoration(
                    labelText: left ? '开始日' : '结束日',
                    hintText: 'YYYY-MM-DD',
                  ),
                ),
              ),
            if (error != null) Text(error!, style: type(14, color: ctx.accent)),
            const SizedBox(height: 10),
            _Button(
              '应用',
              () {
                final x = parseDate(a), y = parseDate(b);
                if (x == null || y == null) {
                  update(() => error = '输入有效日期，例如 2026-12-08');
                  return;
                }
                if (y < x) {
                  update(() => error = '结束日早于开始日');
                  return;
                }
                Navigator.pop(ctx, DaySpan(x, y));
              },
              primary: true,
              fill: true,
            ),
          ],
        ),
      ),
    );
  }
}

class _PeriodTrack extends StatefulWidget {
  const _PeriodTrack({
    required this.span,
    required this.index,
    required this.book,
    required this.view,
    required this.revision,
    required this.hidden,
    required this.reduce,
    required this.tick,
    required this.reset,
    required this.changed,
  });
  final DaySpan span;
  final LedgerBook book;
  final SpendingIndex index;
  final int view, revision;
  final bool hidden, reduce;
  final VoidCallback tick, reset;
  final void Function(DaySpan value, int part) changed;
  @override
  State<_PeriodTrack> createState() => _PeriodTrackState();
}

class _PeriodTrackState extends State<_PeriodTrack>
    with WidgetsBindingObserver {
  late DaySpan axis = domain(widget.span);
  DaySpan? origin;
  late DaySpan originalAxis;
  int part = 0;
  double x = 0, lastX = 0, width = 0;
  int? readout;
  void inspect(Offset p) {
    final day = (axis.start + ((p.dx - pad) / step).floor()).clamp(
      axis.start,
      axis.end,
    );
    if (readout == day) return;
    setState(() => readout = day);
  }

  int direction = 0, autoShift = 0;
  Timer? edge;
  static const pad = 15.0;
  double get step => (width - 2 * pad) / axis.length;
  double get left => pad + (widget.span.start - axis.start) * step;
  double get right => pad + (widget.span.end + 1 - axis.start) * step;
  double get extra => math.max(7.0, (52 - right + left) / 2);
  double get gripL => (left - extra).clamp(8.0, width - 8);
  double get gripR => (right + extra).clamp(8.0, width - 8);

  DaySpan domain(DaySpan d) {
    final pad = math.max(7, (d.length * .37).round());
    final n = math.min(d.length + 2 * pad, lastDay - firstDay + 1);
    final start = (d.start - pad).clamp(firstDay, lastDay - n + 1);
    return DaySpan(start, start + n - 1);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s != AppLifecycleState.resumed && origin != null) finish(true);
  }

  @override
  void didUpdateWidget(_PeriodTrack old) {
    super.didUpdateWidget(old);
    if (widget.revision != old.revision) {
      edge?.cancel();
      direction = 0;
      origin = null;
      axis = domain(widget.span);
    } else if (origin == null &&
        (!axis.contains(widget.span.start) ||
            !axis.contains(widget.span.end))) {
      axis = domain(widget.span);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    edge?.cancel();
    super.dispose();
  }

  void choose(DaySpan d) {
    if (widget.span != d) widget.changed(d, part);
  }

  void begin(double pos) {
    autoShift = 0;
    originalAxis = axis;
    origin = widget.span;
    lastX = x = pos;
    part = pos < gripL + 13
        ? -1
        : pos > gripR - 13
        ? 1
        : 0;
    widget.tick();
    setState(() {});
  }

  void moved(double pos) {
    if (origin == null) return;
    lastX = pos;
    final by =
        ((pos - x) * originalAxis.length / (width - 2 * pad)).round() +
        autoShift;
    final d = origin!.adjust(part, by, firstDay, lastDay);
    if (!axis.contains(d.start) || !axis.contains(d.end)) {
      // Pan when the leading edge reaches the end of the visible track.
      final shift = d.start < axis.start
          ? d.start - axis.start
          : d.end - axis.end;
      axis = axis.adjust(0, shift, firstDay, lastDay);
      if (d.length > axis.length) axis = DaySpan(d.start, d.end);
    }
    choose(d);
    final side = pos <= pad
        ? -1
        : pos >= width - pad
        ? 1
        : 0;
    if (side == direction) return;
    direction = side;
    edge?.cancel();
    if (side != 0) {
      edge = Timer.periodic(const Duration(milliseconds: 145), (_) {
        if (!mounted || origin == null) return;
        final desired = side * math.max<int>(1, originalAxis.length ~/ 80);
        if (widget.span.adjust(part, desired, firstDay, lastDay) ==
            widget.span) {
          return;
        }
        autoShift += desired;
        moved(lastX);
      });
    }
  }

  void finish(bool cancel) {
    edge?.cancel();
    direction = 0;
    if (origin == null) return;
    if (cancel) {
      axis = originalAxis;
      choose(origin!);
    } else {
      widget.tick();
    }
    setState(() => origin = null);
  }

  String tickLabel(int d) {
    final a = dateAt(d);
    return axis.length > 750
        ? '${a.year}年'
        : axis.length > 140
        ? '${a.year % 100}.${two(a.month)}'
        : '${a.month}/${a.day}';
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (ctx, box) {
      width = box.maxWidth;
      final tone = widget.view == 1 ? ctx.positive : ctx.accent;
      final held = origin != null;
      final data = <int>[];
      final size = math.max(1, (axis.length / 78).ceil());
      if (!widget.hidden) {
        for (int d = axis.start; d <= axis.end; d += size) {
          data.add(
            widget.index.total(
              d,
              math.min(d + size - 1, axis.end),
              widget.view,
            ),
          );
        }
      }
      Widget grip(int which, double center) {
        String next(int step) {
          final span = widget.span.adjust(which, step, firstDay, lastDay);
          return stamp(dateAt(which < 0 ? span.start : span.end));
        }

        final hot = held && (part == which || part == 0);
        return Positioned(
          left: center - 7,
          top: 10,
          width: 14,
          height: 54,
          child: Semantics(
            label: which < 0 ? '开始日' : '结束日',
            value: stamp(
              dateAt(which < 0 ? widget.span.start : widget.span.end),
            ),
            increasedValue: next(1),
            decreasedValue: next(-1),
            onIncrease: () => widget.changed(
              widget.span.adjust(which, 1, firstDay, lastDay),
              which,
            ),
            onDecrease: () => widget.changed(
              widget.span.adjust(which, -1, firstDay, lastDay),
              which,
            ),
            child: AnimatedScale(
              key: Key(which < 0 ? 'start-handle' : 'end-handle'),
              duration: Duration(milliseconds: widget.reduce ? 0 : 110),
              scale: hot ? 1.12 : 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: ctx.dark ? const Color(0xfff0eae6) : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.black.withValues(alpha: .055),
                    width: .5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: ctx.dark ? .3 : .14,
                      ),
                      blurRadius: 5,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Center(
                  child: Container(
                    height: 18,
                    width: 2.5,
                    decoration: BoxDecoration(
                      color: ctx.dark ? ink : tone,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      final point = readout;
      final value = point == null
          ? 0
          : widget.index.total(point, point, widget.view);
      return Listener(
        onPointerCancel: (_) => finish(true),
        child: GestureDetector(
          key: const Key('window-track'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: (p) => begin(p.localPosition.dx),
          onHorizontalDragUpdate: (p) => moved(p.localPosition.dx),
          onHorizontalDragEnd: (_) => finish(false),
          onHorizontalDragCancel: () => finish(true),
          onDoubleTap: widget.reset,
          onLongPressStart: (e) => inspect(e.localPosition),
          onLongPressMoveUpdate: (e) => inspect(e.localPosition),
          onLongPressEnd: (_) => setState(() => readout = null),
          onLongPressCancel: () {
            if (readout != null) setState(() => readout = null);
          },
          onTapUp: (d) {
            final v = d.localPosition.dx;
            final day = (axis.start + ((v - pad) / step).floor()).clamp(
              axis.start,
              axis.end,
            );
            if (v < gripL - 6 || v > gripR + 6) {
              widget.tick();
              widget.changed(
                widget.span.adjust(
                  0,
                  day - ((widget.span.start + widget.span.end) ~/ 2),
                  firstDay,
                  lastDay,
                ),
                0,
              );
            }
          },
          child: Semantics(
            label: widget.hidden ? null : "趋势缩略图，柱高按金额平方根缩放，长按查看单日金额",
            child: SizedBox(
              height: 95,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: gripL,
                    right: width - gripR,
                    top: 5,
                    height: 64,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tone.withValues(alpha: held ? .14 : .086),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.symmetric(
                          horizontal: BorderSide(
                            color: tone.withValues(alpha: held ? .75 : .37),
                            width: 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: pad,
                    right: pad,
                    top: 10,
                    height: 53,
                    child: CustomPaint(
                      painter: _DailyBars(
                        data,
                        step * size,
                        ctx.text.withValues(alpha: .17),
                        tone,
                        ctx.positive,
                        left - pad,
                        right - pad,
                      ),
                    ),
                  ),
                  grip(-1, gripL),
                  grip(1, gripR),
                  Positioned(
                    left: 6,
                    right: 6,
                    bottom: 0,
                    height: 22,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (int i = 0; i < 5; i++)
                          Flexible(
                            child: fitText(
                              tickLabel(
                                axis.start +
                                    ((axis.length - 1) * i / 4).round(),
                              ),
                              type(10.5, color: ctx.secondary),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (point != null && !widget.hidden) ...[
                    Positioned(
                      left: pad + (point - axis.start + .5) * step,
                      width: 1,
                      top: 0,
                      bottom: 23,
                      child: ColoredBox(color: ctx.text),
                    ),
                    Positioned(
                      left: (pad + (point - axis.start + .5) * step - 75).clamp(
                        0.0,
                        width - 150,
                      ),
                      width: 150,
                      top: -24,
                      child: Container(
                        height: 31,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: ctx.text,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: fitText(
                          '${shortDate(dateAt(point))}   ${widget.book.showTotal(value)}',
                          type(13, color: ctx.sheet, weight: semibold),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _DailyBars extends CustomPainter {
  _DailyBars(
    this.data,
    this.step,
    this.muted,
    this.active,
    this.positive,
    this.left,
    this.right,
  );
  final List<int> data;
  final Color muted, active, positive;
  final double left, right, step;
  @override
  void paint(Canvas c, Size s) {
    final max = data.fold(1, (m, n) => math.max(m, n.abs()));
    final signed = data.any((e) => e < 0);
    final zero = signed ? s.height / 2 : s.height;
    final pen = Paint()
      ..color = muted
      ..strokeWidth = .6;
    c.drawLine(Offset(0, zero), Offset(s.width, zero), pen);
    final width = (step * .64).clamp(1.2, 12.0);
    for (int i = 0; i < data.length; i++) {
      final mid = math.min((i + .5) * step, s.width - width / 2);
      final height = data[i] == 0
          ? 1.5
          : math.min(zero, 2 + (zero - 2) * math.sqrt(data[i].abs() / max));
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          mid - width / 2,
          data[i] < 0 ? zero : zero - height,
          width,
          height,
        ),
        Radius.circular(width / 2),
      );
      final inside = mid >= left && mid < right;
      pen.color = data[i] == 0
          ? muted
          : inside
          ? (signed && data[i] > 0 ? positive : active)
          : muted;
      c.drawRRect(rect, pen);
    }
  }

  @override
  bool shouldRepaint(_DailyBars old) => true;
}

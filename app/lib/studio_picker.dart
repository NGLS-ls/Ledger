part of 'main.dart';

/// The same time window is pinned above both months. Back, a barrier tap
/// or Cancel discard the draft, including pending first taps.
class _StudioPicker extends StatefulWidget {
  const _StudioPicker({
    required this.host,
    required this.entry,
    required this.reset,
  });
  final _OverviewState host;
  final _StudioPeriod entry, reset;
  @override
  State<_StudioPicker> createState() => _StudioPickerState();
}

class _StudioPickerState extends State<_StudioPicker>
    with WidgetsBindingObserver {
  late _StudioPeriod choice = widget.entry;
  _OverviewState get host => widget.host;
  int version = 0, edge = 0;
  int? pending, anchor;
  DaySpan? sweep;
  // A rail gesture only changes the two endpoints and the ink in each
  // visible month. Never relayout the whole modal on every crossed date.
  final rail = ValueNotifier<DaySpan?>(null);
  DateTime? returnMonth;
  int? follow;
  void preview(DaySpan? span, int? side) {
    if (!mounted) return;
    final was = frame;
    if (span == null) {
      if (side == null || rail.value == choice.days) follow = null;
      frame = returnMonth ?? frame;
      returnMonth = null;
    } else {
      returnMonth ??= frame;
      final right = side == 1;
      follow = right ? span.end : span.start;
      if (span != choice.days) {
        final active = monthOf(follow!);
        if (active.isBefore(frame) || active.isAfter(month(1))) {
          frame = fit(right ? DateTime(active.year, active.month - 1) : active);
        }
      }
    }
    rail.value = span;
    if (frame != was) setState(() {});
  }

  final text = _DatePrint();
  final list = ScrollController();
  final grids = [GlobalKey(), GlobalKey()];
  late DateTime frame = fit(monthOf(choice.days.start));
  int direction = 0;
  double distance = 0;
  Timer? timer;
  bool get busy => sweep != null || rail.value != null;
  DateTime fit(DateTime first) {
    if (first.year < 1900) return DateTime(1900);
    if (first.year > 2199 || first.year == 2199 && first.month == 12) {
      return DateTime(2199, 11);
    }
    return first;
  }

  DateTime month(int i) => DateTime(frame.year, frame.month + i);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    list.dispose();
    rail.dispose();
    text.clear();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) endSweep(true);
  }

  void move(int amount) {
    if (busy) return;
    final d = fit(month(amount));
    if (d == frame) return;
    host.tick();
    setState(() => frame = d);
    if (list.hasClients) list.jumpTo(0);
  }

  void align(int d, {bool center = false}) {
    final first = monthOf(d);
    if (!center && (first == frame || first == month(1))) return;
    frame = fit(first);
  }

  void apply(_StudioPeriod value, {bool center = true, int? focus}) {
    if (!mounted) return;
    setState(() {
      choice = value;
      pending = null;
      sweep = null;
      version++;
      align(
        focus ?? (edge > 0 ? value.days.end : value.days.start),
        center: center,
      );
    });
  }

  void take(int d) {
    if (busy) return;
    host.tick();
    if (edge != 0) {
      final s = choice.days;
      final delta = d - (edge < 0 ? s.start : s.end);
      apply((
        days: s.adjust(edge, delta, firstDay, lastDay),
        preset: null,
      ), center: false);
      return;
    }
    if (pending == null) {
      setState(() {
        pending = d;
        choice = (days: DaySpan(d, d), preset: null);
        version++;
      });
    } else {
      apply((days: DaySpan.between(pending!, d), preset: null), center: false);
    }
  }

  void focus(int dir) {
    if (busy) return;
    host.tick();
    setState(() {
      pending = null;
      edge = edge == dir ? 0 : dir;
      align(edge > 0 ? choice.days.end : choice.days.start, center: edge != 0);
    });
    if (list.hasClients) list.jumpTo(0);
  }

  void preset(_StudioPeriod value) {
    if (busy) return;
    host.tick();
    edge = 0;
    apply(value);
    if (list.hasClients) list.jumpTo(0);
  }

  Future<void> exact() async {
    if (busy) return;
    host.tick();
    final d = await host.exactRange(choice.days);
    if (mounted && d != null) preset((days: d, preset: null));
  }

  Future<void> jump() async {
    if (busy) return;
    final d = await host.studioMonthPicker(frame);
    if (mounted && d != null) {
      setState(() => frame = fit(d));
      if (list.hasClients) list.jumpTo(0);
    }
  }

  int? under(Offset global, _DatePlate plate, {bool clamp = false}) {
    for (int i = 0; i < 2; i++) {
      final box = grids[i].currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      final p = box.globalToLocal(global);
      if (p.dy < 0 || p.dy > box.size.height) continue;
      return plate.dayAt(month(i), p, clamp: clamp);
    }
    return null;
  }

  void startSweep(Offset global, _DatePlate plate) {
    if (busy) return;
    final day = under(global, plate);
    if (day == null) return;
    host.press();
    setState(() {
      anchor = day;
      sweep = DaySpan(day, day);
    });
  }

  void motion(Offset global, _DatePlate plate) {
    if (anchor == null) return;
    final day = under(global, plate, clamp: true);
    if (day != null) {
      final value = DaySpan.between(anchor!, day);
      if (sweep != value) {
        host.tick();
        setState(() => sweep = value);
      }
    }
    final first = grids.first.currentContext?.findRenderObject();
    if (first is! RenderBox) return;
    final x = first.globalToLocal(global).dx;
    final dir = x < 10
        ? -1
        : x > plate.width - 10
        ? 1
        : 0;
    if (direction == dir) return;
    direction = dir;
    timer?.cancel();
    if (dir != 0) timer = Timer(const Duration(milliseconds: 505), turn);
  }

  void turn() {
    if (!mounted || anchor == null || direction == 0) return;
    final next = fit(month(direction));
    if (next == frame) return;
    host.tick();
    setState(() {
      frame = next;
      final d = direction < 0
          ? DateTime(frame.year, frame.month + 1, 0)
          : month(1);
      sweep = DaySpan.between(anchor!, dayOffset(d));
    });
    timer = Timer(const Duration(milliseconds: 730), turn);
  }

  void endSweep(bool cancel) {
    if (!mounted || anchor == null) return;
    timer?.cancel();
    anchor = null;
    direction = 0;
    final d = sweep;
    if (cancel || d == null) {
      setState(() => sweep = null);
      return;
    }
    edge = 0;
    apply((days: d, preset: null), center: false);
  }

  Widget quickRow(BuildContext ctx) {
    final actions =
        <({String key, String label, bool selected, VoidCallback tap})>[
          for (final p in [Period.seven, Period.thirty, Period.ninety])
            (
              key: 'picker-${p.name}',
              label: '近 ${p.label}',
              selected: choice.preset == p,
              tap: () => preset((
                days: host.book.rangeFor(p).within(firstDay, lastDay),
                preset: p,
              )),
            ),
          (
            key: 'picker-reset',
            label: '重置',
            selected: false,
            tap: () => preset(widget.reset),
          ),
          (key: 'picker-exact', label: '手输', selected: false, tap: exact),
        ];
    return Row(
      children: [
        for (final a in actions)
          Expanded(
            flex: a.label.length > 3 ? 5 : 4,
            child: Semantics(
              button: true,
              selected: a.selected,
              child: GestureDetector(
                key: Key(a.key),
                onTap: a.tap,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 3,
                    vertical: 6,
                  ),
                  child: Container(
                    height: 33,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: a.selected
                          ? ctx.link.withValues(alpha: .14)
                          : ctx.text.withValues(alpha: .048),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: fitText(
                      a.label,
                      type(
                        13,
                        color: a.selected || a.label.length < 3
                            ? ctx.link
                            : ctx.text,
                        weight: semibold,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget endpoints(BuildContext ctx, DaySpan? dragging) {
    Widget button(int dir) {
      final mode = edge == dir;
      final days = dragging ?? sweep ?? choice.days;
      final left = dir < 0;
      final value = left ? days.start : days.end;
      return Expanded(
        child: Semantics(
          button: true,
          selected: mode,
          label: left ? '开始日' : '结束日',
          child: GestureDetector(
            key: Key(left ? 'picker-start' : 'picker-end'),
            behavior: HitTestBehavior.opaque,
            onTap: () => focus(dir),
            onLongPress: exact,
            child: AnimatedContainer(
              duration: Duration(milliseconds: host.reduce ? 0 : 150),
              height: 41,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: mode
                    ? ctx.link.withValues(alpha: .1)
                    : ctx.text.withValues(alpha: .024),
                border: Border.all(
                  color: mode ? ctx.link : ctx.text.withValues(alpha: .09),
                  width: mode ? 1.1 : .8,
                ),
                borderRadius: BorderRadius.circular(13),
              ),
              child: fitText(
                stamp(dateAt(value)).replaceAll('-', '.'),
                type(15, color: mode ? ctx.link : ctx.text, weight: semibold),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(3, 4, 3, 9),
      child: Row(
        children: [
          button(-1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Icon(
              Icons.arrow_forward_rounded,
              size: 16,
              color: ctx.secondary,
            ),
          ),
          button(1),
        ],
      ),
    );
  }

  Widget months(BuildContext ctx, double width) {
    final plate = _DatePlate(
      width,
      host.book.weekStart,
      MediaQuery.textScalerOf(ctx).scale(14) / 14,
      compact: true,
    );
    final ink = _DateInk(ctx, text, host.hidden, host.book.base);
    final dates = sweep ?? choice.days;
    Widget page(int i) {
      final date = month(i);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (i == 0)
                ActionIcon(
                  Icons.chevron_left_rounded,
                  '上个月',
                  () => move(-1),
                  fg: ctx.link,
                  key: const Key('picker-prev'),
                  extent: 44,
                )
              else
                const SizedBox(width: 44),
              Expanded(
                child: Semantics(
                  button: true,
                  child: GestureDetector(
                    key: Key('picker-month-$i'),
                    onTap: jump,
                    behavior: HitTestBehavior.opaque,
                    child: SizedBox(
                      height: 44,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: AnimatedSwitcher(
                              duration: Duration(
                                milliseconds: host.reduce ? 0 : 155,
                              ),
                              transitionBuilder: (child, a) =>
                                  FadeTransition(opacity: a, child: child),
                              child: KeyedSubtree(
                                key: ValueKey(date),
                                child: fitText(
                                  '${date.year} 年 ${date.month} 月',
                                  type(17, weight: strong, color: ctx.text),
                                ),
                              ),
                            ),
                          ),
                          if (i == 0)
                            Icon(
                              Icons.expand_more_rounded,
                              color: ctx.secondary,
                              size: 18,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (i == 0)
                ActionIcon(
                  Icons.chevron_right_rounded,
                  '下个月',
                  () => move(1),
                  fg: ctx.link,
                  key: const Key('picker-next'),
                  extent: 44,
                )
              else
                const SizedBox(width: 44),
            ],
          ),
          RepaintBoundary(
            key: grids[i],
            child: ValueListenableBuilder<DaySpan?>(
              valueListenable: rail,
              builder: (_, dragging, _) => CustomPaint(
                key: Key('picker-grid-$i'),
                size: Size(width, plate.monthHeight(date)),
                painter: _StudioMiniMonth(
                  grid: plate,
                  ink: ink,
                  month: date,
                  span: dragging ?? dates,
                  tap: take,
                ),
              ),
            ),
          ),
          if (i == 0)
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 5),
              child: Divider(
                height: 1,
                color: ctx.text.withValues(alpha: .086),
              ),
            ),
        ],
      );
    }

    return Listener(
      onPointerCancel: (_) => endSweep(true),
      onPointerDown: (_) {
        if (anchor != null) endSweep(true);
      },
      child: GestureDetector(
        key: const Key('picker-calendars'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: (e) {
          final d = under(e.globalPosition, plate);
          if (d != null) take(d);
        },
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) => distance = 0,
        onHorizontalDragUpdate: (e) => distance += e.delta.dx,
        onHorizontalDragEnd: (e) {
          final v = e.primaryVelocity ?? 0;
          if (distance.abs() > width * .21 || v.abs() > 550) {
            move(-(v.abs() > 550 ? v : distance).sign.toInt());
          }
        },
        onLongPressStart: (e) => startSweep(e.globalPosition, plate),
        onLongPressMoveUpdate: (e) => motion(e.globalPosition, plate),
        onLongPressEnd: (_) => endSweep(false),
        onLongPressCancel: () => endSweep(true),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [page(0), page(1)],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctx = context;
    final tight = MediaQuery.sizeOf(ctx).height < 550;
    final header = Row(
      children: [
        _SoftAction(
          '取消',
          () => Navigator.pop(ctx),
          key: const Key('picker-cancel'),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: fitText(
            edge == -1
                ? '修改开始日'
                : edge == 1
                ? '修改结束日'
                : pending == null
                ? '选择日期'
                : '再选一天',
            type(18, color: ctx.text, weight: strong),
          ),
        ),
        const SizedBox(width: 6),
        _SoftAction(
          '完成',
          () {
            if (!busy) Navigator.pop(ctx, choice);
          },
          primary: true,
          key: const Key('picker-done'),
        ),
      ],
    );
    final top = _StudioWindow(
      key: const Key('g-window-expanded'),
      host: host,
      choice: anchor == null ? choice : (days: sweep!, preset: null),
      reset: widget.reset,
      revision: version,
      changed: (value) {
        final target = follow;
        follow = null;
        apply(
          value,
          center: false,
          focus: target != null && value.days.contains(target) ? target : null,
        );
      },
      open: exact,
      edge: edge,
      preview: preview,
      view: host.window.view,
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 9, 16, 0),
        child: LayoutBuilder(
          builder: (ctx, box) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              header,
              if (!tight) top,
              Flexible(
                child: ListView(
                  controller: list,
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 19),
                  children: [
                    if (tight) top,
                    quickRow(ctx),
                    ValueListenableBuilder<DaySpan?>(
                      valueListenable: rail,
                      builder: (ctx, dragging, _) => endpoints(ctx, dragging),
                    ),
                    months(ctx, box.maxWidth),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudioMiniMonth extends CustomPainter {
  const _StudioMiniMonth({
    required this.grid,
    required this.ink,
    required this.month,
    required this.span,
    required this.tap,
  });
  final _DatePlate grid;
  final _DateInk ink;
  final DateTime month;
  final DaySpan span;
  final ValueChanged<int> tap;
  int get start => dayOffset(month);
  int get count => DateTime(month.year, month.month + 1, 0).day;
  @override
  void paint(Canvas c, Size size) {
    ink.weekdays(c, grid);
    for (int i = 0; i < count; i++) {
      final d = start + i;
      ink.band(c, grid.cell(month, d), d, span);
    }
    for (int i = 0; i < count; i++) {
      final d = start + i;
      ink.date(
        c,
        grid,
        grid.cell(month, d),
        d,
        i + 1,
        focused: false,
        span: span,
      );
    }
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder =>
      (size) => [
        for (int i = 0; i < count; i++)
          CustomPainterSemantics(
            rect: grid.cell(month, start + i),
            properties: SemanticsProperties(
              textDirection: TextDirection.ltr,
              button: true,
              selected: span.contains(start + i),
              label: stamp(dateAt(start + i)),
              onTap: () => tap(start + i),
            ),
          ),
      ];
  @override
  bool shouldRepaint(_StudioMiniMonth old) =>
      span != old.span ||
      month != old.month ||
      grid.width != old.grid.width ||
      grid.weekStart != old.grid.weekStart ||
      grid.scale != old.grid.scale ||
      ink.dark != old.ink.dark;
}

part of 'main.dart';

const _studioGraphs = ['柱状图', '面积图', '堆叠图', '热力图'];
const _studioMarks = [
  Icons.bar_chart_rounded,
  Icons.area_chart_outlined,
  Icons.stacked_bar_chart_rounded,
  Icons.grid_view_rounded,
];

extension _StudioTrends on _StatementPageState {
  Widget studioTrend() {
    final body = series;
    final mode = window.net && window.graph == 2 ? 0 : window.graph;
    Widget mark(int i) {
      final on = mode == i;
      return Semantics(
        selected: on,
        child: ActionIcon(
          _studioMarks[i],
          _studioGraphs[i],
          () {
            if (mode != i) configure(() => window.graph = i);
          },
          key: Key('g-graph-$i'),
          size: 20,
          extent: 38,
          fg: on ? context.link : quiet,
          fill: on ? context.link.withValues(alpha: .11) : null,
        ),
      );
    }

    Future<void> drill(DaySpan span) async {
      if (hidden) return;
      host.press();
      await detailSheet(
        '${span.label} · $direction',
        () => host.stats.rows(span, flow: body.flow),
        net: body.view == 2,
      );
    }

    return this.paper(
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: fitText(
                  '$direction趋势',
                  type(18.2, color: context.text, weight: strong),
                  alignment: Alignment.centerLeft,
                ),
              ),
              if (!hidden)
                for (int i = 0; i < 4; i++)
                  if (!(window.net && i == 2)) mark(i),
            ],
          ),
          if (hidden)
            maskedChart()
          else if (body.rows.isEmpty)
            quietReport(window.net ? '这段时间没有收支' : '这段时间没有$direction')
          else if (body.missing == body.rows.length)
            quietReport(
              '这段时间的记录缺少报价。',
              command: '查看流水',
              tap: () => drill(body.days),
            )
          else ...[
            _StudioPlot(
              key: ValueKey((body, mode)),
              graph: mode,
              series: body,
              tick: host.tick,
              show: drill,
              reduce: still,
            ),
            if (mode == 2)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  children: [
                    for (final (i, g) in body.stackedGroups.indexed)
                      action(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: _seriesTone(
                                  night,
                                  i,
                                  other: g.aggregate,
                                ),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 103),
                              child: fitText(
                                g.name,
                                type(12.6, color: quiet, weight: semibold),
                              ),
                            ),
                          ],
                        ),
                        () {
                          configure(() {
                            window.dimension = 0;
                            window.section = 1;
                            window.selected = g.aggregate ? null : g.id;
                            window.selectionLabel = g.aggregate ? null : g.name;
                          });
                        },
                        key: 'g-trend-link-$i',
                      ),
                  ],
                ),
              ),
            if (body.missing + body.estimates > 0)
              Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Text(
                  omission(body.missing, body.estimates),
                  style: type(12.7, color: warning),
                ),
              ),
          ],
        ],
      ),
      pad: const EdgeInsets.fromLTRB(16, 10, 14, 15),
      key: 'g-trend',
    );
  }
}

class _StudioPlot extends StatefulWidget {
  const _StudioPlot({
    required this.graph,
    required this.series,
    required this.tick,
    required this.show,
    required this.reduce,
    super.key,
  });
  final StudioSeries series;
  final int graph;
  final VoidCallback tick;
  final ValueChanged<DaySpan> show;
  final bool reduce;
  @override
  State<_StudioPlot> createState() => _StudioPlotState();
}

class _StudioPlotState extends State<_StudioPlot> {
  final words = _DatePrint();
  int? picked, before;
  bool dragging = false;
  StudioSeries get s => widget.series;
  bool get heat => widget.graph == 3;
  late final bins = s.bins(columns: heat ? 98 : 32);
  late final peak = List<int>.generate(bins.length, (i) => i).reduce(
    (a, b) =>
        bins[b].amount(s.view).abs() > bins[a].amount(s.view).abs() ? b : a,
  );
  @override
  void dispose() {
    words.clear();
    super.dispose();
  }

  void choose(int? i, {bool tap = false}) {
    if (i == null || i < 0 || i >= bins.length) return;
    if (i == picked && !tap) return;
    widget.tick();
    setState(() => picked = tap && picked == i ? null : i);
  }

  void cancel() {
    if (!dragging) return;
    dragging = false;
    setState(() => picked = before);
  }

  @override
  Widget build(BuildContext context) {
    final ctx = context;
    final i = picked;
    final direction = _flowNames[s.view];
    final label = i != null ? bins[i].span.label : s.days.label;
    final value = i != null ? bins[i].amount(s.view) : s.total;
    final color = value < 0
        ? (ctx.dark ? const Color(0xffffa483) : const Color(0xffb24828))
        : s.view == 1
        ? ctx.positive
        : ctx.link;
    final unit = i == null ? s.days : bins[i].span;
    final active = i == null ? '${s.rows.length} 笔' : '${unit.length} 天';
    final title = Semantics(
      button: true,
      child: GestureDetector(
        key: const Key('g-plot-open'),
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.show(unit),
        child: SizedBox(
          height: 40,
          child: Row(
            children: [
              Expanded(
                flex: 6,
                child: fitText(
                  '$label   ·   $active',
                  type(13, color: ctx.secondary, weight: semibold),
                  alignment: Alignment.centerLeft,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                flex: 4,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: fitText(
                    s.book.displayUnits(value),
                    type(15.3, color: color, weight: strong),
                    alignment: Alignment.centerRight,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(Icons.chevron_right_rounded, size: 17, color: ctx.secondary),
            ],
          ),
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        title,
        LayoutBuilder(
          builder: (ctx, box) {
            final grid = _PlotGeometry(
              bins,
              s.book.weekStart,
              box.maxWidth,
              heat,
            );
            final ink = _DateInk(ctx, words, false, s.book.base);
            void start(Offset p) {
              before = picked;
              dragging = true;
              choose(grid.cellAt(p));
            }

            void move(Offset p) {
              if (dragging) choose(grid.cellAt(p, clamp: true));
            }

            final drawing = GestureDetector(
              key: const Key('g-plot'),
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              dragStartBehavior: DragStartBehavior.down,
              onTapUp: (e) => choose(grid.cellAt(e.localPosition), tap: true),
              onHorizontalDragStart: (e) => start(e.localPosition),
              onHorizontalDragUpdate: (e) => move(e.localPosition),
              onHorizontalDragEnd: (_) => dragging = false,
              onHorizontalDragCancel: cancel,
              onLongPressStart: (e) => start(e.localPosition),
              onLongPressMoveUpdate: (e) => move(e.localPosition),
              onLongPressEnd: (_) => dragging = false,
              onLongPressCancel: cancel,
              child: RepaintBoundary(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: widget.reduce ? 1.0 : 0.0, end: 1.0),
                  duration: Duration(milliseconds: widget.reduce ? 0 : 390),
                  curve: Curves.easeOutCubic,
                  builder: (ctx, u, _) => CustomPaint(
                    size: Size(grid.width, grid.height),
                    painter: _StudioPlotter(grid, ink, s, widget.graph, i, u),
                  ),
                ),
              ),
            );
            final cell = i ?? peak;
            String read(int j) =>
                '${bins[j].span.label}，${s.book.displayUnits(bins[j].amount(s.view))}';
            return Semantics(
              slider: true,
              label: '$direction${_studioGraphs[widget.graph]}',
              value: read(cell),
              increasedValue: read(math.min(bins.length - 1, cell + 1)),
              decreasedValue: read(math.max(0, cell - 1)),
              onIncrease: () => choose(cell + 1),
              onDecrease: () => choose(cell - 1),
              onTap: () => widget.show(bins[cell].span),
              child: Listener(onPointerCancel: (_) => cancel(), child: drawing),
            );
          },
        ),
      ],
    );
  }
}

class _PlotGeometry {
  _PlotGeometry(this.bins, this.weekStart, this.width, this.heat);
  final List<StudioBin> bins;
  final int weekStart;
  final double width;
  final bool heat;
  bool get daily => bins.first.span.length == 1;
  late final columns = daily ? 7 : math.min(14, bins.length);
  late final pad = daily
      ? (dateAt(bins.first.span.start).weekday - weekStart) % 7
      : 0;
  late final rows = ((pad + bins.length) / columns).ceil();
  late final double baseline = daily ? 24 : 6;
  late final double stride = math.min(33, math.max(16, 188.0 / rows));
  double get height => heat ? baseline + rows * stride + (daily ? 3 : 24) : 175;
  double get left => 42;
  double get barWidth => (width - left - 4) / bins.length;
  double x(int i) => left + (i + .5) * barWidth;
  Rect cell(int i) {
    final x = (i + pad) % columns, y = (i + pad) ~/ columns;
    return Rect.fromLTWH(
      x * width / columns + 1.65,
      baseline + y * stride + 1.6,
      width / columns - 3.3,
      stride - 3.2,
    );
  }

  int? cellAt(Offset p, {bool clamp = false}) {
    if (!heat) {
      return ((p.dx - left) / barWidth).floor().clamp(0, bins.length - 1);
    }
    final x = (p.dx * columns / width).floor().clamp(0, columns - 1);
    final y = ((p.dy - baseline) / stride).floor();
    final i = y * columns + x - pad;
    if (!clamp && (i < 0 || i >= bins.length)) return null;
    return i.clamp(0, bins.length - 1);
  }
}

class _StudioPlotter extends CustomPainter {
  const _StudioPlotter(
    this.grid,
    this.ink,
    this.series,
    this.graph,
    this.index,
    this.reveal,
  );
  final _PlotGeometry grid;
  final _DateInk ink;
  final StudioSeries series;
  final int graph;
  final int? index;
  final double reveal;
  Color get tone => series.view == 1 ? ink.green : ink.blue;
  Color hue(int n) => n < 0
      ? ink.coral
      : series.view == 2
      ? ink.green
      : tone;
  String axisLabel(int i) {
    final span = grid.bins[i].span;
    final d = dateAt(span.start);
    if (span.length > 366) return '${d.year}';
    if (span.length >= 27 && grid.bins.length <= 14) return '${d.month}月';
    return '${d.month}/${d.day}';
  }

  @override
  void paint(Canvas c, Size size) {
    final bins = grid.bins;
    final values = [for (final b in bins) b.amount(series.view)];
    final high = values.fold<int>(0, math.max);
    final low = values.fold<int>(0, math.min);
    if (grid.heat) {
      heatMap(c, values, math.max(1, math.max(high, low.abs())));
      return;
    }
    final bottom = size.height - 26, top = 12.0;
    final span = math.max(1, high - low);
    final scale = (bottom - top) / span;
    final zero = top + (high == 0 && low == 0 ? bottom - top : high * scale);
    double y(int i) => zero - values[i] * scale * reveal;
    final pen = Paint();
    void guideline(double yy, int value) {
      c.drawLine(
        Offset(grid.left, yy),
        Offset(size.width - 3, yy),
        pen
          ..strokeWidth = value == 0 ? 1.0 : .6
          ..color = ink.text.withValues(alpha: value == 0 ? .21 : .095),
      );
      ink.label(
        c,
        value == 0 ? '0' : '${value < 0 ? '−' : ''}${ink._brief(value.abs())}',
        Offset(grid.left - 7, yy),
        11.4,
        ink.muted,
        width: grid.left - 8,
        align: Alignment.centerRight,
      );
    }

    guideline(zero, 0);
    if (zero - top > 16 && high > 0) guideline(top, high);
    if (bottom - zero > 16 && low < 0) guideline(bottom, low);
    if (high > 0 && low == 0 && high > 2) {
      guideline((top + zero) * .5, (high / 2).round());
    }
    if (low < 0 && high == 0 && low < -2) {
      guideline((bottom + zero) * .5, (low / 2).round());
    }
    final step = grid.barWidth;
    final w = (step * .64).clamp(2.4, 27.0);
    final focus = index;
    if (focus != null) {
      final x = grid.x(focus);
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(x - w * .77, top - 4, x + w * .77, bottom + 4),
          const Radius.circular(6),
        ),
        pen..color = tone.withValues(alpha: .085),
      );
    }
    if (graph == 1 && values.length > 1) {
      final path = Path()..moveTo(grid.x(0), y(0));
      for (int i = 1; i < values.length; i++) {
        final middle = (grid.x(i - 1) + grid.x(i)) * .5;
        path.cubicTo(middle, y(i - 1), middle, y(i), grid.x(i), y(i));
      }
      final footprint = Path.from(path)
        ..lineTo(grid.x(values.length - 1), zero)
        ..lineTo(grid.x(0), zero)
        ..close();
      void fill(bool negative) {
        final color = hue(negative ? -1 : 1);
        final target = negative ? bottom : top;
        if ((zero - target).abs() < .001) return;
        c.save();
        c.clipRect(
          Rect.fromLTRB(
            0,
            negative ? zero : top - 3,
            size.width,
            negative ? bottom + 3 : zero,
          ),
        );
        c.drawPath(
          footprint,
          Paint()
            ..shader = ui.Gradient.linear(Offset(0, target), Offset(0, zero), [
              color.withValues(alpha: .31),
              color.withValues(alpha: .018),
            ]),
        );
        c.drawPath(
          path,
          Paint()
            ..color = color
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 2.25
            ..style = PaintingStyle.stroke,
        );
        c.restore();
      }

      fill(false);
      fill(true);
      for (int i = 0; i < values.length; i++) {
        if (i == focus || step >= 15 || i == 0 || i == values.length - 1) {
          c.drawCircle(
            Offset(grid.x(i), y(i)),
            i == focus ? 4.55 : 2.35,
            pen..color = hue(values[i]),
          );
        }
      }
    } else {
      for (int i = 0; i < values.length; i++) {
        final height = (y(i) - zero).abs(), center = grid.x(i), v = values[i];
        final opacity = focus == null || focus == i ? 1.0 : .4;
        if (v == 0 || height < .01) {
          c.drawCircle(
            Offset(center, zero),
            math.min(1.7, w / 2),
            pen..color = ink.muted.withValues(alpha: .32),
          );
          continue;
        }
        final rect = Rect.fromLTRB(
          center - w / 2,
          math.min(y(i), zero),
          center + w / 2,
          math.max(y(i), zero),
        );
        final round = Radius.circular(math.min(w * .45, 6.0));
        final square = const Radius.circular(1.6);
        final r = RRect.fromRectAndCorners(
          rect,
          topLeft: v < 0 ? square : round,
          topRight: v < 0 ? square : round,
          bottomLeft: v < 0 ? round : square,
          bottomRight: v < 0 ? round : square,
        );
        if (graph == 2) {
          c.save();
          c.clipRRect(r);
          final stack = series.stacks[i];
          final total = stack.fold<int>(0, (a, b) => a + b);
          var edge = zero;
          for (int j = 0; j < stack.length; j++) {
            if (stack[j] == 0 || total == 0) continue;
            final start = edge - height * stack[j] / total;
            final color = _seriesTone(
              ink.dark,
              j,
              other: series.stackedGroups[j].aggregate,
            );
            c.drawRect(
              Rect.fromLTRB(rect.left, start, rect.right, edge + .5),
              pen..color = color.withValues(alpha: opacity),
            );
            edge = start;
          }
          c.restore();
        } else {
          c.drawRRect(r, pen..color = hue(v).withValues(alpha: opacity));
        }
      }
    }
    final count = math.min(grid.width > 340 ? 6 : 5, values.length);
    for (int j = 0; j < count; j++) {
      final i = count == 1
          ? 0
          : ((values.length - 1) * j / (count - 1)).round();
      final label = axisLabel(i);
      final x = grid.x(i).clamp(grid.left + 5, size.width - 18);
      ink.label(
        c,
        label,
        Offset(x, bottom + 15.5),
        11.8,
        focus == i ? tone : ink.muted,
        width: math.min(41, (size.width - grid.left) / count - 3),
      );
    }
  }

  void heatMap(Canvas c, List<int> values, int peak) {
    final pen = Paint();
    if (grid.daily) {
      for (int i = 0; i < 7; i++) {
        final day = (i + grid.weekStart - 1) % 7;
        ink.label(
          c,
          '一二三四五六日'[day],
          Offset((i + .5) * grid.width / 7, 11),
          12,
          ink.muted,
        );
      }
    } else {
      for (int i in [0, values.length - 1]) {
        ink.label(
          c,
          axisLabel(i),
          Offset(i == 0 ? 4 : grid.width - 4, grid.height - 9),
          11.8,
          ink.muted,
          align: i == 0 ? Alignment.centerLeft : Alignment.centerRight,
        );
      }
      ink.label(
        c,
        '每格 ${grid.bins.first.span.length} 天',
        Offset(grid.width * .5, grid.height - 9),
        11.8,
        ink.muted,
      );
    }
    for (int i = 0; i < values.length; i++) {
      final v = values[i], rect = grid.cell(i);
      final hot = math.sqrt(v.abs() / peak) * reveal;
      final color = mix(ink.quiet, hue(v), v == 0 ? 0 : .18 + .82 * hot);
      final shape = RRect.fromRectAndRadius(
        rect,
        Radius.circular(math.min(7.5, rect.height * .24)),
      );
      c.drawRRect(shape, pen..color = color);
      if (grid.daily) {
        final text = color.computeLuminance() > .345
            ? const Color(0xff15243a)
            : Colors.white;
        ink.label(
          c,
          '${dateAt(grid.bins[i].span.start).day}',
          rect.center,
          math.min(13.3, rect.height * .71),
          text,
          weight: semibold,
        );
      }
      if (i == index) {
        c.drawRRect(
          shape.inflate(.55),
          Paint()
            ..color = ink.text
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.1,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_StudioPlotter old) => true;
}

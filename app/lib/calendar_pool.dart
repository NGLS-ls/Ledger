part of 'main.dart';

extension _PoolPreference on _OverviewState {
  // Older releases cleared this key. Its absence cannot be taken as consent
  // to restart an effect; only a persisted boolean true opts the calendar in.
  bool get calendarPool => prefs['pool'] == true;
  void toggleCalendarPool() {
    tick();
    setPreference('pool', !calendarPool);
  }
}

/// The calendar is a time cursor, not a forecast. Match the overview's
/// posting, exclusion, refund and week-start rules up to the selected date.
typedef _PoolReading = ({double? fraction, String label, bool over});

extension _CalendarWater on _CalendarLedgerState {
  _PoolReading? _poolReading(BuildContext ctx) {
    if (owner.hidden || selected.level == 0) return null;
    final limit = owner.book.inBase(owner.focusLimit);
    if (limit <= 0) return null;
    final day = selected.day, date = selected.date;
    final span = DaySpan(owner.budgetCycle.span(owner.book, day).start, day);
    final index = owner.budgetIndex;
    final prices = index.coverage(span, flow: Flow.expense);
    final weekly = owner.weeklyFocus, en = ctx.english;
    final label = en
        ? '${weekly ? "Weekly" : "Monthly"} budget'
        : '${weekly ? "周" : "月"}预算';
    if (prices.missing > 0) {
      return (
        fraction: null,
        label: en ? '$label · Missing rates' : '$label · 待折合',
        over: false,
      );
    }
    final left = limit - index.sum(span, 0);
    final ratio = left / limit, pct = ratio.abs() * 100;
    final number = pct > 999
        ? '>999%'
        : pct < .5 && pct > 0
        ? '<1%'
        : '${pct.round()}%';
    final amount = prices.exact ? number : '≈$number';
    final when = '${date.month}/${date.day}';
    final status = left < 0
        ? (en ? '$amount over' : '超出 $amount')
        : (en ? '$amount left' : '剩余 $amount');
    return (
      fraction: ratio.clamp(-1.0, 1.0),
      label: en ? '$when · $label $status' : '截至 $when · $label$status',
      over: left < 0,
    );
  }

  Widget _withWater(BuildContext ctx, Widget lens) {
    if (!owner.calendarPool) return lens;
    return _CalendarPool(
      key: const Key('calendar-pool'),
      reading: _poolReading(ctx),
      still: still,
      child: lens,
    );
  }
}

// Programs are immutable and reusable. A live painted surface owns its
// individual uniforms and releases them with the calendar.
ui.FragmentProgram? _poolProgram;
Future<ui.FragmentProgram?> _loadLight() async {
  try {
    return _poolProgram = await ui.FragmentProgram.fromAsset(
      'shaders/calendar_pool.frag',
    );
  } catch (_) {
    return null;
  }
}

/// The lens retains all gesture recognizers and its own repaint boundary.
/// Water listens passively to the same contacts, never claiming a pointer.
class _CalendarPool extends StatefulWidget {
  const _CalendarPool({
    super.key,
    required this.reading,
    required this.still,
    required this.child,
  });
  final _PoolReading? reading;
  final bool still;
  final Widget child;

  @override
  State<_CalendarPool> createState() => _CalendarPoolState();
}

class _CalendarPoolState extends State<_CalendarPool>
    with SingleTickerProviderStateMixin {
  late final surface = _WaterSurface(widget.reading?.fraction);
  late final Ticker clock;
  bool loading = false;

  @override
  void initState() {
    super.initState();
    clock = createTicker(_frame);
  }

  Future<void> _prepareLight() async {
    if (!moving || loading || surface.light != null) return;
    loading = true;
    try {
      final program = _poolProgram ?? await _loadLight();
      if (!mounted || program == null || !moving) return;
      surface.light = program.fragmentShader();
      _play();
    } catch (_) {
      // The gradient and touch simulation also work without runtime shaders.
    } finally {
      loading = false;
    }
  }

  Duration last = Duration.zero;
  bool visible = false;
  bool get moving => visible && !widget.still;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    visible = TickerMode.valuesOf(context).enabled;
    if (!moving) {
      _rest();
    } else {
      unawaited(_prepareLight());
    }
  }

  @override
  void didUpdateWidget(_CalendarPool old) {
    super.didUpdateWidget(old);
    final target = widget.reading?.fraction;
    if (old.still && !widget.still) unawaited(_prepareLight());
    // A masked or unknown amount must never animate through the old value.
    if (!moving || (target == null) != (surface.target == null)) {
      _rest();
    } else if (target != surface.target) {
      surface.target = target;
      _play();
    }
  }

  void _rest() {
    final value = widget.reading?.fraction;
    final release = widget.still && surface.light != null;
    // A stationary calendar may rebuild with the host. Keep its cached layer
    // intact. Entering battery saver also retires a previously active shader.
    if (!release && !clock.isActive && surface.target == value) return;
    clock.stop();
    if (release) {
      surface.light!.dispose();
      surface.light = null;
      surface.sheen = 0;
    }
    surface.reset(value);
  }

  void _play() {
    if (clock.isActive) return;
    last = Duration.zero;
    clock.start();
  }

  void _frame(Duration time) {
    final dt = (time - last).inMicroseconds / Duration.microsecondsPerSecond;
    last = time;
    if (!surface.advance(dt)) clock.stop();
  }

  final calendar = GlobalKey();

  void _touch(PointerEvent event) {
    if (!moving) return;
    final size = calendar.currentContext?.size;
    if (size == null || size.isEmpty) return;
    final p = event.localPosition;
    surface.touch(
      Offset(unit(p.dx / size.width), unit(p.dy / size.height)),
      event.localDelta,
      event is PointerDownEvent,
    );
    _play();
  }

  @override
  void dispose() {
    clock.dispose();
    surface.light?.dispose();
    surface.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reading = widget.reading;
    final tone = reading?.over == true
        ? context.dark
              ? const Color(0xffffb47b)
              : const Color(0xff995315)
        : context.dark
        ? const Color(0xffa1d5ed)
        : const Color(0xff23617d);
    final footer = reading == null
        ? const SizedBox(width: double.infinity, height: 0)
        : Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(LucideIcons.waves_horizontal, color: tone, size: 16),
                const SizedBox(width: 6),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      reading.label,
                      key: const Key('calendar-water-label'),
                      style: type(13, color: tone, weight: semibold),
                      maxLines: 1,
                    ),
                  ),
                ),
              ],
            ),
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Listener(
          key: calendar,
          onPointerDown: _touch,
          onPointerMove: _touch,
          child: Stack(
            alignment: Alignment.topCenter,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const Key('calendar-water'),
                      painter: _PoolPaint(surface, context.dark),
                    ),
                  ),
                ),
              ),
              widget.child,
            ],
          ),
        ),
        if (moving)
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            alignment: Alignment.topCenter,
            curve: Curves.easeOutCubic,
            child: footer,
          )
        else
          footer,
      ],
    );
  }
}

/// Damped shallow-water columns with reflecting sides. A touch displaces
/// adjacent columns in opposite directions; horizontal drags transfer momentum
/// toward the leading edge. The volume (budget) settles independently.
class _WaterSurface extends ChangeNotifier {
  _WaterSurface(this.target) : fill = target ?? 1;
  static const n = 36;
  final height = List.filled(n + 1, 0.0);
  final speed = List.filled(n + 1, 0.0);
  final rings = <({Offset point, double birth})>[];
  double? target;
  double fill, elapsed = 0, sheen = 0;
  ui.FragmentShader? light;

  void reset(double? value) {
    target = value;
    fill = value ?? 1;
    if (light != null) sheen = 1;
    height.fillRange(0, n + 1, 0);
    speed.fillRange(0, n + 1, 0);
    rings.clear();
    notifyListeners();
  }

  void touch(Offset point, Offset delta, bool down) {
    final x = point.dx * n;
    if (down ||
        rings.isEmpty ||
        elapsed - rings.last.birth > .105 &&
            (point - rings.last.point).distance > .065) {
      if (rings.length == 4) rings.removeAt(0);
      rings.add((point: point, birth: elapsed));
    }
    final impulse = down ? 175.0 : delta.dy.clamp(-20, 20) * 2.2;
    final push = delta.dx.clamp(-32, 32) * 1.6;
    for (int i = 0; i <= n; i++) {
      final dist = ((i - x) * .55).abs();
      final dip = dist >= 3
          ? 0
          : (1 - dist * dist) * math.exp(-.5 * dist * dist);
      speed[i] = (speed[i] + impulse * dip + push * (1 - 2 * i / n)).clamp(
        -280.0,
        280.0,
      );
    }
  }

  bool advance(double dt) {
    if (dt > .36) {
      reset(target);
      return false;
    }
    elapsed += dt;
    if (light != null) sheen = unit(sheen + dt * 4);
    rings.removeWhere((r) => elapsed - r.birth >= .78);
    fill += ((target ?? 1) - fill) * (1 - math.exp(-11 * dt));
    // Substeps keep the wave speed independent of 60/90/120 Hz displays.
    final steps = math.max(1, (dt * 120).ceil());
    final h = dt / steps;
    for (int step = 0; step < steps; step++) {
      for (int i = 0; i <= n; i++) {
        final y = height[i];
        final lap =
            (i == 0 ? y : height[i - 1]) + (i == n ? y : height[i + 1]) - 2 * y;
        speed[i] += h * (4700 * lap - 6.8 * speed[i] - 35 * y);
      }
      for (int i = 0; i <= n; i++) {
        height[i] += speed[i] * h;
      }
    }
    if ((light == null || sheen >= 1) &&
        rings.isEmpty &&
        (fill - (target ?? 1)).abs() < .0005 &&
        height.every((y) => y.abs() < .06) &&
        speed.every((v) => v.abs() < 3)) {
      reset(target);
      return false;
    }
    notifyListeners();
    return true;
  }
}

class _PoolPaint extends CustomPainter {
  _PoolPaint(this.surface, this.dark) : super(repaint: surface);
  final _WaterSurface surface;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height;
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(bounds, const Radius.circular(23)),
    );
    final over = surface.fill < 0;
    final tint = over
        ? dark
              ? const Color(0xffffb47b)
              : const Color(0xffc0691b)
        : dark
        ? const Color(0xff74d0ef)
        : const Color(0xff0d90c0);
    const samples = _WaterSurface.n;
    // A low, glassy meniscus catches light at both edges of the basin.
    final neutral = surface.target == null;
    final fraction = surface.fill.abs();
    final top = neutral ? -2.0 : 7 + (1 - fraction) * (h - 7);
    final swell = neutral ? 0.0 : unit(fraction * 9);
    Offset at(int i) {
      final x = i / samples;
      final lift = i == 0 || i == samples ? 3.3 : 0;
      final edge =
          surface.height[i] +
          math.sin(x * 7.9) * 1.6 -
          math.sin(x * 12) * .6 -
          lift;
      return Offset(x * w, top + swell * edge);
    }

    var p = at(0);
    final line = Path()..moveTo(0, p.dy);
    for (int i = 1; i <= samples; i++) {
      final q = at(i);
      line.quadraticBezierTo(p.dx, p.dy, (p.dx + q.dx) / 2, (p.dy + q.dy) / 2);
      p = q;
    }
    line.lineTo(w, p.dy);
    final volume = Path.from(line)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    final pen = Paint();
    pen.shader = ui.Gradient.linear(
      Offset(0, top - 8),
      Offset(w * .13, h + 4),
      over
          ? dark
                ? const [
                    Color(0x77a95427),
                    Color(0x58874e2c),
                    Color(0x38c26123),
                  ]
                : const [
                    Color(0x49ffae51),
                    Color(0x2cffa65f),
                    Color(0x41ff7854),
                  ]
          : dark
          ? const [Color(0x77336889), Color(0x58226382), Color(0x38187985)]
          : const [Color(0x4926b1e6), Color(0x2c35b8e8), Color(0x413bc9ce)],
      const [0, .54, 1],
    );
    canvas.drawPath(volume, pen);
    // Shade only the water. Never render a screen-sized layer, resample the
    // dates, or drive a looping shader clock.
    final light = surface.light;
    if (light != null && surface.sheen > 0 && fraction > 0) {
      final ring = surface.rings.lastOrNull;
      light
        ..setFloat(0, w)
        ..setFloat(1, h)
        ..setFloat(2, surface.sheen * (dark ? .115 : .42))
        ..setFloat(3, (surface.height.first - surface.height.last) / 35)
        ..setFloat(4, ring?.point.dx ?? 0)
        ..setFloat(5, ring?.point.dy ?? 0)
        ..setFloat(
          6,
          ring == null ? 1 : unit((surface.elapsed - ring.birth) / .78),
        );
      canvas.drawPath(volume, pen..shader = light);
    }
    pen
      ..shader = null
      ..style = PaintingStyle.stroke;
    canvas.drawPath(
      line,
      pen
        ..color = tint.withValues(alpha: .21 * swell)
        ..strokeWidth = 1.1,
    );
    canvas.translate(0, 1.6);
    canvas.drawPath(
      line,
      pen
        ..color = Colors.white.withValues(alpha: (dark ? .095 : .65) * swell)
        ..strokeWidth = 1.8,
    );
    canvas.translate(0, -1.6);
    for (final ring in surface.rings) {
      final t = unit((surface.elapsed - ring.birth) / .78);
      final fade = (1 - t) * (1 - t);
      final center = Offset(ring.point.dx * w, ring.point.dy * h);
      final r = 6 + 92 * (1 - (1 - t) * (1 - t));
      final ellipse = Rect.fromCenter(
        center: center,
        width: 2 * r,
        height: 1.38 * r,
      );
      canvas.drawOval(
        ellipse,
        pen
          ..strokeWidth = 3 - t * 2
          ..color = tint.withValues(alpha: .42 * fade),
      );
      canvas.drawOval(
        ellipse.deflate(2),
        pen
          ..strokeWidth = 1.7
          ..color = Colors.white.withValues(alpha: .85 * fade),
      );
      if (r > 23) {
        canvas.drawOval(
          ellipse.deflate(11),
          pen..color = tint.withValues(alpha: .25 * fade),
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PoolPaint old) =>
      old.dark != dark || old.surface != surface;
}

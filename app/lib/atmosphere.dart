part of 'main.dart';

/// A small clock shared by one painted layer. Text, billets and gesture
/// targets never repaint at the rate of the water or the rain.
class _WeatherLayer extends StatefulWidget {
  const _WeatherLayer(this.sky, this.reduce);
  final Sky? sky;
  final bool reduce;
  @override
  State<_WeatherLayer> createState() => _WeatherLayerState();
}

mixin _SceneClock<T extends StatefulWidget> on State<T>, TickerProvider {
  final frame = ValueNotifier<int>(0);
  late final AnimationController motion =
      AnimationController(vsync: this, duration: const Duration(seconds: 18))
        ..addListener(() {
          frame.value = (motion.value * 432).floor();
        });
  void animate(bool enabled) {
    if (enabled && !motion.isAnimating) {
      motion.repeat();
    }
    if (!enabled && motion.isAnimating) {
      motion.stop();
    }
  }

  void release() {
    motion.dispose();
    frame.dispose();
  }
}

class _WeatherLayerState extends State<_WeatherLayer>
    with TickerProviderStateMixin, _SceneClock<_WeatherLayer> {
  @override
  void initState() {
    super.initState();
    play();
  }

  @override
  void didUpdateWidget(_WeatherLayer old) {
    super.didUpdateWidget(old);
    play();
  }

  void play() => animate(
    !widget.reduce &&
        switch (widget.sky) {
          Sky.lightRain ||
          Sky.downpour ||
          Sky.storm ||
          Sky.snow ||
          Sky.night => true,
          _ => false,
        },
  );
  @override
  void dispose() {
    release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sky = widget.sky;
    final tint = sky?.color ?? const Color(0xff8d99b6);
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedContainer(
          duration: Duration(milliseconds: widget.reduce ? 0 : 450),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                mix(
                  context.sheet,
                  tint,
                  sky == null
                      ? .105
                      : context.dark
                      ? .32
                      : .35,
                ),
                context.sheet,
              ],
              stops: const [0, .84],
            ),
          ),
          child: CustomPaint(
            painter: sky == null ? null : _SkyPaint(frame, sky, context.dark),
          ),
        ),
      ),
    );
  }
}

class _SkyPaint extends CustomPainter {
  _SkyPaint(this.frame, this.sky, this.dark, {this.classic = false})
    : super(repaint: frame);
  final bool classic;
  final ValueNotifier<int> frame;
  final Sky sky;
  final bool dark;
  @override
  void paint(Canvas canvas, Size s) {
    final t = frame.value / 432;
    final radius = s.width * .54;
    final sun = sky == Sky.clear || sky == Sky.broken || sky == Sky.night;
    final color = dark ? Colors.white : const Color(0xff284465);
    if (sun) {
      final center = Offset(s.width * .75, 64);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(alpha: dark ? .13 : .56),
              Colors.white.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
    if (sky == Sky.mist || sky == Sky.overcast || sky == Sky.broken) {
      for (int i = 0; i < 6; i++) {
        final center = Offset(
          s.width * (i % 3) / 2,
          35 + 52.0 * (i ~/ 3) + 17 * math.sin(i * 99),
        );
        final rad = s.width * .45;
        canvas.drawCircle(
          center,
          rad,
          Paint()
            ..shader = RadialGradient(
              colors: [
                Colors.white.withValues(alpha: dark ? .075 : .27),
                Colors.white.withValues(alpha: 0),
              ],
            ).createShader(Rect.fromCircle(center: center, radius: rad)),
        );
      }
    }
    final rain =
        sky == Sky.downpour || sky == Sky.storm || sky == Sky.lightRain;
    final stars = sky == Sky.night;
    if (!rain && !stars && sky != Sky.snow) return;
    if (classic && (rain || sky == Sky.snow)) {
      final strength = sky == Sky.storm
          ? .08 + .045 * math.sin(t * math.pi * 4)
          : .105;
      final width = s.width;
      final cloud = Rect.fromCenter(
        center: Offset(width * .45, 79),
        width: width * 1.4,
        height: 103,
      );
      canvas.save();
      canvas.translate(cloud.center.dx, cloud.center.dy);
      canvas.scale(1, .23);
      final radius = cloud.width * .5;
      canvas.drawCircle(
        Offset.zero,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(alpha: strength),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: Offset.zero, radius: radius)),
      );
      canvas.restore();
    }
    final paint = Paint()..strokeCap = StrokeCap.round;
    final count = sky == Sky.lightRain
        ? 24
        : stars
        ? 60
        : 72;
    final maxY = math.min(s.height, s.width * 1.6);
    for (int i = 0; i < count; i++) {
      final depth = (i * 7 % 13) / 13;
      final speed = stars
          ? 0
          : rain
          ? 9 + (i % 5) * 2
          : 1 + (i % 3);
      final pos = (i * .6213 + t * speed) % 1;
      final y = pos * maxY;
      final x =
          ((i * .73243 -
                  pos * .21 +
                  (rain || stars ? 0 : .04 * math.sin(4 * math.pi * t + i))) %
              1) *
          s.width;
      final alpha = (1 - pos) * (.08 + .16 * depth);
      if (rain) {
        if (classic) {
          final heavy = sky != Sky.lightRain;
          final length = (heavy ? 13 : 6) + depth * (heavy ? 26 : 13);
          final strength = alpha * (heavy ? 1.65 : .90);
          final end = Offset(x, y);
          final vector = Offset(length * .18, -length);
          paint
            ..strokeWidth = .65 + depth * .72
            ..color = color.withValues(alpha: strength);
          canvas.drawLine(end, end + vector * .39, paint);
          paint.color = color.withValues(alpha: strength * .57);
          canvas.drawLine(end + vector * .39, end + vector * .71, paint);
          paint.color = color.withValues(alpha: strength * .22);
          canvas.drawLine(end + vector * .71, end + vector, paint);
          continue;
        }
        final len = 9.0 + depth * 14;
        paint
          ..color = color.withValues(alpha: alpha * .73)
          ..strokeWidth = .7 + depth * .66;
        canvas.drawLine(Offset(x, y), Offset(x + len * .18, y - len), paint);
      } else {
        paint.color = Colors.white.withValues(
          alpha: alpha * (stars ? 1.6 + math.sin(t * math.pi * 6 + i) : 2.6),
        );
        canvas.drawCircle(
          Offset(x, y),
          stars ? .9 + depth : 1.1 + depth * 1.9,
          paint,
        );
        if (classic && !stars && depth > .74) {
          paint
            ..color = Colors.white.withValues(alpha: alpha * 1.9)
            ..strokeWidth = .9;
          final spin = t * math.pi * 2 + i;
          for (int k = 0; k < 3; k++) {
            final a = spin + k * math.pi / 3;
            final offset = Offset(math.sin(a), math.cos(a)) * 4.2;
            canvas.drawLine(
              Offset(x, y) + offset,
              Offset(x, y) - offset,
              paint,
            );
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(_SkyPaint old) =>
      old.dark != dark || old.sky != sky || old.classic != classic;
}

class _Basin extends StatefulWidget {
  const _Basin({
    required this.enabled,
    required this.reduce,
    required this.child,
    required this.open,
  });
  final Widget child;
  final bool enabled, reduce;
  final VoidCallback open;
  @override
  State<_Basin> createState() => _BasinState();
}

class _BasinState extends State<_Basin>
    with TickerProviderStateMixin, _SceneClock<_Basin> {
  ui.FragmentShader? shader;
  bool loading = false;
  late final water =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 960),
        reverseDuration: const Duration(milliseconds: 1630),
        value: widget.enabled ? 1 : 0,
      )..addStatusListener((status) {
        if (status == AnimationStatus.dismissed) {
          animate(false);
          if (mounted) setState(() {});
        }
      });
  @override
  void initState() {
    super.initState();
    if (widget.enabled) flow();
  }

  Future<void> flow() async {
    animate(!widget.reduce);
    if (shader != null || loading) return;
    loading = true;
    try {
      final program = await ui.FragmentProgram.fromAsset('shaders/pool.frag');
      if (mounted) setState(() => shader = program.fragmentShader());
    } catch (_) {
      // Low-end devices can still animate the waterline without a shader.
    } finally {
      loading = false;
    }
  }

  @override
  void didUpdateWidget(_Basin old) {
    super.didUpdateWidget(old);
    if (old.enabled == widget.enabled && old.reduce == widget.reduce) return;
    if (widget.enabled) {
      flow();
    }
    if (widget.reduce) {
      water.value = widget.enabled ? 1 : 0;
      animate(false);
    } else if (!widget.enabled) {
      water.reverse();
    } else {
      water.forward();
    }
  }

  @override
  void dispose() {
    water.dispose();
    release();
    shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.enabled || water.value > 0;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(29),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: context.dark ? .16 : .055),
            offset: const Offset(0, 9),
            blurRadius: 21,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(29),
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: context.surface.withValues(alpha: .82)),
            ),
            if (visible)
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _Water(frame, water, shader, context.dark),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  widget.child,
                  AnimatedSize(
                    duration: Duration(milliseconds: widget.reduce ? 0 : 295),
                    curve: Curves.easeOutCubic,
                    child: SizedBox(
                      height: visible ? 32 : 0,
                      width: double.infinity,
                    ),
                  ),
                ],
              ),
            ),
            if (visible)
              Positioned(
                right: 7,
                bottom: 0,
                width: 116,
                height: 50,
                child: Semantics(
                  label: '拔塞排水',
                  button: true,
                  child: GestureDetector(
                    key: const Key('drain'),
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.enabled ? widget.open : null,
                    onHorizontalDragEnd: widget.enabled
                        ? (_) => widget.open()
                        : null,
                    child: CustomPaint(painter: _Plug(water, context.dark)),
                  ),
                ),
              ),
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(29),
                    border: Border.all(
                      color: Colors.white.withValues(
                        alpha: context.dark ? .11 : .77,
                      ),
                      width: visible ? 2.4 : 1,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Water extends CustomPainter {
  _Water(this.frame, this.water, this.shader, this.dark, {this.opacity = 1})
    : super(repaint: Listenable.merge([frame, water]));
  final ValueNotifier<int> frame;
  final AnimationController water;
  final ui.FragmentShader? shader;
  final bool dark;
  final double opacity;
  @override
  void paint(Canvas c, Size s) {
    final t = frame.value / 432;
    final level = Curves.easeInOutCubic.transform(unit(water.value * 1.19));
    final effect = shader;
    if (effect != null) {
      effect
        ..setFloat(0, s.width)
        ..setFloat(1, s.height)
        ..setFloat(2, t)
        ..setFloat(3, level)
        ..setFloat(4, dark ? 1 : 0)
        ..setFloat(5, opacity);
      c.drawRect(Offset.zero & s, Paint()..shader = effect);
    } else {
      final start = (1 - level) * s.height;
      final path = Path()
        ..moveTo(0, s.height)
        ..lineTo(0, start);
      for (double x = 0; x <= s.width + 3; x += 3) {
        path.lineTo(x, start + 4 * math.sin(t * math.pi * 6 + x * .045));
      }
      path.lineTo(s.width, s.height);
      path.close();
      c.drawPath(
        path,
        Paint()
          ..color = const Color(0xff67b2cf).withValues(alpha: .26 * opacity),
      );
    }
  }

  @override
  bool shouldRepaint(_Water old) =>
      old.shader != shader || old.dark != dark || old.opacity != opacity;
}

class _Plug extends CustomPainter {
  _Plug(this.water, this.dark) : super(repaint: water);
  final AnimationController water;
  final bool dark;
  @override
  void paint(Canvas c, Size s) {
    final hole = Offset(s.width - 24, s.height - 23);
    final off = unit((1 - water.value) * 4.9);
    final t = Curves.easeOutBack.transform(off);
    final plug = hole + Offset(-68 * t, -17 * math.sin(off * math.pi) - 3 * t);
    final pin = Offset(46, s.height - 9);
    final pen = Paint();
    c.drawCircle(hole, 10, pen..color = const Color(0xff637383));
    c.drawCircle(hole, 8, pen..color = const Color(0xff172337));
    for (int i = 0; i < 6; i++) {
      final a = i * math.pi / 3;
      c.drawCircle(
        hole + Offset(math.cos(a) * 5, math.sin(a) * 5),
        1.1,
        pen..color = const Color(0xffa4b3c0),
      );
    }
    final chain = Path()
      ..moveTo(pin.dx, pin.dy)
      ..quadraticBezierTo(pin.dx + 6 - 14 * t, 9 - 6 * t, plug.dx, plug.dy);
    final metric = chain.computeMetrics().first;
    for (double i = 0; i < metric.length; i += 2.7) {
      final point = metric.getTangentForOffset(i)!.position;
      c.drawCircle(point, 1.12, pen..color = const Color(0x9964727b));
      c.drawCircle(
        point - const Offset(.33, .4),
        .58,
        pen..color = const Color(0xe6ffffff),
      );
    }
    c.drawCircle(pin, 2, pen..color = const Color(0xff667887));
    c.drawCircle(
      plug + const Offset(1, 2),
      12,
      pen..color = const Color(0x55202e35),
    );
    c.drawCircle(
      plug,
      10.8,
      pen
        ..shader = const RadialGradient(
          center: Alignment(-.4, -.5),
          colors: [Color(0xff687783), Color(0xff303e47), Color(0xff152028)],
        ).createShader(Rect.fromCircle(center: plug, radius: 11)),
    );
    pen
      ..shader = null
      ..color = const Color(0xff9daab1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9;
    c.drawCircle(plug, 9.1, pen);
    c.drawOval(Rect.fromCenter(center: plug, width: 8, height: 4), pen);
  }

  @override
  bool shouldRepaint(_Plug old) => old.dark != dark;
}

part of 'main.dart';

// Both views project the chosen month or day onto one moving anchor.
// Keep glyphs proportional even when a square cell opens into a wide card.
class _CalendarLens extends StatefulWidget {
  const _CalendarLens({
    required this.day,
    required this.weekStart,
    required this.level,
    required this.reduce,
    required this.layer,
    required this.focus,
    required this.commit,
    required this.turn,
    required this.range,
  });
  final int day, level, weekStart;
  final bool reduce, range;
  final Widget Function(int) layer;
  final ValueChanged<int> focus, commit, turn;
  @override
  State<_CalendarLens> createState() => _CalendarLensState();
}

class _CalendarLensState extends State<_CalendarLens>
    with TickerProviderStateMixin {
  late final phase = AnimationController(
    vsync: this,
    lowerBound: 0,
    upperBound: 2,
    value: widget.level.toDouble(),
  );
  late final paging = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 270),
    value: 1,
  );
  double? pinchBase;
  double width = 0, travel = 0, initialSpan = 1;
  int direction = 0;
  static const yearStep = 100.0, dayHeight = 135.0;
  double monthHeight(DateTime d) =>
      29.0 +
      46 *
          ((DateTime(d.year, d.month + 1, 0).day +
                      (DateTime(d.year, d.month).weekday - widget.weekStart) %
                          7 -
                      1) ~/
                  7 +
              1);
  static int pageOf(int d, int level) {
    final date = dateAt(d);
    return level == 0
        ? date.year
        : level == 1
        ? date.year * 12 + date.month
        : d;
  }

  @override
  void dispose() {
    phase.dispose();
    paging.dispose();
    super.dispose();
  }

  void settle(int target) {
    if (widget.reduce) {
      phase.value = target.toDouble();
      return;
    }
    final delta = target - phase.value;
    if (delta.abs() < .0001) {
      phase.value = target.toDouble();
      return;
    }
    final velocity = phase.isAnimating ? phase.velocity : 0.0;
    phase.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 328, damping: 35),
        phase.value,
        target.toDouble(),
        velocity.clamp(-6.0, 6.0),
        snapToEnd: true,
        tolerance: const Tolerance(distance: .002, velocity: .025),
      ),
    );
  }

  @override
  void didUpdateWidget(_CalendarLens old) {
    super.didUpdateWidget(old);
    if (widget.level != old.level || widget.reduce != old.reduce) {
      paging.value = 1;
      if (pinchBase == null) settle(widget.level);
    } else if (pinchBase == null &&
        !widget.reduce &&
        pageOf(old.day, old.level) != pageOf(widget.day, widget.level)) {
      direction = (widget.day - old.day).sign;
      paging.forward(from: 0);
    }
  }

  void pinch(ScaleUpdateDetails e) {
    if (e.pointerCount < 2) {
      if (pinchBase == null) travel += e.focalPointDelta.dx;
      return;
    }
    if (pinchBase == null) {
      phase.stop();
      paging.value = 1;
      pinchBase = phase.value;
      initialSpan = e.scale.clamp(.45, 2.0);
      final p = e.localFocalPoint, d = dateAt(widget.day);
      if (widget.level == 0) {
        final m =
            1 +
            (p.dx * 3 / width).floor().clamp(0, 2) +
            (p.dy / yearStep).floor().clamp(0, 3) * 3;
        widget.focus(
          dayOffset(
            DateTime(
              d.year,
              m,
              math.min(d.day, DateTime(d.year, m + 1, 0).day),
            ),
          ),
        );
      } else if (widget.level == 1 && !widget.range) {
        final n =
            (p.dx * 7 / width).floor().clamp(0, 6) +
            7 * ((p.dy - 29) / 46).floor().clamp(0, 5);
        final gridStart = DateTime(d.year, d.month);
        final index =
            dayOffset(gridStart) -
            (gridStart.weekday - widget.weekStart) % 7 +
            n;
        if (dateAt(index).month == d.month) widget.focus(index);
      }
    }
    final value =
        (pinchBase! +
                math.log(math.max(.01, e.scale / initialSpan)) / math.log(1.72))
            .clamp(
              math.max(0.0, pinchBase!.round() - 1.0),
              math.min(2.0, pinchBase!.round() + 1.0),
            )
            .toDouble();
    if (!widget.reduce) phase.value = value;
    desired = value;
  }

  double desired = 1;
  void release(ScaleEndDetails e) {
    if (pinchBase != null) {
      final diff = desired - pinchBase!;
      final level = diff.abs() > .32
          ? (pinchBase!.round() + diff.sign.toInt()).clamp(0, 2)
          : pinchBase!.round();
      pinchBase = null;
      if (level != widget.level) {
        widget.commit(level);
      } else {
        settle(level);
      }
    } else {
      final vx = e.velocity.pixelsPerSecond.dx;
      if (travel.abs() > width * .19 || vx.abs() > 460) {
        widget.turn((vx.abs() > 460 ? vx : travel) < 0 ? 1 : -1);
      }
    }
    travel = 0;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (ctx, box) {
      width = box.maxWidth;
      final date = dateAt(widget.day);
      final m = date.month - 1;
      final heights = [yearStep * 4, monthHeight(date), dayHeight];
      final cell =
          date.day +
          (DateTime(date.year, date.month).weekday - widget.weekStart) % 7 -
          1;
      final area = Rect.fromLTWH(
        (m % 3) * width / 3 + 7,
        (m ~/ 3) * yearStep + 31,
        width / 3 - 14,
        60,
      );
      final target = Rect.fromLTWH(
        (cell % 7) * width / 7 + 2,
        29.0 + (cell ~/ 7) * 46 + 2,
        width / 7 - 4,
        42,
      );
      final pages = <int, Widget>{};
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onScaleStart: (_) {
          travel = 0;
        },
        onScaleUpdate: pinch,
        onScaleEnd: release,
        child: AnimatedBuilder(
          animation: Listenable.merge([phase, paging]),
          builder: (context, _) {
            final z = phase.value;
            final lo = z.floor().clamp(0, 1), hi = lo + 1;
            final t = unit(z - lo);
            final h = ui.lerpDouble(heights[lo], heights[hi], t)!;
            // The date label sits above the dot row. Its destination is the
            // centre of the 63 dp date column in daySummary (21 dp inset).
            final small = lo == 0
                ? area.center
                : target.center - const Offset(0, 3.5);
            final big = lo == 0
                ? Offset(width / 2, (29 + heights[1]) / 2)
                : const Offset(52.5, 78);
            final anchor = Offset.lerp(small, big, t)!;
            final zoom = lo == 0 ? width / area.width : 46 / 16;
            final scale = math.pow(zoom, t).toDouble();
            Widget surface(int index, Offset source, double alpha) {
              final child = pages.putIfAbsent(
                index,
                () => RepaintBoundary(child: widget.layer(index)),
              );
              final k = index == lo ? scale : scale / zoom;
              final matrix = Matrix4.identity()
                ..translateByDouble(anchor.dx, anchor.dy, 0, 1)
                ..scaleByDouble(k, k, 1, 1)
                ..translateByDouble(-source.dx, -source.dy, 0, 1);
              return Positioned(
                key: ValueKey(index),
                top: 0,
                left: 0,
                width: width,
                height: heights[index],
                child: IgnorePointer(
                  ignoring: widget.level != index,
                  child: Transform(
                    transform: matrix,
                    child: Opacity(opacity: unit(alpha), child: child),
                  ),
                ),
              );
            }

            final slide = Curves.easeOutCubic.transform(paging.value);
            final blend = Curves.easeInOut.transform(unit((t - .22) / .53));
            return SizedBox(
              height: h,
              width: width,
              child: ClipRect(
                child: Transform.translate(
                  offset: Offset(direction * (1 - slide) * width * .18, 0),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (blend < 1) surface(lo, small, 1 - blend),
                      if (blend > 0) surface(hi, big, blend),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    },
  );
}

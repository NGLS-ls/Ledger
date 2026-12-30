import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Each cell is a cached layer. Water changes only affect its paint matrix.
/// This also lets Flow map touch and accessibility bounds through the same
/// transform, including during a drain or a month swipe.
class CalendarRippleGrid extends StatelessWidget {
  const CalendarRippleGrid({
    required this.step,
    required this.rows,
    this.start = 0,
    required this.frame,
    required this.water,
    required this.still,
    required this.children,
    super.key,
  });
  final double step;
  final int rows, start;
  final ValueNotifier<int> frame;
  final Animation<double> water;
  final bool still;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: step * rows,
    child: Flow(
      clipBehavior: Clip.none,
      delegate: _Ripples(step, rows, start, frame, water, still),
      children: children,
    ),
  );
}

class _Ripples extends FlowDelegate {
  _Ripples(this.step, this.rows, this.start, this.frame, this.water, this.still)
    : super(repaint: still ? null : Listenable.merge([frame, water]));

  final double step;
  final int rows, start;
  final ValueNotifier<int> frame;
  final Animation<double> water;
  final bool still;

  // RenderFlow keeps each transform for hit testing until its next paint.
  // Never share a matrix between children, or a tap could hit a different day.
  late final transforms = List.generate(rows * 7, (_) => Matrix4.identity());

  @override
  Size getSize(BoxConstraints constraints) =>
      constraints.constrain(Size(constraints.maxWidth, step * rows));
  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: constraints.maxWidth / 7, height: step);

  @override
  void paintChildren(FlowPaintingContext context) {
    final w = context.size.width / 7;
    final phase = frame.value * math.pi * 2 / 432;
    final level = Curves.easeInOutCubic.transform(
      (water.value * 1.19).clamp(0.0, 1.0),
    );
    final area = step * rows + 75;
    for (int i = 0; i < context.childCount; i++) {
      final row = (i + start) ~/ 7, col = (i + start) % 7;
      final x = col * w, y = row * step;
      final m = transforms[i]..setIdentity();
      var tx = x, ty = y;
      if (level > 0 && !still) {
        var wet = 1.0;
        if (level < 1) {
          final h = (40 + y + step * .5) / area;
          final xNorm = (col + .5) / 7;
          final edge =
              1.07 -
              1.16 * level +
              .011 * math.sin(xNorm * 7 + phase * 3) +
              (.5 - xNorm) * .92 * level * (1 - level);
          wet = ((h - edge) * 16 + .45).clamp(0.0, 1.0);
        }
        if (wet > 0) {
          final a = math.sin(phase * 2 + col * 1.4 - row * .65) * wet;
          final b = math.sin(phase * 3 + row * .85 + col * .33) * wet;
          final c = math.cos(phase * 2 + col * .77 + row * 1.36) * wet;
          final d = math.cos(phase * 4 - row * .97 + col * .95) * wet;
          // Drift each tile around its own centre. A rigid rotation keeps
          // the printed date at a stable pixel scale even as the water
          // refracts it, instead of requesting new glyphs for every cell.
          final angle = (c * .032 - d * .019);
          final sx = math.sin(angle), cx = math.cos(angle);
          m
            ..setEntry(0, 0, cx)
            ..setEntry(0, 1, -sx)
            ..setEntry(1, 0, sx)
            ..setEntry(1, 1, cx);
          tx += a * 1.3 + (.5 * w * (1 - cx) + .5 * step * sx);
          ty += b * 1.56 + (.5 * step * (1 - cx) - .5 * w * sx);
        }
      }
      m
        ..setEntry(0, 3, tx)
        ..setEntry(1, 3, ty);
      context.paintChild(i, transform: m);
    }
  }

  @override
  bool shouldRelayout(_Ripples old) => old.step != step || old.rows != rows;
  @override
  bool shouldRepaint(_Ripples old) =>
      shouldRelayout(old) ||
      old.start != start ||
      old.still != still ||
      old.frame != frame ||
      old.water != water;
}

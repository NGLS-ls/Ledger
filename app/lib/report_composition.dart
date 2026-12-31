part of 'main.dart';

/// The first five categories are stable across both periods. The muted end
/// segment includes the entire long tail, even categories absent this period.
class _ReportMixData {
  _ReportMixData(this.report) {
    final current = report.categories;
    final previous = report.book.groupSpending(
      report.before,
      report.book.rootLabel,
      posted: true,
    );
    final head = current.take(5).map((g) => g.label).toList();
    final groups = {for (final g in previous) g.label: g.sum};
    labels = [
      ...head,
      if (current.length > head.length ||
          groups.keys.any((l) => !head.contains(l)))
        '其余分类',
    ];
    now = [for (final g in current.take(5)) g.sum];
    prior = [for (final l in head) groups[l] ?? 0];
    if (labels.length > head.length) {
      now.add(current.skip(5).fold<int>(0, (a, g) => a + g.sum));
      prior.add(
        previous
            .where((g) => !head.contains(g.label))
            .fold<int>(0, (a, g) => a + g.sum),
      );
    }
    showComparison =
        report.total > 0 &&
        report.prior > 0 &&
        report.previous != null &&
        previous.every((g) => g.sum >= 0) &&
        report.stats.coverage(report.span, flow: report.flow).missing == 0 &&
        report.stats.coverage(report.previous!, flow: report.flow).missing == 0;
    shares = fractions(now);
    before = showComparison ? fractions(prior) : [];
  }

  final ClassicStatement report;
  late final List<int> now, prior;
  late final List<double> shares, before;
  late final List<String> labels;
  late final bool showComparison;

  static List<double> fractions(List<int> amounts) {
    final sum = amounts.fold<int>(0, (a, b) => a + b);
    return [for (final n in amounts) sum == 0 ? 0 : n / sum];
  }

  bool tail(int i) => i >= 5 || i >= report.categories.length;

  int? locate(double fraction, {bool old = false}) {
    final series = old ? before : shares;
    for (var i = 0; i < series.length; i++) {
      if (series[i] > 0 && fraction <= series[i]) return i;
      fraction -= series[i];
    }
    return null;
  }
}

/// A single constant-curvature path. At zero bend it is a horizontal bar,
/// at full bend the end points meet at twelve o'clock. The frame always
/// encloses the visible arc, including while interrupting the transition.
class _MixCurve {
  _MixCurve(this.bend, this.width, this.height, this.thickness);
  final double bend, width, height, thickness;
  double get halfAngle => math.pi * bend;
  // As the path straightens, its stroke projects less and less along x.
  // Accounting for that projection avoids snapping by half a stroke at 0.
  double get radius =>
      (width - 6) / (bend >= .5 ? 2 : 2 * math.sin(halfAngle)) - thickness / 2;
  double get length => bend < .001 ? width - 6 : radius * 2 * halfAngle;
  Offset point(double x) {
    if (bend < .001) return Offset(3 + (width - 6) * x, height / 2);
    final angle = (x * 2 - 1) * halfAngle;
    return Offset(
      width / 2 + radius * math.sin(angle),
      height / 2 + radius * (math.cos(angle) - (1 + math.cos(halfAngle)) / 2),
    );
  }
}

class _MixPainter extends CustomPainter {
  const _MixPainter(
    this.arc,
    this.shares,
    this.colors,
    this.chosen,
    this.track,
  );
  final _MixCurve arc;
  final List<double> shares;
  final List<Color> colors;
  final int chosen;
  final Color track;

  Color sector(int index) => chosen < 0 || chosen == index
      ? colors[index]
      : mix(colors[index], track, .26);

  @override
  void paint(Canvas canvas, Size size) {
    var start = 0.0;
    final brush = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i < shares.length; i++) {
      final amount = shares[i];
      if (amount <= 0) continue;
      final gap = amount == 1 ? 0.0 : math.min(1.35 / arc.length, amount * .18);
      final sweep = amount - gap * 2;
      final path = Path();
      final n = math.max(1, (arc.bend * sweep * 100).ceil());
      for (int j = 0; j <= n; j++) {
        final p = arc.point(start + gap + sweep * j / n);
        if (j == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      final active = chosen == i;
      brush
        ..color = sector(i)
        ..strokeWidth = arc.thickness + (active ? 3 : 0)
        ..strokeJoin = StrokeJoin.round;
      canvas.drawPath(path, brush);
      start += amount;
    }
  }

  @override
  bool shouldRepaint(_MixPainter previous) =>
      previous.arc.bend != arc.bend ||
      previous.chosen != chosen ||
      previous.shares != shares ||
      previous.track != track ||
      !listEquals(previous.colors, colors);
}

class _ReportMix extends StatelessWidget {
  const _ReportMix(this.page, this.data, this.comparing);
  final _StatementPageState page;
  final _ReportMixData data;
  final bool comparing;
  ClassicStatement get r => data.report;
  int get chosen => data.labels.indexWhere((l) => l == page.window.selected);

  void select(int i) {
    if (i == chosen) return;
    page.host.tick();
    page.updateStatement(() => page.window.selected = data.labels[i]);
  }

  void open(int i, {bool old = false}) {
    if (!old && !data.tail(i)) {
      page.groupSheet(r.categories[i]);
      return;
    }
    final span = old ? r.previous! : r.span;
    final heads = data.labels.take(math.min(5, r.categories.length)).toSet();
    page.detailSheet(
      '${data.labels[i]} · ${span.label}',
      () => page.host.stats.rows(span, flow: r.flow).where((e) {
        final name = page.book.rootLabel(e);
        return data.tail(i) ? !heads.contains(name) : name == data.labels[i];
      }).toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = [
      for (var i = 0; i < data.labels.length; i++)
        data.tail(i) ? page.quiet : page.groupColor(r.categories[i]),
    ];
    final active = chosen < 0 ? 0 : chosen;
    final masked = page.hidden || r.total == 0;
    final flat = comparing && !masked && data.showComparison;
    return LayoutBuilder(
      builder: (ctx, box) {
        final diameter = math.min(160.0, box.maxWidth * .495);
        final rowHeight = math.max(
          50.0,
          MediaQuery.textScalerOf(ctx).scale(28) * 1.18 + 6,
        );
        final height = math.max(
          math.max(156.0, diameter),
          rowHeight * math.min(3, r.categories.length),
        );
        final half = height / 2;
        final captionHeight = half - 42;

        Widget caption(String title, int amount, {required bool old}) =>
            page.action(
              SizedBox(
                height: captionHeight,
                child: Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: page.text(title, 13, color: page.quiet),
                    ),
                    Expanded(
                      flex: 6,
                      child: page.text(
                        page.money(amount),
                        15,
                        end: true,
                        weight: semibold,
                      ),
                    ),
                    page.next(),
                  ],
                ),
              ),
              () => open(active, old: old),
              key: old ? 'report-prior-category' : 'report-now-category',
            );
        Widget graph(_MixCurve arc, {bool old = false}) {
          final values = old ? data.before : data.shares;
          final painter = _MixPainter(
            arc,
            masked ? const [1.0] : values,
            masked ? [page.outline] : colors,
            masked ? -1 : chosen,
            context.surface,
          );
          final icons = <Widget>[];
          var start = 0.0;
          for (int i = 0; i < values.length; i++) {
            final amount = values[i];
            if (amount * arc.length > 23 && !masked) {
              final point = arc.point(start + amount / 2);
              final category = data.tail(i)
                  ? null
                  : page.rootOf(r.categories[i].rows.first);
              icons.add(
                Positioned(
                  left: point.dx - 9,
                  top: point.dy - 9,
                  child: Icon(
                    category == null
                        ? Icons.more_horiz_rounded
                        : _receiptLook(category).$2,
                    color: painter.sector(i).computeLuminance() > .21
                        ? const Color(0xff101a28)
                        : Colors.white,
                    size: 18,
                  ),
                ),
              );
            }
            start += amount;
          }
          return RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: painter),
                ...icons,
              ],
            ),
          );
        }

        void point(Offset pos, {bool tap = false}) {
          if (masked) {
            if (tap) open(active);
            return;
          }
          int? hit;
          final old = flat && pos.dy > height / 2;
          if (flat) {
            hit = data.locate(
              ((pos.dx - 3) / (box.maxWidth - 6)).clamp(0, 1),
              old: old,
            );
          } else {
            final d = pos - Offset(diameter / 2, height / 2);
            if (d.distance > diameter * .22) {
              hit = data.locate(
                ((d.direction + math.pi / 2) % (math.pi * 2)) / (math.pi * 2),
              );
            }
          }
          if (hit == null || hit == chosen) {
            if (tap) open(hit ?? active, old: old);
          } else {
            select(hit);
          }
        }

        return TweenAnimationBuilder<double>(
          duration: Duration(milliseconds: page.still || masked ? 0 : 480),
          curve: Curves.easeInOutCubic,
          tween: Tween<double>(end: flat ? 0 : 1),
          builder: (ctx, t, _) {
            final f = ((t - .57) / .43).clamp(0.0, 1.0);
            final b = (1 - t / .43).clamp(0.0, 1.0);
            final width =
                diameter + (box.maxWidth - diameter) * (1 - t) * (1 - t);
            // Keep both captions and bars in their own half when the text
            // scale changes the chart height. The hit test uses this split.
            final y = 21 * (1 - t);
            final arc = _MixCurve(t, width, height, 21 + 6 * t);
            return SizedBox(
              height: height,
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    width: width,
                    height: height,
                    child: Semantics(
                      button: true,
                      label: '${data.labels[active]}明细',
                      onTap: () => open(active),
                      child: GestureDetector(
                        key: const Key('classic-donut'),
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTapUp: (d) => point(d.localPosition, tap: true),
                        onHorizontalDragUpdate: (d) => point(d.localPosition),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Transform.translate(
                              offset: Offset(0, -y),
                              child: graph(arc),
                            ),
                            if (b > 0 && data.showComparison && !masked)
                              Opacity(
                                opacity: b,
                                child: Transform.translate(
                                  offset: Offset(0, half - 21),
                                  child: graph(
                                    _MixCurve(0, width, height, 21),
                                    old: true,
                                  ),
                                ),
                              ),
                            if (f > 0)
                              Center(
                                child: Opacity(
                                  opacity: f,
                                  child: SizedBox(
                                    width: diameter * .51,
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        page.text(
                                          data.labels[active],
                                          13,
                                          color: page.quiet,
                                          middle: true,
                                        ),
                                        const SizedBox(height: 3),
                                        page.text(
                                          masked
                                              ? '••••'
                                              : page.percent(
                                                  data.now[active],
                                                  r.total,
                                                ),
                                          20,
                                          weight: strong,
                                          middle: true,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (data.showComparison && !masked && b > 0)
                    IgnorePointer(
                      ignoring: !flat,
                      child: Opacity(
                        opacity: b,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            caption(
                              '本期 · ${data.labels[active]}',
                              data.now[active],
                              old: false,
                            ),
                            const SizedBox(height: 42),
                            caption(
                              '${r.comparisonName} · ${data.labels[active]}',
                              data.prior[active],
                              old: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (f > 0)
                    Positioned(
                      left: diameter + 14,
                      top: 0,
                      right: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        ignoring: flat,
                        child: Opacity(
                          opacity: f,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (
                                int i = 0;
                                i < math.min(3, r.categories.length);
                                i++
                              )
                                page.action(
                                  SizedBox(
                                    height: rowHeight,
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.circle,
                                          size: 9,
                                          color: colors[i],
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              page.text(
                                                data.labels[i],
                                                13,
                                                color: i == chosen
                                                    ? context.text
                                                    : page.quiet,
                                                weight: i == chosen
                                                    ? semibold
                                                    : FontWeight.w500,
                                              ),
                                              const SizedBox(height: 2),
                                              page.text(
                                                page.money(data.now[i]),
                                                15,
                                                weight: semibold,
                                              ),
                                            ],
                                          ),
                                        ),
                                        page.next(),
                                      ],
                                    ),
                                  ),
                                  () => open(i),
                                  hold: () => select(i),
                                  key: 'classic-category-$i',
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

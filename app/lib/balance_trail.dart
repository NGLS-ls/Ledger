part of 'main.dart';

/// Both surfaces share the same punched paper. Below the limit the solid
/// portion is spending / budget. Above it the stripes are excess / spending.
class _BudgetPaper extends CustomPainter {
  const _BudgetPaper(this.dark, this.alert, {this.progress});
  final bool dark, alert;
  final double? progress;
  @override
  void paint(Canvas c, Size size) {
    final r = Offset.zero & size;
    final round = RRect.fromRectAndRadius(
      r,
      Radius.circular(progress == null ? 21 : 17),
    );
    final shape = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(round)
      ..addOval(Rect.fromCircle(center: r.centerLeft, radius: 8))
      ..addOval(Rect.fromCircle(center: r.centerRight, radius: 8));
    c.save();
    c.clipRRect(round);
    c.clipPath(shape);
    final base = dark ? const Color(0xff282934) : const Color(0xffedeefb);
    final edge = alert
        ? (dark ? const Color(0xff412e29) : const Color(0xffffecdf))
        : (dark ? const Color(0xff343757) : const Color(0xffdce4ff));
    if (progress == null) {
      c.drawRect(
        r,
        Paint()
          ..shader = ui.Gradient.linear(r.topLeft, r.bottomRight, [
            base,
            mix(base, edge, .42),
          ]),
      );
    } else {
      final ratio = progress!;
      final split = r.width * (ratio > 1 ? 1 / ratio : unit(ratio));
      c.drawRect(r, Paint()..color = alert ? edge : base);
      if (split > 0) {
        c.drawRect(
          Rect.fromLTRB(0, 0, split, r.bottom),
          Paint()
            ..shader = ui.Gradient.linear(
              r.topLeft,
              r.bottomRight,
              dark
                  ? const [Color(0xff373862), Color(0xff343663)]
                  : const [Color(0xffe8e8fc), Color(0xffdbdef8)],
            ),
        );
      }
      c.clipRect(Rect.fromLTRB(split, 0, r.width, r.height));
      final stripe = Paint()
        ..strokeWidth = 1.1
        ..color = (alert ? const Color(0xffef8152) : const Color(0xff8b8b98))
            .withValues(alpha: alert ? .31 : .17);
      for (double x = split - r.height; x < r.width; x += 6.7) {
        c.drawLine(Offset(x, r.bottom), Offset(x + r.height, 0), stripe);
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_BudgetPaper old) =>
      old.progress != progress || old.dark != dark || old.alert != alert;
}

typedef _BalancePoint = ({int day, int balance});

/// One scale for money left, whether it is a budget or a bank balance.
/// Step changes preserve the ordering of bills that post on the same day.
class _BalanceTrail extends StatelessWidget {
  const _BalanceTrail(
    this.points,
    this.range,
    this.alert, {
    required this.reduce,
    required this.label,
    this.highlight,
    super.key,
  });
  factory _BalanceTrail.forecast(
    Forecast f,
    int until,
    Color alert, {
    required String label,
    required bool reduce,
    bool covered = false,
    Key? key,
  }) {
    final range = DaySpan(
      f.steps.isEmpty ? 0 : math.min(0, f.steps.first.entry.day),
      until,
    );
    int safe(int n) => covered ? math.min(n, 0) : n;
    return _BalanceTrail(
      [
        (day: range.start - 1, balance: safe(f.initial)),
        for (final s in f.steps) (day: s.entry.day, balance: safe(s.balance)),
        (day: range.end, balance: safe(f.finalBalance)),
      ],
      range,
      alert,
      label: label,
      reduce: reduce,
      key: key,
    );
  }
  final List<_BalancePoint> points;
  final DaySpan range;
  final Color alert;
  final bool reduce;
  final String label;
  final int? highlight;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: label,
    child: RepaintBoundary(
      child: TweenAnimationBuilder<double>(
        duration: Duration(milliseconds: reduce ? 0 : 380),
        tween: Tween(begin: 0, end: 1),
        curve: Curves.easeOutCubic,
        builder: (ctx, t, _) => CustomPaint(
          size: const Size(double.infinity, 68),
          painter: _BalanceInk(
            points,
            range,
            ctx.link,
            alert,
            ctx.secondary,
            t,
            highlight,
          ),
        ),
      ),
    ),
  );
}

class _BalanceInk extends CustomPainter {
  const _BalanceInk(
    this.points,
    this.range,
    this.good,
    this.alert,
    this.neutral,
    this.reveal,
    this.highlight,
  );
  final List<_BalancePoint> points;
  final DaySpan range;
  final Color good, alert, neutral;
  final double reveal;
  final int? highlight;
  @override
  void paint(Canvas c, Size size) {
    if (points.isEmpty || size.width < 16) return;
    int high = 0, low = 0;
    for (final p in points) {
      high = math.max(high, p.balance);
      low = math.min(low, p.balance);
    }
    final w = size.width - 10;
    final h = size.height - 14;
    double y(int n) => 7 + h * (high - n) / math.max(high - low, 1);
    double x(int day) => 5 + w * unit((day - range.start + 1) / range.length);
    final zero = y(0);
    final line = Paint()
      ..color = neutral.withValues(alpha: .54)
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    for (double x = 4; x < size.width - 5; x += 6) {
      c.drawLine(Offset(x, zero), Offset(x + 2, zero), line);
    }
    final path = Path()..moveTo(5, y(points.first.balance));
    Offset? breach, selected;
    var last = Offset(5, y(points.first.balance));
    if (points.first.balance < 0) breach = last;
    for (final p in points.skip(1)) {
      final previous = last;
      last = Offset(x(p.day), y(p.balance));
      path
        ..lineTo(last.dx, previous.dy)
        ..lineTo(last.dx, last.dy);
      if (p.balance < 0) breach ??= last;
      if (p.day == highlight) selected = last;
    }
    final fill = Path.from(path)
      ..lineTo(last.dx, zero)
      ..lineTo(5, zero)
      ..close();
    c.save();
    c.clipRect(Rect.fromLTRB(0, 0, size.width * reveal, size.height));
    for (final below in [false, true]) {
      if (below && low >= 0 || !below && high <= 0 && low < 0) continue;
      final tone = below ? alert : good;
      c.save();
      c.clipRect(
        Rect.fromLTRB(
          0,
          below ? zero : 0,
          size.width,
          below ? size.height : zero + (low == 0 ? 2 : 0),
        ),
      );
      c.drawPath(
        fill,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0, zero),
            Offset(0, below ? size.height : 0),
            [tone.withValues(alpha: .045), tone.withValues(alpha: .25)],
          ),
      );
      c.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = tone,
      );
      c.restore();
    }
    final mark = breach ?? selected ?? last;
    final ink = breach == null ? good : alert;
    c.drawCircle(mark, 5.4, Paint()..color = ink.withValues(alpha: .23));
    c.drawCircle(mark, 3.1, Paint()..color = ink);
    c.restore();
  }

  @override
  bool shouldRepaint(_BalanceInk old) =>
      old.points != points ||
      old.range != range ||
      old.good != good ||
      old.alert != alert ||
      old.neutral != neutral ||
      old.reveal != reveal ||
      old.highlight != highlight;
}

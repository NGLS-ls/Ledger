part of 'main.dart';

/// Contact shadows on fixed-radius paper, controls and merchant marks.
/// A short texture contains both penumbras. Only the straight, uniform
/// centre is stretched. No label, amount, uploaded photo or fill is retained.
class _PaperShadows extends CustomPainter {
  const _PaperShadows(this.radius, this.lower, this.upper);
  final double radius;
  final BoxShadow lower;
  final BoxShadow? upper;
  static final _cache = <(Size, double, BoxShadow, BoxShadow?), ui.Image>{};

  static void clear() {
    for (final mask in _cache.values) {
      mask.dispose();
    }
    _cache.clear();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final pad = (lower.blurSigma * 3.3 + lower.offset.distance).ceilToDouble();
    final shortest = math.min(size.shortestSide * .5, radius);
    final limit = 2 * (shortest + pad).ceilToDouble() + 2;
    final w = math.min(size.width, limit);
    final h = math.min(size.height, limit);
    final tile = Size(w, h);
    final area = (Offset.zero & tile).inflate(pad).size;
    final image = _cache.putIfAbsent((tile, shortest, lower, upper), () {
      return _materialTexture(area, 2, (c) {
        final surface = RRect.fromRectAndRadius(
          Offset(pad, pad) & tile,
          Radius.circular(shortest),
        );
        for (final s in [lower, ?upper]) {
          c.drawRRect(surface.shift(s.offset), s.toPaint());
        }
      });
    });
    if (_cache.length > 24) _cache.remove(_cache.keys.first)?.dispose();
    final dest = (Offset.zero & size).inflate(pad);
    final paint = Paint()..filterQuality = FilterQuality.low;
    final source = Offset.zero & (area * 2);
    if (size == tile) {
      canvas.drawImageRect(image, source, dest, paint);
    } else {
      canvas.save();
      canvas.scale(.5);
      canvas.drawImageNine(
        image,
        Rect.fromCenter(center: source.center, width: 2, height: 2),
        Rect.fromLTRB(
          dest.left * 2,
          dest.top * 2,
          dest.right * 2,
          dest.bottom * 2,
        ),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PaperShadows old) =>
      old.radius != radius || old.lower != lower || old.upper != upper;
}

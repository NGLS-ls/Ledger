import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/tag_motion.dart';

void main() {
  List<double> sample(int fps, {bool split = false, bool mirrored = false}) {
    final bell = TagMotion();
    final result = <double>[];
    for (var i = 0; i < fps * 8; i++) {
      final t = i / fps;
      final v = t < .5
          ? 2.0
          : t < 1.5
          ? 0.0
          : t < 2
          ? 14.0
          : t < 2.25
          ? -20.0
          : t < 2.5
          ? 6.0
          : 0.0;
      final ticks = (mirrored ? -v : v) / fps;
      for (var j = 0; j < (split ? 4 : 1); j++) {
        bell.nudge(split ? ticks * .25 : ticks);
      }
      bell.step(1 / fps);
      if ((i + 1) % (fps ~/ 60) == 0) result.add(bell.angle);
    }
    return result;
  }

  test('the same motion converges across touch and display rates', () {
    final at60 = sample(60),
        at120 = sample(120),
        dense = sample(60, split: true);
    final mirrored = sample(60, mirrored: true);
    for (var i = 0; i < at60.length; i++) {
      expect(at120[i], closeTo(at60[i], .02));
      expect(dense[i], closeTo(at60[i], 1e-6));
      expect(mirrored[i], closeTo(-at60[i], 1e-6));
    }
    expect(at60.take(30).reduce(math.max), inInclusiveRange(.06, .14));
    expect(at60.skip(30).take(55).reduce(math.min), isNegative);
    expect(at60.last, 0);
  });

  test('a stall or interruption does not build up runaway energy', () {
    final bell = TagMotion()..nudge(2000);
    expect(bell.step(0), isTrue);
    expect(bell.step(5), isTrue);
    expect(bell.angle.abs(), lessThan(.12));
    for (var i = 0; i < 180; i++) {
      bell.nudge(i < 90 ? 10000 : -10000);
      bell.step(1 / 90);
      expect(bell.angle.abs(), lessThanOrEqualTo(1.13));
    }
    bell.reset();
    expect(bell.angle, 0);
    expect(bell.step(1 / 60), isFalse);
  });
}

import 'dart:math' as math;

/// Swing in radians about the pin. Input is the travel of the printed
/// date scale, expressed in tick marks. Only draw frames advance time.
class TagMotion {
  double angle = 0;
  double _speed = 0;
  double _travel = 0;
  double _drive = 0;
  static const _limit = 1.13;
  static const _maxSpeed = 5.15;

  void nudge(double ticks) {
    _travel += ticks;
  }

  void reset() {
    angle = _speed = _travel = _drive = 0;
  }

  /// Returns false at rest. A long-delayed frame cannot replay an entire
  /// missed gesture as a single large kick.
  bool step(double seconds) {
    if (seconds <= 0) return true;
    var dt = math.min(seconds, 1 / 30);
    final rate = (_travel / dt).clamp(-33.0, 33.0);
    _travel = 0;
    // A short low-pass filter keeps pointer event frequency out of the
    // spring. Substeps make release and reversal similar at 60 and 120 Hz.
    while (dt > 1e-9) {
      final h = math.min(dt, 1 / 240);
      _drive += (rate - _drive) * (1 - math.exp(-h / .024));
      final acceleration = 1.86 * _drive - 60.8 * math.sin(angle);
      _speed = ((_speed + h * acceleration) / (1 + 2.36 * h)).clamp(
        -_maxSpeed,
        _maxSpeed,
      );
      angle += h * _speed;
      if (angle.abs() > _limit) {
        angle = _limit * angle.sign;
        if (angle.sign == _speed.sign) _speed = 0;
      }
      dt -= h;
    }
    if (angle.abs() < .005 && _speed.abs() < .035 && _drive.abs() < .06) {
      reset();
      return false;
    }
    return true;
  }
}

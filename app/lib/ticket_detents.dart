/// Quantizes the moving printed scale. A ticket slot can span several days.
/// Use the date itself for the ruler and the fractional slot for paper.
class TicketDetents {
  bool active = false;
  bool ruler = false;
  int _at = 0;
  int _direction = 0;
  int? _last;
  static const minIntervalUs = 12000;

  void begin(double position, {required bool byDay}) {
    active = true;
    ruler = byDay;
    _at = position.round();
    _direction = 0;
    _last = null;
  }

  void stop() {
    active = false;
    _last = null;
  }

  /// Input events may outnumber drawn frames. Never queue a burst or catch
  /// up missed notches after a stall. Only a reversal needs a tiny dead band.
  bool moved(double position, int nowUs) {
    if (!active) return false;
    final next = position.round();
    if (next == _at) return false;
    final direction = (next - _at).sign;
    if (_direction == -direction && (position - _at).abs() < .545) {
      return false;
    }
    _direction = direction;
    _at = next;
    if (_last != null && nowUs - _last! < minIntervalUs) return false;
    _last = nowUs;
    return true;
  }
}

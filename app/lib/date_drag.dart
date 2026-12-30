part of 'main.dart';

/// Calendar and report drags use a 4 dp threshold. Without an axis decision a 5 dp
/// sideways drift could steal a vertical scroll from the parent before its
/// normal threshold is reached. Keep a rejection for the entire sequence.
class _DateDrag extends HorizontalDragGestureRecognizer {
  Offset? origin;
  bool? horizontal;
  @override
  void addAllowedPointer(PointerDownEvent event) {
    origin ??= event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (origin != null && horizontal == null && event is PointerMoveEvent) {
      final d = event.position - origin!;
      if (math.max(d.dx.abs(), d.dy.abs()) >= 4) {
        horizontal = d.dx.abs() > d.dy.abs();
      }
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    ui.PointerDeviceKind kind,
    double? slop,
  ) =>
      horizontal != false &&
      super.hasSufficientGlobalDistanceToAccept(kind, slop);

  @override
  void didStopTrackingLastPointer(int pointer) {
    origin = null;
    horizontal = null;
    super.didStopTrackingLastPointer(pointer);
  }
}

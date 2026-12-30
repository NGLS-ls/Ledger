import 'dart:ui' show SemanticsAction, CheckedState, Tristate;

import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

typedef RowData = Map<String, dynamic>;
const cutoff = Rect.fromLTWH(0, 0, 360, 720);

List<RowData> snapshot(WidgetTester t) {
  final result = <RowData>[];
  void visit(SemanticsNode n, Matrix4 basis) {
    final flags = n.flagsCollection;
    if (flags.isHidden || flags.isObscured) return;
    final m = basis.clone();
    if (n.transform != null) m.multiply(n.transform!);
    final rect = MatrixUtils.transformRect(m, n.rect).intersect(cutoff);
    final data = n.getSemanticsData();
    if (!rect.isEmpty) {
      final label = [
        n.label,
        if (!flags.isTextField) n.value,
        n.hint,
        n.tooltip,
      ].where((x) => x.isNotEmpty).join('\n');
      if (label.isNotEmpty) {
        result.add({
          'id': n.id,
          'label': label,
          'name': n.label,
          'tap':
              data.hasAction(SemanticsAction.tap) &&
              flags.isEnabled != Tristate.isFalse,
          if (flags.isToggled != Tristate.none)
            'toggled': flags.isToggled == Tristate.isTrue
          else if (flags.isChecked != CheckedState.none)
            'toggled': flags.isChecked == CheckedState.isTrue,
          'long': data.hasAction(SemanticsAction.longPress),
          'center': [rect.center.dx, rect.center.dy],
        });
      }
    }
    n.visitChildren((child) {
      visit(child, m);
      return true;
    });
  }

  visit(
    t.binding.renderViews.single.owner!.semanticsOwner!.rootSemanticsNode!,
    Matrix4.diagonal3Values(
      1 / t.view.devicePixelRatio,
      1 / t.view.devicePixelRatio,
      1,
    ),
  );
  return result;
}

const y0 = 28.0;

Future<void> advance(WidgetTester t, int milliseconds) async {
  await t.pump();
  var left = milliseconds;
  while (left > 0) {
    final step = left.clamp(1, 95);
    await t.pump(Duration(milliseconds: step));
    left -= step;
  }
}

Future<void> drag(WidgetTester t, List<List<int>> knots) async {
  Offset point(List<int> v) => Offset(v[0].toDouble(), v[1] + y0);
  final g = await t.startGesture(point(knots.first));
  for (int i = 1; i < knots.length; i++) {
    final a = knots[i - 1], b = knots[i];
    final total = b.last - a.last;
    int used = 0;
    while (used < total) {
      final step = (total - used).clamp(1, 8);
      used += step;
      await t.pump(Duration(milliseconds: step));
      await g.moveTo(
        Offset.lerp(point(a), point(b), used / total)!,
        timeStamp: Duration(milliseconds: a.last + used),
      );
    }
  }
  await g.up(timeStamp: Duration(milliseconds: knots.last.last));
  await t.pump();
}

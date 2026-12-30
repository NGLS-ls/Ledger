import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Flow;
import 'package:ledger/main.dart' show Overview;
import 'package:ledger/book.dart';

import 'overview_test.dart' show boot;
import 'posting_test.dart' show tap;

void main() {
  final ruler = find.byKey(const Key('ruler'));
  final deck = find.byKey(const Key('deck'));
  final tag = find.byKey(const Key('budget-angle'));
  const size = Size(360, 720);
  testWidgets('the budget tag lets swipes reach the receipt and the drawer', (
    t,
  ) async {
    await boot(t, classic: true, size: size);
    final dynamic o = t.state(find.byType(Overview));
    await t.timedDrag(
      tag,
      const Offset(138, 0),
      const Duration(milliseconds: 340),
    );
    await t.pumpAndSettle();
    expect(o.day, lessThan(0));
    expect(find.byKey(const Key('day-sheet')), findsNothing);
    expect(o.scroll.offset, 0);
    await t.timedDrag(
      tag,
      const Offset(0, -186),
      const Duration(milliseconds: 315),
    );
    await t.pumpAndSettle();
    expect(o.scroll.offset, closeTo(o.drawerDistance as double, 1));
    expect(t.takeException(), isNull);
  });
  for (final (width, height, dpr, top, bottom) in [
    (720.0, 1440.0, 2.0, 48.0, 20.0),
    (1280.0, 2772.0, 3.25, 152.0, 32.0),
  ]) {
    testWidgets(
      'paper, ruler and grip align below the safe inset at ${width}px',
      (t) async {
        await boot(t, classic: true, size: Size(width / dpr, height / dpr));
        t.view.devicePixelRatio = dpr;
        t.view.physicalSize = Size(width, height);
        t.view.padding = FakeViewPadding(top: top, bottom: bottom);
        await t.pumpAndSettle();
        final baseline = top / dpr;
        final hit = t.getRect(deck);
        final rule = t.getRect(ruler);
        final grip = t.getRect(find.byKey(const Key('drawer-grip')));
        expect(hit.top - baseline, closeTo(64, .6));
        expect(hit.bottom - baseline, closeTo(330, .6));
        expect(rule.center.dy - baseline, closeTo(395, .6));
        expect(grip.top - baseline, closeTo(440, .6));
        expect(grip.height, closeTo(26, .01));
        expect(
          t.getSize(find.byKey(const Key('printed-ticket'))).height,
          closeTo(226, .6),
        );
        expect(
          t.getCenter(find.byIcon(Icons.add_rounded).first).dx,
          closeTo(width / dpr / 2, 1),
        );
        expect(t.takeException(), isNull);
      },
    );
  }
  for (final height in [532.0, 568.0, 615.0, 720.0]) {
    testWidgets('classic privacy button clears dock on 320 x $height at 200%', (
      t,
    ) async {
      await boot(t, classic: true, size: Size(320, height), scale: 2);
      final control = find.byIcon(Icons.visibility_outlined).first;
      expect(control.hitTestable(), findsOneWidget);
      await t.tap(control);
      await t.pumpAndSettle();
      final dynamic owner = t.state(find.byType(Overview));
      expect(owner.hidden, isTrue);
      expect(owner.tab, 0);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('one upper swipe turns one receipt while the date ruler coasts', (
    t,
  ) async {
    await boot(t, classic: true, size: size);
    final dynamic overview = t.state(find.byType(Overview));
    int date() => overview.day as int;
    expect(date(), 0);
    await t.timedDrag(
      deck,
      const Offset(-182, 0),
      const Duration(milliseconds: 260),
    );
    await t.pumpAndSettle();
    final pages =
        overview.roll.slotAt(date().toDouble()) - overview.roll.slotAt(0.0);
    expect(pages, 1);
    expect(overview.book.on(date()), isNotEmpty);
    await t.timedDrag(
      ruler,
      const Offset(182, 0),
      const Duration(milliseconds: 260),
    );
    await t.pumpAndSettle();
    expect(date(), lessThanOrEqualTo(0));
    expect(
      overview.roll.slotAt(0.0) +
          pages -
          overview.roll.slotAt(date().toDouble()),
      greaterThanOrEqualTo(pages),
    );
    expect(overview.committed, date());
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'reversing the drag moves the stock and its light, with a damped tag after release',
    (t) async {
      await boot(t, classic: true, size: size);
      final dynamic state = t.state(find.byType(Overview));
      final pigment =
          t.widget<CustomPaint>(find.byKey(const Key('day-light'))).painter
              as dynamic;
      dynamic tone() => pigment.light.value.middle;
      double angle() =>
          math.asin(t.widget<Transform>(tag).transform.entry(1, 0));
      final rest = angle();
      final before = tone();
      final start = t.getCenter(deck);
      final drag = await t.startGesture(t.getCenter(ruler));
      for (var i = 0; i < 8; i++) {
        await drag.moveBy(const Offset(13, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(state.day, -2);
      expect(
        identical(
          pigment,
          t.widget<CustomPaint>(find.byKey(const Key('day-light'))).painter,
        ),
        isTrue,
      );
      expect(tone(), isNot(before));
      expect(angle(), lessThan(rest - .03));
      expect(t.getCenter(deck), start);
      for (var i = 0; i < 8; i++) {
        await drag.moveBy(const Offset(-13, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(state.day, 0);
      await t.pump(const Duration(milliseconds: 150));
      await drag.up();
      await t.pumpAndSettle();
      expect(angle(), closeTo(rest, .001));
      expect(state.detailDay.value, state.day);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'wallet stack cycles, and a tap on the lifted card returns to all cards',
    (t) async {
      await boot(t, classic: true, size: size);
      final dynamic host = t.state(find.byType(Overview));
      await tap(t, 4);
      final first = find.byKey(const Key('bank-0'));
      await t.tapAt(t.getTopLeft(first) + const Offset(84, 40));
      await t.pumpAndSettle();
      final cards = (host.book as LedgerBook).usable;
      expect(host.account, cards[0].id);
      for (final next in [1, 2, 3]) {
        final stack = find.byKey(Key('bank-$next'));
        await t.tapAt(t.getCenter(stack));
        await t.pumpAndSettle();
        expect(host.account, cards[next].id);
      }
      await t.tapAt(
        t.getTopLeft(find.byKey(const Key('bank-3'))) + const Offset(124, 34),
      );
      await t.pumpAndSettle();
      expect(host.account, isNull);
      expect(t.takeException(), isNull);
    },
  );
}

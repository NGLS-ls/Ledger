import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'studio_harness.dart';
import 'studio_sample.dart';

Future<void> level(WidgetTester t, String label) async {
  await t.tap(
    find.descendant(of: id('calendar-levels'), matching: find.text(label)),
  );
  await t.pumpAndSettle();
}

Future<void> pinch(
  WidgetTester t,
  Offset at,
  double a,
  double b, {
  bool cancel = false,
  bool settle = true,
  Offset shift = Offset.zero,
}) async {
  final l = await t.startGesture(at - Offset(a, 0));
  final r = await t.startGesture(at + Offset(a, 0));
  for (var i = 1; i <= 10; i++) {
    final gap = Offset(a + (b - a) * i / 10, 0);
    final p = at + shift * (i / 10);
    await l.moveTo(p - gap);
    await r.moveTo(p + gap);
    await t.pump(const Duration(milliseconds: 16));
  }
  if (cancel) {
    await l.cancel();
  } else {
    await l.up();
  }
  await r.up();
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
  }
}

void main() {
  testWidgets(
    'G calendar card due marker opens the right account without creating a payment or changing totals',
    (t) async {
      await bootStudio(t);
      final b = LedgerBook.blank(demo: true);
      final card = Account(
        'c',
        '番茄卡',
        -23899,
        type: AccountType.credit,
        dueDay: 29,
        limit: 800000,
      );
      final bank = Account('bank', '借记卡', 70000);
      b.accounts.addAll([
        bank,
        card,
        Account('credit', '零欠款', 0, type: AccountType.credit, dueDay: 29),
      ]);
      b.add(const Entry(0, '11:00', '面包', 690, Kind.food, account: 'bank'));
      final o = ownerOf(t);
      o.change(() {
        o.book = b;
      });
      await t.pumpAndSettle();
      await go(t, 1);
      final marker = id('calendar-payment-c');
      expect(
        find.semantics.byLabel(RegExp('12月29日.*还款日')).evaluate(),
        hasLength(1),
      );
      expect(marker.hitTestable(), findsOneWidget);
      expect(id('calendar-payment-credit'), findsNothing);
      expect(
        find.descendant(of: marker, matching: find.text('番茄卡')),
        findsOneWidget,
      );
      await hit(t, 'calendar-payment-c');
      expect(find.text('还剩'), findsOneWidget);
      expect(find.text('额度'), findsOneWidget);
      await back(t);
      await level(t, '日');
      expect(marker.hitTestable(), findsOneWidget);
      expect(b.plans, isEmpty);
      expect(b.balance(card.id), -23899);
      expect(b.records.length, 1);
      expect(b.spent(const DaySpan(0, 0)), 690);
      o.change(() {
        o.hidden = true;
      });
      await t.pumpAndSettle();
      expect(marker, findsNothing);
      expect(find.text('还款日  ·  当前欠款'), findsNothing);
      expect(find.semantics.byLabel(RegExp('12月29日.*还款日')).evaluate(), isEmpty);
      o.change(() {
        o.hidden = false;
        b.arrange(card, bank, start: 0, periods: 1);
      });
      await t.pumpAndSettle();
      expect(marker, findsNothing);
      expect(b.on(0).pending, hasLength(1));
      expect(b.spent(const DaySpan(0, 0)), 690);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('T02 反向拖 21 到 8 只预览，确认带 14 天 600，回退保留并能复原', (t) async {
    await bootStudio(t);
    await useSample(t);
    await go(t, 1);
    final o = ownerOf(t);
    final g = await dragDates(t, -8, -21);
    expect(o.calendar.selecting, true);
    expect(o.calendar.span, const DaySpan(-21, -8));
    expect(o.calendar.day, -21);
    expect(o.tab, 1);
    await g.up();
    await t.pumpAndSettle();
    expect(o.tab, 1);
    expect(o.calendar.saved, isNull);
    expect(find.text('14 天'), findsOneWidget);
    expect(find.textContaining('600.00'), findsWidgets);
    await hit(t, 'calendar-send');
    expect(o.tab, 3);
    expect(o.window.span, const DaySpan(-21, -8));
    expect(o.stats.forBook(o.book).sum(o.window.span, 0), 60000);
    await back(t);
    expect(o.tab, 1);
    expect(o.calendar.span, const DaySpan(-21, -8));
    await hit(t, 'calendar-cancel');
    expect(o.calendar.day, 0);
    expect(o.calendar.selecting, false);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'touch cancellation, extra pointer and backgrounding roll back a held selection',
    (t) async {
      await bootStudio(t);
      await go(t, 1);
      final o = ownerOf(t);
      var g = await dragDates(t, -17, -5);
      await g.cancel();
      await t.pumpAndSettle();
      expect(o.calendar.selecting, false);
      expect(o.calendar.day, 0);
      g = await dragDates(t, -5, -9);
      await g.up();
      await t.pumpAndSettle();
      expect(o.calendar.span, const DaySpan(-9, -5));
      g = await dragDates(t, -7, -3);
      final h = await t.startGesture(dateCell(t, -17));
      await h.up();
      await g.up();
      await t.pumpAndSettle();
      expect(o.calendar.span, const DaySpan(-9, -5));
      g = await dragDates(t, -15, -6);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await g.up();
      await t.pumpAndSettle();
      expect(o.calendar.span, const DaySpan(-9, -5));
      expect(o.calendar.day, -9);
      await back(t);
      expect(o.calendar.day, 0);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('edge dwell crosses the year and releases cleanly', (t) async {
    await bootStudio(t);
    await go(t, 1);
    final o = ownerOf(t);
    final g = await dragDates(t, -2, 2);
    final rect = t.getRect(id('g-lens'));
    await g.moveTo(Offset(rect.right - 5, rect.center.dy));
    await t.pump(const Duration(milliseconds: 505));
    await t.pump();
    expect(o.calendar.date, DateTime(2027, 1, 1));
    await g.moveTo(dateCell(t, 5));
    await t.pump();
    await g.up();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(o.calendar.span, const DaySpan(-2, 5));
    expect(o.calendar.day, 5);
    await back(t);
    expect(o.calendar.day, 0);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'manual taps cross months, period arrows never rewrite the anchor',
    (t) async {
      await bootStudio(t);
      await go(t, 1);
      final o = ownerOf(t);
      await hit(t, 'calendar-range');
      await t.tapAt(dateCell(t, -19));
      await t.pumpAndSettle();
      expect(o.calendar.anchor, -19);
      await hit(t, 'calendar-earlier');
      expect(o.calendar.date.month, 11);
      await t.tapAt(dateCell(t, -30));
      await t.pumpAndSettle();
      expect(o.calendar.span, const DaySpan(-30, -19));
      await hit(t, 'calendar-later');
      expect(o.calendar.span, const DaySpan(-30, -19));
      await back(t);
      expect(o.calendar.day, 0);
      expect(o.calendar.selecting, false);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'monthly pinch obeys its focal date, reversal and cancellation, day swipe moves one',
    (t) async {
      await bootStudio(t);
      await go(t, 1);
      final o = ownerOf(t);
      final p = dateCell(t, 18 - 29);
      await pinch(t, p, 30, 34);
      expect(o.calendar.level, 1);
      expect(o.calendar.day, 0);
      await pinch(t, p, 30, 62, cancel: true);
      expect(o.calendar.level, 1);
      expect(o.calendar.day, 0);
      await pinch(t, p, 29, 65, shift: const Offset(-33, -45));
      expect(o.calendar.level, 2);
      expect(o.calendar.day, -11);
      await t.fling(id('g-lens'), const Offset(-203, 1), 1600);
      await t.pumpAndSettle();
      expect(o.calendar.day, -10);
      expect(o.calendar.level, 2);
      await pinch(t, t.getCenter(id('g-lens')), 69, 26);
      expect(o.calendar.level, 1);
      expect(o.calendar.day, -10);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'a late second finger turns a month drag into a pinch on the moving date',
    (t) async {
      await bootStudio(t);
      await go(t, 1);
      final o = ownerOf(t);
      final p = dateCell(t, -11);
      final left = await t.startGesture(p - const Offset(26, 0));
      await left.moveBy(const Offset(-6, 0));
      await t.pump();
      final double width = atlas(t).grid.width;
      expect(atlas(t).shift.value * width, closeTo(-6, .1));
      await left.moveBy(const Offset(-22, 0));
      await t.pump();
      final visible = p - const Offset(28, 0);
      final right = await t.startGesture(visible + const Offset(26, 0));
      await t.pump();
      expect(atlas(t).focused, -11);
      expect(atlas(t).pull.dx, closeTo(-28, .5));
      for (int i = 1; i <= 9; i++) {
        await left.moveBy(const Offset(-3, 0));
        await right.moveBy(const Offset(3, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(atlas(t).phase.value, greaterThan(1.8));
      await right.up();
      await left.moveBy(const Offset(132, 0));
      await left.up();
      await t.pumpAndSettle();
      expect(o.calendar.level, 2);
      expect(o.calendar.day, -11);
      expect(atlas(t).shift.value, closeTo(0, .001));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'a partial turn can zoom the exposed January date or cancel back to December',
    (t) async {
      await bootStudio(t);
      await go(t, 1);
      final o = ownerOf(t);
      final lens = atlas(t);
      final double w = lens.grid.width;
      final origin = t.getTopLeft(id('g-lens'));
      const date = 6; // 4 January
      final Rect cell = lens.grid.cell(DateTime(2027, 1), date);
      final p = origin + cell.center + Offset(.48 * w, 0);
      for (final cancel in [true, false]) {
        final down = origin + Offset(w * .94, cell.center.dy);
        final left = await t.startGesture(down);
        final end = down - Offset(.52 * w, 0);
        await left.moveTo(end);
        await t.pump();
        final other = p + (p - end);
        expect(t.getRect(id('g-lens')).contains(other), isTrue);
        final right = await t.startGesture(other);
        await t.pump();
        expect(lens.focused, date);
        await left.moveBy(end - p);
        await right.moveBy(p - end);
        await t.pump();
        if (cancel) {
          await left.cancel();
        } else {
          await left.up();
        }
        await right.up();
        await t.pumpAndSettle();
        expect(o.calendar.level, cancel ? 1 : 2);
        expect(o.calendar.day, cancel ? 0 : date);
        expect(lens.shift.value, closeTo(0, .001));
        expect(lens.focused, isNull);
      }
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('year dots and month expansion stay on one focal day', (t) async {
    await bootStudio(t);
    await go(t, 1);
    final o = ownerOf(t);
    await pinch(t, dateCell(t, -11), 66, 31);
    expect(o.calendar.level, 0);
    expect(o.calendar.day, -11);
    final d = dayOffset(DateTime(2026, 7, 16));
    final Rect dot = atlas(t).grid.dot(DateTime(2026, 7), d);
    await pinch(t, t.getTopLeft(id('g-lens')) + dot.center, 16, 35);
    expect(o.calendar.day, d);
    expect(o.calendar.level, 1);
    await t.tapAt(dateCell(t, d));
    await t.pumpAndSettle();
    expect(o.calendar.level, 2);
    await hit(t, 'calendar-today');
    expect(o.calendar.day, 0);
    await back(t);
    expect(o.calendar.level, 1);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'small, large type and dark mode keep year, month, day and picker reachable',
    (t) async {
      await bootStudio(t, size: const Size(320, 615), night: true, scale: 2);
      await go(t, 1);
      final o = ownerOf(t);
      await level(t, '年');
      expect(o.calendar.level, 0);
      await level(t, '日');
      expect(o.calendar.level, 2);
      await level(t, '月');
      await hit(t, 'calendar-jump');
      await back(t);
      await hit(t, 'calendar-range');
      await back(t);
      expect(o.calendar.day, 0);
    },
  );
  testWidgets(
    'reduced motion still commits a gesture and preserves its focus',
    (t) async {
      await bootStudio(t);
      final o = ownerOf(t);
      o.change(() {
        o.reduced = true;
      });
      await go(t, 1);
      await pinch(t, dateCell(t, -11), 35, 60);
      expect(o.calendar.level, 2);
      expect(o.calendar.day, -11);
      expect(atlas(t).phase.value, 2);
      await level(t, '月');
      await t.drag(id('g-lens'), const Offset(188, 0));
      await t.pumpAndSettle();
      expect(o.calendar.date, DateTime(2026, 11, 18));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('changing destination in mid zoom never leaves a stale target', (
    t,
  ) async {
    await bootStudio(t);
    await go(t, 1);
    final o = ownerOf(t);
    await pinch(t, dateCell(t, -11), 28, 56, settle: false);
    await t.pump(const Duration(milliseconds: 52));
    await level(t, '年');
    expect(o.calendar.level, 0);
    expect(atlas(t).phase.value, 0);
    await level(t, '日');
    expect(atlas(t).phase.value, 2);
    expect(o.calendar.day, -11);
    expect(t.takeException(), isNull);
  });
}

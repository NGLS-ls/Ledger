import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart';
import 'package:ledger/period.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'studio_harness.dart';
import 'studio_sample.dart';

dynamic control(WidgetTester t, {bool expanded = false}) =>
    t.state(id(expanded ? 'g-window-expanded' : 'g-window'));
Future<void> segment(WidgetTester t, String idName, String title) async {
  final f = find.descendant(of: id(idName), matching: find.text(title));
  if (f.hitTestable().evaluate().isEmpty) await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<TestGesture> dragWindow(
  WidgetTester t,
  String key,
  double delta, {
  bool expanded = false,
}) async {
  final g = await t.startGesture(t.getCenter(id(key)));
  await g.moveBy(Offset(delta, 0));
  await t.pump();
  return g;
}

Offset pairCell(WidgetTester t, int index, int day) {
  final key = id('picker-grid-$index');
  final dynamic p = t.widget<CustomPaint>(key).painter;
  final month = p.month as DateTime;
  final Rect cell = p.grid.cell(
    month,
    dayOffset(DateTime(month.year, month.month, day)),
  );
  return t.getTopLeft(key) + cell.center;
}

void main() {
  const input = DaySpan(-21, -8);
  testWidgets(
    'a thumb answers immediately without moving the dates before horizontal intent',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final s = control(t);
      for (final (key, part) in const [
        ('g-left-handle', -1),
        ('g-right-handle', 1),
        ('g-move-handle', 0),
      ]) {
        final drag = await t.startGesture(t.getCenter(id(key)));
        await t.pump();
        expect(s.contact.value, (part: part, dx: 0.0));
        await drag.moveBy(const Offset(2.5, 0));
        await t.pump();
        expect(s.contact.value, (part: part, dx: 2.5));
        expect(s.draft, isNull);
        expect(s.span, input);
        await drag.cancel();
        await t.pumpAndSettle();
        expect(s.contact.value, isNull);
        expect(ownerOf(t).window.span, input);
      }
    },
  );
  testWidgets(
    'a mostly vertical swipe from the report window still scrolls the page',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final s = control(t);
      final scroll = ownerOf(t).pages[3] as ScrollController;
      final was = scroll.offset;
      final drag = await t.startGesture(t.getCenter(id('g-move-handle')));
      await drag.moveBy(const Offset(5, -13));
      await t.pump();
      expect(s.contact.value, isNull);
      expect(s.draft, isNull);
      await drag.moveBy(const Offset(7, -21));
      await t.pump();
      await drag.moveBy(const Offset(15, -96));
      await t.pump();
      await drag.up();
      await t.pumpAndSettle();
      expect(scroll.offset, greaterThan(was + 25));
      expect(ownerOf(t).window.span, input);
    },
  );
  testWidgets(
    'sub-day travel repaints the strip, only whole dates change the draft and a reversal may catch the settling thumb',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final dynamic s = control(t);
      final step = s.step as double;
      final p0 = s.visibleEnds as Offset;
      final g = await dragWindow(t, 'g-move-handle', step * 1.11);
      final first = s.visibleEnds as Offset;
      expect(first.dx - p0.dx, closeTo(step * 1.11, .01));
      final one = s.draft;
      await g.moveBy(Offset(step * .24, 0));
      await t.pump();
      expect(s.draft, one);
      expect((s.visibleEnds as Offset).dx - first.dx, closeTo(step * .24, .01));
      expect(ownerOf(t).window.span, input);
      await g.up();
      await t.pump();
      expect(ownerOf(t).window.span, one);
      expect(s.settle.isAnimating, isTrue);
      await t.pump(const Duration(milliseconds: 38));
      final midway = (s.visibleEnds as Offset).dx;
      expect(midway, greaterThan(p0.dx));
      expect(midway, lessThan(first.dx + step * .24));
      final other = await t.startGesture(
        t.getTopLeft(id('g-scrubber')) + Offset(midway, 25),
      );
      await other.moveBy(Offset(step * 1.2, 0));
      await t.pump();
      expect(s.part, -1);
      expect(s.draft.end, one.end);
      await other.cancel();
      await t.pumpAndSettle();
      expect(ownerOf(t).window.span, one);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'whole days change readouts and semantic handles without rebuilding the drag target',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final s = control(t);
      final step = s.step as double;
      final g = await dragWindow(t, 'g-move-handle', step * 1.05);
      final gesture = t.widget(id('g-scrubber'));
      final left = t.widget(id('g-step--1'));
      final right = t.widget(id('g-step-1'));
      final metric = t.widget(id('g-value-0'));
      for (final offset in [2, 3, 4]) {
        await g.moveBy(Offset(step, 0));
        await t.pump();
        final target = DaySpan(input.start + offset, input.end + offset);
        expect(s.draft, target);
        expect(find.text(target.label), findsOneWidget);
        expect(
          t.widget<Semantics>(id('g-left-handle')).properties.value,
          stamp(dateAt(target.start)),
        );
        expect(
          t.widget<Semantics>(id('g-right-handle')).properties.value,
          stamp(dateAt(target.end)),
        );
        expect(t.widget(id('g-scrubber')), same(gesture));
        expect(t.widget(id('g-step--1')), same(left));
        expect(t.widget(id('g-step-1')), same(right));
        expect(t.widget(id('g-value-0')), same(metric));
        final amounts = find.descendant(
          of: id('g-value-0'),
          matching: find.byType(Amount),
        );
        final o = ownerOf(t);
        expect(
          t.widget<Amount>(amounts).fen,
          o.stats.forBook(o.book).sum(target, 0),
        );
      }
      await g.cancel();
      await t.pumpAndSettle();
      expect(s.span, input);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'expanded window tracks a drag into the previous month and restores both pages on cancellation',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      await hit(t, 'g-period-open');
      final slot = find.descendant(
        of: id('g-window-expanded'),
        matching: id('g-move-handle'),
      );
      final dynamic rail = control(t, expanded: true);
      DateTime first() {
        final dynamic p = t.widget<CustomPaint>(id('picker-grid-0')).painter;
        return p.month as DateTime;
      }

      expect(first(), DateTime(2026, 12));
      final g = await t.startGesture(t.getCenter(slot));
      await g.moveBy(Offset(-9 * (rail.step as double), 0));
      await t.pump();
      expect(first(), DateTime(2026, 11));
      expect(rail.draft, const DaySpan(-30, -17));
      await g.cancel();
      await t.pumpAndSettle();
      expect(first(), DateTime(2026, 12));
      expect(rail.span, input);
      expect(ownerOf(t).window.span, input);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('T02 一天以手势偏移，14 天不变，预览 630，松手结算，日历仍保留 600 的区间', (t) async {
    await bootStudio(t);
    await sendSample(t);
    final o = ownerOf(t);
    expect(o.window.span, input);
    expect(o.window.chosenPeriod, isNull);
    expect(
      t
          .widget<Amount>(
            find.descendant(of: id('g-value-0'), matching: find.byType(Amount)),
          )
          .fen,
      60000,
    );
    final step = control(t).step as double;
    final g = await dragWindow(t, 'g-move-handle', step * 1.04);
    expect(control(t).draft, const DaySpan(-20, -7));
    expect(o.window.span, input, reason: 'chart waits for release');
    expect(
      t
          .widget<Amount>(
            find.descendant(of: id('g-value-0'), matching: find.byType(Amount)),
          )
          .fen,
      63000,
    );
    await g.up();
    await t.pumpAndSettle();
    expect(o.window.span, const DaySpan(-20, -7));
    expect(o.stats.forBook(o.book).sum(o.window.span, 0), 63000);
    expect(o.window.span.previous, const DaySpan(-34, -21));
    await hit(t, 'g-report-back');
    expect(o.tab, 1);
    expect(o.calendar.span, input);
    expect(t.takeException(), isNull);
  });
  testWidgets('endpoint identities, cancellation and double tap restoration', (
    t,
  ) async {
    await bootStudio(t);
    await sendSample(t);
    final o = ownerOf(t);
    final step = control(t).step as double;
    var g = await dragWindow(t, 'g-left-handle', step * 5);
    expect(control(t).draft, const DaySpan(-16, -8));
    await g.cancel();
    await t.pumpAndSettle();
    expect(o.window.span, input);
    g = await dragWindow(t, 'g-left-handle', step * 17);
    await g.up();
    await t.pumpAndSettle();
    expect(o.window.span, const DaySpan(-8, -8));
    expect(
      t.getCenter(id('g-right-handle')).dx -
          t.getCenter(id('g-left-handle')).dx,
      greaterThanOrEqualTo(72),
    );
    g = await dragWindow(t, 'g-right-handle', (control(t).step as double) * 4);
    await g.up();
    await t.pumpAndSettle();
    expect(o.window.span, const DaySpan(-8, -4));
    await t.tapAt(t.getCenter(id('g-move-handle')));
    await t.pump(const Duration(milliseconds: 85));
    await t.tapAt(t.getCenter(id('g-move-handle')));
    await t.pumpAndSettle();
    expect(o.window.span, input);
    await hit(t, 'g-step-1');
    expect(o.window.span, const DaySpan(-20, -7));
    await hit(t, 'g-report-reset');
    expect(o.window.span, input);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'touching the edge pans, preserves length, and background cancellation restores the original',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final o = ownerOf(t);
      final g = await dragWindow(t, 'g-move-handle', 175);
      final before = control(t).draft as DaySpan;
      await t.pump(const Duration(milliseconds: 730));
      final after = control(t).draft as DaySpan;
      expect(after.start, greaterThan(before.start));
      expect(after.length, input.length);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await g.up();
      await t.pumpAndSettle();
      expect(o.window.span, input);
      expect(control(t).draft, isNull);
      final moved = await dragWindow(t, 'g-right-handle', -44);
      final more = await t.startGesture(t.getCenter(id('g-move-handle')));
      await more.up();
      await moved.up();
      await t.pumpAndSettle();
      expect(o.window.span, input);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'recent includes today; payroll, week start, quarter, year and custom ranges are independent',
    (t) async {
      await bootStudio(t);
      final o = ownerOf(t);
      final b = o.book as LedgerBook;
      o.mutate(() {
        b.statementDay = 18;
        b.weekStart = 7;
      });
      await go(t, 3);
      await segment(t, 'g-presets', '本周');
      expect(o.window.span, const DaySpan(-2, 4));
      await segment(t, 'g-presets', '本月');
      expect(o.window.span, const DaySpan(-11, 19));
      await segment(t, 'g-presets', '本季');
      expect(o.window.span, Period.quarter.at(0));
      await segment(t, 'g-presets', '今年');
      expect(o.window.span, Period.year.at(0));
      await hit(t, 'g-recent');
      await hit(t, 'recent-thirty');
      expect(o.window.span, const DaySpan(-29, 0));
      expect(o.window.chosenPeriod, Period.thirty);
      await hit(t, 'g-step--1');
      expect(o.window.span, const DaySpan(-30, -1));
      expect(o.window.chosenPeriod, isNull);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'one editor holds two months and a linked window, close discards both',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final o = ownerOf(t);
      await hit(t, 'g-period-open');
      expect(id('picker-grid-0'), findsOneWidget);
      expect(id('picker-grid-1'), findsOneWidget);
      await t.tapAt(pairCell(t, 1, 3));
      await t.pumpAndSettle();
      expect(control(t, expanded: true).span, const DaySpan(5, 5));
      await t.tapAt(pairCell(t, 0, 27));
      await t.pumpAndSettle();
      expect(control(t, expanded: true).span, const DaySpan(-2, 5));
      await hit(t, 'picker-start');
      await t.tap(
        find.descendant(of: id('g-window-expanded'), matching: id('g-step-1')),
      );
      await t.pumpAndSettle();
      expect(control(t, expanded: true).span, const DaySpan(-1, 5));
      expect(o.window.span, input);
      await hit(t, 'picker-cancel');
      expect(o.window.span, input);
      await hit(t, 'g-custom');
      await hit(t, 'picker-ninety');
      expect(control(t, expanded: true).span, const DaySpan(-89, 0));
      await back(t);
      expect(o.window.span, input);
      await hit(t, 'g-period-open');
      await hit(t, 'picker-seven');
      await hit(t, 'picker-done');
      expect(o.window.span, const DaySpan(-6, 0));
      expect(o.window.chosenPeriod, Period.seven);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'long press drags across December and January without touching personal data',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final o = ownerOf(t);
      await hit(t, 'g-custom');
      final g = await t.startGesture(pairCell(t, 0, 29));
      await t.pump(const Duration(milliseconds: 570));
      await g.moveTo(pairCell(t, 1, 6));
      await t.pump();
      expect(control(t, expanded: true).span, const DaySpan(0, 8));
      await g.up();
      await t.pumpAndSettle();
      expect(control(t, expanded: true).span, const DaySpan(0, 8));
      await hit(t, 'picker-done');
      expect(o.window.span, const DaySpan(0, 8));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'manual exact range rejects nonexistent or reversed dates before accepting leap day',
    (t) async {
      await bootStudio(t);
      await go(t, 3);
      final o = ownerOf(t);
      await hit(t, 'g-custom');
      await hit(t, 'picker-exact');
      await t.enterText(id('exact-first'), '2025-02-29');
      await t.tap(find.text('应用'));
      await t.pumpAndSettle();
      expect(find.textContaining('输入有效日期'), findsOneWidget);
      await t.enterText(id('exact-first'), '2024-02-29');
      await t.enterText(id('exact-last'), '2024-02-27');
      await t.tap(find.text('应用'));
      await t.pumpAndSettle();
      expect(find.text('结束日早于开始日'), findsOneWidget);
      await t.enterText(id('exact-last'), '20240303');
      await t.tap(find.text('应用'));
      await t.pumpAndSettle();
      await hit(t, 'picker-done');
      expect(o.window.span.length, 4);
      expect(o.window.start, dayOffset(DateTime(2024, 2, 29)));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'narrow, larger type, dark editor can swipe months, reset and finish',
    (t) async {
      await bootStudio(t, size: const Size(320, 615), scale: 2, night: true);
      await go(t, 3);
      await hit(t, 'g-custom');
      await t.dragFrom(pairCell(t, 0, 4), const Offset(-170, 2));
      await t.pumpAndSettle();
      expect(find.text('2027 年 1 月'), findsOneWidget);
      await hit(t, 'picker-thirty');
      await hit(t, 'picker-reset');
      await hit(t, 'picker-done');
      expect(t.takeException(), isNull);
    },
  );
}

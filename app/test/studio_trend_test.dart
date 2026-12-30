import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/studio_series.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'studio_harness.dart';
import 'studio_sample.dart';
import 'studio_window_test.dart' show segment;

dynamic plotter(WidgetTester t) => t
    .widget<CustomPaint>(
      find
          .descendant(of: id('g-plot'), matching: find.byType(CustomPaint))
          .first,
    )
    .painter;

void main() {
  test('day and heat grids cover every date exactly once in bounded bins', () {
    setBookDay(sampleDay);
    final b = sampleRangeBook();
    final index = SpendingIndex(b.all);
    for (final span in [
      const DaySpan(-8, -8),
      const DaySpan(-33, 4),
      const DaySpan(-135, 12),
      const DaySpan(-910, -3),
      DaySpan(firstDay, lastDay),
    ]) {
      final s = StudioSeries(b, index, span, 0);
      for (final count in [32, 98]) {
        final bars = s.bins(columns: count);
        expect(bars.length, lessThanOrEqualTo(count));
        expect(bars.first.span.start, span.start);
        expect(bars.last.span.end, span.end);
        for (int i = 1; i < bars.length; i++) {
          expect(bars[i].span.start, bars[i - 1].span.end + 1);
        }
        expect(bars.fold<int>(0, (v, item) => v + item.paid), s.total);
      }
    }
  });
  testWidgets(
    'one day is inspectable on bars, area, stacks, and heat; every view links to the same receipt',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      for (int graph = 0; graph < 4; graph++) {
        if (graph > 0) await hit(t, 'g-graph-$graph');
        final p = plotter(t);
        expect(p.graph, graph);
        final dynamic grid = p.grid;
        final position = graph == 3
            ? (grid.cell(3) as Rect).center
            : Offset(grid.x(3) as double, 51);
        await t.tapAt(t.getTopLeft(id('g-plot')) + position);
        await t.pumpAndSettle();
        expect(plotter(t).index, 3);
        expect(
          find.descendant(
            of: id('g-plot-open'),
            matching: find.textContaining('12月11日'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: id('g-plot-open'), matching: find.text('¥35.00')),
          findsOneWidget,
        );
        await hit(t, 'g-plot-open');
        expect(find.text('12月11日 · 支出'), findsOneWidget);
        expect(find.text('1 笔'), findsOneWidget);
        await back(t);
        expect(plotter(t).index, 3);
      }
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'negative totals use signed data; stacks are not offered for net; chart drill excludes transfers',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final o = ownerOf(t);
      await hit(t, 'g-graph-2');
      await hit(t, 'g-value-2');
      expect(id('g-graph-2'), findsNothing);
      expect(plotter(t).graph, 0);
      expect(plotter(t).series.total, -60000);
      await hit(t, 'g-value-0');
      expect(plotter(t).graph, 2);
      await t.ensureVisible(id('g-trend-link-0'));
      await t.pumpAndSettle();
      await hit(t, 'g-trend-link-0');
      expect(o.window.section, 1);
      expect(o.window.dimension, 0);
      expect(o.window.selected, 'c:food');
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'a partial report retains complete physical monthly and weekly budget boundaries',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final o = ownerOf(t);
      o.mutate(() {
        o.book.budget = 50000;
        o.book.weekBudget = 20000;
        o.book.statementDay = 18;
      });
      await t.pumpAndSettle();
      await segment(t, 'g-sections', '预算');
      final card = id('g-month-budget');
      expect(
        find.descendant(of: card, matching: find.text('12月1日 – 31日')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('¥675.00')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('超出')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('¥175.00')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('135%')),
        findsOneWidget,
      );
      await t.ensureVisible(id('g-week-budget'));
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: id('g-week-budget'),
          matching: find.text('12月21日 – 27日'),
        ),
        findsOneWidget,
      );
      await hit(t, 'g-week-budget-edit');
      await back(t);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'narrow double type and wide layouts can reach every report tab and the calendar',
    (t) async {
      await bootStudio(t, size: const Size(320, 615), scale: 2, night: true);
      await go(t, 3);
      for (final name in ['构成', '排名', '预算', '趋势']) {
        await segment(t, 'g-sections', name);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: name);
      }
      await go(t, 3);
      t.view.physicalSize = const Size(720, 360);
      await t.pumpAndSettle();
      await hit(t, 'g-custom');
      await back(t);
      expect(t.takeException(), isNull);
    },
  );
}

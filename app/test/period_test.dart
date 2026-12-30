import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;

Future<void> tap(WidgetTester t, String key) async {
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

void main() {
  test('inclusive dates, leap years, quarter, year and clipped handles', () {
    expect(parseDate('2028-02-29'), dayOffset(DateTime(2028, 2, 29)));
    expect(parseDate('2027-02-29'), isNull);
    expect(parseDate('2026/12/29'), 0);
    expect(parseDate('20261231'), 2);
    expect(Period.week.at(0), const DaySpan(-1, 5));
    expect(Period.week.at(0, weekStart: 7), const DaySpan(-2, 4));
    expect(Period.month.at(0), const DaySpan(-28, 2));
    expect(Period.quarter.at(0).length, 92);
    expect(Period.year.at(0, shift: 2).length, 366);
    expect(Period.seven.at(0), const DaySpan(-6, 0));
    const span = DaySpan(-10, 1);
    expect(span.adjust(-1, 22, -100, 100), const DaySpan(1, 1));
    expect(span.adjust(1, -23, -100, 100), const DaySpan(-10, -10));
    expect(span.adjust(0, 160, -100, 100), const DaySpan(89, 100));
    expect(span.adjust(0, -109, -100, 100), const DaySpan(-100, -89));
    expect(span.previous.end, span.start - 1);
    expect(const DaySpan(-10, 10).label, contains('2027'));
  });
  test(
    'T02 and T03 – same underlying cents across window and distribution',
    () {
      final amounts = [
        45,
        20,
        95,
        35,
        60,
        30,
        40,
        85,
        20,
        50,
        20,
        25,
        30,
        45,
        75,
      ];
      final all = [
        for (int i = 0; i < amounts.length; i++)
          Entry(
            i - 21,
            '12:00',
            '样例',
            amounts[i] * 100,
            [0, 3, 6, 9, 11, 13].contains(i) ? Kind.food : Kind.market,
          ),
      ].reversed.toList();
      final index = SpendingIndex(all);
      final span = DaySpan.between(-8, -21);
      expect(span.length, 14);
      expect(index.sum(span, 0), 60000);
      expect(index.sum(span.adjust(0, 1, firstDay, lastDay), 0), 63000);
      final dining = index
          .rows(span)
          .where((e) => e.kind == Kind.food)
          .toList();
      expect(dining.length, 6);
      expect(dining.sum(Flow.expense), 24000);
    },
  );
  test(
    'random ranges on ten thousand mixed entries agree with direct sums',
    () {
      final rng = math.Random(309);
      // Exercise the index independently of storage caps, including more
      // pending records than the personal ledger allows as active plans.
      final source = <Entry>[];
      for (int i = 0; i < 10000; i++) {
        source.add(
          Entry(
            rng.nextInt(850) - 500,
            '12:00',
            'x',
            1 + rng.nextInt(100000),
            Kind.food,
            flow: [Flow.expense, Flow.income, Flow.planned][i % 3],
          ),
        );
      }
      source.sort((x, y) => y.day.compareTo(x.day));
      final a = SpendingIndex(source);
      for (int i = 0; i < 120; i++) {
        final d = DaySpan.between(
          rng.nextInt(1200) - 600,
          rng.nextInt(1200) - 600,
        );
        final rows = source
            .where((e) => d.contains(e.day) && !e.planned)
            .toList();
        expect(a.rows(d), rows);
        expect(a.sum(d, 0), rows.sum(Flow.expense));
        expect(a.sum(d, 1), rows.sum(Flow.income));
        expect(a.sum(d, 2), rows.sum(Flow.income) - rows.sum(Flow.expense));
      }
    },
  );
  test(
    'full plan store rejects an extra schedule without losing transactions',
    () {
      final book = LedgerBook.blank();
      for (int i = 0; i < 2000; i++) {
        book.add(
          Entry(
            i,
            '11:30',
            '计划 $i',
            100,
            Kind.food,
            account: '',
            flow: Flow.planned,
          ),
        );
      }
      expect(
        () => book.add(
          Entry(
            0,
            '12:00',
            '计划上限',
            100,
            Kind.food,
            account: '',
            flow: Flow.planned,
          ),
        ),
        throwsFormatException,
      );
      book.add(Entry(0, '12:00', '午餐', 850, Kind.food, account: ''));
      expect(book.plans.length, 2000);
      expect(book.records.values.single.fen, 850);
    },
  );
  testWidgets(
    'report calendar and drag track share selection; cancellation rolls back',
    (t) async {
      await boot(t);
      await tap(t, 'tab-3');
      await tap(t, 'period-open');
      await tap(t, 'range--8');
      await tap(t, 'range--21');
      expect(find.text('14 天'), findsOneWidget);
      expect(find.text('12月8日 – 21日'), findsOneWidget);
      expect(find.textContaining('1,303.20', findRichText: true), findsWidgets);
      final track = find.byKey(const Key('window-track'));
      final g = await t.startGesture(t.getCenter(track));
      await g.moveBy(const Offset(36, 0));
      await t.pump();
      expect(find.text('14 天'), findsOneWidget);
      expect(find.text('12月8日 – 21日'), findsNothing);
      await g.cancel();
      await t.pumpAndSettle();
      expect(find.text('12月8日 – 21日'), findsOneWidget);
      await t.drag(find.byKey(const Key('start-handle')), const Offset(250, 0));
      await t.pumpAndSettle();
      expect(find.text('1 天'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('收起'), findsNothing);
      expect(find.text('1 天'), findsOneWidget);
      await t.tap(find.byIcon(Icons.replay_rounded));
      await t.pumpAndSettle();
      expect(find.text('31 天'), findsOneWidget);
    },
  );
  testWidgets(
    'custom date entry handles invalid dates, crosses years and keeps both endpoints',
    (t) async {
      await boot(t);
      await tap(t, 'tab-3');
      await tap(t, 'period-open');
      await t.tap(find.byIcon(Icons.edit_calendar_outlined));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('exact-first')), '20260229');
      await t.tap(find.text('应用'));
      await t.pumpAndSettle();
      expect(find.textContaining('有效日期'), findsOneWidget);
      await t.enterText(find.byKey(const Key('exact-first')), '20261227');
      await t.enterText(find.byKey(const Key('exact-last')), '20270103');
      await t.tap(find.text('应用'));
      await t.pumpAndSettle();
      expect(find.text('8 天'), findsOneWidget);
      expect(find.text('2026.12.27 – 2027.01.03'), findsOneWidget);
      await tap(t, 'to-day');
      expect(find.text('2027 年 1 月'), findsOneWidget);
      await tap(t, 'range-4');
      expect(find.text('7 天'), findsOneWidget);
    },
  );
  testWidgets(
    'dragging the dock passes over compose, selection after release, taps still work',
    (t) async {
      await boot(t);
      final a = t.getCenter(find.byKey(const Key('tab-0')));
      final b = t.getCenter(find.byKey(const Key('tab-4')));
      await t.timedDragFrom(a, b - a, const Duration(milliseconds: 650));
      await t.pumpAndSettle();
      expect(find.text('净资产'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await t.timedDragFrom(
        b,
        (a - b) * .75,
        const Duration(milliseconds: 480),
      );
      await t.pumpAndSettle();
      expect(find.text('日历'), findsWidgets);
      await tap(t, 'tab-2');
      expect(find.byType(BottomSheet), findsOneWidget);
    },
  );
  testWidgets('long press reverse range, cancel recovers focus', (t) async {
    await boot(t);
    await tap(t, 'tab-1');
    final g = await t.startGesture(
      t.getCenter(find.byKey(const Key('date--8'))),
    );
    await t.pump(const Duration(milliseconds: 590));
    await g.moveTo(t.getCenter(find.byKey(const Key('date--21'))));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(find.textContaining('14 天'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(find.textContaining('12月29日'), findsWidgets);
  });
  testWidgets('small screen, high font scale, privacy and report morph', (
    t,
  ) async {
    await boot(t, size: const Size(320, 680), scale: 1.8, night: true);
    await tap(t, 'tab-3');
    await t.tap(find.text('饼图'));
    await t.pumpAndSettle();
    await tap(t, 'period-open');
    await t.tap(find.byIcon(Icons.visibility_outlined));
    await t.pumpAndSettle();
    expect(find.textContaining('5,383', findRichText: true), findsNothing);
    await tap(t, 'period-open');
    await tap(t, 'measure-2');
    expect(find.byKey(const Key('distribution')), findsNothing);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/studio_series.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'studio_harness.dart';
import 'studio_sample.dart';
import 'studio_window_test.dart' show segment;

Future<void> touchFood(WidgetTester t) async {
  final r = t.getRect(id('g-wheel'));
  await t.tapAt(r.center + Offset(r.width * .37, -r.height * .085));
  await t.pumpAndSettle();
}

void main() {
  test(
    'T03 category, merchant, account and stacked graph agree on the 14 days',
    () {
      setBookDay(sampleDay);
      final b = sampleRangeBook();
      final s = StudioSeries(
        b,
        SpendingIndex(b.all),
        const DaySpan(-21, -8),
        0,
      );
      expect(s.total, 60000);
      expect(s.rows.length, 14);
      final category = s.groups(0);
      expect(category.first.name, '餐饮');
      expect(category.first.rows.length, 6);
      expect(category.first.value, 24000);
      expect(category.map((g) => g.value), [24000, 18000, 12000, 6000]);
      for (final i in [0, 1, 2]) {
        final all = s.groups(i);
        expect(all.fold(0, (int n, StudioGroup g) => n + g.value), s.total);
        expect(all.expand((g) => g.rows).toSet(), s.rows.toSet());
      }
      expect(s.stacks.length, 14);
      for (var i = 0; i < 14; i++) {
        expect(s.stacks[i].fold<int>(0, (n, v) => n + v), s.bins()[i].paid);
      }
      expect(s.comparison(0).previous, const DaySpan(-35, -22));
      expect(s.comparison(0).value, 0);
      expect(s.comparison(0).difference, s.total);
      expect(s.groups(2).single.name, '微信钱包');
    },
  );
  test('comparing periods clamps leap days and cannot compare an overlapping period', () {
    setBookDay(sampleDay);
    final leap = dayOffset(DateTime(2024, 2, 29));
    final other = previousStudioSpan(DaySpan(leap, leap), 2)!;
    expect(dateAt(other.start), DateTime(2023, 2, 28));
    expect(previousStudioSpan(DaySpan(firstDay, firstDay), 0), isNull);
    expect(previousStudioSpan(Period.year.at(0), 1), isNull);
    final m = previousStudioSpan(
      Period.month.at(dayOffset(DateTime(2024, 3, 20))),
      1,
    );
    expect(m?.length, 29);
  });
  test('same merchant title in different trades stays distinguishable and promoted groups stay unique', () {
    setBookDay(sampleDay);
    final b = sampleRangeBook();
    b.add(const Entry(-9, '08:15', '地铁', 121, Kind.food));
    b.add(const Entry(-10, '07:15', '水费', 2999, Kind.home));
    b.add(const Entry(-9, '03:15', '小卖部', 117, Kind.food));
    final s = StudioSeries(b, SpendingIndex(b.all), const DaySpan(-21, -8), 0);
    final merchants = s.groups(1);
    expect(merchants.where((g) => g.name.startsWith('地铁')).length, 2);
    final clipped = visibleStudioGroups(b, merchants, merchants.last.id);
    expect(clipped.length, 5);
    expect(clipped.where((g) => g.id == merchants.last.id), hasLength(1));
    expect(clipped.last.aggregate, true);
    expect(clipped.fold<int>(0, (n, g) => n + g.value), s.total);
    expect(clipped.expand((g) => g.rows).length, s.rows.length);
    expect(clipped.expand((g) => g.rows).toSet(), s.rows.toSet());
  });
  testWidgets('T03 餐饮弧、240.00 和 40%，打开六笔，点进账单并逐级返回', (t) async {
    await bootStudio(t);
    await sendSample(t);
    final o = ownerOf(t);
    await segment(t, 'g-sections', '构成');
    await touchFood(t);
    expect(o.window.selected, 'c:food');
    expect(o.window.selectionLabel, '餐饮');
    for (final label in ['餐饮', '¥240.00', '40%']) {
      expect(
        find.descendant(of: id('g-wheel'), matching: find.text(label)),
        findsOneWidget,
      );
    }
    final painter =
        t
                .widget<CustomPaint>(
                  find
                      .descendant(
                        of: id('g-wheel'),
                        matching: find.byType(CustomPaint),
                      )
                      .first,
                )
                .painter
            as dynamic;
    expect(painter.total, 60000);
    expect((painter.groups as List).length, 4);
    await hit(t, 'g-group-0');
    expect(find.text('餐饮 · 12月8日 – 21日'), findsOneWidget);
    expect(find.text('6 笔'), findsWidgets);
    expect(find.text('¥240.00'), findsWidgets);
    await hit(t, 'tear--8-12:20-晚餐');
    await back(t);
    expect(find.text('餐饮 · 12月8日 – 21日'), findsOneWidget);
    await back(t);
    expect(o.window.selected, 'c:food');
    await touchFood(t);
    expect(o.window.selected, isNull);
    await hit(t, 'g-pie');
    expect(o.window.pie, true);
    await touchFood(t);
    expect(o.window.selected, 'c:food');
    await hit(t, 'g-step-1');
    expect(o.window.selected, 'c:food');
    expect(find.textContaining('195.00'), findsWidgets);
    await segment(t, 'g-by', '商户');
    expect(o.window.dimension, 1);
    expect(o.window.selected, isNull);
    await segment(t, 'g-by', '账户');
    await hit(t, 'g-group-0');
    expect(find.text('微信钱包 · 12月9日 – 22日'), findsOneWidget);
    expect(find.text('14 笔'), findsWidgets);
    expect(find.text('¥630.00'), findsWidgets);
    await back(t);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'rank and other link to rows. Hiding money removes arcs, amounts, and percentages.',
    (t) async {
      await bootStudio(t);
      await go(t, 3);
      final o = ownerOf(t);
      await segment(t, 'g-sections', '构成');
      await t.ensureVisible(id('g-sections'));
      await t.pumpAndSettle();
      await hit(t, 'g-group-4');
      expect(find.text('其他分类'), findsOneWidget);
      await hit(t, 'g-other-0');
      expect(id('classic-sheet-close'), findsWidgets);
      await back(t);
      await back(t);
      expect(o.window.selected, isNotNull);
      await segment(t, 'g-sections', '排名');
      await hit(t, 'g-rank-0');
      expect(id('classic-sheet-close'), findsOneWidget);
      await back(t);
      await segment(t, 'g-sections', '构成');
      o.change(() {
        o.hidden = true;
      });
      await t.pumpAndSettle();
      expect(id('g-wheel'), findsNothing);
      expect(id('g-group-0'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
      expect(find.text('显示金额'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'no records, negative net, and exact previous period give explicit states',
    (t) async {
      await bootStudio(t);
      await sendSample(t);
      final o = ownerOf(t);
      await hit(t, 'g-compare');
      expect(find.textContaining('11月24日'), findsOneWidget);
      expect(find.text('+¥600.00'), findsWidgets);
      await segment(t, 'g-compare-modes', '上月同期');
      expect(o.window.comparison, 1);
      await back(t);
      await segment(t, 'g-sections', '构成');
      await hit(t, 'g-value-1');
      expect(find.text('这段时间没有收入'), findsOneWidget);
      await hit(t, 'g-value-2');
      expect(o.window.net, true);
      expect(id('g-wheel'), findsNothing);
      await t.tap(find.text('查看收支趋势'));
      await t.pumpAndSettle();
      expect(o.window.section, 0);
      expect(t.takeException(), isNull);
    },
  );
}

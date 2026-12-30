import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'book_test.dart' show basic, item;
import 'overview_test.dart' show boot;
import 'posting_test.dart' show tap, press;

void main() {
  setUp(() => setBookDay(sampleDay));
  test('category, calendar, statement and weekly boundaries share the actual ledger', () {
    final b = basic()
      ..weekStart = 7
      ..statementDay = 15
      ..weekBudget = 10000
      ..budget = 16000;
    b.categories.add(Category('work', '工作餐', Kind.food, parent: 'food'));
    b.caps['food'] = 2000;
    b.add(item(2200).copy(categoryId: 'work'));
    b.add(item(300, day: -2));
    b.add(item(5500, day: -3));
    b.add(item(9100, day: -15));
    b.add(item(7000, day: 1, flow: Flow.planned));
    b.transfer('a', 'b', 3000);
    final month = b.budgetStatus(), week = b.budgetStatus(weekly: true);
    expect(month.span, DaySpan(-28, 2));
    expect(b.statement(0), DaySpan(-14, 16));
    expect(week.span, DaySpan(-2, 4));
    expect(b.monthRemaining, -1100);
    expect(b.dailyRoom, 0);
    expect(week.spent, 2500);
    expect(week.perDay, 1500);
    expect(b.budgetStatus(categoryId: 'food').left, -15100);
    expect(b.unallocated, 14000);
    expect(b.allocations(month.span)['food'], 17100);
    final series = b.trend(b.statement(0), SpendingIndex(b.all));
    expect(series.length, 6);
    expect(
      (series.last.paid, series.last.due, series.last.received),
      (8000, 7000, 0),
    );
    expect(series[4].paid, 9100);
    expect(b.month(today).sum(Flow.expense), 17100);
  });
  test('currency totals reflect posting rates and transfer exclusions', () {
    final b = basic();
    b.accounts.add(Account('us', '旅行', 5000, unit: 'USD'));
    b.add(
      const Entry(
        0,
        '09:00',
        '茶',
        1450,
        Kind.coffee,
        unit: 'USD',
        nativeAmount: 200,
        account: 'us',
      ),
    );
    b.rates['USD'] = const Quote(7000000, '2026-12-29', 'test');
    b.add(item(200));
    b.add(item(450, flow: Flow.income));
    b.transfer('a', 'us', 700);
    final index = SpendingIndex(b.all);
    final parts = b.byUnit(index.rows(Period.month.at(0)), net: true);
    final us = parts.firstWhere((p) => p.code == 'USD');
    expect((us.converted, us.original), (-1450, -200));
    expect(parts.fold<int>(0, (n, g) => n + g.converted), -1200);
    expect(index.rows(Period.month.at(0), flow: Flow.transfer).length, 1);
    expect(b.trend(Period.year.at(0), index).length, 12);
  });
  testWidgets(
    'weekly budget, month caps and origin are actionable from the report',
    (t) async {
      await boot(t);
      await tap(t, 3);
      final budget = find.byKey(const Key('report-budget'));
      await t.scrollUntilVisible(
        budget,
        410,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      await tap(t, const Key('report-budget'));
      await tap(t, const Key('cap-food'));
      await press(t, '500');
      await tap(t, '保存');
      expect(find.text('超出 ¥322.40'), findsOneWidget);
      await tap(t, '每周');
      await tap(t, const Key('budget-cap'));
      await press(t, '300');
      await tap(t, '保存');
      expect(find.text('¥300.00'), findsOneWidget);
      await tap(t, const Key('period-origin'));
      await tap(t, '周日');
      expect(find.text('周日'), findsOneWidget);
    },
  );
}

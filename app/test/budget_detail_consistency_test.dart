import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';

import 'overview_test.dart' show boot;
import 'studio_harness.dart' show hit, id, ownerOf;

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));

  Finder under(String name, String label) =>
      find.descendant(of: id(name), matching: find.textContaining(label));

  testWidgets('a thirty-fen overrun agrees on tag, overview and breakdown', (
    t,
  ) async {
    await boot(t, classic: true);
    final owner = ownerOf(t);
    final b = LedgerBook.blank(demo: true)
      ..budget = 1000
      ..add(const Entry(0, '12:01', '午餐', 1030, Kind.food, account: ''));
    owner.change(() => owner.book = b);
    await t.pumpAndSettle();
    expect(under('budget-angle', '本月超了'), findsOneWidget);
    expect(under('budget-angle', '¥0.30'), findsOneWidget);
    await hit(t, 'budget-angle');
    owner.change(() => owner.hidden = true);
    await t.pumpAndSettle();
    expect(under('budget-angle', '超了'), findsNothing);
    expect(under('budget-angle', '¥'), findsNothing);
    owner.change(() => owner.hidden = false);
    await t.pumpAndSettle();
    await hit(t, 'drawer-grip');
    expect(under('summary-budget', '¥0.30'), findsOneWidget);
    await hit(t, 'summary-budget');
    expect(under('budget-detail', '¥0.30'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('missing quotes do not reveal or imply an overrun', (t) async {
    await boot(t, classic: true);
    final owner = ownerOf(t);
    final b = LedgerBook.blank(demo: true)
      ..budget = 1000
      ..add(const Entry(0, '12:01', '午餐', 1030, Kind.food, account: ''))
      ..add(
        const Entry(
          0,
          '12:05',
          '海外消费',
          0,
          Kind.market,
          unit: 'USD',
          account: '',
          nativeAmount: 1200,
          quoted: false,
        ),
        captureQuote: false,
      );
    owner.change(() => owner.book = b);
    await t.pumpAndSettle();
    expect(under('budget-angle', '待折合'), findsOneWidget);
    expect(under('budget-angle', '超了'), findsNothing);
    owner.change(() => owner.hidden = true);
    await t.pumpAndSettle();
    expect(under('budget-angle', '待折合'), findsNothing);
    expect(under('budget-angle', '超了'), findsNothing);
    owner.change(() => owner.hidden = false);
    await t.pumpAndSettle();
    await hit(t, 'drawer-grip');
    expect(under('summary-budget', '待折合'), findsOneWidget);
    await hit(t, 'summary-budget');
    expect(under('budget-detail', '待折合'), findsWidgets);
    expect(under('budget-detail', '超出'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('sub-cent limits open the editor and survive unchanged', (
    t,
  ) async {
    await boot(t, classic: true);
    final owner = ownerOf(t);
    final b = LedgerBook.blank(demo: true)
      ..budget = 1
      ..weekBudget = 2;
    b.rates['USD'] = const Quote(7250000, '', '手动');
    b.base = 'USD';
    b.add(const Entry(0, '12:01', '午餐', 7250, Kind.food, account: ''));
    owner.change(() => owner.book = b);
    await t.pumpAndSettle();
    expect(b.inBase(b.budget), 0);
    expect(under('budget-angle', '超了'), findsNothing);
    await hit(t, 'budget-angle');
    expect(id('money-close'), findsOneWidget);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(b.budget, 1);
    await hit(t, 'drawer-grip');
    expect(under('summary-budget', '设置预算'), findsOneWidget);
    await hit(t, 'summary-budget');
    expect(id('budget-detail'), findsNothing);
    expect(id('money-close'), findsOneWidget);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(b.budget, 1);
    expect(t.takeException(), isNull);
  });
}

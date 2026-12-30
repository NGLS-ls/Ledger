import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'book_test.dart' show basic, item;
import 'overview_test.dart' show boot;
import 'posting_test.dart' show tap, press;

void main() {
  setUp(() => setBookDay(sampleDay));
  test('a transfer fee round-trips with edit, cancel and restore', () {
    final b = basic();
    final v = b.postEntry(
      const Entry(
        0,
        '14:00',
        '转账',
        2500,
        Kind.train,
        account: 'a',
        flow: Flow.transfer,
        to: 'b',
      ),
      fee: 58,
    );
    expect(
      (b.position().net, b.monthRemaining, b.balance('a')),
      (24942, 11942, 17442),
    );
    final v2 = b.postEntry(v.copy(fen: 3000), previous: v, fee: 16);
    expect(
      (b.position().net, b.monthRemaining, b.balance('a')),
      (24984, 11984, 16984),
    );
    final cancelled = b.withdraw(v2);
    expect(b.position().net, 25000);
    expect(b.reinstate(cancelled), true);
    expect(b.position().net, 24984);
  });
  test('undo holds an automatic posting for manual action through restart', () {
    final b = basic();
    final p = b.add(
      const Entry(
        -1,
        '09:00',
        '水费',
        4200,
        Kind.home,
        account: 'a',
        flow: Flow.planned,
        auto: true,
      ),
    );
    expect(b.postDue(start: -1, clock: today), 1);
    b.withdraw(b.records.values.single);
    final after = Library.preview(Library.export(b));
    expect(after.postDue(start: -1, clock: today), 0);
    expect(after.confirm(after.nextDue(after.plans[p.id]!)!), isNotNull);
    expect(after.balance('a'), 15800);
  });
  test('loan instalments end on the exact principal, auto-post once and reverse with fees', () {
    final b = basic(50000, 0), source = b.card('a')!;
    final c = b.openObligation(
      name: '手机',
      type: AccountType.installment,
      raw: 10000,
      unit: 'CNY',
      day: -30,
    );
    final start = dayOffset(DateTime(2027, 1, 31));
    final p = b.arrange(c, source, start: start, periods: 3, auto: true);
    final due = b.upcoming(0, 180);
    expect(due.map((e) => e.raw), [3333, 3333, 3334]);
    expect(due.map((e) => stamp(dateAt(e.day))), [
      '2027-01-31',
      '2027-02-28',
      '2027-03-31',
    ]);
    expect(b.forecast(source, 180).finalBalance, 40000);
    final first = b.settle(c, source, 3333, due: due.first, fee: 150);
    expect((b.position().net, b.month(today).sum(Flow.expense)), (39850, 150));
    expect(b.outstanding(c), 6667);
    expect(b.confirm(due.first), isNull);
    expect(() => b.settle(c, source, 9999), throwsFormatException);
    b.reversePayment(first.first);
    expect((b.position().net, b.month(today).length), (40000, 0));
    expect(b.nextDue(p)?.day, start);
    expect(b.postDue(start: 0, clock: DateTime(2027, 4, 1)), 2);
    expect(b.outstanding(c), 3333);
    expect(b.nextDue(p)?.day, start);
    expect(b.confirm(due.first), isNotNull);
    expect(b.postDue(start: 0, clock: DateTime(2027, 4, 1)), 0);
    expect(b.outstanding(c), 0);
    expect(b.balance('a'), 40000);
    final after = Library.preview(Library.export(b));
    expect(after.position().net, 40000);
    expect(after.nextDue(after.plans[p.id]!), isNull);
    expect(after.card(c.id)?.principal, 10000);
  });
  test('borrowing, early settlement, ordinary lending and collection are balance neutral', () {
    final b = basic(50000, 0), source = b.card('a')!;
    final c = b.openObligation(
      name: '借入',
      type: AccountType.debt,
      raw: 9000,
      unit: 'CNY',
      peer: source,
    );
    expect((b.balance('a'), b.position().net), (59000, 50000));
    b.arrange(c, source, start: 1, periods: 3);
    final now = b.upcoming(0, 180).first;
    b.settle(c, source, 8000, due: now);
    expect(b.upcoming(0, 180).map((v) => v.raw), [1000]);
    b.confirm(b.upcoming(0, 180).first);
    expect((b.outstanding(c), b.position().net), (0, 50000));
    final loan = b.openObligation(
      name: '出借',
      type: AccountType.loan,
      raw: 4500,
      unit: 'CNY',
      peer: source,
    );
    expect(
      (b.outstanding(loan), b.balance('a'), b.position().net),
      (4500, 45500, 50000),
    );
    b.settle(loan, source, 4500);
    expect((b.balance('a'), b.month(today).length), (50000, 0));
  });
  test('advance reclassification preserves account and can be undone after reversing collection', () {
    final b = basic(20000, 0), source = b.card('a')!;
    final before = b.add(item(1200));
    final c = b.openObligation(
      name: '同事',
      type: AccountType.advance,
      raw: 1200,
      unit: 'CNY',
      peer: source,
      advance: before,
    );
    expect(
      (b.balance('a'), b.position().net, b.month(today).length),
      (18800, 20000, 0),
    );
    final undo = b.records[before.id]!;
    final payment = b.settle(c, source, 500).first;
    expect(() => b.restoreExpense(undo, c), throwsFormatException);
    b.reversePayment(payment);
    b.restoreExpense(undo, c);
    expect(
      (b.balance('a'), b.position().net, b.month(today).sum(Flow.expense)),
      (18800, 18800, 1200),
    );
    expect(b.card(c.id), isNull);
  });
  testWidgets('wallet debt form, repayment and real balance update', (t) async {
    await boot(t);
    await tap(t, 4);
    Future<void> choose(dynamic value) async {
      final f = value is String ? find.text(value).last : find.byKey(value);
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await tap(t, value);
    }

    await choose('欠款、借出或垫付');
    await choose('我欠别人的');
    await t.enterText(find.byKey(const Key('debt-name')), '相机');
    await choose(const Key('debt-amount'));
    await press(t, '300');
    await tap(t, '保存');
    await choose(const Key('debt-save'));
    expect(find.text('还一笔'), findsOneWidget);
    await choose(const Key('repay'));
    await choose('确认还款');
    expect(find.text('还一笔'), findsNothing);
    expect(find.textContaining('100%'), findsOneWidget);
  });
}

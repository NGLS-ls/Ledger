import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show ReceiptRoll;
import 'package:ledger/storage.dart';

class _OccurrenceProbe extends Entry {
  _OccurrenceProbe()
    : super(
        0,
        '08:00',
        '早餐',
        100,
        Kind.food,
        account: '',
        id: 'morning',
        flow: Flow.planned,
        repeat: Repeat.daily,
      );
  int keys = 0;
  @override
  String get occurrenceKey {
    keys++;
    return super.occurrenceKey;
  }
}

class _CountedBook extends LedgerBook {
  _CountedBook() : super.blank();
  int fullLookups = 0;
  @override
  Entries on(int day) {
    fullLookups++;
    return super.on(day);
  }
}

Entry _bill(int start, {int everyDays = 1, String title = '早餐'}) => Entry(
  start,
  '08:00',
  title,
  1100,
  Kind.food,
  account: '',
  flow: Flow.planned,
  repeat: Repeat.daily,
  everyDays: everyDays,
);

List<Json> _rows(Iterable<Entry> rows) =>
    rows.map((e) => encodeEntry(e)).toList();

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));

  test(
    'civil stamps survive leap days, large forecasts and clock rollback',
    () {
      final bill = _bill(1).copy(id: 'coffee');
      setBookDay(DateTime(2028, 2, 28));
      expect(bill.occurrenceKey, 'coffee@2028-02-29');
      expect(bill.copy(id: 'tea').occurrenceKey, 'tea@2028-02-29');
      for (var day = -400; day <= 400; day++) {
        final key = bill.copy(day: day).occurrenceKey;
        final iso = DateTime.utc(
          2028,
          2,
          28 + day,
        ).toIso8601String().substring(0, 10);
        expect(key, 'coffee@$iso');
      }
      expect(bill.occurrenceKey, 'coffee@2028-02-29');
      setBookDay(DateTime(2029, 2, 28));
      expect(bill.occurrenceKey, 'coffee@2029-03-01');
      setBookDay(DateTime(2027, 12, 31));
      expect(bill.occurrenceKey, 'coffee@2028-01-01');
    },
  );

  test(
    'skips and confirmations stay on civil dates across books and New Year',
    () async {
      final root = await Directory.systemTemp.createTemp('ledger-roll-');
      addTearDown(() => root.delete(recursive: true));
      final lib = Library(root);
      await lib.open();
      final personal = DateTime(2028, 12, 31);
      expect(await lib.changeBook(false, clock: personal), isTrue);
      final bill = lib.book.add(_bill(-1));
      final id = bill.id;
      expect(bill.occurrenceKey, '$id@2028-12-30');
      final paid = lib.book.confirm(bill, actualDay: -1, time: '09:00')!;
      lib.book.pausedAuto.add('$id@2029-01-01');
      lib.book.touch();
      final yearEnd = ReceiptRoll(lib.book);
      expect(yearEnd.items(-1).single.id, paid.id);
      expect(yearEnd.items(0).single.occurrenceKey, '$id@2028-12-31');
      expect(yearEnd.items(1), isEmpty);

      expect(await lib.changeBook(true), isTrue);
      expect(bill.copy(day: 0).occurrenceKey, '$id@2026-12-29');
      expect(await lib.changeBook(false, clock: DateTime(2029, 1, 2)), isTrue);
      final newYear = ReceiptRoll(lib.book);
      expect(newYear.items(-3).single.id, paid.id);
      expect(newYear.items(-2).single.occurrenceKey, '$id@2028-12-31');
      expect(newYear.items(-1), isEmpty);
      expect(newYear.items(0).single.occurrenceKey, '$id@2029-01-02');

      expect(await lib.advanceDay(now: DateTime(2028, 12, 30)), isTrue);
      final rollback = ReceiptRoll(lib.book);
      expect(rollback.items(0).single.id, paid.id);
      expect(rollback.items(1).single.occurrenceKey, '$id@2028-12-31');
      expect(rollback.items(2), isEmpty);
      expect(rollback.items(3).single.occurrenceKey, '$id@2029-01-02');
    },
  );

  test(
    'schedules without exceptions bypass date keys until a skip or a posting',
    () {
      final b = LedgerBook.blank();
      final probe = _OccurrenceProbe();
      b.add(probe);
      expect(b.pending(probe), isTrue);
      expect(probe.keys, 0);
      expect(b.pending(probe.copy(flow: Flow.expense)), isFalse);
      final key = probe.occurrenceKey;
      b.pausedAuto.add(key);
      expect(b.pending(probe), isFalse);
      b.pausedAuto.remove(key);
      final paid = b.confirm(probe, time: '08:00')!;
      expect(b.pending(probe), isFalse);
      expect(b.pending(probe.copy(day: 1)), isTrue);
      b.withdraw(paid);
      final checks = probe.keys;
      expect(b.pending(probe), isTrue);
      expect(probe.keys, checks);
    },
  );

  test('all preview dates match independently queried details without unposted loan instalments', () {
    final b = LedgerBook.showcase();
    final roll = ReceiptRoll(b);
    int excluded = 0;
    for (int d = -ReceiptRoll.history; d <= ReceiptRoll.horizon; d++) {
      final day = b.on(d);
      final visible = day.where((e) => !e.planned || e.settlementId == null);
      excluded += day.length - visible.length;
      expect(_rows(roll.items(d)), _rows(visible), reason: 'day $d');
    }
    expect(excluded, greaterThan(0));
  });

  test('a first scrub and reversal never re-expand plans or omit real account movements', () {
    final b = _CountedBook();
    b.accounts.addAll([Account('a', '银行卡', 10000), Account('b', '现金', 0)]);
    final daily = b.add(_bill(-8));
    final alternate = b.add(_bill(-4, everyDays: 2, title: '班车'));
    b.add(_bill(2).copy(paused: true));
    b.pausedAuto.add(daily.copy(day: 1).occurrenceKey);
    b.touch();
    final expense = b.add(
      const Entry(0, '08:00', '早餐', 1200, Kind.food, account: 'a'),
    );
    final income = b.add(
      const Entry(
        0,
        '08:00',
        '工资',
        7000,
        Kind.pay,
        flow: Flow.income,
        account: 'a',
      ),
    );
    final moved = b.transfer('a', 'b', 3000, time: '13:15');
    final corrected = b.correct('a', 11000)!;
    final posted = b.confirm(daily.copy(day: 2), actualDay: 2, time: '08:01')!;
    final prior = b.add(
      const Entry(-4, '11:00', '午餐', 1900, Kind.food, account: 'a'),
    );
    final roll = ReceiptRoll(b);
    final head = roll.items(0);
    expect(head, containsAll([expense, income, moved, corrected]));
    expect(
      head.where((e) => e.planned).map((e) => e.id),
      unorderedEquals([daily.id, alternate.id]),
    );
    expect(roll.items(-4), contains(prior));
    expect(roll.items(-4).where((e) => e.planned), hasLength(2));
    expect(roll.items(2), contains(posted));
    expect(roll.items(2).where((e) => e.planned).single.id, alternate.id);
    expect(roll.hasDot(1), isFalse);
    expect(roll.items(1), isEmpty);
    expect(roll.hasDot(0), isTrue);
    expect(roll.pendingOnly.contains(0), isFalse);
    expect(roll.pendingOnly.contains(2), isFalse);
    final initial = {for (final day in roll.days) day: roll.items(day)};
    for (final day in roll.days.reversed) {
      expect(roll.items(day), same(initial[day]));
    }
    expect(b.fullLookups, 0);
    for (final day in [-4, 0, 1, 2, 3, 7, 62]) {
      expect(_rows(roll.items(day)), _rows(b.on(day)), reason: 'day $day');
    }
  });

  test('withdrawal, undo, a skipped occurrence and a moved posting invalidate the projection', () {
    final b = _CountedBook();
    final plan = b.add(_bill(1, everyDays: 3));
    final old = ReceiptRoll(b);
    final due = old.items(4).single;
    expect(due.occurrenceKey, plan.copy(day: 4).occurrenceKey);
    final actual = b.confirm(due, actualDay: 0, time: '10:20')!;
    expect(old.items(4), isEmpty);
    final paid = ReceiptRoll(b);
    expect(paid.days, isNot(contains(4)));
    expect(paid.items(0), [actual]);
    final undone = b.withdraw(actual);
    expect(paid.items(4).single.id, plan.id);
    expect(ReceiptRoll(b).pendingOnly, contains(4));
    expect(b.reinstate(undone), isTrue);
    expect(ReceiptRoll(b).items(4), isEmpty);
    b.pausedAuto.add(plan.copy(day: 7).occurrenceKey);
    b.touch();
    expect(ReceiptRoll(b).items(7), isEmpty);
    final moved = b.replace(actual, actual.copy(day: -1));
    final renewed = ReceiptRoll(b);
    expect(renewed.items(-1), [moved]);
    expect(renewed.hasDot(0), isFalse);
    expect(renewed.items(64).single.day, 64);
    expect(renewed.hasDot(64), isFalse);
  });

  test('a dense recurring ledger never publishes a truncated preview', () {
    final b = _CountedBook();
    for (int i = 0; i < 50; i++) {
      b.add(_bill(0, title: '每日 $i'));
    }
    final extra = b.add(_bill(62, title: '月末'));
    final roll = ReceiptRoll(b);
    expect(roll.days, hasLength(63));
    expect(roll.hasDot(0), isTrue);
    expect(b.fullLookups, 0);
    expect(roll.items(0), hasLength(50));
    expect(roll.items(62), hasLength(51));
    expect(roll.items(62), contains(extra));
    expect(_rows(roll.items(62)), _rows(b.on(62)));
  });
}

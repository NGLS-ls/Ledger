import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/storage.dart';
import 'package:ledger/period.dart';

LedgerBook basic([int a = 20000, int b = 5000]) {
  final book = LedgerBook.blank()..budget = 12000;
  book.accounts.addAll([Account('a', 'A', a), Account('b', 'B', b)]);
  return book;
}

Entry item(
  int value, {
  String account = 'a',
  int day = 0,
  Flow flow = Flow.expense,
}) => Entry(day, '12:00', '午餐', value, Kind.food, account: account, flow: flow);
void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));
  test('T01 edits roll back before replacement; internal transfers do not count as flows', () {
    final b = basic();
    final e = b.add(item(calculate('9.80 + 2.50')!));
    expect(b.balance('a'), 18770);
    expect(b.monthRemaining, 10770);
    final f = b.replace(e, item(1860));
    expect((b.balance('a'), b.monthRemaining), (18140, 10140));
    expect(() => b.replace(f, item(-1)), throwsFormatException);
    expect(b.balance('a'), 18140);
    b.remove(f);
    b.add(item(3000, account: 'b', flow: Flow.income));
    final x = b.transfer('a', 'b', 2500);
    expect((b.balance('a'), b.balance('b')), (17500, 10500));
    expect(() => b.transfer('a', 'a', 1), throwsFormatException);
    expect(b.position().net, 28000);
    b.correct('a', 18000);
    expect(b.balance('a'), 18000);
    expect((b.month(today).length, b.monthRemaining), (1, 12000));
    expect(b.all.sum(Flow.income), 3000);
    expect(b.remove(x), isTrue);
    expect((b.balance('a'), b.balance('b')), (20500, 8000));
  });
  test(
    'amount expressions use integer minor units; incomplete and invalid input',
    () {
      expect(calculate('12＋3'), 1500);
      expect(calculate('9.80+2.50-1.21'), 1109);
      expect(calculate('0.1+0.2'), 30);
      for (final s in [
        '',
        '5+',
        '1..1',
        '0.001',
        '1+-',
        '9.8.7',
        '2+3-',
        '-',
        '1e2',
        '9+3+',
      ]) {
        expect(calculate(s), isNull, reason: s);
      }
      expect(parseUnits('0.00000001', 8), 1);
      expect(parseUnits('1.00', 0), isNull);
      expect(rawUnits(112345678, 8), '1.12345678');
    },
  );
  test('unassigned income and spend do not enter a new account', () {
    final b = LedgerBook.blank();
    b.add(item(8000, account: '', flow: Flow.income));
    b.add(item(1600, account: ''));
    b.accounts.add(Account('a', 'A', 30000));
    expect(b.position().net, 30000);
    expect(b.balance('a'), 30000);
    expect(SpendingIndex(b.all).sum(Period.month.at(0), 2), 6400);
    expect(b.all.where((e) => e.involves('a')), isEmpty);
  });
  test(
    'month, category caps and inclusive daily allowance are independent',
    () {
      final b = basic()..budget = 16000;
      b.caps['food'] = 2000;
      b.add(item(2500));
      expect(
        (b.monthRemaining, b.dailyRoom, b.unallocated),
        (13500, 4500, 14000),
      );
      expect(
        b.spent(Period.month.at(0), categoryId: 'food') - b.caps['food']!,
        500,
      );
      b.statementDay = 15;
      expect(
        b.statement(0),
        DaySpan(
          dayOffset(DateTime(2026, 12, 15)),
          dayOffset(DateTime(2027, 1, 14)),
        ),
      );
      b.budget = 10000;
      b.add(item(1250, flow: Flow.income));
      b.add(item(2500));
      expect(
        b.dailyRoom,
        1667,
      ); // Statement cutoffs do not change monthly caps.
      b.statementDay = 1;
      expect(b.dailyRoom, 1667);
    },
  );
  test('T04 forecast, due posting, idempotence, undo, pause, month-end and leap year anchor', () {
    final b = basic(15000, 0);
    final p = b.add(
      item(9000, day: 1, flow: Flow.planned).copy(repeat: Repeat.monthly),
    );
    final fc = b.forecast(b.accounts.first, dayOffset(DateTime(2027, 1, 31)));
    expect((fc.steps.length, fc.minimum, fc.firstShortage), (2, -3000, 32));
    expect(b.balance('a'), 15000);
    expect(b.month(today), isEmpty);
    final first = b.confirm(p)!;
    expect(first.day, 0);
    expect(b.confirm(p), isNull);
    expect(b.on(1), isEmpty);
    final next = b.nextDue(p)!;
    expect(dateAt(next.day), DateTime(2027, 1, 30));
    expect(b.balance('a'), 6000);
    final second = b.confirm(next)!;
    expect(b.balance('a'), -3000);
    expect(dateAt(b.nextDue(p)!.day), DateTime(2027, 2, 28));
    expect(dateAt(p.repeat.occurrence(p.day, 3)), DateTime(2027, 3, 30));
    expect(dateAt(p.repeat.occurrence(p.day, 14)), DateTime(2028, 2, 29));
    b.remove(second);
    expect(b.balance('a'), 6000);
    final paused = b.replace(p, p.copy(paused: true));
    expect(b.all.pending, isEmpty);
    b.replace(paused, paused.copy(paused: false));
    expect(b.all.pending.single.day, 32);
    expect(b.month(today).length, 1);
    final restored = Library.preview(Library.export(b));
    expect(restored.all.pending.single.day, 32);
    expect(restored.balance('a'), 6000);
  });
  test('automatic postings, restart and manual confirmation deduplicate by occurrence', () {
    final b = basic();
    final p = b.add(
      item(
        900,
        day: -3,
        flow: Flow.planned,
      ).copy(auto: true, repeat: Repeat.daily),
    );
    final now = DateTime(2026, 12, 29, 13);
    expect(b.postDue(start: -2, clock: now), 3);
    expect(b.postDue(start: -2, clock: now), 0);
    expect(b.confirm(p.copy(day: -1)), isNull);
    final again = Library.preview(Library.export(b));
    expect(again.postDue(start: -2, clock: now), 0);
    expect(again.balance('a'), 17300);
  });
  test('T05 and T06 debt principal and FX use paired ledger movements', () {
    final b = basic(30000, -12000);
    b.card('b')!.type = AccountType.debt;
    b.transfer('a', 'b', 4000);
    expect(
      (b.balance('a'), b.balance('b'), b.position().net),
      (26000, -8000, 18000),
    );
    expect(b.month(today), isEmpty);
    final c = basic(30000, 1000);
    c.card('b')!.unit = 'USD';
    expect(c.position().missing, {'USD'});
    c.rates['USD'] = const Quote(7250000, '2026-12-29', '手动', manual: true);
    c.transfer('a', 'b', 14500);
    expect(
      (c.balance('a'), c.balance('b'), c.position().net),
      (15500, 3000, 37250),
    );
    c.rates['USD'] = const Quote(7000000, '2026-12-30', '测试');
    expect(c.all.single.received, 2000);
    expect(c.position().net, 36500);
    expect(c.all.sum(Flow.expense), 0);
    c.rates['BTC'] = const Quote(600000000000, '2026-12-30', '测试');
    expect(c.convert(1000, 'BTC'), 600);
    expect(c.convert(600, 'CNY', 'BTC'), 1000);
  });
  test('T07 two books survive a restart; restore snapshot is made before replacing and can be reopened', () async {
    final dir = await Directory.systemTemp.createTemp('ledger-test-');
    addTearDown(() => dir.delete(recursive: true));
    final lib = Library(dir);
    await lib.open();
    expect(lib.demo, isTrue);
    final n = lib.book.records.length;
    final initialSpent = lib.book.on(0).sum(Flow.expense);
    expect(await lib.changeBook(false, clock: sampleDay), isTrue);
    final b = lib.book;
    expect(b.records, isEmpty);
    b.add(item(1500, account: ''));
    b.add(item(800, account: ''));
    b.draft = {'value': '9+3'};
    lib.preferences.addAll({'theme': 'dark', 'backup': true});
    expect(await lib.save(), isTrue);
    final copy = Library.export(b);
    expect(copy.contains('9+3'), isFalse);
    b.add(item(905, account: ''));
    await lib.save();
    final next = Library.preview(copy);
    expect(lib.book.records.length, 3);
    await lib.replace(next);
    expect(lib.book.records.length, 2);
    expect(await lib.restores(), contains('before-import'));
    final cold = Library(dir);
    await cold.open(now: DateTime(2026, 12, 30));
    expect(cold.demo, isFalse);
    expect(cold.book.on(-1).length, 2);
    expect(cold.preferences['theme'], 'dark');
    final old = await cold.restorePreview('before-import');
    expect(old.records.length, 3);
    expect(old.draft?['value'], '9+3');
    await cold.replace(old);
    expect(cold.book.on(-1).length, 3);
    await cold.changeBook(true);
    expect(cold.book.records.length, n);
    expect(cold.book.on(0).sum(Flow.expense), initialSpent);
  });
  test(
    'invalid imports rejected before saving or replacing existing records',
    () {
      final b = basic();
      b.add(item(1234));
      final obj = jsonDecode(Library.export(b)) as Json;
      obj['version'] = 999;
      expect(() => decodeBook(obj), throwsFormatException);
      obj['version'] = 1;
      obj['entries'][0]['account'] = 'missing';
      expect(() => decodeBook(obj), throwsFormatException);
      expect(b.balance('a'), 18766);
    },
  );
}

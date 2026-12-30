import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';

List<Entry> expected(LedgerBook book) => [
  ...book.records.values,
  for (final plan in book.plans.values)
    if (book.nextDue(plan) case final Entry e) e,
]..sort(compareEntries);

void checkRows(LedgerBook b) {
  final sorted = expected(b);
  final actual = b.all;
  expect(identical(actual, b.all), isTrue);
  expect(
    actual.map((e) => (e.id, e.day, e.time, e.fen, e.flow)),
    sorted.map((e) => (e.id, e.day, e.time, e.fen, e.flow)),
  );
  final ix = SpendingIndex(actual);
  expect(
    ix.sum(const DaySpan(-2000, 300), 0),
    sorted
        .where((e) => e.flow == Flow.expense && e.day >= -2000 && e.day <= 300)
        .fold<int>(0, (s, e) => s + e.fen),
  );
}

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));
  test('F02 F13 merged order agrees with sorting across the same minute, empty buckets and repeating charges', () {
    final b = LedgerBook.blank()..accounts.add(Account('a', '存款', 2400000));
    Entry payment(
      int day,
      int cents, {
      String time = '17:00',
      bool planned = false,
    }) => Entry(
      day,
      time,
      '餐费',
      cents,
      Kind.food,
      account: 'a',
      flow: planned ? Flow.planned : Flow.expense,
      repeat: planned ? Repeat.monthly : Repeat.once,
    );
    checkRows(b);
    final p = b.add(payment(1, 400, planned: true));
    b.add(payment(0, 600, planned: true));
    b.add(payment(0, 1380, time: '22:00', planned: true));
    b.add(payment(-1, 240, time: '08:01', planned: true));
    checkRows(b);
    final one = b.add(payment(0, 1220));
    b.add(payment(0, 2030, time: '20:01'));
    b.add(payment(0, 1989, time: '07:15'));
    b.add(payment(1, 100));
    b.add(payment(1, 1));
    final crossed = b.add(payment(-73, 2043));
    checkRows(b);
    final before = b.all;
    final after = b.replace(crossed, crossed.copy(day: 22));
    expect(b.postedOn(-73), isEmpty);
    expect(before, contains(crossed));
    expect(b.all, isNot(contains(crossed)));
    checkRows(b);
    b.remove(after);
    b.remove(one);
    final posted = b.confirm(p)!;
    expect(b.confirm(p), isNull);
    checkRows(b);
    expect(b.remove(posted), isTrue);
    checkRows(b);
    b.add(payment(-73, 1200));
    checkRows(b);
    checkRows(Library.preview(Library.export(b)));
  });

  test('F58 F60 large staged writes survive a blocked path and auto backups only ignore the ID counter', () async {
    final folder = await Directory.systemTemp.createTemp('ledger-stage-');
    addTearDown(() => folder.delete(recursive: true));
    var clock = sampleDay;
    final lib = Library(folder, clock: () => clock);
    await lib.open(now: sampleDay);
    expect(await lib.changeBook(false, clock: sampleDay), isTrue);
    final b = lib.book..accounts.add(Account('a', '储蓄', 90000000));
    lib.preferences['backup'] = true;
    for (int i = 0; i < 1800; i++) {
      b.add(
        Entry(
          -i % 221 - 220,
          '14:11',
          '咖啡 ☕ $i',
          100 + i,
          Kind.coffee,
          account: 'a',
          note: '订单号 $i，"next":8, 保留原文',
        ),
      );
    }
    final personal = File('${folder.path}/personal.json');
    final saved = Library.export(b);
    expect(saved.length, greaterThan(256 * 1024));
    expect(await lib.save(), isTrue);
    final before = await personal.readAsString();
    final beforeBalance = b.balance('a');
    final cold = await lib.restores(automatic: true);
    expect(cold, hasLength(1));
    expect(
      await File('${folder.path}/${cold.single}.json').readAsString(),
      saved,
    );
    clock = clock.add(const Duration(days: 1));
    final lock = await Directory('${folder.path}/personal.next.json').create();
    final entry = b.add(
      const Entry(0, '09:18', '本次', 400, Kind.food, account: 'a'),
    );
    expect(await lib.save(), isFalse);
    expect(lib.failed, isTrue);
    expect(lib.failedStage, WriteStage.book);
    expect(await personal.readAsString(), before);
    expect((await lib.restores(automatic: true)), cold);
    await lock.delete();
    expect(b.remove(entry), isTrue);
    b.next = 100000;
    expect(await lib.save(prefsOnly: true), isTrue);
    expect(lib.failed, isFalse);
    expect(lib.failedStage, isNull);
    expect((await lib.restores(automatic: true)), cold);
    final old = b.records.values.last;
    b.replace(old, old.copy(fen: old.fen + 1));
    expect(await lib.save(), isTrue);
    final changed = await lib.restores(automatic: true);
    expect(changed, hasLength(2));
    expect(
      (await lib.restorePreview(changed.first)).balance('a'),
      beforeBalance - 1,
    );
    expect(
      (await lib.restorePreview(changed.last)).balance('a'),
      beforeBalance,
    );
    final restored = Library(folder, clock: () => clock);
    await restored.open(now: sampleDay);
    expect(restored.book.next, 100000);
    expect(restored.book.balance('a'), beforeBalance - 1);
    expect(restored.book.records[old.id]!.note, old.note);
    clock = clock.add(const Duration(days: 1));
    restored.book.next = 100001;
    expect(await restored.save(), isTrue);
    expect((await restored.restores(automatic: true)), changed);
  });

  test('F02 F60 shuffled writes preserve snapshot order through a real save and reopen', () async {
    final folder = await Directory.systemTemp.createTemp('ledger-order-');
    addTearDown(() => folder.delete(recursive: true));
    final lib = Library(folder);
    await lib.open(now: sampleDay);
    expect(await lib.changeBook(false, clock: sampleDay), isTrue);
    final b = lib.book..accounts.add(Account('a', '储蓄', 99000000));
    final random = Random(6392);
    final rows = <Entry>[];
    for (int i = 0; i < 2800; i++) {
      rows.add(
        b.add(
          Entry(
            -random.nextInt(206),
            '08:00',
            '早餐$i',
            random.nextInt(65000) + 1,
            Kind.food,
            account: 'a',
          ),
        ),
      );
    }
    checkRows(b);
    final first = lib.save();
    for (int i = 0; i < 126; i++) {
      final old = rows[i];
      if (i % 2 == 0) {
        b.remove(old);
      } else {
        b.replace(old, old.copy(day: -random.nextInt(1800)));
      }
      if (i % 41 == 0) checkRows(b);
    }
    final expectedRows = expected(b).map((e) => e.id).toList();
    final expectedBalance = b.balance('a');
    final second = lib.save();
    expect(await first, isTrue);
    expect(await second, isTrue);
    await lib.open(now: sampleDay);
    expect(lib.book.balance('a'), expectedBalance);
    expect(lib.book.all.map((e) => e.id), expectedRows);
    checkRows(lib.book);
  });
}

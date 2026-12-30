import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show ClassicStatement;
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';

import 'recovery_test.dart' show expense, isolated, personal;

LedgerBook _priced() =>
    LedgerBook.blank()..rates['USD'] = const Quote(7250000, '2026-10-01', '示例');

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));

  test(
    'F24 F26 F28 F52 the same USD month and budget survive a portable export',
    () {
      final book = LedgerBook.showcase()..base = 'USD';
      final encoded = Library.export(book);
      final data = jsonDecode(encoded);
      expect(data['version'], 2);
      expect(data['bookedRates'], hasLength(1));
      expect(data['bookedRates'][0]['USD'], 6675000);
      for (final b in [book, Library.preview(encoded)]) {
        final source = SpendingIndex(b.all);
        final period = b.rangeFor(Period.month);
        final r = ClassicStatement(b, source, period);
        expect(source.sum(period, 0), 1308926);
        expect(r.stats, same(source.forBook(b)));
        expect(
          (r.paid, r.received, r.net, r.daily),
          (196094, 355315, 159222, 6762),
        );
        expect(r.difference.value, -1854);
        expect((r.budget.limit, r.budget.left), (179329, -16765));
        expect(r.budget.spent, r.paid);
        expect(r.bins.last.paid, r.paid);
        expect(r.units.firstWhere((u) => u.code == 'USD').converted, 22694);
        expect(b.postedTotal(r.rows), r.paid);
        expect(b.postedTotal(r.stats.rows(period), net: true), r.net);
        expect(r.rows.any(b.estimatesPosted), isFalse);
        expect(b.rate('USD'), 6691604);
        b.base = 'CNY';
        expect(source.forBook(b), same(source));
      }
    },
  );

  test('F51 F52 a legacy book stays v1 until a real posting and never inherits the new price', () async {
    final dir = await isolated();
    final lib = await personal(dir);
    final b = lib.book;
    b.rates['USD'] = const Quote(7250000, '2026-10-01', '测试');
    final original = b.add(expense(7250), captureQuote: false);
    b.base = 'USD';
    expect(await lib.save(), isTrue);
    final old = await personal(dir);
    expect(encodeBook(old.book)['version'], 1);
    final first = old.book.records[original.id]!;
    expect(first.bookedRates, isNull);
    expect(old.book.estimatesPosted(first), isTrue);
    old.book.replace(first, first.copy(note: '只改备注'));
    expect(encodeBook(old.book)['version'], 1);
    final second = old.book.add(expense(7250, title: '新入账'));
    expect(second.bookedRates?['USD']?.micros, 7250000);
    old.book.rates['USD'] = const Quote(8000000, '2026-12-01', '新报价');
    expect(await old.save(), isTrue);
    final disk = (await personal(dir)).book;
    final legacy = disk.records[original.id]!,
        recent = disk.records[second.id]!;
    expect(encodeBook(disk)['version'], 2);
    expect(legacy.bookedRates, isNull);
    expect(disk.postedValue(legacy), 906);
    expect(disk.postedValue(recent), 1000);
    expect(disk.estimatesPosted(recent), isFalse);
    expect(disk.postedTotal(disk.all), 1906);
    final removed = disk.withdraw(recent);
    expect(encodeBook(disk)['version'], 1);
    expect(disk.reinstate(removed), isTrue);
    expect(disk.postedValue(recent), 1000);
  });

  test(
    'F52 repricing is confined to real amount changes and snapshots are shared',
    () {
      final b = _priced()..base = 'USD';
      final original = b.add(expense(7250));
      final next = b.add(expense(3625, day: -1));
      expect(identical(original.bookedRates, next.bookedRates), isTrue);
      b.rates['USD'] = const Quote(8000000, '', '新价');
      final renamed = b.postEntry(
        original.copy(title: '订正'),
        previous: original,
      );
      expect(renamed.bookedRates, original.bookedRates);
      expect(b.postedValue(renamed), 1000);
      final updated = b.postEntry(renamed.copy(fen: 8000), previous: renamed);
      expect(updated.bookedRates?['USD']?.micros, 8000000);
      expect(b.postedValue(updated), 1000);
      b.rates['USD'] = const Quote(7250000, '', '相同价，不同来源');
      final third = b.add(expense(725));
      final encoded = encodeBook(b);
      expect(encoded['bookedRates'], hasLength(2));
      final c = decodeBook(encoded);
      expect(
        c.records[next.id]!.bookedRates,
        same(c.records[third.id]!.bookedRates),
      );
      expect(c.postedTotal(c.all), 1600);
      expect(c.postedBudget(categoryId: 'food').spent, 1600);
    },
  );

  test('F52 preserve fractional target rates and round cross-day totals only at the end', () {
    final b = LedgerBook.blank()..base = 'USD';
    b.rates['USD'] = Quote(
      2000000,
      '',
      '细价',
      exactMicros: ExactMinor.fromRatio(BigInt.from(20000001), BigInt.from(10)),
    );
    final one = b.add(expense(1));
    b.add(expense(1, day: -1));
    b.rates['USD'] = const Quote(6500000, '', '新价');
    expect(b.postedValue(one), 0);
    final c = Library.preview(Library.export(b));
    expect(c.postedValue(c.records[one.id]!), 0);
    expect(c.postedTotal(c.records.values), 1);
    expect(SpendingIndex(c.all).forBook(c).sum(const DaySpan(-1, 0), 0), 1);
    expect(c.records[one.id]!.bookedRates?['USD']?.exactMicros, isNotNull);
  });

  test('F52 malformed snapshots, unreferenced tables and unsafe conversions fail before import', () {
    expect(() => BookedRates({}), throwsFormatException);
    final b = _priced()..base = 'USD';
    b.add(expense(maxUnits));
    for (final alter in <void Function(Json)>[
      (j) => j['version'] = 1,
      (j) => j.remove('bookedRates'),
      (j) => j['entries'][0].remove('booked'),
      (j) => j['entries'][0]['booked'] = 1,
      (j) => j['entries'][0]['booked'] = -1,
      (j) => j['entries'][0]['booked'] = false,
      (j) => j['entries'][0]['booked'] = null,
      (j) => j['bookedRates'][0]['USD'] = 0,
      (j) => j['bookedRates'][0]['USD'] = 1,
      (j) => j['bookedRates'][0]['CNY'] = 2000000,
      (j) => j['bookedRates'][0]['XYZ'] = 1000000,
      (j) => j['bookedRates'][0]['USD'] = {'micros': 7250000, 'exact': '1/2'},
    ]) {
      final json = encodeBook(b);
      alter(json);
      expect(() => Library.preview(jsonEncode(json)), throwsFormatException);
    }
    expect(b.records.length, 1);
    expect(b.rates['USD']?.micros, 7250000);
  });

  test('F52 F58 F59 automated, manual and pre-restore copies retain v2 postings across a v1 rollback', () async {
    final dir = await isolated();
    final lib = await personal(dir, clock: () => sampleDay);
    lib.preferences['backup'] = true;
    final b = lib.book;
    b.rates['USD'] = const Quote(7250000, '', '原价');
    b.base = 'USD';
    final old = b.add(expense(8000), captureQuote: false);
    expect(await lib.save(), isTrue);
    expect(await lib.createPoint(), isTrue);
    final legacy = (await lib.restores()).singleWhere(
      (k) => k.startsWith('manual-personal-'),
    );
    expect(encodeBook(await lib.restorePreview(legacy))['version'], 1);

    // Cross the asynchronous snapshot threshold with one repeated rate.
    for (var i = 0; i < 260; i++) {
      b.add(expense(725, title: '账目 $i'));
    }
    b.rates['USD'] = const Quote(8000000, '', '现价');
    expect(await lib.save(), isTrue);
    expect(await lib.createPoint(), isTrue);
    await lib.flush();
    final auto = (await lib.restores(automatic: true)).single;
    final manual = (await lib.restores()).singleWhere(
      (k) => k.startsWith('manual-personal-') && k != legacy,
    );
    final exported = await Library.exportChecked(b);
    expect(exported, Library.export(b));
    void check(LedgerBook read) {
      expect(read.base, 'USD');
      expect(read.records.length, 261);
      expect(read.records[old.id]!.bookedRates, isNull);
      expect(read.postedTotal(read.all), 27000);
      expect(encodeBook(read)['bookedRates'], hasLength(1));
      expect(Library.export(read), exported);
    }

    check(await Library.readPreview(exported));
    check(await lib.restorePreview(manual));
    check(await lib.restorePreview(auto));
    expect(await lib.replace(await lib.restorePreview(legacy)), isTrue);
    expect(encodeBook(lib.book)['version'], 1);
    final safety = await lib.restorePreview('before-import');
    check(safety);
    expect(await lib.replace(safety), isTrue);
    final reopened = await personal(dir, clock: () => sampleDay);
    check(reopened.book);
    check(await reopened.restorePreview(manual));
    expect(encodeBook(await reopened.restorePreview(legacy))['version'], 1);
  });

  test('F52 F58 failed v2 writes preserve the v1 file and unknown versions cannot be overwritten', () async {
    final dir = await isolated();
    final lib = await personal(dir, clock: () => sampleDay);
    final b = lib.book;
    b.add(expense(500), captureQuote: false);
    expect(await lib.save(), isTrue);
    final disk = File('${dir.path}/personal.json');
    final prior = await disk.readAsString();
    expect(jsonDecode(prior)['version'], 1);
    b.rates['USD'] = const Quote(7250000, '', '测试');
    b.add(expense(725));
    final blocker = await Directory('${dir.path}/personal.next.json').create();
    expect(await lib.save(), isFalse);
    expect(await disk.readAsString(), prior);
    await blocker.delete();
    expect(await lib.save(), isTrue);
    final written = await disk.readAsString();
    final next = jsonDecode(written);
    expect(next['version'], 2);
    final future = jsonEncode({...next as Json, 'version': 3});
    await disk.writeAsString(future);
    final locked = Library(dir, clock: () => sampleDay);
    await expectLater(locked.open(), throwsFormatException);
    expect(locked.fault, LibraryFault.book);
    expect(await locked.save(), isFalse);
    expect(await locked.createPoint(), isFalse);
    expect(await disk.readAsString(), future);
    await disk.writeAsString(written);
    final restored = await personal(dir, clock: () => sampleDay);
    expect(restored.book.records.length, 2);
    expect(
      restored.book.records.values
          .singleWhere((e) => e.fen == 725)
          .bookedRates?['USD']
          ?.micros,
      7250000,
    );
  });
}

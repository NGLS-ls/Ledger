import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';

const _date = '2026-12-01';
LedgerBook _book([int rate = 7125000]) {
  final b = LedgerBook.blank()..budget = 1000;
  b.rates['USD'] = Quote(rate, _date, '测试');
  b.accounts.addAll([
    Account('cash', '现金', 10000),
    Account('d', '美元', 1000, unit: 'USD'),
  ]);
  return b;
}

Entry _usd(
  LedgerBook b, {
  int raw = 1,
  int? fen,
  int day = 0,
  String title = '测试',
  Flow flow = Flow.expense,
}) => Entry(
  day,
  '12:00',
  title,
  fen ?? b.convert(raw, 'USD') ?? 0,
  Kind.food,
  unit: 'USD',
  account: 'd',
  nativeAmount: raw,
  flow: flow,
);

void main() {
  setUp(() => setBookDay(sampleDay));

  test('range, budget, category, merchant and currency aggregate the same frozen values', () async {
    final b = _book();
    for (int day = -7; day <= 0; day++) {
      b.add(_usd(b, day: day));
    }
    const range = DaySpan(-3, 0);
    final index = SpendingIndex(b.all);
    final rows = index.rows(range);
    expect(rows.map((e) => e.fen), [7, 7, 7, 7]);
    expect(rows.postedSum(Flow.expense), 28);
    expect(rows.sum(Flow.expense), 29);
    expect(index.sum(range, 0), 29);
    expect(index.sum(range, 2), -29);
    expect(index.total(-7, 0, 0), 57);
    expect(index.total(0, 0, 0), 7);
    expect(b.spent(range), 29);
    expect(b.spent(range, categoryId: 'food'), 29);
    expect(b.allocations(range), {'food': 29});
    expect(b.groupSpending(rows, (e) => e.title).single.sum, 29);
    expect(b.byUnit(rows).single.original, 4);
    expect(b.byUnit(rows, net: true).single.converted, -29);
    expect(b.balance('d'), 992);
    b.rates['USD'] = const Quote(7800000, _date, '新报价');
    final copy = Library.preview(await Library.exportChecked(b));
    expect(copy.on(0).single.fen, 7);
    expect(copy.all.sum(Flow.expense), 57);
    expect(copy.spent(range), 29);
    expect(copy.balance('d'), 992);
    expect(copy.position().net, 17738);
  });

  test(
    'range comparisons round only the signed difference after translation',
    () async {
      final b = _book();
      const earlier = DaySpan(-4, -2), later = DaySpan(-1, 0);
      for (final flow in [Flow.income, Flow.expense]) {
        // The older prefix must cancel, including its fractional component.
        b.add(_usd(b, day: -5, flow: flow));
        b.add(_usd(b, raw: 4, day: -3, flow: flow));
        b.add(_usd(b, raw: 3, flow: flow));
      }
      b.rates['USD'] = const Quote(7300000, _date, '新报价');
      for (final book in [b, Library.preview(await Library.exportChecked(b))]) {
        final index = SpendingIndex(book.all);
        for (final flow in [Flow.expense, Flow.income]) {
          // The original 7.125 price yields 28.5 and 21.375 fen. Their
          // difference is 7.125, even though the headings differ by 8.
          expect(index.change(earlier, null, flow: flow).value, 29);
          expect(index.change(later, null, flow: flow).value, 21);
          expect(index.change(earlier, later, flow: flow).value, 7);
          expect(index.change(later, earlier, flow: flow).value, -7);
          expect(index.change(later, later, flow: flow).value, 0);
          expect(
            index.change(earlier, const DaySpan(-2, -2), flow: flow).value,
            29,
          );
          expect(
            index.change(const DaySpan(-2, -2), earlier, flow: flow).value,
            -29,
          );
          final diff = index.change(later, earlier, flow: flow);
          // At the display rate of 4.70 per unit, 7.125 / 4.70 rounds to
          // two minor units. Rounding to seven fen first would produce one.
          book.rates['USD'] = const Quote(4700000, _date, '显示报价');
          book.base = 'USD';
          expect(diff.inBase(book), -2);
          expect(book.inBase(diff.value), -1);
          book.base = 'CNY';
          expect(diff.inBase(book), -7);
        }
        // Querying the same range again must not mutate cached prefixes.
        expect(index.sum(earlier, 0), 29);
        expect(index.sum(later, 1), 21);
      }
      final json = encodeBook(b);
      for (final row in json['entries']) {
        row.remove('exactCny');
      }
      final legacy = SpendingIndex(decodeBook(json).all);
      expect(legacy.change(later, earlier, flow: Flow.expense).value, -8);
    },
  );

  test('metadata-only saves preserve historical pricing, amounts reprice, withdrawal is reversible', () {
    final b = _book();
    final first = b.add(_usd(b));
    for (int i = 0; i < 3; i++) {
      b.postEntry(_usd(b));
    }
    b.rates['USD'] = const Quote(7420000, _date, '新报价');
    final renamed = b.postEntry(
      _usd(b, fen: first.fen, title: '晚餐', day: -1),
      previous: first,
    );
    expect(encodeEntry(renamed)['exactCny'], encodeEntry(first)['exactCny']);
    expect(b.all.sum(Flow.expense), 29);
    final move = b.replace(renamed, renamed.copy(day: 0, note: '保留'));
    expect(move.exactCny, first.exactCny);
    final adjusted = b.replace(move, move.copy(fen: 15, nativeAmount: 2));
    expect(encodeEntry(adjusted)['exactCny'], '371/25');
    expect(b.all.sum(Flow.expense), 36);
    expect(b.balance('d'), 995);
    final undone = b.withdraw(adjusted);
    expect(b.all.sum(Flow.expense), 21);
    expect(b.balance('d'), 997);
    b.rates['USD'] = const Quote(8500000, _date, '又一报价');
    expect(b.reinstate(undone), isTrue);
    expect(b.all.sum(Flow.expense), 36);
    expect(b.balance('d'), 995);
    expect(b.reinstate(undone), isFalse);
    expect(b.all.sum(Flow.expense), 36);
  });

  test('legacy snapshots do not acquire tails from today when amounts happen to match', () {
    final b = _book();
    for (int i = 0; i < 4; i++) {
      b.add(_usd(b));
    }
    final json = encodeBook(b);
    for (final row in json['entries']) {
      row.remove('exactCny');
    }
    final old = decodeBook(json);
    expect(old.all.sum(Flow.expense), 28);
    final e = old.all.first;
    old.postEntry(_usd(old, title: '只改名称'), previous: e);
    expect(old.all.sum(Flow.expense), 28);
    expect(Library.preview(Library.export(old)).all.sum(Flow.expense), 28);
  });

  test('an imported sub-cent transfer changes valuation only and survives edit and undo', () async {
    final b = _book(8000000);
    final original = Entry(
      0,
      '12:00',
      '换汇',
      1700,
      Kind.train,
      account: 'cash',
      to: 'd',
      flow: Flow.transfer,
      targetUnit: 'USD',
      intoAmount: 213,
      exactReceived: ExactMinor.fromRatio(BigInt.from(425), BigInt.two),
    );
    final entry = b.postEntry(original);
    expect(b.postedPosition().net, 18004);
    expect(b.position().net, 18000);
    expect(b.balance('d'), 1213);
    final saved = b.postEntry(
      const Entry(
        0,
        '12:00',
        '改名',
        1700,
        Kind.train,
        account: 'cash',
        to: 'd',
        flow: Flow.transfer,
        targetUnit: 'USD',
        intoAmount: 213,
      ),
      previous: entry,
    );
    expect(saved.exactReceived, isNotNull);
    expect(b.position().net, 18000);
    final removed = b.withdraw(saved);
    expect(b.balance('d'), 1000);
    expect(b.reinstate(removed), isTrue);
    expect(b.balance('d'), 1213);
    expect(b.position().net, 18000);
    final copy = Library.preview(await Library.exportChecked(b));
    expect(copy.position().net, 18000);
    final correction = copy.correct('d', 1200)!;
    expect(copy.balance('d'), 1200);
    expect(copy.position().net, 17900);
    expect(
      Library.preview(await Library.exportChecked(copy)).position().net,
      17900,
    );
    expect(copy.remove(correction), isTrue);
    expect(copy.position().net, 18000);
    final e = copy.records[saved.id]!;
    final changed = copy.postEntry(e.copy(intoAmount: 214), previous: e);
    expect(changed.exactReceived, isNull);
    expect(copy.position().net, 18012);
    expect(copy.balance('d'), 1214);
  });

  test('a precise current price survives backup and prices both new charges and projections', () async {
    final b = _book();
    b.rates['USD'] = Quote(
      7123456,
      _date,
      '测试精度',
      exactMicros: ExactMinor.fromRatio(
        BigInt.from(712345649),
        BigInt.from(100),
      ),
    );
    final restored = Library.preview(await Library.exportChecked(b));
    expect(restored.convert(2000000, 'USD'), 14246913);
    final plan = restored.add(_usd(restored, raw: 2000000, flow: Flow.planned));
    expect(restored.scheduledExpense(0, 0), 14246913);
    final posting = restored.confirm(plan)!;
    expect(posting.fen, 14246913);
    expect(posting.exactCny, isNotNull);
    expect(restored.balance('d'), -1999000);
    restored.rates['USD'] = const Quote(7123456, _date, '手动六位');
    expect(restored.convert(2000000, 'USD'), 14246912);
    expect(restored.all.sum(Flow.expense), 14246913);
  });

  test('worker snapshot and every day range round once, independent of preceding days', () async {
    final b = _book();
    for (int i = 0; i < 301; i++) {
      b.add(_usd(b, day: -i));
    }
    final copy = Library.preview(await Library.exportChecked(b));
    final stats = SpendingIndex(copy.all);
    for (int start = -300; start <= -12; start++) {
      for (int days = 1; days <= 12; days++) {
        final expected = (days * 57 + 4) ~/ 8;
        expect(stats.total(start, start + days - 1, 0), expected);
      }
    }
    expect(copy.all.sum(Flow.expense), (301 * 57 + 4) ~/ 8);
    expect(copy.all.postedSum(Flow.expense), 301 * 7);
    expect(copy.balance('d'), 699);
  });

  test('fees keep their own quote when a transfer is saved again', () {
    final b = _book();
    final transfer = b.postEntry(
      const Entry(
        0,
        '11:00',
        '汇款',
        713,
        Kind.train,
        unit: 'USD',
        nativeAmount: 100,
        account: 'd',
        to: 'cash',
        flow: Flow.transfer,
        intoAmount: 710,
      ),
      fee: 1,
    );
    final quoted = b.feeOf(transfer)!;
    expect(encodeEntry(quoted)['exactCny'], '57/8');
    b.rates['USD'] = const Quote(7420000, _date, '新报价');
    final next = b.postEntry(
      transfer.copy(title: '新名称'),
      previous: transfer,
      fee: 1,
    );
    expect(encodeEntry(b.feeOf(next)!)['exactCny'], '57/8');
    final before = b.position();
    final undo = b.withdraw(next);
    expect(b.all, isEmpty);
    expect(b.reinstate(undo), isTrue);
    expect(b.position().net, before.net);
    expect(encodeEntry(b.feeOf(next)!)['exactCny'], '57/8');
  });

  test('due amounts acquire posting-time quotes; reconciled minor units stay final', () {
    final b = _book();
    final plan = b.add(_usd(b, flow: Flow.planned));
    b.rates['USD'] = const Quote(7420000, _date, '新报价');
    final posted = b.confirm(plan)!;
    expect(encodeEntry(posted)['exactCny'], '371/50');
    expect(b.confirm(plan), isNull);
    final settled = b.add(_usd(b, flow: Flow.planned));
    final fixed = b.confirm(settled, settledFen: 7)!;
    expect(fixed.exactCny, isNull);
    expect(fixed.fen, 7);
    final auto = b.add(_usd(b, day: -1, flow: Flow.planned).copy(auto: true));
    expect(b.postDue(start: -1, clock: DateTime(2026, 12, 29, 23)), 1);
    expect(b.records[b.linked[auto.occurrenceKey]]!.exactCny, isNotNull);
    expect(b.all.sum(Flow.expense), 22);
    expect(b.all.postedSum(Flow.expense), 21);
  });

  test('only true quotes can accumulate zero-cent items and false quotes stay false', () {
    final b = _book(400000);
    b.add(_usd(b));
    b.add(_usd(b));
    expect(b.all.sum(Flow.expense), 1);
    expect(b.all.postedSum(Flow.expense), 0);
    b.rates.remove('USD');
    final unquoted = b.add(_usd(b));
    expect(unquoted.hasQuote, isFalse);
    b.rates['USD'] = const Quote(400000, _date, '补报价');
    final renamed = b.postEntry(_usd(b, title: '仍无历史报价'), previous: unquoted);
    expect(renamed.hasQuote, isFalse);
    expect(renamed.exactCny, isNull);
    expect(b.all.sum(Flow.expense), 1);
  });

  test(
    'precision metadata cannot alter the posted amount or bypass range checks',
    () {
      final b = _book();
      final e = b.add(_usd(b));
      for (final invalid in [
        null,
        true,
        '8/1',
        '115/16/3',
        '50/0',
        '2/-1',
        '114/16',
        '-57/8',
        '59/10',
        '57/${'8' * 221}',
      ]) {
        final json = encodeEntry(e)..['exactCny'] = invalid;
        expect(
          () => decodeEntry(json),
          throwsFormatException,
          reason: '$invalid',
        );
      }
      final altered = encodeBook(b);
      altered['rates'][0]['exactMicros'] = '1/2';
      expect(() => decodeBook(altered), throwsFormatException);
      final unsafe = encodeBook(b);
      unsafe['accounts'][0]['exactOpening'] = '100001/10';
      expect(() => decodeBook(unsafe), throwsFormatException);
      final attempt = e.copy(
        exactCny: ExactMinor.fromRatio(BigInt.from(17), BigInt.two),
      );
      expect(() => b.replace(e, attempt), throwsFormatException);
      expect(b.records[e.id], same(e));
      expect(b.balance('d'), 999);
    },
  );

  test('index matches the displayed reporting currency while hidden values stay unsearchable', () {
    final b = _book(7250000)..base = 'USD';
    final e = b.add(
      const Entry(0, '11:00', '车票', 7250, Kind.train, account: 'cash'),
    );
    final finder = FinderIndex(b);
    expect(b.showTotal(e.fen), r'$10.00');
    for (final q in ['10.00', r'$10.00', '=10.00', '72.50']) {
      expect(finder.filter(q), [e]);
      expect(finder.filter(q, hide: true), isEmpty);
    }
    expect(finder.filter('10.01'), isEmpty);
    expect(finder.filter('车票', hide: true), [e]);
    final legacy = b.add(
      const Entry(-1, '11:00', '旧车票', 7250, Kind.train, account: 'cash'),
      captureQuote: false,
    );
    expect(finder.filter('10.00'), [e, legacy]);
    b.rates['USD'] = Quote(5000000, _date, '手动', manual: true);
    expect(finder.filter('10.00'), [e]);
    expect(finder.filter('14.50'), [legacy]);
    b.rates.remove('USD');
    expect(finder.filter('10.00'), [e]);
    expect(finder.filter('14.50'), isEmpty);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';

void main() {
  late LedgerBook b;
  setUp(() {
    setBookDay(sampleDay);
    b = LedgerBook.showcase();
  });

  test(
    'the seven passes agree with their posted, native-currency histories',
    () {
      const statements = {
        '招商银行': [
          (3, 437000),
          (3, 437000),
          (4, 491200),
          (4, 484470),
          (3, 437000),
          (3, 437000),
        ],
        '工行信用卡': [
          (3, 85600),
          (6, 269720),
          (4, 135890),
          (3, 151650),
          (5, 195100),
          (4, 192600),
        ],
        '支付宝': [
          (108, 341690),
          (107, 519110),
          (104, 421510),
          (113, 379110),
          (106, 347790),
          (94, 356550),
        ],
        '微信': [
          (52, 136260),
          (38, 123010),
          (42, 205410),
          (41, 173200),
          (46, 193920),
          (44, 171040),
        ],
        'Plasma 卡': [
          (3, 13999),
          (3, 13999),
          (4, 15599),
          (4, 15599),
          (4, 15599),
          (4, 15599),
        ],
        '美国区': [
          (5, 6895),
          (6, 8894),
          (6, 8894),
          (6, 8894),
          (6, 8894),
          (5, 7095),
        ],
        '土耳其区': [
          (1, 1940),
          (1, 1940),
          (1, 1940),
          (1, 1940),
          (1, 1940),
          (1, 1940),
        ],
      };
      final history = b.all.actual;
      expect(b.usable.map((a) => a.id), statements.keys);
      for (final (i, id) in statements.keys.indexed) {
        final rows = history.where((e) => e.involves(id));
        expect(rows.length, [56, 30, 656, 274, 28, 34, 6][i], reason: id);
        for (final (offset, expected) in statements[id]!.indexed) {
          final charges = rows.where(
            (e) => e.flow == Flow.expense && dateAt(e.day).month == offset + 7,
          );
          expect(
            (charges.length, charges.fold<int>(0, (n, e) => n + e.raw)),
            expected,
            reason: '$id, month ${offset + 7}',
          );
        }
      }
      final bank = b.card('招商银行')!;
      final december = b.month(today);
      expect(
        december.where((e) => e.account == bank.id).toList().sum(Flow.income),
        2360000,
      );
      expect(
        december.where((e) => e.account == '微信').toList().sum(Flow.income),
        1880,
      );
      expect(
        december.where((e) => e.account == '支付宝').toList().sum(Flow.income),
        9850,
      );
      expect(b.position().assets, 2611960);
      expect(b.position().debts, 1606600);
    },
  );

  test('credit repayments clear the preceding statement, never count as new income', () {
    final account = b.card('工行信用卡')!;
    final rows = b.records.values.where((e) => e.involves(account.id));
    expect(account.limit, 2000000);
    expect(account.opening, 0);
    expect(rows.where((e) => e.income), isEmpty);
    expect(rows.where((e) => e.flow == Flow.expense), hasLength(25));
    final transfers = rows.where((e) => e.transfer);
    expect(transfers, hasLength(5));
    for (final e in transfers) {
      expect(e.to, account.id);
      expect(e.account, '招商银行');
      final date = dateAt(e.day);
      final prior = b
          .month(DateTime(date.year, date.month - 1))
          .where((v) => v.account == account.id)
          .toList();
      expect(e.received, prior.sum(Flow.expense));
    }
    final usable = account.limit + b.balance(account.id);
    expect(usable, 1807400);
    final postedNet = b.position().net;
    final undo = b.withdraw(transfers.first);
    expect(b.position().net, postedNet);
    expect(b.balance(account.id), -192600 - undo.single.received);
    expect(b.reinstate(undo), isTrue);
    expect(b.balance(account.id), -192600);
  });

  test(
    'monthly cards and report rollups use the same journal after reopening',
    () async {
      final copy = Library.preview(await Library.exportChecked(b));
      final stats = SpendingIndex(copy.all);
      const expected = [
        (184, 1140271, 2098480),
        (175, 1501905, 2032180),
        (174, 1417755, 2462380),
        (182, 1352175, 1869288),
        (182, 1337555, 1869140),
        (164, 1308926, 2371730),
      ];
      for (final (i, month) in expected.indexed) {
        final span = Period.month.at(dayOffset(DateTime(2026, i + 7)));
        final actual = copy.all.actual.where((e) => span.contains(e.day));
        expect((actual.length, stats.sum(span, 0), stats.sum(span, 1)), month);
        expect(copy.spent(span), month.$2);
      }
      final year = Period.year.at(0);
      expect((stats.sum(year, 0), stats.sum(year, 1)), (8058587, 12703198));
      expect(copy.position().net, 1005360);
      expect(
        copy.all.actual.where((e) => e.occurrence.isNotEmpty),
        hasLength(78),
      );
    },
  );

  test(
    'December taps, day receipts and daily chart bins include the same charges',
    () {
      const daily = [
        (7, 32520),
        (5, 9780),
        (5, 9160),
        (6, 7634),
        (2, 9910),
        (7, 107838),
        (6, 8600),
        (7, 437600),
        (6, 13840),
        (5, 91551),
        (6, 24120),
        (3, 16950),
        (4, 65210),
        (6, 95410),
        (9, 56450),
        (5, 6760),
        (6, 12140),
        (6, 16940),
        (1, 2730),
        (4, 56521),
        (3, 9430),
        (6, 23040),
        (7, 37493),
        (7, 35550),
        (7, 42448),
        (5, 24070),
        (3, 8310),
        (8, 39037),
        (3, 7885),
        (0, 0),
        (0, 0),
      ];
      final stats = SpendingIndex(b.all);
      for (final (index, pair) in daily.indexed) {
        final day = index + 1;
        final offset = dayOffset(DateTime(2026, 12, day));
        final rows = b.on(offset).actual;
        final expenses = rows.where((e) => e.flow == Flow.expense).toList();
        expect(
          (expenses.length, expenses.sum(Flow.expense)),
          pair,
          reason: 'December $day',
        );
        expect(
          stats.total(offset, offset, 0),
          pair.$2,
          reason: 'December $day',
        );
        expect(
          rows.where((e) => e.income).length,
          const {5, 12, 14, 25, 28}.contains(day) ? 1 : 0,
        );
        expect(
          rows.where((e) => e.transfer).length,
          const {5: 2, 9: 1, 18: 1}[day] ?? 0,
        );
      }
      // The monthly amount is rounded after the foreign charges are summed.
      expect(b.spent(Period.month.at(0)), 1308926);
      expect(daily.fold<int>(0, (v, d) => v + d.$2), 1308927);
    },
  );
}

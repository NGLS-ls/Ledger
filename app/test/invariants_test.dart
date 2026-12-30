import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';

void main() {
  setUp(() => setBookDay(DateTime(2028, 3, 1)));
  tearDown(() => setBookDay(sampleDay));

  // Replay one seed or a series without editing the tests:
  // flutter test --dart-define=LEDGER_SEED=1537 --dart-define=LEDGER_RUNS=12 test/invariants_test.dart
  const first = int.fromEnvironment('LEDGER_SEED', defaultValue: -1);
  const runs = int.fromEnvironment('LEDGER_RUNS', defaultValue: 1);
  final seeds = first < 0
      ? const [1537, 290228, 991015]
      : List.generate(runs.clamp(1, 100), (i) => first + i);
  for (final seed in seeds) {
    test(
      'cash flows, paired writes, calendar and categories, seed $seed',
      () => _journal(seed),
    );
    test(
      'credit, claims and instalments conserve principal, seed $seed',
      () => _settlements(seed),
    );
    test(
      'frozen purchase rates and current wallet values, seed $seed',
      () => _currencies(seed),
    );
  }

  test(
    'a single native unit on either side of half a fen rounds symmetrically',
    () {
      for (final (price, rounded) in const [
        (499999999999, 0),
        (500000000000, 1),
        (500000000001, 1),
      ]) {
        final book = LedgerBook.blank();
        book.accounts.add(Account('coin', '小额账户', 1, unit: 'BTC'));
        book.rates['BTC'] = Quote(price, '2028-03-01', '精度测试');
        expect(book.position().net, rounded);
        for (int n = 0; n < 2; n++) {
          book.add(
            Entry(
              0,
              '07:00',
              '扣款',
              rounded,
              Kind.food,
              account: 'coin',
              unit: 'BTC',
              nativeAmount: 1,
            ),
          );
        }
        expect(book.all.postedSum(Flow.expense), 2 * rounded);
        expect(book.all.sum(Flow.expense), 1);
        expect(book.balance('coin'), -1);
        expect(book.position().net, -rounded);
      }
    },
  );

  test(
    'object and JSON undo preserve an originally unpriced foreign advance',
    () {
      final book = LedgerBook.blank();
      final card = Account('usd', '旅行卡', 1000, unit: 'USD');
      book.accounts.add(card);
      final purchase = book.add(
        const Entry(
          -1,
          '09:00',
          '未折合',
          0,
          Kind.food,
          unit: 'USD',
          account: 'usd',
          nativeAmount: 1,
        ),
      );
      final claim = book.openObligation(
        name: '代垫',
        type: AccountType.advance,
        raw: 1,
        unit: 'USD',
        peer: card,
        advance: purchase,
        day: -1,
      );
      final reopened = Library.preview(Library.export(book));
      reopened.rates['USD'] = const Quote(400000, '2028-03-01', '补报价');
      reopened.restoreExpense(
        reopened.records[purchase.id]!,
        reopened.card(claim.id)!,
      );
      expect(reopened.records[purchase.id]!.hasQuote, isFalse);
      expect(
        encodeEntry(reopened.records[purchase.id]!),
        encodeEntry(purchase),
      );
    },
  );

  test('restoring an advance after a rate change preserves the original purchase exactly', () {
    final book = LedgerBook.blank();
    final card = Account('usd', '旅行卡', 1000, unit: 'USD');
    book.accounts.add(card);
    book.rates['USD'] = const Quote(7125000, '2028-02-28', '测试');
    for (var i = 0; i < 4; i++) {
      book.add(
        const Entry(
          -1,
          '09:00',
          '原支出',
          7,
          Kind.food,
          unit: 'USD',
          account: 'usd',
          nativeAmount: 1,
        ),
      );
    }
    final purchase = book.all.first;
    // Four payments of 7.125 fen are worth 28.5 fen before rounding.
    expect(book.all.sum(Flow.expense), 29);
    final claim = book.openObligation(
      name: '代垫',
      type: AccountType.advance,
      raw: 1,
      unit: 'USD',
      peer: card,
      advance: purchase,
      day: -1,
    );
    expect(book.all.sum(Flow.expense), 21);
    final reopened = Library.preview(Library.export(book));
    reopened.rates['USD'] = const Quote(8000000, '2028-03-01', '新报价');
    reopened.restoreExpense(
      reopened.records[purchase.id]!,
      reopened.card(claim.id)!,
    );
    expect(reopened.balance('usd'), 996);
    expect(reopened.all.postedSum(Flow.expense), 28);
    expect(reopened.all.sum(Flow.expense), 29);
    expect(encodeEntry(reopened.records[purchase.id]!), encodeEntry(purchase));
  });
}

// The model knows only the outside cash flow (+income, -cost or -fee)
// and an optional amount moved between two purses. It never reads the
// recorded amounts, reversals, categories or date buckets to build expected values.
typedef _Event = ({
  int day,
  String source,
  int external,
  int moved,
  String target,
  String root,
});

void _journal(int seed) {
  final random = Random(seed);
  const opening = {'bank': 75000, 'cash': 4000, 'credit': -6000};
  final ids = opening.keys.toList();
  var book = LedgerBook.blank();
  for (final a in opening.entries) {
    book.accounts.add(
      Account(
        a.key,
        a.key,
        a.value,
        type: a.key == 'credit' ? AccountType.credit : AccountType.pocket,
      ),
    );
  }
  book.categories.add(Category('lunch', '午餐', Kind.food, parent: 'food'));
  final due = book.add(
    const Entry(
      1,
      '08:30',
      '预约扣款',
      337,
      Kind.home,
      flow: Flow.planned,
      repeat: Repeat.weekly,
      limit: 3,
      account: 'bank',
      auto: true,
    ),
  );
  final events = <String, _Event>{};
  final balances = Map.of(opening);
  var net = opening.values.reduce((a, b) => a + b);
  void bookEvent(_Event e, int direction) {
    balances[e.source] =
        balances[e.source]! + direction * (e.external - e.moved);
    if (e.moved != 0) {
      balances[e.target] = balances[e.target]! + direction * e.moved;
    }
    net += direction * e.external;
  }

  // Compare civil fields using UTC dates. The ledger uses offsets relative
  // to the user's local date and has separate membership and prefix indexes.
  DateTime date(int day) => DateTime.utc(2028, 3, 1 + day);
  void verify(int step, int anchor) {
    final why = 'seed $seed, operation $step, day $anchor';
    expect({for (final id in ids) id: book.balance(id)}, balances, reason: why);
    final position = book.position();
    expect(position.net, net, reason: why);
    expect(position.assets - position.debts, net, reason: why);
    expect(
      book.records.length,
      events.length +
          events.values.where((e) => e.moved != 0 && e.external != 0).length,
      reason: why,
    );
    expect(book.nextDue(book.plans[due.id]!)!.day, 1, reason: why);
    expect(
      book.forecast(book.card('bank')!, 15).finalBalance,
      balances['bank']! - 3 * 337,
      reason: why,
    );
    if (step % 12 != 0 && step != 95) return;
    final index = SpendingIndex(book.all);
    final ref = date(anchor);
    for (final period in [null, Period.month, Period.year]) {
      final span = period?.at(anchor) ?? DaySpan(anchor, anchor);
      final costs = <String, int>{};
      var paid = 0, earned = 0;
      for (final e in events.values) {
        final when = date(e.day);
        final applies = period == null
            ? e.day == anchor
            : when.year == ref.year &&
                  (period == Period.year || ref.month == when.month);
        if (!applies || e.external == 0) continue;
        if (e.external > 0) {
          earned += e.external;
        } else {
          paid -= e.external;
          costs[e.root] = (costs[e.root] ?? 0) - e.external;
        }
      }
      expect(
        (index.sum(span, 0), index.sum(span, 1), index.sum(span, 2)),
        (paid, earned, earned - paid),
        reason: why,
      );
      expect(book.spent(span), paid, reason: why);
      expect(
        book.spent(span, categoryId: 'food'),
        costs['food'] ?? 0,
        reason: why,
      );
      expect(book.allocations(span), costs, reason: why);
      final rows = index.rows(span, flow: Flow.expense);
      final groups = book.groupSpending(rows, book.rootLabel);
      expect(
        {for (final g in groups) g.label: g.sum},
        {
          for (final e in costs.entries)
            (e.key == 'food' ? '餐饮' : '居家'): e.value,
        },
        reason: why,
      );
      if (period == null) {
        expect(book.on(anchor).sum(Flow.expense), paid, reason: why);
        expect(book.on(anchor).sum(Flow.income), earned, reason: why);
      }
    }
  }

  for (var step = 0; step < 96; step++) {
    final verb = random.nextInt(10);
    final prior = events.isEmpty
        ? null
        : events.keys.elementAt(random.nextInt(events.length));
    if (prior != null && verb < 2) {
      final e = events.remove(prior)!;
      final undone = book.withdraw(book.records[prior]!);
      bookEvent(e, -1);
      verify(step, e.day);
      if (verb == 0) {
        expect(book.reinstate(undone), isTrue);
        expect(book.reinstate(undone), isFalse);
        events[prior] = e;
        bookEvent(e, 1);
      }
      verify(step, e.day);
      continue;
    }

    final day = -random.nextInt(130);
    final source = ids[random.nextInt(ids.length)];
    final target =
        ids[(ids.indexOf(source) + 1 + random.nextInt(2)) % ids.length];
    final amount = random.nextInt(5000) + 1;
    final transfer = random.nextInt(3) == 0;
    final income = !transfer && random.nextInt(4) == 0;
    final food = !transfer && random.nextBool();
    final fee = transfer ? random.nextInt(31) : 0;
    final old = prior != null && verb < 5 ? book.records[prior] : null;
    final event = (
      day: day,
      source: source,
      external: transfer
          ? -fee
          : income
          ? amount
          : -amount,
      moved: transfer ? amount : 0,
      target: target,
      root: food ? 'food' : 'home',
    );
    final input = Entry(
      day,
      '08:12',
      '流水$step',
      amount,
      income
          ? Kind.pay
          : food
          ? Kind.food
          : Kind.home,
      flow: transfer
          ? Flow.transfer
          : income
          ? Flow.income
          : Flow.expense,
      account: source,
      to: transfer ? target : '',
      categoryId: food && !income ? 'lunch' : '',
    );
    final row = book.postEntry(input, previous: old, fee: fee);
    if (old != null) {
      expect(row.id, old.id);
      bookEvent(events.remove(old.id)!, -1);
      // A stale editor may not detach the new payment or its paired fee.
      expect(
        () => book.postEntry(input, previous: old, fee: fee),
        throwsFormatException,
      );
    }
    events[row.id] = event;
    bookEvent(event, 1);
    if (step % 13 == 0) {
      final portable = Library.export(book);
      book = Library.preview(portable);
      expect(Library.export(book), portable);
    }
    verify(step, day);
  }
  expect(book.postDue(start: -130, clock: DateTime(2028, 3, 1, 23, 59)), 0);
  expect(book.position().net, net);
  expect(book.postDue(start: 1, clock: DateTime(2028, 3, 16, 8, 30)), 3);
  expect(book.postDue(start: 1, clock: DateTime(2028, 3, 16, 8, 30)), 0);
  expect(book.position().net, net - 3 * 337);
  expect(book.balance('bank'), balances['bank']! - 3 * 337);
  expect(book.nextDue(book.plans[due.id]!), isNull);
  final once = book.records.values.singleWhere((e) => e.day == 1);
  final undone = book.withdraw(once);
  book = Library.preview(Library.export(book));
  expect(book.nextDue(book.plans[due.id]!)!.day, 1);
  expect(book.postDue(start: 1, clock: DateTime(2028, 3, 16, 23)), 0);
  expect(book.position().net, net - 2 * 337);
  expect(book.reinstate(undone), isTrue);
  expect(book.position().net, net - 3 * 337);
  expect(book.nextDue(book.plans[due.id]!), isNull);
}

// Principal is internal. Only the fee leaves the system. Exercise both signs,
// partial prepayment, linked undo, a write-off, and the last uneven instalment.
void _settlements(int seed) {
  final random = Random(seed);
  for (final type in [
    AccountType.loan,
    AccountType.advance,
    AccountType.debt,
    AccountType.installment,
  ]) {
    var book = LedgerBook.blank();
    var cash = Account('a', '账户', 100000);
    book.accounts.add(cash);
    final sign = type == AccountType.loan || type == AccountType.advance
        ? 1
        : -1;
    final periods = 3 + random.nextInt(6);
    final principal = (50 + random.nextInt(400)) * periods + periods - 1;
    var account = book.openObligation(
      name: '往来',
      type: type,
      unit: 'CNY',
      raw: principal,
      peer: cash,
      day: -50,
    );
    var left = principal, fees = 0;
    final plan = book.arrange(account, cash, start: -30, periods: periods);
    final epoch = DateTime.utc(2028, 3, 1);
    final expectedDates = [
      for (int i = 0; i < periods; i++)
        DateTime.utc(2028, i + 2, 0).difference(epoch).inDays,
    ];
    expect(book.upcoming(-30, 365).map((e) => e.day), expectedDates);
    void verify() {
      final why = 'seed $seed, $type, remaining $left';
      expect(book.balance(cash.id), 100000 - sign * left - fees, reason: why);
      expect(book.balance(account.id), sign * left, reason: why);
      expect(book.outstanding(account), left, reason: why);
      expect(book.principalActivity(account), (
        total: principal,
        paid: principal - left,
        writtenOff: 0,
        adjusted: 0,
      ), reason: why);
      expect(book.all.sum(Flow.income), 0, reason: why);
      expect(book.all.sum(Flow.expense), fees, reason: why);
      expect(book.position().net, 100000 - fees, reason: why);
      final visible = book.upcoming(-30, 365);
      expect(
        visible.fold<int>(0, (total, e) => total + e.raw),
        left,
        reason: why,
      );
      expect(book.forecast(cash, 365).finalBalance, 100000 - fees, reason: why);
      // Separate monthly windows must reserve exactly the same principal
      // as the full projection, even after earlier charges were reversed.
      for (final day in expectedDates) {
        expect(
          book.upcoming(day, day).map((e) => e.raw),
          visible.where((e) => e.day == day).map((e) => e.raw),
          reason: why,
        );
      }
    }

    verify();
    var index = 0;
    while (left > 0) {
      final due = book.nextDue(book.plans[plan.id]!)!;
      final short = index == 0;
      final amount = short ? 1 + random.nextInt(due.raw - 1) : due.raw;
      final cost = random.nextInt(8) + 1;
      expect(
        () => book.settle(account, cash, left + 1, fee: cost),
        throwsFormatException,
      );
      final posted = book.settle(
        account,
        cash,
        amount,
        fee: cost,
        due: due,
        day: 0,
        time: '09:30',
      );
      left -= amount;
      fees += cost;
      verify();
      if (!short) {
        expect(
          () => book.settle(account, cash, amount, due: due),
          throwsFormatException,
        );
      }
      if (index == 1) {
        final reversed = book.withdraw(posted.first);
        expect(reversed.length, 2);
        left += amount;
        fees -= cost;
        verify();
        expect(book.reinstate(reversed), isTrue);
        left -= amount;
        fees += cost;
        verify();
        book = Library.preview(Library.export(book));
        account = book.card(account.id)!;
        cash = book.card('a')!;
        verify();
        if (sign == 1) {
          final writeOff = book.writeOffClaim(account);
          expect(book.principalActivity(account).writtenOff, left);
          expect(book.position().net, 100000 - fees - left);
          expect(book.balance(cash.id), 100000 - fees - left);
          expect(book.all.sum(Flow.expense), fees);
          expect(book.nextDue(book.plans[plan.id]!), isNull);
          book.reverseWriteOff(account, writeOff);
          verify();
        }
      }
      index++;
      expect(index, lessThanOrEqualTo(periods + 1));
    }
    expect(book.principalActivity(account).paid, principal);
    expect(book.paymentPlan(account), isNull);
  }
}

// Independent decimal grid, one trillion ticks to a fen. A JPY unit, USD
// cent or BTC satoshi marked at a micro-yuan quote contributes respectively
// 10^8, 10^6 or one tick per micro-yuan. Round by inspecting the next digit.
BigInt _ticks(String code, int native, int quote) {
  const multiplier = {'USD': 1000000, 'JPY': 100000000, 'BTC': 1};
  return BigInt.from(native) *
      BigInt.from(quote) *
      BigInt.from(multiplier[code]!);
}

int _round(BigInt ticks) {
  final digits = ticks.abs().toString().padLeft(13, '0');
  final end = digits.length - 12;
  final whole = int.parse(digits.substring(0, end));
  return ticks.sign * (whole + (digits.codeUnitAt(end) >= 53 ? 1 : 0));
}

void _currencies(int seed) {
  final random = Random(seed);
  var book = LedgerBook.blank();
  const prices = {
    'USD': [7125000, 7549000, 7041000, 7499999, 7500001],
    'JPY': [45000, 44999, 45001, 41000, 43000],
    'BTC': [
      420000000000,
      321234567891,
      499999999999,
      500000000000,
      500000000001,
    ],
  };
  final units = prices.keys.toList();
  final latest = <String, int>{};
  final wallets = {'USD': 50000, 'JPY': 20000, 'BTC': 1000000};
  for (final pair in wallets.entries) {
    book.accounts.add(Account(pair.key, pair.key, pair.value, unit: pair.key));
  }
  final expenses = <int, BigInt>{};
  var posted = 0, earned = BigInt.zero;
  void expense(int day, BigInt value) {
    posted += _round(value);
    expenses[day] = (expenses[day] ?? BigInt.zero) + value;
  }

  for (int step = 0; step < 75; step++) {
    if (step % 5 == 0) {
      for (final code in units) {
        latest[code] = prices[code]![random.nextInt(prices[code]!.length)];
        book.rates[code] = Quote(latest[code]!, '2028-03-01', '本地测试');
      }
      book.touch();
    }
    final day = -random.nextInt(90);
    final code = units[random.nextInt(units.length)];
    final n = 1 + random.nextInt(130);
    final expected = _ticks(code, n, latest[code]!);
    final transfer = step % 9 == 0;
    final income = !transfer && step % 4 == 1;
    final target = units[(units.indexOf(code) + 1) % units.length];
    final received = 1 + random.nextInt(200);
    final fee = transfer ? 1 + random.nextInt(5) : 0;
    final row = book.postEntry(
      Entry(
        day,
        '07:00',
        '模拟记账',
        book.convert(n, code)!,
        Kind.food,
        account: code,
        unit: code,
        nativeAmount: n,
        flow: transfer
            ? Flow.transfer
            : income
            ? Flow.income
            : Flow.expense,
        to: transfer ? target : '',
        targetUnit: transfer ? target : 'CNY',
        intoAmount: transfer ? received : null,
      ),
      fee: fee,
    );
    expect(row.fen, _round(expected), reason: 'seed $seed, $code, step $step');
    wallets[code] = wallets[code]! + (income ? n : -n) - fee;
    if (transfer) {
      wallets[target] = wallets[target]! + received;
      expense(day, _ticks(code, fee, latest[code]!));
    } else if (income) {
      earned += expected;
    } else {
      expense(day, expected);
    }
    if (step % 17 == 0) book = Library.preview(Library.export(book));
    final why = 'seed $seed, $code, step $step';
    expect(book.all.postedSum(Flow.expense), posted, reason: why);
    expect(
      book.all.sum(Flow.expense),
      _round(expenses.values.reduce((a, b) => a + b)),
      reason: why,
    );
    expect(book.all.sum(Flow.income), _round(earned), reason: why);
    expect(
      {for (final id in units) id: book.balance(id)},
      wallets,
      reason: why,
    );
    final walletMark = units
        .map((id) => _ticks(id, wallets[id]!, latest[id]!))
        .reduce((a, b) => a + b);
    expect(book.position().net, _round(walletMark), reason: why);
    final last30 = expenses.entries
        .where((e) => e.key >= -29)
        .fold(BigInt.zero, (a, e) => a + e.value);
    expect(
      SpendingIndex(book.all).total(-29, 0, 0),
      _round(last30),
      reason: why,
    );
  }
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/services.dart';

// Exercise the production HTTP client with one public GET per enabled source.
// Independent switches keep a provider outage from hiding the other's result.
// No device, storage, credentials or account information is consulted.
void main() {
  const fiat = bool.fromEnvironment('LEDGER_LIVE_FIAT');
  const coins = bool.fromEnvironment('LEDGER_LIVE_COINS');

  test(
    'ExchangeRate-API supplies CNY-based fiat quotes',
    () => verifyProvider(Online.fiat),
    skip: fiat ? false : 'Opt in with --dart-define=LEDGER_LIVE_FIAT=true',
  );
  test(
    'CoinGecko supplies public CNY digital-asset prices without a key',
    () => verifyProvider(Online.coins),
    skip: coins ? false : 'Opt in with --dart-define=LEDGER_LIVE_COINS=true',
  );
}

Future<void> verifyProvider(Online source) async {
  final fiat = source == Online.fiat;
  final code = fiat ? 'USD' : 'BTC';
  final manual = fiat ? 'EUR' : 'ETH';
  final other = fiat ? 'BTC' : 'USD';
  final unit = fiat ? 100 : 100000000;
  final original = fiat ? 7000000 : 320000000000;
  final book = LedgerBook.blank();
  book.rates.addAll({
    code: Quote(original, '2025-01-01', 'fixture'),
    manual: const Quote(8100000, '2025-01-01', 'fixture', manual: true),
    other: const Quote(12000000, '2025-01-01', 'fixture'),
  });
  book.options['cached.$code'] = {
    'micros': original,
    'date': '2025-01-01',
    'from': 'fixture',
  };
  book.accounts.add(Account('test', 'Fixture', 2 * unit, unit: code));
  final expense = book.add(
    Entry(
      0,
      '09:45',
      'Test',
      original ~/ 10000,
      Kind.food,
      account: 'test',
      nativeAmount: unit,
      unit: code,
    ),
  );
  final previous = Map<String, Quote>.of(book.rates);
  final revision = book.revision;
  final metadata = jsonEncode(book.options);
  final online = OnlineServices(<String, dynamic>{})..setAllowed(source, true);
  addTearDown(online.close);

  void unchangedTransactions() {
    expect(book.records.values.single, same(expense));
    expect(book.balance('test'), unit);
    expect(book.records.values.single.fen, original ~/ 10000);
    expect(book.rates[manual], same(previous[manual]));
    expect(book.rates[other], same(previous[other]));
  }

  late final int count;
  try {
    count = await online.update(source, book, manual: true);
  } on ServiceFailure catch (error) {
    unchangedTransactions();
    expect(book.revision, revision);
    expect(book.rates, previous);
    final after = Map<String, dynamic>.of(book.options)
      ..remove('attempt.${source.name}');
    expect(jsonEncode(after), metadata);
    // Leave the test red on a real outage while labelling the rollback result.
    fail(
      '${source.origin} unavailable: ${error.message}. Cached prices, manual '
      'rate, posted amounts, account and revision were preserved.',
    );
  }
  unchangedTransactions();
  expect(count, greaterThan(0));
  expect(book.revision, greaterThan(revision));
  expect(book.options['success.${source.name}'], isA<String>());
  expect(online.due(source, book.options), isFalse);
  final codes = fiat ? ['USD', 'JPY', 'KRW', 'MYR'] : ['BTC', 'USDT', 'SOL'];
  for (final key in [...codes, manual]) {
    final record = book.options['cached.$key'] as Json?;
    expect(record, isNotNull, reason: 'Missing $key quote');
    final q = record!['micros'] as int;
    expect(q, inInclusiveRange(1, maxUnits));
    expect(record['from'], source.origin);
    expect(DateTime.tryParse(record['date'] as String), isNotNull);
    if (key == manual) continue;
    expect(book.rate(key), q);
    final amount = parseUnits('1', places(key))!;
    expect(book.convert(amount, key), (q + 5000) ~/ 10000);
    final price = LedgerRate(book, key);
    expect(price.parse(price.display(exact: true)), q);
  }
  final selected = book.rates[code]!;
  expect(selected.from, source.origin);
  expect(book.position().net, book.convert(unit, code));
  // Public diagnostics only. No fixture content or response headers.
  // ignore: avoid_print
  print(
    '${source.origin}: $count applied, manual retained, '
    'as of ${selected.date}, 1 $code = ${LedgerRate(book, code).display(exact: true)} CNY.',
  );
}

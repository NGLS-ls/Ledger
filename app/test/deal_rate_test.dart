import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';

void main() {
  test('manual quotes round exactly once in either direction', () {
    final usd = DealRate.parse('USD', 'CNY', '7.215')!;
    expect(usd.convert(100, 'USD'), 722);
    expect(usd.convert(10000, 'CNY'), 1386);
    expect(usd.convert(1386, 'USD'), 10000);
    final whole = DealRate.parse('USD', 'JPY', '150.5')!;
    expect(whole.convert(100, 'USD'), 151);
    expect(whole.convert(151, 'JPY'), 100);
    final tiny = DealRate.parse('CNY', 'BTC', '0.000001009951')!;
    expect(tiny.convert(10000, 'CNY'), 10100);
    expect(tiny.convert(1, 'BTC'), 1);
    expect(tiny.convert(maxUnits, 'BTC'), lessThan(maxUnits));
    expect(usd.convert(maxUnits, 'USD'), isNull);
    expect(usd.convert(1, 'CNY'), isNull);
  });

  test(
    'quote syntax and denominators are bounded including backup contents',
    () {
      for (final bad in [
        '-8',
        '1e10',
        '0.0',
        '7.',
        '.',
        '07',
        '1.0000000000000',
        '100000000000000',
      ]) {
        expect(DealRate.parse('CNY', 'EUR', bad), isNull);
      }
      expect(DealRate.parse('USD', 'USD', '1'), isNull);
      expect(DealRate.parse('BAD', 'USD', '1'), isNull);
      final rate = DealRate.parse('USD', 'CNY', '7.21340')!;
      expect(DealRate.read(rate.json).caption, '1 USD = 7.21340 CNY');
      expect(() => DealRate.read(7), throwsFormatException);
      expect(
        () => DealRate.read({...rate.json, 'value': 0}),
        throwsFormatException,
      );
    },
  );

  test('the price survives a rounded swap, backup and plan conversion, never a mismatched edit', () {
    final rate = DealRate.parse('USD', 'CNY', '7.2')!;
    final e = Entry(
      0,
      '12:30',
      '换汇',
      10000,
      Kind.train,
      id: 'swap9',
      flow: Flow.transfer,
      account: 'a',
      to: 'b',
      targetUnit: 'USD',
      intoAmount: 1389,
      dealRate: rate,
    );
    final json = encodeEntry(e);
    expect(decodeEntry(json).dealRate!.caption, rate.caption);
    expect(e.copy(title: '午饭').dealRate, rate);
    expect(
      e.copy(flow: Flow.planned, plannedFlow: Flow.transfer).dealRate,
      rate,
    );
    expect(e.copy(intoAmount: 1400).dealRate, isNull);
    expect(e.copy(flow: Flow.expense).dealRate, isNull);
    expect(
      () => decodeEntry({...json, 'received': 1600}),
      throwsFormatException,
    );
    expect(
      () => decodeEntry({
        ...json,
        'dealRate': {...rate.json, 'base': 'EUR'},
      }),
      throwsFormatException,
    );
    final reverse = Entry(
      0,
      '12:30',
      '换汇',
      10001,
      Kind.train,
      id: 'swap10',
      flow: Flow.transfer,
      account: 'b',
      to: 'a',
      unit: 'USD',
      nativeAmount: 1389,
      intoAmount: 10000,
      dealRate: rate,
    );
    expect(rate.convert(1389, 'USD'), 10001);
    expect(decodeEntry(encodeEntry(reverse)).received, 10000);
  });
}

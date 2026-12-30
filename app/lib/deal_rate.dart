part of 'book.dart';

/// Agreed price for one unit of [base] in [counter]. A price belongs to
/// the transaction. It never changes the wallet's market prices or replaces
/// the two amounts actually posted to the accounts.
final class DealRate {
  const DealRate._(this.base, this.counter, this.value);
  final String base, counter, value;
  static final _syntax = RegExp(r'^(0|[1-9][0-9]{0,13})(?:\.[0-9]{1,12})?$');

  static DealRate? parse(String base, String counter, String value) {
    if (base == counter ||
        !currencies.containsKey(base) ||
        !currencies.containsKey(counter) ||
        value.length > 27 ||
        !_syntax.hasMatch(value) ||
        !value.contains(RegExp('[1-9]'))) {
      return null;
    }
    return DealRate._(base, counter, value);
  }

  factory DealRate.read(Object? item) {
    const bad = FormatException('成交价格式无效');
    if (item is! Json ||
        item['base'] is! String ||
        item['counter'] is! String ||
        item['value'] is! String) {
      throw bad;
    }
    return parse(item['base'], item['counter'], item['value']) ?? (throw bad);
  }

  Json get json => {'base': base, 'counter': counter, 'value': value};
  String get caption => '1 $base = $value $counter';
  bool covers(String from, String to) =>
      from == base && to == counter || from == counter && to == base;

  // Apply a decimal rational to minor units. Use the exact reciprocal in
  // the other direction. Round once at the destination currency boundary.
  int? convert(int raw, String from) {
    if (raw <= 0 || raw > maxUnits || (from != base && from != counter)) {
      return null;
    }
    final forward = from == base;
    final to = forward ? counter : base;
    final dot = value.indexOf('.');
    final digits = dot < 0 ? 0 : value.length - dot - 1;
    final ten = BigInt.from(10);
    final n = BigInt.parse(value.replaceFirst('.', ''));
    final d = ten.pow(digits);
    final numerator =
        BigInt.from(raw) * (forward ? n : d) * ten.pow(places(to));
    final denominator = (forward ? d : n) * ten.pow(places(from));
    final result = (numerator + denominator ~/ BigInt.two) ~/ denominator;
    return result > BigInt.zero && result <= BigInt.from(maxUnits)
        ? result.toInt()
        : null;
  }

  bool matches(Entry entry) =>
      entry.transfer &&
      covers(entry.unit, entry.targetUnit) &&
      // The swap button exchanges the two booked amounts exactly, even
      // when reversing a rounded amount would cost the sender a cent.
      (convert(entry.raw, entry.unit) == entry.received ||
          convert(entry.received, entry.targetUnit) == entry.raw);
}

part of 'book.dart';

// Amount in minor units before rounding. A stored value always supplements
// (and rounds back to) the corresponding integer. Account movements, fee
// reversals and payment identities continue to use the posted integers.
final class ExactMinor {
  const ExactMinor._(this._n, this._d);
  final BigInt _n, _d;
  static final _scale = BigInt.from(10).pow(208);

  // Only fractional values need extra storage. Keep individual fractions
  // exact, including cross rates with non-terminating decimal expansions.
  static ExactMinor? fromRatio(BigInt n, BigInt d) {
    if (d <= BigInt.zero) throw const FormatException('换算精度无效');
    if (n.remainder(d) == BigInt.zero) return null;
    final value = _reduced(n, d);
    if (value._n.abs().toString().length > 240 ||
        value._d.toString().length > 220) {
      throw const FormatException('换算精度超出范围');
    }
    return value;
  }

  static ExactMinor _whole(int amount) =>
      ExactMinor._(BigInt.from(amount), BigInt.one);
  static ExactMinor _reduced(BigInt n, BigInt d) {
    if (d == BigInt.one) return ExactMinor._(n, d);
    final gcd = n.gcd(d);
    return ExactMinor._(n ~/ gcd, d ~/ gcd);
  }

  // Avoid an unbounded denominator if a large import has thousands of
  // unrelated inverse rates. This limit affects running sums only. 208
  // decimal places cover two export literals and the largest unit shift.
  ExactMinor _combine(ExactMinor other, {bool subtract = false}) {
    final right = subtract ? -other._n : other._n;
    if (_n == BigInt.zero) return ExactMinor._(right, other._d);
    if (right == BigInt.zero) return this;
    if (_d == other._d) return ExactMinor._(_n + right, _d);
    final gcd = _d.gcd(other._d);
    final a = other._d ~/ gcd, b = _d ~/ gcd;
    final n = _n * a + right * b, d = _d * a;
    if (d.bitLength <= 2048) return ExactMinor._(n, d);
    final abs = (n.abs() * _scale + d ~/ BigInt.two) ~/ d;
    return ExactMinor._(n.isNegative ? -abs : abs, _scale);
  }

  ExactMinor _shift(int amount) =>
      ExactMinor._(_n + BigInt.from(amount) * _d, _d);
  int get rounded => _roundedRatio(_n, _d);
  String get _encoded => '$_n/$_d';
}

final _fractionText = RegExp(r'^-?[1-9][0-9]{0,239}/[1-9][0-9]{0,219}$');
ExactMinor? _readExact(
  Json item,
  String key,
  int rounded, {
  bool opening = false,
}) {
  if (!item.containsKey(key)) return null;
  final text = item[key];
  const error = FormatException('换算精度与金额不一致');
  if (text is! String || text.length > 462 || !_fractionText.hasMatch(text)) {
    throw error;
  }
  final parts = text.split('/');
  final value = ExactMinor.fromRatio(
    BigInt.parse(parts.first),
    BigInt.parse(parts.last),
  );
  if (value == null ||
      value._encoded != text ||
      value.rounded != rounded ||
      (opening
          ? value._shift(-rounded)._n.abs() * BigInt.from(1000000) > value._d
          : value._n <= BigInt.zero)) {
    throw error;
  }
  return value;
}

void _validatePrecision(Entry entry) {
  final advance =
      entry.flow == Flow.transfer && entry.link.startsWith('advance:');
  if (entry.settleCny &&
      (!entry.planned ||
          entry.intent != Flow.expense ||
          entry.account.isEmpty ||
          !canBillInCny(entry.unit))) {
    throw const FormatException('人民币结算仅适用于外币周期支出');
  }
  if (entry.billPrice case final price?) {
    if (entry.flow != Flow.expense && !advance ||
        entry.unit != 'CNY' ||
        entry.occurrence.isEmpty ||
        !canBillInCny(price.unit) ||
        price.raw <= 0 ||
        price.raw > maxUnits) {
      throw const FormatException('账单原价无效');
    }
  }
  if (entry.dealRate?.matches(entry) == false) {
    throw const FormatException('成交价与转账金额不一致');
  }
  final value = entry.exactCny, destination = entry.exactReceived;
  // An advance temporarily replaces an expense. Its frozen valuation
  // travels with the linked transfer, but is never counted while on loan.
  if (value != null &&
      ((!entry.counts && !advance) ||
          entry.unit == 'CNY' ||
          !entry.hasQuote ||
          value._n <= BigInt.zero ||
          value.rounded != entry.fen)) {
    throw const FormatException('折算金额不一致');
  }
  if (destination != null &&
      (entry.flow != Flow.transfer ||
          entry.unit == entry.targetUnit ||
          destination._n <= BigInt.zero ||
          destination.rounded != entry.received)) {
    throw const FormatException('到账金额不一致');
  }
}

// Common path stays integer-only. Rounding the residual separately is
// incorrect at negative half cents, so always round the combined value.
final class FenTotal {
  FenTotal();
  FenTotal._(this._posted, this._tail);
  int _posted = 0;
  ExactMinor? _tail;

  void add(Entry e, {bool subtract = false, LedgerBook? reporting}) {
    if (reporting != null && reporting.base != 'CNY') {
      final amount = reporting._postedAmount(e);
      if (amount != null) {
        _tail = (_tail ?? ExactMinor._whole(0))._combine(
          amount,
          subtract: subtract,
        );
      }
      return;
    }
    _posted += subtract ? -e.fen : e.fen;
    final exact = e.exactCny;
    if (exact == null || !e.counts) return;
    final tail = exact._shift(-e.fen);
    _tail = (_tail ?? ExactMinor._whole(0))._combine(tail, subtract: subtract);
  }

  int get value => _tail?._shift(_posted).rounded ?? _posted;
  FenTotal copy() => FenTotal._(_posted, _tail);

  ExactMinor? _tailSince(FenTotal prefix) {
    final before = prefix._tail;
    // Copies share immutable tails until a fractional posting occurs.
    if (identical(_tail, before)) return null;
    if (before == null) return _tail;
    return (_tail ?? ExactMinor._whole(0))._combine(before, subtract: true);
  }

  // Keep the unrounded difference for further operations, such as
  // subtracting a second range. Never mutate a cached prefix.
  FenTotal minus(FenTotal other) =>
      FenTotal._(_posted - other._posted, _tailSince(other));

  int since(FenTotal prefix) {
    final diff = _posted - prefix._posted;
    return _tailSince(prefix)?._shift(diff).rounded ?? diff;
  }

  int inBase(LedgerBook book) {
    if (book.base == 'CNY') return value;
    final exact = _tail?._shift(_posted);
    if (exact == null) return book.inBase(_posted);
    return book._valuation(exact, 'CNY', book.base)?.rounded ?? value;
  }
}

int preciseSum(Iterable<Entry> rows, {bool net = false}) {
  final total = FenTotal();
  for (final e in rows) {
    total.add(e, subtract: net && !e.income);
  }
  return total.value;
}

extension _PostingPrecision on LedgerBook {
  // An edited title or date must not reprice a historic purchase. A legacy
  // row with no tail stays that way even if today's quote rounds identically.
  Entry _pricePosting(Entry next, {Entry? previous}) {
    if (previous != null &&
        (next.exactCny != null || next.exactReceived != null)) {
      _validatePrecision(next);
    }
    final same =
        previous != null &&
        previous.unit == next.unit &&
        previous.raw == next.raw &&
        previous.fen == next.fen;
    if (same &&
        next.counts &&
        (previous.counts || previous.link.startsWith('advance:'))) {
      return next.copy(
        exactCny: previous.exactCny,
        quoted: previous.hasQuote,
        bookedRates: previous.bookedRates,
        resetRates: true,
      );
    }
    if (same &&
        next.flow == Flow.transfer &&
        previous.flow == Flow.transfer &&
        previous.targetUnit == next.targetUnit &&
        previous.received == next.received) {
      return next.copy(
        exactReceived: previous.exactReceived,
        bookedRates: previous.bookedRates,
        resetRates: true,
      );
    }
    final ratesAtPosting = next.counts || next.flow == Flow.transfer
        ? _captureRates()
        : null;
    final e = _freezeQuote(
      identical(next.bookedRates, ratesAtPosting)
          ? next
          : next.copy(bookedRates: ratesAtPosting, resetRates: true),
    );
    if (!e.counts || e.unit == 'CNY' || !e.hasQuote || e.exactCny != null) {
      return e;
    }
    final rate = rates[e.unit];
    if (rate == null) return e;
    final price = rate.exactMicros ?? ExactMinor._whole(rate.micros);
    final value = ExactMinor.fromRatio(
      BigInt.from(e.raw) * price._n * BigInt.from(100),
      price._d * BigInt.from(1000000) * BigInt.from(10).pow(places(e.unit)),
    );
    return value != null && value.rounded == e.fen
        ? e.copy(exactCny: value)
        : e;
  }
}

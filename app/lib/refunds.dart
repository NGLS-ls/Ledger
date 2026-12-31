part of 'book.dart';

/// A refund is a signed expense on its settlement day. Wallet movement,
/// booked amounts and the budget index then agree without special UI sums.
extension Refunds on LedgerBook {
  void _indexRefund(Entry row) {
    if (row.refundOf case final id?) {
      (_refunds[id] ??= []).add(row);
    }
  }

  bool ordinaryPurchase(Entry e) =>
      e.flow == Flow.expense &&
      e.raw > 0 &&
      e.link.isEmpty &&
      e.occurrence.isEmpty &&
      e.billPrice == null &&
      e.unit == 'CNY' &&
      card(e.account)?.type.receivableOrDebt != true;
  bool compatiblePurchase(Entry old, Entry next) =>
      ordinaryPurchase(next) && old.raw == next.raw && old.day == next.day;
  bool hasRefunds(Entry e) => _refunds.containsKey(e.id);
  List<Entry> refundsOf(Entry e) =>
      List.unmodifiable(_refunds[e.id] ?? const <Entry>[]);
  int refunded(String id, {Set<String> except = const {}}) =>
      (_refunds[id] ?? const <Entry>[]).fold<int>(
        0,
        (sum, row) => except.contains(row.id) ? sum : sum - row.raw,
      );
  Entry refund(
    Entry purchase,
    int amount, {
    required int day,
    required String time,
    required String account,
  }) {
    if (!identical(records[purchase.id], purchase) ||
        !ordinaryPurchase(purchase) ||
        day < purchase.day ||
        day > 0 ||
        amount <= 0 ||
        amount > purchase.raw - refunded(purchase.id)) {
      throw const FormatException('请检查退款日期与金额');
    }
    return postEntry(
      Entry(
        day,
        time,
        purchase.title,
        -amount,
        purchase.kind,
        account: account,
        categoryId: purchase.categoryId,
        subtype: purchase.subtype,
        excludeBudget: purchase.excludeBudget,
        link: 'refund:${purchase.id}',
      ),
    );
  }
}

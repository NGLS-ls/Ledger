part of 'book.dart';

/// Similarity asks for review. Only a known source can suppress a replay.
class ReceiptMatch {
  const ReceiptMatch(this.entry, this.reason);
  final Entry entry;
  final String reason;
  static int minute(String time) {
    final t = time.split(':');
    return (int.tryParse(t.first) ?? 0) * 60 + (int.tryParse(t.last) ?? 0);
  }

  static final _suffix = RegExp(r'[\(（][^\)）]*[\)）]$');
  static String merchant(String title) =>
      title.trim().replaceFirst(_suffix, '').trim().toLowerCase();
  static ReceiptMatch? find(
    LedgerBook book,
    Entry row, {
    bool cautious = false,
    Iterable<Entry>? candidates,
  }) {
    final clock = minute(row.time), name = merchant(row.title);
    ReceiptMatch? weak;
    for (final item
        in candidates ??
            [row.day, row.day - 1, row.day + 1].expand(book.postedOn)) {
      if (!item.counts ||
          item.flow != row.flow ||
          item.unit != row.unit ||
          item.raw != row.raw) {
        continue;
      }
      final gap = ((row.day - item.day) * 1440 + clock - minute(item.time))
          .abs();
      final same = name.isNotEmpty && name == merchant(item.title);
      if (same && gap <= 2) {
        if (item.account.isNotEmpty &&
            row.account.isNotEmpty &&
            item.account != row.account) {
          weak = ReceiptMatch(item, '账户不同');
          continue;
        }
        return ReceiptMatch(item, gap == 0 ? '同一时间 · 同额' : '同商家 · 相隔 $gap 分钟');
      }
      if (cautious && (gap <= 10 || same && item.day == row.day)) {
        weak ??= ReceiptMatch(item, same ? '同日 · 同商家' : '时间相近 · 同额');
      }
    }
    return weak;
  }
}

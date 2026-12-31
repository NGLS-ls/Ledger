import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/statement_import.dart';

void main() {
  setUp(() => setBookDay(sampleDay));
  test('two payments can survive review, reopen and import replay', () {
    final b = LedgerBook.blank()
      ..accounts.addAll([Account('a', '卡甲', 10000), Account('b', '卡乙', 10000)]);
    const csv =
        '交易时间,交易对方,收/支,金额,账户\n2026-12-29 09:03:04,咖啡店,支出,9.90,卡甲\n2026-12-29 09:03:56,咖啡店,支出,9.90,卡乙';
    final p = StatementPreview.read(b, csv);
    expect(p.conflicts.single.match.reason, '账户不同');
    p.conflicts.single.keep = true;
    p.resolve();
    expect(p.book.balance('a'), 9010);
    expect(p.book.balance('b'), 9010);
    expect(b.records, isEmpty);
    final replay = StatementPreview.read(decodeBook(encodeBook(p.book)), csv);
    expect(replay.duplicates, 2);
    expect(replay.conflicts, isEmpty);
  });
  test('reviewing a match preserves the original and avoids replay', () {
    final b = LedgerBook.blank();
    b.postEntry(
      const Entry(0, '09:03', '咖啡店', 990, Kind.coffee, account: '', note: '原始'),
    );
    const csv = '交易时间,交易对方,收/支,金额\n2026-12-29 09:04,咖啡店（东门店）,支出,9.90';
    final p = StatementPreview.read(b, csv);
    expect(p.conflicts.length, 1);
    p.resolve();
    expect(p.book.records.values.single.note, '原始');
    expect(
      StatementPreview.read(decodeBook(encodeBook(p.book)), csv).conflicts,
      isEmpty,
    );
  });
}

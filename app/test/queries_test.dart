import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'book_test.dart' show basic, item;
import 'overview_test.dart' show boot;
import 'posting_test.dart' show tap;

void main() {
  setUp(() => setBookDay(sampleDay));
  test('exact minor units, merchant notes, dates, accounts, ranges, and hidden mode', () {
    final b = basic();
    b.add(item(850).copy(title: '午饭 A', note: '校内'));
    b.add(item(850, day: -1).copy(title: '午饭 B'));
    b.add(item(1850).copy(title: 'Tea'));
    b.add(item(850, day: 1, flow: Flow.planned));
    final search = FinderIndex(b);
    expect(search.filter('8.50').actual.sum(Flow.expense), 1700);
    expect(search.filter('8.50').pending.length, 1);
    expect(search.filter('午饭 b').single.fen, 850);
    expect(search.filter('校内 8.5').single.title, '午饭 A');
    expect(search.filter('昨天 8.5').single.day, -1);
    expect(search.filter('2026-12-28').length, 1);
    expect(search.filter('>8.50').single.title, 'Tea');
    expect(search.filter('8.50', hide: true), isEmpty);
  });
  test('local questions use ledger dates and never export chats', () {
    final b = LedgerBook();
    final q = b.answer('这个月花了多少？');
    expect(q.rows.length, 75);
    expect(q.text, contains('5,383.50'));
    expect(q.text, contains('12,800.00'));
    expect(q.text, contains('7,416.50'));
    expect(b.answer('预算还剩多少？').text, contains('2,616.50'));
    expect(b.answer('怎么备份？').action, '数据与备份');
    expect(b.answer('这个月花了多少？', hidden: true).rows, isEmpty);
    expect(b.answer('本月咖啡花了多少钱？').rows.single.fen, 1850);
    expect(b.answer('这周的地铁').rows.sum(Flow.expense), 1000);
    b.options['questions'] = [
      {'ask': 'private'},
    ];
    expect(Library.export(b), isNot(contains('private')));
  });
  testWidgets(
    'the local assistant links back to source rows and clears history',
    (t) async {
      await boot(t);
      await tap(t, Icons.search_rounded);
      await t.enterText(find.byKey(const Key('global-query')), '6');
      await t.pumpAndSettle();
      expect(find.textContaining('流水 25 笔'), findsOneWidget);
      await t.enterText(find.byKey(const Key('global-query')), '');
      await t.pumpAndSettle();
      await tap(t, '问助手');
      await tap(t, '这个月花了多少？');
      expect(find.text('查看 75 笔'), findsOneWidget);
      await tap(t, '查看 75 笔');
      expect(find.text('相关流水'), findsOneWidget);
      await tap(t, Icons.close_rounded);
      await tap(t, Icons.delete_outline_rounded);
      await tap(t, '清空');
      expect(find.text('查看 75 笔'), findsNothing);
    },
  );
}

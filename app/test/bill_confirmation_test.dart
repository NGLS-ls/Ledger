import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart';
import 'package:ledger/storage.dart';

import 'bills_test.dart' show by, hit, pop;
import 'overview_test.dart' show boot;

dynamic host(WidgetTester t) => t.state(find.byType(Overview));
Future<void> ticket(WidgetTester t, int day) async {
  host(t).settle(day);
  await t.pumpAndSettle();
  await hit(t, by('deck'));
}

void main() {
  setUp(() => setBookDay(sampleDay));
  testWidgets(
    'one debit pins the receipt even after the transient message is gone',
    (t) async {
      await boot(t, classic: true);
      final b = host(t).book as LedgerBook;
      final p = b.plans.values.singleWhere((e) => e.title == 'X 订阅');
      final first = b.nextDue(p)!;
      final before = (b.balance(p.account), b.records.length);
      expect(first.day, 6);
      await ticket(t, first.day);
      await hit(t, find.text('标记已扣'));
      await t.pump(const Duration(seconds: 8));
      await t.pumpAndSettle();
      expect(find.text('撤销'), findsNothing);
      expect(find.text('撤销已扣'), findsOneWidget);
      expect(find.text('标记已扣'), findsNothing);
      expect(find.text('1月4日  周一'), findsOneWidget);
      expect(find.textContaining('下次扣款 2月4日'), findsOneWidget);
      expect(find.text('跳过本期'), findsNothing);
      final next = b.nextDue(p)!;
      expect(
        (b.balance(p.account), b.records.length),
        (before.$1 - 1940, before.$2 + 1),
      );
      final reopened = Library.preview(Library.export(b));
      expect(reopened.nextDue(reopened.plans[p.id]!)!.day, next.day);
      expect(reopened.balance(p.account), before.$1 - 1940);
      await hit(t, find.text('撤销已扣'));
      expect(find.text('标记已扣'), findsOneWidget);
      expect(find.textContaining('下次扣款 1月4日'), findsOneWidget);
      expect(b.linked.containsKey(next.occurrenceKey), isFalse);
      expect((b.balance(p.account), b.records.length), before);
      final restored = Library.preview(Library.export(b));
      expect(restored.nextDue(restored.plans[p.id]!)!.day, first.day);
      expect(restored.autoHolds, contains(first.occurrenceKey));
      expect(restored.balance(p.account), before.$1);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'F40 F41 pause and resume do not silently move undo to the next debit',
    (t) async {
      await boot(t, classic: true);
      final b = host(t).book as LedgerBook;
      final p = b.plans.values.singleWhere((e) => e.title == 'X 订阅');
      final first = b.nextDue(p)!;
      final initial = b.balance(p.account);
      await ticket(t, first.day);
      await hit(t, find.text('标记已扣'));
      final next = b.nextDue(p)!;
      await hit(t, find.text('暂停'));
      expect(b.plans[p.id]!.paused, isTrue);
      expect(find.text('已暂停'), findsWidgets);
      expect(find.text('撤销已扣'), findsOneWidget);
      await hit(t, find.text('恢复'));
      await t.pump(const Duration(seconds: 2));
      await hit(t, find.text('撤销已扣'));
      expect(b.balance(p.account), initial);
      expect(b.linked, isNot(contains(first.occurrenceKey)));
      expect(b.linked, isNot(contains(next.occurrenceKey)));
      expect(b.autoHolds, contains(first.occurrenceKey));
      expect(b.nextDue(b.plans[p.id]!)!.day, first.day);
      await pop(t);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'F40 an edited posting invalidates its stale undo without deleting the replacement',
    (t) async {
      await boot(t, classic: true);
      final h = host(t);
      final b = h.book as LedgerBook;
      final p = b.plans.values.singleWhere((e) => e.title == 'X 订阅');
      final first = b.nextDue(p)!;
      await ticket(t, first.day);
      await hit(t, find.text('标记已扣'));
      final id = b.linked[first.occurrenceKey]!;
      final old = b.records[id]!;
      final next = b.nextDue(p)!.day;
      final after = (b.balance(p.account), b.records.length);
      h.change(() => b.replace(old, old.copy(note: '改过的收据')));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
      await hit(t, find.text('撤销已扣'));
      expect(b.linked[first.occurrenceKey], id);
      expect(b.records[id]!.note, '改过的收据');
      expect(b.nextDue(p)!.day, next);
      expect((b.balance(p.account), b.records.length), after);
      expect(find.textContaining('这笔记录已修改'), findsOneWidget);
      await pop(t);
      await ticket(t, next);
      expect(find.text('标记已扣'), findsOneWidget);
      expect(find.text('撤销已扣'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'F02 F03 F04 F52 posted ticket, monthly summary and budget tag share historical USD totals',
    (t) async {
      await boot(t, classic: true);
      final h = host(t);
      final b = h.book as LedgerBook;
      h.mutate(() => b.base = 'USD');
      await t.pumpAndSettle();
      final face = t.widget<Amount>(by('ticket-value-0'));
      expect((face.unit, face.fen), ('USD', 1181));
      expect(find.text(r'$167.65'), findsWidgets);
      await hit(t, by('drawer-grip'));
      expect(find.text(r'+$3,553.15'), findsOneWidget);
      final shown = t
          .widgetList<Amount>(find.byType(Amount))
          .where((x) => x.size == 38);
      expect(shown.any((v) => v.unit == 'USD' && v.fen == 196094), isTrue);
      expect(find.text(r'$167.65'), findsWidgets);
      await hit(t, by('toggle-amounts'));
      expect(find.text(r'+$3,553.15'), findsNothing);
      expect(find.text(r'$167.65'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'F39 F40 F52 confirmed history retains its price while the forecast uses a fresh rate',
    (t) async {
      await boot(t, classic: true);
      final h = host(t);
      final b = h.book as LedgerBook;
      late Entry plan;
      h.change(() {
        b.base = 'USD';
        b.rates['USD'] = const Quote(5000000, '2026-12-01', 'A');
        plan = b.add(
          Entry(
            2,
            '10:30',
            '汇率检验',
            5000,
            Kind.food,
            account: '',
            flow: Flow.planned,
            repeat: Repeat.monthly,
          ),
        );
      });
      await t.pumpAndSettle();
      await ticket(t, 2);
      await hit(t, find.text('标记已扣'));
      h.mutate(() => b.rates['USD'] = const Quote(10000000, '2026-12-30', 'B'));
      await t.pumpAndSettle();
      expect(find.textContaining(r'$10.00  ·  1 笔'), findsOneWidget);
      expect(find.textContaining(r'≈ $5.00'), findsOneWidget);
      expect(
        t
            .widgetList<Amount>(find.byType(Amount))
            .any((v) => v.unit == 'USD' && v.fen == 1000 && v.size == 37),
        isTrue,
      );
      await t.pump(const Duration(seconds: 1));
      await hit(t, find.text('撤销已扣'));
      expect(b.nextDue(plan)!.day, 2);
      expect(find.textContaining(r'$0.00  ·  0 笔'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  for (final (kind, label, undo) in [
    (Flow.income, '标记已收', '撤销已收'),
    (Flow.expense, '标记已扣', '撤销已扣'),
    (Flow.transfer, '确认转账', '撤销转账'),
  ]) {
    testWidgets('one-off $kind still exposes undo once its schedule ends', (
      t,
    ) async {
      await boot(t, classic: true);
      final h = host(t);
      final b = h.book as LedgerBook;
      final cards = b.accounts
          .where((a) => a.unit == 'CNY' && !a.archived)
          .toList();
      final from = cards.first.id, to = cards[1].id;
      late Entry p;
      h.change(() {
        p = b.add(
          Entry(
            2,
            '08:12',
            '测试单期',
            3400,
            Kind.food,
            account: from,
            to: kind == Flow.transfer ? to : '',
            flow: Flow.planned,
            plannedFlow: kind,
          ),
        );
      });
      await t.pumpAndSettle();
      final before = (b.balance(from), b.balance(to), b.records.length);
      await ticket(t, 2);
      await hit(t, find.text(label));
      await t.pump(const Duration(seconds: 7));
      await t.pumpAndSettle();
      expect(b.records.length, before.$3 + 1);
      expect(b.nextDue(p), isNull);
      expect(find.text('已结束'), findsOneWidget);
      expect(find.text(undo), findsOneWidget);
      await hit(t, find.text(undo));
      expect((b.balance(from), b.balance(to), b.records.length), before);
      expect(b.nextDue(p)!.occurrenceKey, p.occurrenceKey);
      expect(find.text(label), findsOneWidget);
      await pop(t);
      expect(t.takeException(), isNull);
    });
  }
}

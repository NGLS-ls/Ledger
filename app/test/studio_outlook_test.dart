import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'studio_harness.dart';

Entry draft(
  int d,
  int n, {
  String account = 'A',
  String to = '',
  Flow flow = Flow.expense,
  String moment = '11:00',
}) => Entry(
  d,
  moment,
  '测试${d}_$n',
  n,
  Kind.food,
  flow: Flow.planned,
  account: account,
  to: to,
  plannedFlow: flow,
);
Future<void> title(WidgetTester t, String name) async {
  final f = find.text(name).hitTestable();
  expect(f, findsOneWidget);
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  setUp(() => setBookDay(sampleDay));
  for (final end in [30, 33, 90, 365]) {
    test(
      'settling every dated instruction on a fresh copy reproduces the $end-day projection and persisted totals',
      () {
        final original = LedgerBook.showcase();
        final start = Library.export(original);
        final f = original.outlook(end);
        final simulated = Library.preview(start);
        final actual = simulated.upcoming(firstDay, end);
        for (final e in actual) {
          final result = simulated.confirm(e, actualDay: e.day, time: e.time);
          expect(result, isNotNull, reason: e.occurrenceKey);
          expect(simulated.confirm(e), isNull);
        }
        final after = Library.preview(Library.export(simulated));
        expect(after.upcoming(firstDay, end), isEmpty);
        expect(after.position().net, f.net);
        expect(after.position().missing, f.missing);
        for (final account in f.accounts.entries) {
          expect(
            after.balance(account.key.id),
            account.value.finalBalance,
            reason: account.key.id,
          );
        }
        expect(original.records.length + actual.length, after.records.length);
        expect(original.upcoming(firstDay, end).length, actual.length);
      },
    );
  }
  test('two accounts see one internal transfer, unassigned and untracked plans never create an implicit account', () {
    final a = Account('A', '转出卡', 40000), b = Account('B', '转入卡', 60000);
    final c = Account('C', '不跟踪', 0, track: false);
    final l = LedgerBook.blank()..accounts.addAll([a, b, c]);
    final t = l.add(draft(1, 45000, to: 'B', flow: Flow.transfer));
    final pending = l.add(draft(1, 3700, account: ''));
    final other = l.add(draft(1, 6500, account: 'C'));
    l.add(draft(31, 4700, account: 'B'));
    final before = l.revision;
    final f = l.outlook(30);
    expect(f.accounts.keys, [a, b]);
    expect(f.unassigned.single.id, pending.id);
    expect(f.untracked.single.id, other.id);
    expect(f.accounts[a]!.steps.single.entry.id, t.id);
    expect(f.accounts[b]!.steps.single.entry.id, t.id);
    expect(f.accounts[a]!.minimum, -5000);
    expect(f.accounts[a]!.firstShortage, 1);
    expect(f.accounts[b]!.finalBalance, 105000);
    expect(f.net, 100000);
    expect(l.position().net, 100000);
    expect(l.balance('A'), 40000);
    expect(l.revision, before);
    expect(l.outlook(31).net, 95300);
    final posted = l.confirm(t);
    expect(posted, isNotNull);
    expect(l.confirm(t), isNull);
    expect((l.balance('A'), l.balance('B')), (-5000, 105000));
    expect(l.outlook(30).accounts[a]!.steps, isEmpty);
    expect(l.outlook(30).net, 100000);
  });
  test('first shortage follows time of day and an overdue plan remains pending only once', () {
    final a = Account('A', 'A', 40000);
    final l = LedgerBook.blank()..accounts.add(a);
    l.add(draft(-1, 2500));
    l.add(draft(1, 45000).copy(repeat: Repeat.monthly));
    l.add(draft(1, 9000, flow: Flow.income, moment: '12:00'));
    final x = l.outlook(30).accounts[a]!;
    expect(x.steps.map((e) => e.balance), [37500, -7500, 1500]);
    expect((x.lowDay, x.minimum, x.firstShortage, x.gap), (1, -7500, 1, 7500));
    final y = l.outlook(dayOffset(DateTime(2027, 1, 31))).accounts[a]!;
    expect(
      (y.lowDay, y.minimum, y.firstShortage, y.gap),
      (32, -43500, 1, 43500),
    );
    expect(l.balance('A'), 40000);
  });
  test('portfolio uses account currency, participation, archive and missing quotes', () {
    final a = Account('A', 'A', 70000),
        b = Account('B', 'B', 300)..unit = 'USD';
    final c = Account('C', 'C', 900, included: false),
        d = Account('D', 'D', 1100, archived: true);
    final l = LedgerBook.blank()..accounts.addAll([a, b, c, d]);
    l.rates.remove('USD');
    final p = l.outlook(30);
    expect(p.missing, contains('USD'));
    expect(p.net, l.position().net);
    expect(p.accounts[c]!.initial, 900);
    expect(p.accounts[d]!.initial, 1100);
    expect(p.accounts.keys, contains(b));
  });
  testWidgets(
    'G wallet to thirty-day outlook and end of next month; privacy redraws an open graph',
    (t) async {
      await bootStudio(t);
      final host = ownerOf(t);
      await go(t, 4);
      await hit(t, 'g-outlook');
      expect(find.text('预计净资产'), findsOneWidget);
      expect(find.text('到 2027.01.28'), findsOneWidget);
      await title(t, '下月底');
      expect(find.text('到 2027.01.31'), findsOneWidget);
      await t.ensureVisible(id('cash-account-支付宝'));
      await t.pumpAndSettle();
      await hit(t, 'cash-account-支付宝');
      expect(id('g-cash-curve'), findsOneWidget);
      expect(find.text('¥964.60'), findsWidgets);
      expect(find.text('¥1,842.60'), findsWidgets);
      host.change(() => host.hidden = true);
      await t.pump();
      expect(id('g-cash-curve'), findsNothing);
      expect(find.text('¥964.60'), findsNothing);
      expect(find.text('¥1,842.60'), findsNothing);
      expect(find.text('••••'), findsWidgets);
      await t.pumpAndSettle();
      await hit(t, 'cash-all');
      await t.drag(id('cash-list'), const Offset(0, 650));
      await t.pumpAndSettle();
      expect(find.text('到 2027.01.31'), findsOneWidget);
      await back(t);
      expect(host.tab, 4);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'selecting a vertex opens its occurrence; a charge and in-place undo leave the originating chart correct',
    (t) async {
      await bootStudio(t);
      final host = ownerOf(t);
      final b = host.book as LedgerBook;
      final plan = b.plans.values.singleWhere((e) => e.title == 'X 订阅');
      final before = (b.balance(plan.account), b.records.length);
      final charge = b.nextDue(plan)!;
      await go(t, 4);
      await hit(t, 'g-outlook');
      final accountKey = 'cash-account-${plan.account}';
      await t.scrollUntilVisible(
        id(accountKey),
        190,
        scrollable: find
            .descendant(of: id('cash-list'), matching: find.byType(Scrollable))
            .first,
      );
      await t.pumpAndSettle();
      await hit(t, accountKey);
      final curve = find
          .descendant(
            of: id('g-cash-curve'),
            matching: find.byType(CustomPaint),
          )
          .first;
      final dynamic graph = t.widget<CustomPaint>(curve).painter;
      final Forecast f = graph.scale.path;
      final i = f.steps.indexWhere(
        (s) => s.entry.occurrenceKey == charge.occurrenceKey,
      );
      expect(i, isNonNegative);
      final point = graph.scale.point(i, t.getSize(curve)) as Offset;
      await t.tapAt(t.getTopLeft(curve) + point);
      await t.pumpAndSettle();
      await title(t, '标记已扣');
      expect(find.text('撤销已扣'), findsOneWidget);
      expect(b.records.length, before.$2 + 1);
      expect(b.balance(plan.account), before.$1 - charge.raw);
      await title(t, '撤销已扣');
      expect((b.balance(plan.account), b.records.length), before);
      await back(t);
      expect(id('g-cash-curve'), findsOneWidget);
      expect(b.nextDue(plan)!.occurrenceKey, charge.occurrenceKey);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'narrow dark outlook allows switching horizons and inspecting timing by dragging',
    (t) async {
      await bootStudio(t, size: const Size(320, 685), night: true, scale: 1.65);
      final host = ownerOf(t);
      await go(t, 4);
      await hit(t, 'wallet-shortfall');
      expect(find.text('到 2027.01.31'), findsOneWidget);
      await title(t, '90 天');
      await t.ensureVisible(id('cash-account-支付宝'));
      await t.pumpAndSettle();
      await hit(t, 'cash-account-支付宝');
      await t.drag(id('g-cash-curve'), const Offset(-150, 3));
      await t.pumpAndSettle();
      expect(id('cash-selected-plan'), findsOneWidget);
      await back(t);
      await back(t);
      expect(host.tab, 4);
      expect(t.takeException(), isNull);
    },
  );
}

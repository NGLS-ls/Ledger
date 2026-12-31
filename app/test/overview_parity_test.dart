import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;
import 'bills_test.dart' show by, hit, pop;

dynamic stateOf(WidgetTester t) => t.state(find.byType(Overview));

Future<void> holdSearch(WidgetTester t) async {
  await t.longPress(by('dock-search'));
  await t.pumpAndSettle();
}

void main() {
  setUp(() => setBookDay(sampleDay));
  final actions = <String, Finder Function()>{
    '记支出': () => by('cat-food'),
    '记收入': () => by('cat-interest'),
    '转账': () => by('from'),
    '随手记': () => by('quick-manage'),
    '游戏充值': () => by('catalog-filter-二次元'),
    '周期账单': () => by('bill-auto'),
    '欠款': () => find.text('待还总额'),
    '问助手': () => by('assistant-query'),
    '全部设置': () => by('book-settings'),
  };
  for (final action in actions.entries) {
    testWidgets(
      'F45 F56 long press maps ${action.key} and preserves the short tap on search',
      (t) async {
        await boot(t, classic: true);
        final h = stateOf(t);
        final b = h.book as LedgerBook;
        final count = (b.records.length, b.plans.length);
        await holdSearch(t);
        expect(by('direct-actions'), findsOneWidget);
        for (final key in actions.keys) {
          expect(by('direct-$key'), findsOneWidget);
        }
        expect(by('direct-clear'), findsNothing);
        expect(find.text('记一笔支出'), findsOneWidget);
        expect(find.text('记一笔收入'), findsOneWidget);
        expect(find.text('账户之间转账'), findsOneWidget);
        await hit(t, by('direct-${action.key}'));
        expect(h.prefs['favorite'], action.key);
        await hit(t, by('dock-search'));
        expect(by('global-query'), findsOneWidget);
        await pop(t);
        await holdSearch(t);
        expect(action.value(), findsWidgets);
        expect((b.records.length, b.plans.length), count);
        await pop(t);
        expect(by('deck'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'F55 F56 cancel the shortcut chooser on a dark small phone, reset via settings',
    (t) async {
      await boot(
        t,
        classic: true,
        night: true,
        scale: 1.8,
        size: const Size(320, 640),
      );
      final h = stateOf(t);
      await holdSearch(t);
      await hit(t, by('receipt-close'));
      expect(h.prefs['favorite'], isNull);
      await holdSearch(t);
      await hit(t, by('direct-全部设置'));
      expect(h.prefs['favorite'], '全部设置');
      await holdSearch(t);
      await hit(t, by('book-settings'));
      await hit(t, by('search-hold-action'));
      expect(
        find.descendant(
          of: by('direct-全部设置'),
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsOneWidget,
      );
      await hit(t, by('direct-clear'));
      expect(h.prefs['favorite'], '');
      expect(find.text('未设置'), findsWidgets);
      await pop(t);
      await pop(t);
      await holdSearch(t);
      expect(by('direct-actions'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  for (final look in [2, 3, 4, 1]) {
    testWidgets(
      'F55 F56 classic dock style $look accepts both swipe directions and exposes a separate search',
      (t) async {
        await boot(t, classic: true, size: const Size(360, 720));
        final h = stateOf(t);
        h.change(() => h.prefs['dock'] = look);
        await t.pumpAndSettle();
        Future<void> sweep(int from, int to) async {
          final start = t.getCenter(by('tab-$from'));
          final end = t.getCenter(by('tab-$to'));
          await t.timedDragFrom(
            start,
            end - start,
            const Duration(milliseconds: 430),
          );
          await t.pumpAndSettle();
          expect(h.tab, to);
        }

        await sweep(0, 4);
        await sweep(4, 1);
        await sweep(1, 0);
        await holdSearch(t);
        expect(by('direct-actions'), findsOneWidget);
        await pop(t);
        expect(h.tab, 0);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'F03 F05 a visible card chooser reacts to concealment and keeps the two roles distinct',
    (t) async {
      await boot(t, classic: true, scale: 1.8, size: const Size(320, 640));
      final h = stateOf(t);
      await hit(t, by('drawer-grip'));
      final left = by('indicator-0');
      await Scrollable.ensureVisible(t.element(left), alignment: .4);
      await t.pumpAndSettle();
      await t.longPress(left);
      await t.pumpAndSettle();
      expect(find.text('左边这张放什么'), findsOneWidget);
      expect(find.textContaining('选了就对调'), findsOneWidget);
      expect(find.text('¥10,053.60'), findsWidgets);
      h.change(() => h.hidden = true);
      await t.pumpAndSettle();
      expect(find.text('¥10,053.60'), findsNothing);
      expect(
        find.descendant(of: by('metric-net'), matching: find.text('••••')),
        findsOneWidget,
      );
      await hit(t, by('metric-net'));
      expect(h.prefs['indicator.0'], 'net');
      expect(h.prefs['indicator.1'], 'week');
      expect(
        find.descendant(of: left, matching: find.text('账单缺口')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: by('indicator-1'), matching: find.text('本周')),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );
}

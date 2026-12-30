import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart';
import 'package:ledger/book.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;
import 'posting_test.dart' show tap;

Finder by(String name) => find.byKey(Key(name));

void main() {
  setUp(() => setBookDay(sampleDay));
  testWidgets('ticket shoulder and ruler have separate touch bands', (t) async {
    await boot(
      t,
      classic: true,
      referenceSurface: true,
      size: const Size(360, 698),
    );
    final dynamic state = t.state(find.byType(Overview));
    final rect = t.getRect(by('deck'));
    final ruler = t.getRect(by('ruler'));
    // A 645 dp usable height puts the printed top at 103.2. The
    // touchable shoulder projects 40 dp above it.
    expect(rect.top - 34, closeTo(63.2, .5));
    expect(ruler.height, 62);
    expect(ruler.top - rect.bottom, greaterThan(20));
    final grab = Offset(163, rect.top + 9);
    await t.timedDragFrom(
      grab,
      const Offset(82, 0),
      const Duration(milliseconds: 570),
    );
    await t.pumpAndSettle();
    expect(state.day, -1);
    await t.timedDragFrom(
      Offset(161, rect.bottom + 13),
      const Offset(92, 0),
      const Duration(milliseconds: 540),
    );
    await t.pumpAndSettle();
    expect(state.day, -1);
    await t.tapAt(grab);
    await t.pumpAndSettle();
    expect(find.textContaining('昨天'), findsWidgets);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('the budget card flips in both directions and long press edits', (
    t,
  ) async {
    await boot(
      t,
      classic: true,
      referenceSurface: true,
      size: const Size(360, 720),
    );
    final tag = by('budget-angle');
    final first = find.descendant(of: tag, matching: find.text('本月超了'));
    expect(first, findsOneWidget);
    await t.tap(tag);
    await t.pumpAndSettle();
    expect(first, findsOneWidget);
    expect(find.text('预算 ¥12,000'), findsOneWidget);
    await t.tap(tag);
    await t.pumpAndSettle();
    expect(find.text('剩 3 天'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    await t.longPress(tag);
    await t.pumpAndSettle();
    expect(find.textContaining('每月预算'), findsWidgets);
    final grip = by('money-close');
    await t.tap(grip, warnIfMissed: false);
    await t.pumpAndSettle();
    expect(grip, findsOneWidget);
    t.semantics.tap(find.semantics.byLabel('关闭'));
    await t.pumpAndSettle();
    expect(first, findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'the month label and eye form a single toggle, including during a flip',
    (t) async {
      await boot(
        t,
        classic: true,
        referenceSurface: true,
        size: const Size(360, 720),
      );
      final dynamic state = t.state(find.byType(Overview));
      await t.tap(by('budget-angle'));
      await t.pump(const Duration(milliseconds: 126));
      await t.tap(find.text('12月支出'));
      await t.pumpAndSettle();
      expect(state.hidden, isTrue);
      expect(state.tab, 0);
      expect(find.textContaining('12,000'), findsNothing);
      expect(find.textContaining('1,089'), findsNothing);
      await t.tap(find.byIcon(Icons.visibility_off_outlined).last);
      await t.pumpAndSettle();
      expect(state.hidden, isFalse);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'switches reuse stable tabs and evict inactive pages on memory pressure',
    (t) async {
      await boot(
        t,
        classic: true,
        referenceSurface: true,
        size: const Size(360, 745),
      );
      final dynamic state = t.state(find.byType(Overview));
      await tap(t, 1);
      final calendar = t.element(by('calendar-swipe'));
      await tap(t, 4);
      expect(by('calendar-swipe'), findsNothing);
      expect(calendar.mounted, isTrue);
      await tap(t, 1);
      expect(t.element(by('calendar-swipe')), same(calendar));
      await tap(t, 0);
      t.binding.handleMemoryPressure();
      await t.pumpAndSettle();
      expect(calendar.mounted, isFalse);
      expect(state.tab, 0);
      expect(by('deck'), findsOneWidget);
      await tap(t, 1);
      expect(by('calendar-swipe'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'fast switch cancellation keeps only the visible destination interactive',
    (t) async {
      await boot(
        t,
        classic: true,
        referenceSurface: true,
        size: const Size(360, 745),
      );
      final dynamic host = t.state(find.byType(Overview));
      for (final i in [1, 3, 4, 1, 3, 0, 4, 0]) {
        await t.tap(by('tab-$i'));
        await t.pump(const Duration(milliseconds: 48));
      }
      await t.pumpAndSettle();
      expect(host.tab, 0);
      expect(by('deck'), findsOneWidget);
      expect(by('calendar-swipe'), findsNothing);
      expect(by('bank-0'), findsNothing);
      expect(by('classic-prev'), findsNothing);
      await t.tap(by('deck'));
      await t.pumpAndSettle();
      expect(by('day-sheet'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}

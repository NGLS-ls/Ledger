import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Flow;
import 'package:ledger/main.dart';
import 'package:ledger/book.dart';

import 'overview_test.dart' show boot;

Entry bill(int day, {bool scheduled = false, Repeat repeat = Repeat.once}) =>
    Entry(
      day,
      '09:27',
      '便当',
      2500,
      Kind.food,
      account: '',
      flow: scheduled ? Flow.planned : Flow.expense,
      repeat: repeat,
    );

void main() {
  setUp(() => setBookDay(sampleDay));

  test('a blank roll has one usable sheet and no false transaction dot', () {
    final model = ReceiptRoll(LedgerBook.blank());
    expect(model.days, [0]);
    expect(model.step(0, 1), 0);
    expect(model.step(0, -1), 0);
    expect(model.hasDot(0), isFalse);
    expect(model.dateAtSlot(.9), 0);
    expect(model.slotAt(-105.12), 0);
  });

  test(
    'sparse roll is reversible, duplicate days share a slot, deletes remove it',
    () {
      final b = LedgerBook.blank();
      b.add(bill(-89));
      final first = b.add(bill(-25));
      final second = b.add(bill(-25));
      b.add(bill(8));
      final model = ReceiptRoll(b);
      expect(model.days, [-89, -25, 0, 8]);
      for (int i = 0; i <= 360; i++) {
        final slot = i / 120.0;
        expect(model.slotAt(model.dateAtSlot(slot)), closeTo(slot, .0000001));
      }
      expect(model.dateAtSlot(2.25), 2);
      expect(model.step(0, -1), -25);
      expect(model.step(8, 1), 8);
      expect(model.nearest(3.99), 0);
      expect(model.nearest(4.01), 8);
      b.remove(first);
      expect(ReceiptRoll(b).days, model.days);
      b.remove(second);
      expect(ReceiptRoll(b).days, [-89, 0, 8]);
    },
  );

  test(
    'ruler stops at both ends, archived and future records remain accessible',
    () {
      final b = LedgerBook.blank();
      final plan = b.add(bill(0, scheduled: true, repeat: Repeat.daily));
      b.add(bill(12));
      b.add(bill(-92));
      b.add(bill(-93));
      b.add(bill(-3011));
      b.add(bill(193));
      b.pausedAuto.add(plan.copy(day: 13).occurrenceKey);
      b.touch();
      final model = ReceiptRoll(b);
      expect(model.days.first, -92);
      expect(model.step(-92, -1), -92);
      expect(model.hasDot(-93), isFalse);
      expect(b.on(-93), hasLength(1));
      expect(b.on(-3011), hasLength(1));
      expect(model.hasDot(0), isTrue);
      expect(model.pendingOnly, containsAll([0, 11, 62]));
      expect(model.pendingOnly, isNot(contains(12)));
      expect(model.hasDot(12), isTrue);
      expect(model.hasDot(13), isFalse);
      expect(model.hasDot(63), isFalse);
      expect(model.days.last, 62);
      expect(model.step(62, 1), 62);
      expect(b.on(193).where((e) => !e.planned), hasLength(1));
      expect(b.on(63), isNotEmpty);
    },
  );

  test('sample tickets skip scheduled loan transfers', () {
    final roll = ReceiptRoll(LedgerBook.showcase());
    expect(roll.days.where((d) => d >= 0).take(7), [0, 3, 6, 8, 12, 14, 22]);
    expect(roll.days.first, -92);
    expect(roll.days.last, 62);
    expect(roll.step(62, -1), 61);
    expect(roll.hasDot(12), isTrue);
    expect(roll.hasDot(1), isFalse);
  });

  test(
    'only the ruler coasts while the deck stops at the next nonempty slot',
    () {
      final roll = ReceiptRoll(LedgerBook.showcase());
      const gap = 360 / 8.22;
      const stride = 226.26 * .457;
      expect(roll.releaseRuler(-281 / gap, -281 / gap / .415), -10);
      expect(roll.releaseRuler(-10 + 252 / gap, 252 / gap / .146), 6);
      final pos = roll.dateAtSlot(roll.slotAt(6) + 186 / stride);
      expect(roll.releaseTicket(6, pos, 186 / .263), 8);
      expect(roll.releaseRuler(-90, -200), -92);
      expect(roll.releaseTicket(62, 62, 2000), 62);
      expect(roll.releaseRuler(4, 0), 3);
      expect(roll.releaseRuler(4.6, 0), 6);
    },
  );

  testWidgets('reselecting overview keeps the date on the roll', (t) async {
    await boot(t, classic: true, size: const Size(360, 720));
    final dynamic state = t.state(find.byType(Overview));
    state.settle(-76);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-0')));
    await t.pumpAndSettle();
    expect(state.day, -76);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'slow upper drag crosses one gap while the scale can stop between dates',
    (t) async {
      await boot(t, classic: true, size: const Size(360, 720));
      final dynamic state = t.state(find.byType(Overview));
      final ruler = find.byKey(const Key('ruler'));
      final deck = find.byKey(const Key('deck'));
      final pointer = await t.startGesture(t.getCenter(deck));
      await pointer.moveBy(const Offset(-37, 0));
      await t.pump(const Duration(milliseconds: 100));
      expect(state.day, 1);
      expect(find.byKey(const Key('ticket-value-0')), findsOneWidget);
      await pointer.moveBy(const Offset(-46, 0));
      await t.pump(const Duration(milliseconds: 210));
      expect(state.day, 2);
      expect(find.byKey(const Key('ticket-value-3')), findsOneWidget);
      await pointer.up();
      await t.pumpAndSettle();
      expect(state.day, 3);
      await t.tap(ruler);
      await t.pumpAndSettle();
      expect(state.tab, 0);
      expect(state.day, 3);
      await t.timedDrag(
        ruler,
        const Offset(-44, 0),
        const Duration(milliseconds: 560),
      );
      await t.pumpAndSettle();
      expect(state.day, 3);
      await t.timedDrag(
        ruler,
        const Offset(-75, 0),
        const Duration(milliseconds: 660),
      );
      await t.pumpAndSettle();
      expect(state.day, 6);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'end of forecast resists swipes and mutation realigns the active receipt',
    (t) async {
      await boot(t, classic: true, size: const Size(360, 720));
      final dynamic state = t.state(find.byType(Overview));
      state.settle(62);
      await t.pumpAndSettle();
      await t.fling(find.byKey(const Key('deck')), const Offset(-94, 0), 1050);
      await t.pumpAndSettle();
      expect(state.day, 62);
      final b = state.book as LedgerBook;
      final selected = b
          .on(62)
          .where((e) => e.planned && e.settlementId == null);
      state.mutate(() {
        b.pausedAuto.addAll(selected.map((e) => e.occurrenceKey));
      });
      await t.pumpAndSettle();
      expect(state.day, 61);
      expect(state.committed, state.day);
      expect(find.byKey(const Key('ticket-value-61')), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}

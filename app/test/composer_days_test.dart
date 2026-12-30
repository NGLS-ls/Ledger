import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart';
import 'package:ledger/book.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'classic_entry_test.dart' show start, reveal;
import 'posting_test.dart' show tap, press;

void main() {
  for (final savePlan in [true, false]) {
    testWidgets(
      'subscription scheduling can be turned off and back on, save plan=$savePlan',
      (t) async {
        await start(t);
        final dynamic state = t.state(find.byType(Overview));
        final LedgerBook book = state.book;
        final plans = book.plans.keys.toSet(), rows = book.records.keys.toSet();
        await reveal(t, 'cat-cloud');
        await press(t, '19.90');
        final control = find.byKey(const Key('entry-plan'));
        final place = t.getCenter(control);
        Future<void> settings() async {
          expect(t.getCenter(control), place);
          await tap(t, const Key('entry-plan'));
        }

        Future<void> done() async {
          await t.ensureVisible(find.text('完成').last);
          await t.pumpAndSettle();
          await tap(t, '完成');
        }

        await settings();
        if (find.text('重复').evaluate().isEmpty) await tap(t, '记为计划');
        await tap(t, '重复');
        await tap(t, '每月');
        await done();
        await settings();
        await tap(t, '记为计划');
        expect(find.text('重复'), findsNothing);
        await done();
        expect(find.byKey(const Key('key-完成')), findsOneWidget);
        await settings();
        await tap(t, '记为计划');
        expect(find.text('每月'), findsWidgets);
        if (!savePlan) await tap(t, '记为计划');
        await done();
        await tap(t, Key(savePlan ? 'key-保存计划' : 'key-完成'));
        expect(book.plans.length, plans.length + (savePlan ? 1 : 0));
        expect(book.records.length, rows.length + (savePlan ? 0 : 1));
        final saved = savePlan
            ? book.plans.values.singleWhere((e) => !plans.contains(e.id))
            : book.records.values.singleWhere((e) => !rows.contains(e.id));
        expect(saved.raw, 1990);
        expect(saved.categoryId, 'cloud');
        expect(saved.repeat, savePlan ? Repeat.monthly : Repeat.once);
        expect(saved.planned, savePlan);
        if (!savePlan) {
          expect(saved.auto, false);
          expect(saved.remind, false);
        }
      },
    );
  }

  testWidgets(
    'custom day interval rejects zero and survives a draft and posting',
    (t) async {
      await start(t);
      final dynamic state = t.state(find.byType(Overview));
      final LedgerBook book = state.book;
      final before = book.plans.keys.toSet();
      await press(t, '12');
      await t.longPress(find.byKey(const Key('entry-date')));
      await t.pumpAndSettle();
      await tap(t, '记为计划');
      await tap(t, '重复');
      await t.ensureVisible(find.text('按天重复'));
      await t.pumpAndSettle();
      await tap(t, '按天重复');
      await tap(t, const Key('interval-0'));
      expect(find.text('请输入间隔天数'), findsOneWidget);
      await tap(t, const Key('interval-1'));
      await tap(t, const Key('interval-1'));
      await tap(t, '完成');
      expect(find.text('每 11 天'), findsOneWidget);
      await t.ensureVisible(find.text('完成').last);
      await t.pumpAndSettle();
      await tap(t, '完成');
      expect(find.text('计划 · 每 11 天'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(book.draft?['everyDays'], 11);
      await tap(t, '接着填');
      expect(find.text('计划 · 每 11 天'), findsOneWidget);
      await tap(t, const Key('key-保存计划'));
      final p = book.plans.values.singleWhere((e) => !before.contains(e.id));
      expect(p.everyDays, 11);
      expect(p.cycleLabel, '每 11 天');
      expect(p.occurrenceDay(2), p.day + 22);
      expect(t.takeException(), isNull);
    },
  );
}

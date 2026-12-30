import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart';
import 'package:ledger/book.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'classic_entry_test.dart' show start;
import 'posting_test.dart' show tap, press;

void main() {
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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;

Future<void> tap(WidgetTester t, dynamic key) async {
  final finder = key is int
      ? find.byKey(Key('tab-$key'))
      : key is String
      ? find.text(key).last
      : key is IconData
      ? find.byIcon(key).last
      : find.byKey(key as Key);
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<void> press(WidgetTester t, String input) async {
  for (final c in input.split('')) {
    await t.tap(find.byKey(Key('key-$c')));
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'entry keypad, receipt, repeat, edit, delete cancellation and linked balances',
    (t) async {
      await boot(t);
      await tap(t, 2);
      await press(t, '12+3');
      expect(find.text('¥15.00').hitTestable(), findsOneWidget);
      await tap(t, const Key('cat-coffee'));
      await tap(t, '完成');
      expect(find.textContaining('5,398', findRichText: true), findsWidgets);
      await tap(t, 4);
      expect(find.textContaining('14,874', findRichText: true), findsWidgets);
      await tap(t, 0);
      await tap(t, 2);
      await press(t, '12.60');
      await tap(t, '再记');
      expect(find.text('¥0.00'), findsOneWidget);
      await press(t, '0.4');
      await tap(t, '完成');
      expect(find.textContaining('5,411', findRichText: true), findsWidgets);
    },
  );
  testWidgets(
    'transfer alters net by zero, no spending entry and direction consistent',
    (t) async {
      await boot(t);
      await tap(t, 2);
      await tap(t, '转账');
      await press(t, '20');
      await tap(t, '完成');
      expect(find.textContaining('5,383', findRichText: true), findsWidgets);
      await tap(t, 4);
      expect(find.textContaining('14,889', findRichText: true), findsWidgets);
      await tap(t, '微信钱包');
      expect(find.textContaining('602.00', findRichText: true), findsWidgets);
    },
  );
  testWidgets('draft is retained after closing a partially entered expense', (
    t,
  ) async {
    await boot(t);
    await tap(t, 2);
    await press(t, '9.8+1');
    await tap(t, Icons.close_rounded);
    expect(find.text('继续填写草稿'), findsOneWidget);
    await tap(t, '继续填写草稿');
    expect(find.text('¥10.80'), findsOneWidget);
    await tap(t, '完成');
    expect(find.text('继续填写草稿'), findsNothing);
  });
  testWidgets('new card, current balance, edit amount and unbound posting', (
    t,
  ) async {
    await boot(t);
    await tap(t, 4);
    await t.tap(find.byIcon(Icons.add_rounded).first);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('card-name')), '现金 A');
    final opening = find.byKey(const Key('card-opening'));
    await t.ensureVisible(opening);
    await t.pumpAndSettle();
    await tap(t, const Key('card-opening'));
    await press(t, '200');
    await tap(t, '保存');
    final save = find.byKey(const Key('card-save'));
    await t.ensureVisible(save);
    await t.pumpAndSettle();
    await tap(t, const Key('card-save'));
    expect(find.text('现金 A'), findsOneWidget);
    expect(find.textContaining('15,089', findRichText: true), findsWidgets);
    await tap(t, 2);
    await tap(t, '微信钱包');
    await tap(t, '不绑定账户');
    await press(t, '10');
    await tap(t, '完成');
    expect(find.textContaining('15,089', findRichText: true), findsWidgets);
  });
  testWidgets('composer, time picker and transfer on a short screen', (
    t,
  ) async {
    await boot(t, size: const Size(320, 650), scale: 1.55, night: true);
    await tap(t, 2);
    await tap(t, Icons.calendar_today_rounded);
    await tap(t, const Key('input-1'));
    await tap(t, '确定');
    expect(find.text('保存计划'), findsOneWidget);
    await tap(t, '转账');
    await tap(t, Icons.close_rounded);
  });
}

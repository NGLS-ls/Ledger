import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;
import 'posting_test.dart' show tap, press;

Future<void> openAction(WidgetTester t, String label) async {
  await tap(t, const Key('dock-search'));
  final action = find.byKey(Key('action-$label'));
  await t.ensureVisible(action);
  await t.pumpAndSettle();
  await t.tap(action);
  await t.pumpAndSettle();
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'search returns recent postings, a monthly bill and a matching service; return opens the first hit',
    (t) async {
      await boot(t, classic: true, size: const Size(360, 745));
      await tap(t, const Key('dock-search'));
      final query = find.byKey(const Key('global-query'));
      await t.enterText(query, 'Copilot');
      await t.pumpAndSettle();
      expect(find.textContaining('6 笔 · 支出 ¥400.50'), findsOneWidget);
      expect(find.text('周期账单'), findsOneWidget);
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(find.text('再记一笔'), findsOneWidget);
      await back(t);
      await t.enterText(query, 'Plasma');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('find-card-Plasma 卡')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('peel-Plasma 卡')), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'tear the receipt, edit, undo on the same page and refresh the day',
    (t) async {
      await boot(t, classic: true, size: const Size(360, 745));
      await tap(t, const Key('deck'));
      final ticket = find.byKey(const Key('tear-0-08:21-地铁')).last;
      expect(ticket, findsOneWidget);
      await t.drag(ticket, const Offset(24, 0));
      await t.pumpAndSettle();
      expect(find.text('再记一笔'), findsNothing);
      await t.drag(ticket, const Offset(90, 0));
      await t.pumpAndSettle();
      expect(find.text('再记一笔'), findsOneWidget);
      await tap(t, Icons.edit_outlined);
      await press(t, '6');
      await tap(t, const Key('key-完成'));
      expect(find.text('¥6.00'), findsWidgets);
      await tap(t, '撤销');
      expect(find.text('¥6.00'), findsNothing);
      expect(find.text('¥5.00'), findsWidgets);
      await back(t);
      expect(find.byKey(const Key('day-sheet')), findsNothing);
      expect(find.text('Copilot Pro 等 3 笔'), findsOneWidget);
      await tap(t, const Key('deck'));
      expect(find.byKey(const Key('day-sheet')), findsOneWidget);
      expect(find.text('¥78.85'), findsWidgets);
      expect(find.text('−¥5.00'), findsWidgets);
      await back(t);
      expect(find.text('Copilot Pro 等 3 笔'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'settings cover the reference hierarchy, monthly budget replaces existing digits and zero clears it',
    (t) async {
      await boot(t, classic: true, size: const Size(360, 745));
      await openAction(t, '全部设置');
      expect(find.text('记账'), findsOneWidget);
      expect(find.text('汇率'), findsOneWidget);
      expect(find.text('数据与备份'), findsOneWidget);
      await tap(t, const Key('book-settings'));
      await tap(t, const Key('monthly-budget'));
      await tap(t, const Key('amount-8'));
      await tap(t, const Key('amount-0'));
      await tap(t, '完成');
      expect(find.text('¥80'), findsWidgets);
      await tap(t, const Key('monthly-budget'));
      await tap(t, const Key('amount-0'));
      await tap(t, '完成');
      expect(find.text('未设置'), findsWidgets);
      await back(t);
      await tap(t, const Key('appearance'));
      await tap(t, const Key('amount-private'));
      await tap(t, const Key('layout'));
      expect(find.text('今日价签'), findsOneWidget);
      await back(t);
      await back(t);
      await back(t);
      expect(find.byKey(const Key('global-query')), findsOneWidget);
      await back(t);
      expect(find.textContaining('13,089', findRichText: true), findsNothing);
      await tap(t, const Key('deck'));
      expect(find.textContaining('66.75', findRichText: true), findsNothing);
      expect(find.textContaining(r'$10.00', findRichText: true), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'hold a mini card, swap its role and follow a shortage to a specific account',
    (t) async {
      await boot(t, classic: true, size: const Size(360, 745));
      await tap(t, const Key('drawer-grip'));
      final card = find.byKey(const Key('indicator-0'));
      await t.dragFrom(const Offset(180, 543), const Offset(0, -205));
      await t.pumpAndSettle();
      await t.longPress(card);
      await t.pumpAndSettle();
      await tap(t, const Key('metric-net'));
      expect(
        find.descendant(of: card, matching: find.text('账单缺口')),
        findsOneWidget,
      );
      await t.tap(card);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('peel-Plasma 卡')), findsOneWidget);
      expect(find.text('调余额'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'peel requires distance and closing the cover hides the balance again',
    (t) async {
      await boot(t, classic: true, size: const Size(360, 745));
      await tap(t, 4);
      await t.tapAt(
        t.getTopLeft(find.byKey(const Key('bank-2'))) + const Offset(56, 27),
      );
      await t.pumpAndSettle();
      final peel = find.byKey(const Key('peel-支付宝'));
      expect(peel, findsOneWidget);
      await t.timedDrag(
        peel,
        const Offset(-32, 0),
        const Duration(milliseconds: 380),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('1,842', findRichText: true), findsNothing);
      await t.timedDrag(
        peel,
        const Offset(-205, 0),
        const Duration(milliseconds: 470),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('1,842', findRichText: true), findsWidgets);
      await tap(t, '贴回膜');
      expect(find.textContaining('1,842', findRichText: true), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'compact night and scaled labels still reach preferences via search',
    (t) async {
      await boot(
        t,
        classic: true,
        night: true,
        size: const Size(320, 650),
        scale: 1.42,
      );
      await tap(t, const Key('drawer-grip'));
      await t.dragFrom(const Offset(150, 510), const Offset(0, -430));
      await t.pumpAndSettle();
      await openAction(t, '全部设置');
      await tap(t, const Key('appearance'));
      await tap(t, const Key('layout'));
      await t.dragFrom(const Offset(135, 526), const Offset(0, -340));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );
}

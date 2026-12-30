import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'studio_harness.dart';
import 'posting_test.dart' show tap, press;
import 'classic_entry_test.dart' show reveal;
import 'entry_parity_test.dart' show reopenEntryBook;
import 'studio_window_test.dart' show segment;

Future<LedgerBook> prepareExchange(WidgetTester t, {bool small = false}) async {
  await bootStudio(
    t,
    size: small ? const Size(320, 660) : const Size(390, 844),
    scale: small ? 1.6 : 1,
    night: small,
  );
  await go(t, 2);
  await tap(t, '转账');
  await hit(t, 'into');
  await reveal(t, 'choose-account-Plasma 卡');
  return ownerOf(t).book as LedgerBook;
}

Future<void> panelKeys(WidgetTester t, String value) async {
  for (final digit in value.split('')) {
    await t.tap(id('key-$digit').last);
    await t.pump();
  }
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'G inverse price holds through a two-way swap, fee, edit and reopening the file',
    (t) async {
      final b = await prepareExchange(t);
      final old = b.records.keys.toSet();
      await press(t, '100');
      await hit(t, 'g-exchange-price');
      await segment(t, 'g-price-direction', 'USD → CNY');
      await panelKeys(t, '7.20');
      expect(find.text(r'¥100.00  →  $13.89'), findsOneWidget);
      await hit(t, 'g-price-apply');
      expect(find.text('1 USD = 7.20 CNY'), findsOneWidget);
      await hit(t, 'g-exchange-fee');
      await panelKeys(t, '1.11');
      await tap(t, '保存');
      await hit(t, 'transfer-direction');
      expect(find.text('¥100.00'), findsOneWidget);
      await hit(t, 'g-exchange-price');
      final o2 = ownerOf(t);
      o2.change(() {
        o2.hidden = true;
      });
      await t.pump();
      expect(find.textContaining('7.20'), findsNothing);
      expect(find.textContaining('13.89'), findsNothing);
      o2.change(() {
        o2.hidden = false;
      });
      await t.pumpAndSettle();
      await hit(t, 'g-price-apply');
      await hit(t, 'transfer-direction');
      expect(find.text('¥1.11'), findsOneWidget);
      await hit(t, 'key-完成');
      final transfer = b.records.values.singleWhere(
        (e) => !old.contains(e.id) && e.transfer,
      );
      expect(
        (transfer.raw, transfer.received, transfer.unit, transfer.targetUnit),
        (10000, 1389, 'CNY', 'USD'),
      );
      expect(transfer.dealRate?.caption, '1 USD = 7.20 CNY');
      final balances = (b.balance(transfer.account), b.balance(transfer.to));
      final dynamic o = ownerOf(t);
      o.inspect();
      await t.pumpAndSettle();
      await hit(t, 'day-item-${transfer.id}');
      expect(find.text('1 USD = 7.20 CNY'), findsOneWidget);
      await tap(t, '编辑');
      await hit(t, 'key-完成');
      final cold = await reopenEntryBook(t, b);
      final entry = cold.records[transfer.id]!;
      expect(cold.records.length, old.length + 2);
      expect(
        (entry.raw, entry.received, cold.feeOf(entry)?.raw),
        (10000, 1389, 111),
      );
      expect((cold.balance(entry.account), cold.balance(entry.to)), balances);
      expect(entry.dealRate?.caption, '1 USD = 7.20 CNY');
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'a fixed price follows the expression, survives dismissal and yields to actual receipt',
    (t) async {
      final b = await prepareExchange(t);
      await hit(t, 'g-exchange-price');
      await panelKeys(t, '0.135');
      await hit(t, 'g-price-apply');
      await press(t, '100');
      expect(find.text(r'$13.50'), findsOneWidget);
      await press(t, '+5');
      expect(find.text(r'$14.18'), findsOneWidget);
      await back(t);
      final cold = await reopenEntryBook(t, b);
      expect(DealRate.read(cold.draft?['dealRate']).value, '0.135');
      await tap(t, '接着填');
      expect(find.text(r'$14.18'), findsOneWidget);
      await hit(t, 'g-exchange-received');
      await panelKeys(t, '15.01');
      await tap(t, '保存');
      await press(t, '+1');
      expect(find.text(r'$15.01'), findsOneWidget);
      await hit(t, 'key-完成');
      final e = b.records.values.last;
      expect((e.raw, e.received, e.dealRate), (10600, 1501, null));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'G small screen price editor cannot use an invalid amount or a stale quote',
    (t) async {
      final b = await prepareExchange(t, small: true);
      final count = b.records.length;
      await press(t, '1');
      await reveal(t, 'g-exchange-price');
      await panelKeys(t, '0.00001');
      await reveal(t, 'g-price-apply');
      expect(find.textContaining('到账金额超出范围'), findsOneWidget);
      await back(t);
      expect(b.records.length, count);
      await reveal(t, 'g-exchange-price');
      await panelKeys(t, '0.125');
      await reveal(t, 'g-price-apply');
      await reveal(t, 'g-exchange-price');
      await tap(t, '按当前报价');
      await reveal(t, 'key-完成');
      expect(b.records.values.last.dealRate, isNull);
      expect(b.records.values.last.received, b.convert(100, 'CNY', 'USD'));
      expect(t.takeException(), isNull);
    },
  );
}

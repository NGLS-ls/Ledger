import 'hold_harness.dart';

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview, device;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;
import 'classic_ui_test.dart' show openAction;
import 'posting_test.dart' show tap;

void main() {
  setUp(() => setBookDay(sampleDay));
  LedgerBook book(WidgetTester t) =>
      (t.state(find.byType(Overview)) as dynamic).book;
  void deviceMock(Future<dynamic> Function(dynamic) handler) {
    final binder =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    binder.setMockMethodCallHandler(device, handler);
    addTearDown(() => binder.setMockMethodCallHandler(device, null));
  }

  Future<void> press(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder.last);
    await t.pumpAndSettle();
    await t.tap(finder.last);
    await t.pumpAndSettle();
  }

  testWidgets('quick dictation and the entry mic share an editable draft', (
    t,
  ) async {
    final replies = ['昨天早餐八块五', '昨天早餐九块九'];
    deviceMock(
      (call) async => call.method == 'dictate' ? replies.removeAt(0) : null,
    );
    await boot(t, classic: true, size: const Size(360, 740));
    final b = book(t);
    final count = b.records.length;
    await selectQuickHold(t);
    await t.longPress(find.byKey(const Key('tab-2')));
    await t.pumpAndSettle();
    await press(t, find.byKey(const Key('quick-voice')));
    expect(b.records, hasLength(count));
    await press(t, find.byKey(const Key('entry-voice')));
    expect(b.records, hasLength(count));
    await press(t, find.byKey(const Key('key-完成')));
    expect(b.records, hasLength(count + 1));
    expect(b.records.values.last.raw, 990);
    expect(b.records.values.last.day, -1);
  });

  testWidgets(
    'image selection previews a local draft without posting on cancel',
    (t) async {
      deviceMock(
        (call) async => call.method == 'pickReceipt'
            ? '支付成功\n实付 15.90\n商家：瑞幸咖啡\n交易时间 2026-12-28 12:01:33'
            : null,
      );
      await boot(t, classic: true, size: const Size(360, 740));
      final b = book(t);
      final count = b.records.length;
      await selectQuickHold(t);
      await t.longPress(find.byKey(const Key('tab-2')));
      await t.pumpAndSettle();
      await press(t, find.byKey(const Key('scan-receipt')));
      expect(find.byKey(const Key('key-完成')), findsOneWidget);
      expect(b.records.length, count);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(b.records.length, count);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('purchase details record, open and reverse a refund', (t) async {
    await boot(t, classic: true, size: const Size(360, 735));
    final b = book(t);
    final row = b.postEntry(
      const Entry(
        0,
        '09:03',
        '示例退货商品',
        2600,
        Kind.market,
        account: '',
        categoryId: 'market',
      ),
    );
    await tap(t, const Key('dock-search'));
    await t.enterText(find.byKey(const Key('global-query')), '示例退货商品');
    await t.pumpAndSettle();
    await press(t, find.byKey(Key('hit-${row.id}')));
    await press(t, find.text('退款'));
    await press(t, find.text('确认到账'));
    expect(b.refunded(row.id), 2600);
    expect(find.text('实付'), findsOneWidget);
    await press(t, find.textContaining(' · 退款'));
    await press(t, find.text('撤销退款'));
    await press(t, find.byKey(const Key('confirm-remove-entry')));
    expect(b.refunded(row.id), 0);
    expect(b.records[row.id], row);
    expect(t.takeException(), isNull);
  });

  testWidgets('link an old credit from the purchase and restore it in place', (
    t,
  ) async {
    await boot(t, classic: true, size: const Size(360, 735));
    final b = book(t);
    final p = b.postEntry(
      const Entry(
        0,
        '09:01',
        '示例旧商品',
        2600,
        Kind.market,
        account: '',
        categoryId: 'market',
      ),
    );
    final credit = b.postEntry(
      const Entry(
        0,
        '10:36',
        '示例旧收入',
        600,
        Kind.market,
        account: '',
        flow: Flow.income,
      ),
    );
    final count = b.records.length;
    await tap(t, const Key('dock-search'));
    await t.enterText(find.byKey(const Key('global-query')), '示例旧商品');
    await t.pumpAndSettle();
    await press(t, find.byKey(Key('hit-${p.id}')));
    await press(t, find.text('退款'));
    await press(t, find.text('关联已有收入'));
    await press(t, find.text('示例旧收入'));
    expect(b.records[credit.id], credit);
    expect(find.text('收入与支出各减'), findsOneWidget);
    await press(t, find.text('确认关联'));
    expect(b.refunded(p.id), 600);
    expect(b.records.length, count);
    await press(t, find.textContaining(' · 退款'));
    await press(t, find.text('解除关联'));
    await press(t, find.byKey(const Key('confirm-remove-entry')));
    expect(b.refunded(p.id), 0);
    expect(b.records[credit.id]!.income, true);
    expect(b.records[credit.id]!.title, credit.title);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'lock mode follows confirmation, and hides broadcasts even in a visible book',
    (t) async {
      var setting = -1;
      bool allow = false;
      String? digest;
      deviceMock((call) async {
        switch (call.method) {
          case 'lockDelay':
            return setting;
          case 'configureLock':
            if (!allow) return null;
            return setting = call.arguments as int;
          case 'syncWidgets':
            digest = call.arguments as String;
            return null;
          default:
            return null;
        }
      });
      await boot(t, classic: true);
      await openAction(t, '全部设置');
      await press(t, find.text('外观'));
      for (final ok in [false, true]) {
        allow = ok;
        await press(t, find.byKey(const Key('app-lock')));
        await press(t, find.text('离开即锁'));
        expect(setting, ok ? 0 : -1);
      }
      final value = jsonDecode(digest!) as Map;
      expect(value['masked'], true);
      expect(value.containsKey('months'), false);
      expect(t.takeException(), isNull);
    },
  );
}

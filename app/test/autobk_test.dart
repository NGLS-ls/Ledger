import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Ledger, device;
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

void main() {
  setUp(() => setBookDay(sampleDay));

  Map<String, dynamic> baseState({bool enabled = false, int pending = 0}) => {
    'enabled': enabled,
    'wx': true,
    'ali': true,
    'wxVersion': '8.0.50',
    'aliVersion': '10.6.0',
    'wxTrusted': true,
    'aliTrusted': false,
    'wxAccount': 'wx',
    'aliAccount': '',
    'connected': true,
    'nodes': true,
    'notify': true,
    'ocr': false,
    'ocrSupported': true,
    'walletCompat': false,
    'walletSession': false,
    'usage': false,
    'popup': true,
    'duplicate': true,
    'seconds': 10,
    'log': false,
    'a11y': true,
    'overlay': true,
    'listener': true,
    'post': true,
    'power': false,
    'rules': 2,
    'pending': pending,
    'approved': 0,
    'ready': true,
  };

  testWidgets(
    'autobk syncs personal catalog, drains approved entries idempotently, and opens native settings alongside payment notices',
    (t) async {
      final dir = await t.runAsync(
        () => Directory.systemTemp.createTemp('ledger-autobk-test'),
      );
      addTearDown(() => dir!.delete(recursive: true));
      final lib = Library(dir!, clock: () => sampleDay);
      await t.runAsync(() => lib.open(target: false));
      final b = LedgerBook.blank();
      b.accounts.addAll([
        Account('wx', '微信钱包', 50000),
        Account('card', '储蓄卡', 100000, type: AccountType.bank),
      ]);
      lib.personal = b;
      lib.preferences['brandAsked'] = true;

      final ts = DateTime(today.year, today.month, today.day, 12, 15);
      final approved = <Map<String, dynamic>>[
        {
          'id': 'ab-exp-1',
          'sourcePkg': 'com.tencent.mm',
          'sourceName': '微信',
          'type': 'expense',
          'amountFen': 1850,
          'title': '瑞幸咖啡',
          'category': 'coffee',
          'accountId': 'wx',
          'note': '微信自动记账',
          'tradeNo': '420000248820261229001',
          'timestampMs': ts.millisecondsSinceEpoch,
        },
        {
          'id': 'ab-inc-1',
          'sourcePkg': 'com.tencent.mm',
          'sourceName': '微信',
          'type': 'income',
          'amountFen': 8800,
          'title': '微信收款',
          'category': 'cash',
          'accountId': 'wx',
          'note': '自动收款',
          'timestampMs': ts.millisecondsSinceEpoch,
        },
        {
          'id': 'ab-xfer-1',
          'sourcePkg': 'com.eg.android.AlipayGphone',
          'sourceName': '支付宝',
          'type': 'transfer',
          'amountFen': 10000,
          'title': '零钱充值',
          'category': 'transfer',
          'accountId': 'card',
          'toAccountId': 'wx',
          'note': '自动转账',
          'timestampMs': ts.millisecondsSinceEpoch,
        },
      ];
      var remaining = List<Map<String, dynamic>>.from(approved);
      final ackedSaved = <String>[];
      final syncedCatalogs = <Map<String, dynamic>>[];

      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (
        call,
      ) async {
        switch (call.method) {
          case 'autobkSyncCatalog':
            syncedCatalogs.add(
              jsonDecode(call.arguments as String) as Map<String, dynamic>,
            );
            return null;
          case 'autobkState':
            return baseState(enabled: true, pending: 1);
          case 'autobkDrainApproved':
            return jsonEncode(remaining);
          case 'autobkAck':
            final args = Map<String, dynamic>.from(call.arguments as Map);
            final saved = (args['saved'] as List).cast<String>();
            ackedSaved.addAll(saved);
            remaining.removeWhere((e) => saved.contains(e['id']));
            return null;
          case 'autobkSet':
            final args = Map<String, dynamic>.from(call.arguments as Map);
            return {
              ...baseState(enabled: true),
              args['key'] as String: args['value'],
            };
          case 'lockDelay':
            return -1;
          case 'powerSave':
            return false;
          case 'consumeRoute':
          case 'privacy':
          case 'syncWidgets':
          case 'syncReminders':
            return null;
          default:
            return null;
        }
      });
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          device,
          null,
        ),
      );

      await t.pumpWidget(Ledger(library: lib));
      await t.pumpAndSettle();
      for (int i = 0; i < 40 && ackedSaved.length < 3; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }

      // Approved expense, income, and transfer should all be posted & acked
      expect(ackedSaved, containsAll(['ab-exp-1', 'ab-inc-1', 'ab-xfer-1']));
      expect(lib.book.records.length, 3);
      // wx: 50000 - 1850 + 8800 + 10000 = 66950; card: 100000 - 10000 = 90000
      expect(lib.book.balance('wx'), 66950);
      expect(lib.book.balance('card'), 90000);
      expect(
        lib.book.records.values.any(
          (e) =>
              e.title == '瑞幸咖啡' &&
              e.note.contains('单号:420000248820261229001'),
        ),
        isTrue,
      );

      // Replaying the exact same approved list must remain strictly idempotent
      remaining = List<Map<String, dynamic>>.from(approved);
      final beforeReplayAcks = ackedSaved.length;
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        device.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('autobkAvailable'),
        ),
        (_) {},
      );
      for (int i = 0; i < 30 && ackedSaved.length == beforeReplayAcks; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(lib.book.records.length, 3);

      // Catalog synced to native must expose personal accounts, categories, and recent tradeNo
      expect(syncedCatalogs, isNotEmpty);
      final latestCatalog = syncedCatalogs.last;
      expect(latestCatalog['personalReady'], isTrue);
      expect((latestCatalog['accounts'] as List).length, 2);
      expect((latestCatalog['categories'] as List), isNotEmpty);
      final recent = (latestCatalog['recent'] as List)
          .cast<Map<String, dynamic>>();
      expect(
        recent.any((r) => r['tradeNo'] == '420000248820261229001'),
        isTrue,
      );

      // Navigate into Settings -> 记账 and verify both 支付通知记账 and 自动记账 coexist cleanly
      final settingsBtn = find.byKey(const Key('open-settings'));
      if (settingsBtn.evaluate().isNotEmpty) {
        await t.tap(settingsBtn);
        await t.pumpAndSettle();
        final bookBtn = find.byKey(const Key('book-settings'));
        await t.ensureVisible(bookBtn);
        await t.tap(bookBtn);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('payment-notices')), findsOneWidget);
        expect(find.byKey(const Key('autobk-settings')), findsOneWidget);

        await t.ensureVisible(find.byKey(const Key('autobk-settings')));
        await t.tap(find.byKey(const Key('autobk-settings')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('autobk-enabled')), findsOneWidget);
        expect(find.byKey(const Key('autobk-wx')), findsOneWidget);
        expect(find.byKey(const Key('autobk-ali')), findsOneWidget);
      }

      await t.pumpWidget(const SizedBox());
      var flushed = false;
      lib.flush().then((_) => flushed = true);
      for (int i = 0; i < 100 && !flushed; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }
      expect(flushed, isTrue);
      expect(lib.failed, isFalse, reason: lib.problem);
    },
  );
}

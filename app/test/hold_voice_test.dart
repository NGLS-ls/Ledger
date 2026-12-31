import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device, Overview;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;

void main() {
  final add = find.byKey(const Key('tab-2'));
  final strip = find.byKey(const Key('hold-voice'));
  final done = find.byKey(const Key('key-完成'));
  final mic = find.byKey(const Key('entry-voice'));
  final calls = <String>[];
  late Completer<String?> reply;
  late LedgerBook book;
  late int before;
  late dynamic owner;

  Future<void> start(WidgetTester t, {bool permission = false}) async {
    calls.clear();
    reply = Completer<String?>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      if ({
        'holdDictation',
        'dictate',
        'finishDictation',
        'cancelDictation',
      }.contains(call.method)) {
        calls.add(call.method);
      }
      if (call.method == 'holdDictation') {
        if (permission) throw PlatformException(code: 'permission');
        return reply.future;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    await boot(t, classic: true, size: const Size(360, 740));
    owner = t.state(find.byType(Overview));
    book = owner.book;
    before = book.records.length;
  }

  Future<TestGesture> hold(WidgetTester t, Finder f) async {
    final g = await t.startGesture(t.getCenter(f));
    await t.pump(const Duration(milliseconds: 390));
    await t.pump();
    return g;
  }

  testWidgets(
    'holding the plus captures in place; releasing stops and only fills a draft',
    (t) async {
      await start(t);
      final g = await hold(t, add);
      expect(calls, ['holdDictation']);
      expect(strip, findsOneWidget);
      expect(find.text('说好了'), findsNothing);
      expect(find.text('键盘输入'), findsNothing);
      expect(done, findsNothing);
      owner.speechProgress.value = '昨天打车';
      owner.heldVoice.level(.56);
      await t.pump();
      expect(find.text('昨天打车'), findsOneWidget);
      await g.up();
      await t.pump();
      expect(calls, ['holdDictation', 'finishDictation']);
      expect(done, findsNothing);
      reply.complete('昨天打车三十六块');
      await t.pumpAndSettle();
      expect(strip, findsNothing);
      expect(done, findsOneWidget);
      expect(book.records, hasLength(before));
      await t.tap(done);
      await t.pumpAndSettle();
      expect(book.records, hasLength(before + 1));
      expect(book.records.values.last.raw, 3600);
      expect(book.records.values.last.day, -1);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'slide up cancels and discards late recognition without posting',
    (t) async {
      await start(t);
      final g = await hold(t, add);
      await g.moveBy(const Offset(0, -92));
      await t.pumpAndSettle();
      expect(find.text('松开取消'), findsOneWidget);
      await g.up();
      reply.complete('昨天打车三十六块');
      await t.pumpAndSettle();
      expect(calls, ['holdDictation', 'cancelDictation']);
      expect(strip, findsNothing);
      expect(done, findsNothing);
      expect(book.records, hasLength(before));
    },
  );

  testWidgets(
    'a partial slide back recovers; early recognizer result waits for release',
    (t) async {
      await start(t);
      final g = await hold(t, add);
      await g.moveBy(const Offset(0, -90));
      await t.pump();
      reply.complete('买菜二十五块');
      await t.pumpAndSettle();
      expect(done, findsNothing);
      await g.moveBy(const Offset(0, 80));
      await t.pumpAndSettle();
      expect(find.text('松开取消'), findsNothing);
      await g.up();
      await t.pumpAndSettle();
      expect(done, findsOneWidget);
      expect(book.records, hasLength(before));
      expect(calls, ['holdDictation']);
    },
  );

  testWidgets('pointer cancel and backgrounding do not resurrect a draft', (
    t,
  ) async {
    await start(t);
    final first = await hold(t, add);
    await first.cancel();
    await t.pumpAndSettle();
    expect(strip, findsNothing);
    final prior = reply;
    reply = Completer<String?>();
    final second = await hold(t, add);
    prior.complete('地铁三元');
    await t.pump();
    expect(strip, findsOneWidget);
    owner.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await second.up();
    reply.complete('晚餐四十元');
    await t.pumpAndSettle();
    expect(calls, [
      'holdDictation',
      'cancelDictation',
      'holdDictation',
      'cancelDictation',
    ]);
    expect(strip, findsNothing);
    expect(done, findsNothing);
    expect(book.records, hasLength(before));
  });

  testWidgets(
    'first microphone permission never starts a capture after release',
    (t) async {
      await start(t, permission: true);
      await t.longPress(add);
      await t.pumpAndSettle();
      expect(calls, ['holdDictation']);
      expect(strip, findsNothing);
      expect(done, findsNothing);
      expect(book.records, hasLength(before));
    },
  );

  testWidgets(
    'short tap opens normal composer; holding its mic fills in place',
    (t) async {
      await start(t);
      await t.tap(add);
      await t.pumpAndSettle();
      expect(calls, isEmpty);
      final g = await hold(t, mic);
      expect(strip, findsOneWidget);
      expect(find.text('金额'), findsNothing);
      await g.up();
      reply.complete('今天早餐八块五');
      await t.pumpAndSettle();
      expect(calls, ['holdDictation', 'finishDictation']);
      expect(done, findsOneWidget);
      expect(book.records, hasLength(before));
      await t.tap(done);
      await t.pumpAndSettle();
      expect(book.records.values.last.raw, 850);
    },
  );

  testWidgets('horizontal drag from plus stays navigation, never records', (
    t,
  ) async {
    await start(t);
    await t.drag(add, const Offset(115, 0));
    await t.pumpAndSettle();
    expect(calls, isEmpty);
    expect(owner.tab, isNot(0));
    expect(done, findsNothing);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show Overview, device;
import 'package:ledger/book.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;

Finder key(String name) => find.byKey(Key(name));

Future<void> hit(WidgetTester t, String label) async {
  final button = key(label);
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await t.pumpAndSettle();
}

Future<void> open(WidgetTester t) async {
  await hit(t, 'tab-4');
  await t.tap(find.byIcon(Icons.settings_outlined));
  await t.pumpAndSettle();
  await hit(t, 'replay-tour');
  expect(key('try-ticket'), findsOneWidget);
}

void main() {
  setUp(() => setBookDay(sampleDay));

  testWidgets('practice forwards the active gestures and isolates all edits', (
    t,
  ) async {
    final calls = <String>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    await boot(t, classic: true);
    final dynamic host = t.state(find.byType(Overview));
    final original = encodeBook(host.book);
    await open(t);
    calls.clear();
    final dynamic demo = t.state(find.byType(Overview));
    expect(identical(host.book, demo.book), isFalse);
    final LedgerBook b = demo.book;
    final initial = b.records.length;
    final wallet = b.balance('微信');
    await t.fling(key('try-ticket'), const Offset(152, 0), 1300);
    await t.pumpAndSettle();
    expect(demo.day, -1);
    await hit(t, 'guide-next');
    await t.fling(key('try-ruler'), const Offset(166, 0), 650);
    await t.pumpAndSettle();
    expect(demo.day, lessThan(-2));
    await hit(t, 'guide-next');
    expect(demo.day, 0);
    await t.longPress(key('try-voice'));
    await t.pumpAndSettle();
    expect(find.textContaining('16.00'), findsWidgets);
    await hit(t, 'guide-correct');
    expect(find.textContaining('18.00'), findsWidgets);
    await hit(t, 'guide-next');
    expect(b.records.length, initial + 1);
    expect(b.balance('微信'), wallet - 1800);
    expect(demo.tab, 1);
    final center = t.getCenter(key('try-calendar'));
    final a = await t.startGesture(center - const Offset(72, 0));
    final z = await t.startGesture(center + const Offset(72, 0));
    await a.moveTo(center - const Offset(24, 0));
    await z.moveTo(center + const Offset(24, 0));
    await t.pump();
    await a.up();
    await z.up();
    await t.pumpAndSettle();
    expect(demo.calendar.level, 0);
    await hit(t, 'guide-next');
    expect(demo.tab, 3);
    await t.drag(key('try-graph'), const Offset(-97, 0));
    await t.pumpAndSettle();
    await hit(t, 'guide-next');
    expect(demo.tab, 4);
    await hit(t, 'try-wallet');
    expect(demo.account, isNotNull);
    await hit(t, 'try-wallet');
    expect(demo.account, isNull);
    await hit(t, 'guide-next');
    expect(demo.tab, 0);
    await hit(t, 'try-assistant');
    expect(find.text(b.answer('今天花了多少').text), findsOneWidget);
    // The calendar checks the system battery saver. An exercise
    // must not touch a microphone, API credentials or the real library.
    expect(calls, everyElement('powerSave'));
    await hit(t, 'guide-next');
    expect(key('replay-tour'), findsOneWidget);
    expect(encodeBook(host.book), original);
    expect(host.tab, 4);
    await hit(t, 'replay-tour');
    final dynamic replay = t.state(find.byType(Overview));
    expect(replay.book.records.length, initial);
    await hit(t, 'guide-close');
    expect(key('replay-tour'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'narrow dark large text practice can skip or back out on any tab',
    (t) async {
      setBookDay(DateTime(2027, 5, 17));
      addTearDown(() => setBookDay(sampleDay));
      await boot(
        t,
        classic: true,
        night: true,
        size: const Size(320, 628),
        scale: 1.6,
      );
      await open(t);
      for (final step in [
        'ruler',
        'voice',
        'calendar',
        'graph',
        'wallet',
        'assistant',
      ]) {
        await hit(t, 'guide-next');
        expect(key('try-$step'), findsOneWidget);
        expect(t.takeException(), isNull);
      }
      await hit(t, 'guide-prev');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(key('replay-tour'), findsOneWidget);
      expect(key('practice-bubble'), findsNothing);
    },
  );
}

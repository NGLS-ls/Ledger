import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show ActionIcon, Overview, device;
import 'package:ledger/book.dart';
import 'package:ledger/storage.dart' show Library;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;
import 'setup_checklist_test.dart' show mount;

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

void expectAligned(
  WidgetTester t,
  String lesson,
  Finder widget, {
  bool settled = true,
}) {
  final hotspot = t.getRect(key('try-$lesson'));
  final rect = t.getRect(widget);
  expect(
    (hotspot.topLeft - rect.topLeft).distance,
    lessThan(.1),
    reason: '$lesson origin',
  );
  expect(
    (hotspot.bottomRight - rect.bottomRight).distance,
    lessThan(.1),
    reason: '$lesson size',
  );
  if (!settled) return;
  final dynamic focus = t.widget<CustomPaint>(key('guide-focus')).painter;
  final Rect ring = focus.focus;
  expect(
    (ring.topLeft - rect.inflate(4).topLeft).distance,
    lessThan(.1),
    reason: '$lesson top',
  );
  expect(
    (ring.bottomRight - rect.inflate(4).bottomRight).distance,
    lessThan(.1),
    reason: '$lesson bottom',
  );
  final bubble = t.getRect(key('practice-bubble'));
  expect(bubble.overlaps(rect), isFalse, reason: lesson);
  expect(t.getRect(key('guide-next')).right, closeTo(bubble.right - 9, .25));
}

void main() {
  setUp(() => setBookDay(sampleDay));

  testWidgets(
    'tour hotspots follow tab slides and settle after a mid-flight reversal',
    (t) async {
      await boot(t, classic: true);
      await open(t);
      await hit(t, 'guide-next');
      await hit(t, 'guide-next');
      final helper = find.byWidgetPredicate(
        (w) => w is ActionIcon && w.label == '问助手',
      );
      Future<void> partial(
        String lesson,
        Finder target, {
        bool back = false,
      }) async {
        await t.tap(key(back ? 'guide-prev' : 'guide-next'));
        await t.pump();
        await t.pump();
        await t.pump(const Duration(milliseconds: 60));
        expectAligned(t, lesson, target, settled: false);
      }

      await partial('calendar', key('calendar-atlas'));
      await partial('graph', key('report-trace'));
      await partial('calendar', key('calendar-atlas'), back: true);
      await t.pumpAndSettle();
      expectAligned(t, 'calendar', key('calendar-atlas'));
      await hit(t, 'try-calendar');
      expectAligned(t, 'calendar', key('calendar-atlas'));
      await hit(t, 'guide-next');
      expectAligned(t, 'graph', key('report-trace'));
      await partial('wallet', key('bank-0'));
      await t.pumpAndSettle();
      expectAligned(t, 'wallet', key('bank-0'));
      final dynamic owner = t.state(find.byType(Overview));
      final card = t.getRect(key('bank-0'));
      await t.tapAt(card.bottomRight - const Offset(24, 24));
      await t.pumpAndSettle();
      expect(owner.account, isNotNull);
      expectAligned(t, 'wallet', key('bank-0'));
      await t.tapAt(card.bottomLeft + const Offset(24, -24));
      await t.pumpAndSettle();
      expect(owner.account, isNull);
      expectAligned(t, 'wallet', key('bank-0'));
      await partial('assistant', helper);
      await t.pumpAndSettle();
      expectAligned(t, 'assistant', helper);
      await hit(t, 'guide-next');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'fresh install teaches on the same route without recording, posting or extra Overview',
    (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(device, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      final root = (await t.runAsync(
        () => Directory.systemTemp.createTemp('tour-test-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final lib = Library(root, clock: () => sampleDay);
      await t.runAsync(() => lib.open());
      await mount(t, lib.book, lib.preferences, library: lib);
      final all = find.byType(Overview, skipOffstage: false);
      final dynamic host = t.state(all);
      final original = encodeBook(host.book);
      final route = ModalRoute.of(t.element(all));
      await hit(t, 'welcome-next');
      await hit(t, 'net-offline');
      for (var i = 0; i < 100 && key('try-ticket').evaluate().isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)),
        );
        await t.pump(const Duration(milliseconds: 24));
      }
      await t.pumpAndSettle();
      expect(key('try-ticket'), findsOneWidget);
      expect(all, findsOneWidget);
      expect(ModalRoute.of(t.element(key('practice-bubble'))), same(route));
      calls.clear();
      await t.fling(key('try-ticket'), const Offset(148, 0), 1350);
      await t.pumpAndSettle();
      expect(host.day, -1);
      await hit(t, 'guide-next');
      await hit(t, 'guide-next');
      await t.longPress(key('try-voice'));
      await t.pumpAndSettle();
      await hit(t, 'guide-correct');
      await hit(t, 'guide-next');
      expect(host.tab, 1);
      await hit(t, 'guide-next');
      expect(host.tab, 3);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(t.state(all), same(host));
      expect(key('practice-bubble'), findsNothing);
      expect(encodeBook(lib.book), original);
      expect(calls, everyElement('powerSave'));
      await t.pumpWidget(const SizedBox());
      var flushed = false;
      lib.flush().then((_) => flushed = true);
      for (var i = 0; i < 100 && !flushed; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)),
        );
        await t.pump(const Duration(milliseconds: 22));
      }
      expect(flushed, isTrue);
    },
  );

  testWidgets('reduced motion keeps speech review and instant focus changes', (
    t,
  ) async {
    await boot(t, classic: true);
    final dynamic owner = t.state(find.byType(Overview));
    owner.change(() => owner.reduced = true, local: true);
    await t.pumpAndSettle();
    await open(t);
    await hit(t, 'guide-next');
    await hit(t, 'guide-next');
    final g = await t.startGesture(t.getCenter(key('try-voice')));
    await t.pump(const Duration(milliseconds: 380));
    await t.pumpAndSettle();
    expect(
      find.descendant(of: key('hold-voice'), matching: find.text('早餐八十五')),
      findsOneWidget,
    );
    await g.up();
    await t.pumpAndSettle();
    expect(key('guide-correct'), findsOneWidget);
    await hit(t, 'guide-close');
    expect(key('replay-tour'), findsOneWidget);
  });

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
    final hold = await t.startGesture(t.getCenter(key('try-voice')));
    await t.pump(const Duration(milliseconds: 360));
    await t.pump(const Duration(milliseconds: 130));
    expect(find.text('模拟转写'), findsOneWidget);
    expect(
      find.descendant(of: key('hold-voice'), matching: find.text('早餐')),
      findsOneWidget,
    );
    for (var i = 0; i < 9; i++) {
      await t.pump(const Duration(milliseconds: 125));
    }
    expect(
      find.descendant(of: key('hold-voice'), matching: find.text('早餐八十五')),
      findsOneWidget,
    );
    await hold.up();
    await t.pumpAndSettle();
    expect(find.text('原话「早餐八块五」'), findsOneWidget);
    expect(
      find.descendant(
        of: key('guide-review-original'),
        matching: find.text('¥85.00'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: key('guide-correct'), matching: find.text('¥8.50')),
      findsOneWidget,
    );
    await hit(t, 'guide-correct');
    expect(find.textContaining('已更正'), findsOneWidget);
    await hit(t, 'guide-next');
    expect(b.records.length, initial);
    expect(b.balance('微信'), wallet);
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
    'focus moves smoothly and cancelled voice practice never creates a draft',
    (t) async {
      await boot(t, classic: true);
      await open(t);
      Rect focus() {
        final dynamic paint = t.widget<CustomPaint>(key('guide-focus')).painter;
        return paint.focus as Rect;
      }

      final start = focus();
      final bubble = t.getRect(key('practice-bubble'));
      await t.tap(key('guide-next'));
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 150));
      final middle = focus();
      final middleBubble = t.getRect(key('practice-bubble'));
      await t.pumpAndSettle();
      final last = focus();
      expect(middle.center.dy, greaterThan(start.center.dy));
      expect(middle.center.dy, lessThan(last.center.dy));
      expect(middleBubble, isNot(bubble));
      expect(middleBubble, isNot(t.getRect(key('practice-bubble'))));
      await hit(t, 'guide-next');
      final voice = await t.startGesture(t.getCenter(key('try-voice')));
      await t.pump(const Duration(milliseconds: 400));
      await voice.moveBy(const Offset(0, -82));
      await t.pumpAndSettle();
      expect(find.text('松开取消'), findsOneWidget);
      await voice.up();
      await t.pumpAndSettle();
      expect(key('guide-correct'), findsNothing);
      await t.tap(key('guide-next'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 80));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(key('practice-bubble'), findsNothing);
      expect(key('replay-tour'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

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

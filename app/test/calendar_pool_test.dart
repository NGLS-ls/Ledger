import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device;
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';

import 'bills_test.dart' as menu show hit;
import 'setup_checklist_test.dart' show mount;
import 'studio_calendar_test.dart' show pinch;
import 'studio_harness.dart';
import 'studio_sample.dart' show dateCell, dragDates;

class _Preferences extends Library {
  _Preferences() : super(Directory('.')) {
    preferences['haptics'] = false;
    sample = _book();
    personal = LedgerBook.blank();
  }
  final writes = <bool>[];
  @override
  Future<bool> save({bool prefsOnly = false}) async {
    if (prefsOnly && preferences['pool'] is bool) {
      writes.add(preferences['pool'] as bool);
    }
    return true;
  }
}

LedgerBook _book() {
  final b = LedgerBook.blank(demo: true)
    ..accounts.add(Account('card', '卡', 100000))
    ..budget = 10000
    ..weekBudget = 10000;
  final first = b.postEntry(
    const Entry(-3, '09:00', '早饭', 6000, Kind.food, account: 'card'),
  );
  b.postEntry(
    const Entry(
      -2,
      '09:00',
      '垫付',
      7000,
      Kind.food,
      account: 'card',
      excludeBudget: true,
    ),
  );
  b.refund(first, 2000, day: -1, time: '09:00', account: 'card');
  b.postEntry(const Entry(0, '09:00', '早饭', 1000, Kind.food, account: 'card'));
  return b;
}

dynamic _pool(WidgetTester t) => t.state(id('calendar-pool'));

Future<void> _show(
  WidgetTester t, {
  bool narrow = false,
  Json? prefs,
  LedgerBook? book,
}) async {
  await mount(t, book ?? _book(), prefs ?? {'pool': true}, narrow: narrow);
  await go(t, 1);
}

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));
  testWidgets(
    'only a saved boolean true survives startup; weather stays retired',
    (t) async {
      for (final value in [null, false, 'true', 1, true]) {
        final prefs = <String, dynamic>{'pool': ?value, 'weatherAuto': true};
        await _show(t, prefs: prefs);
        expect(prefs.containsKey('weatherAuto'), isFalse);
        expect(prefs['pool'], value);
        expect(
          id('calendar-water'),
          value == true ? findsOneWidget : findsNothing,
        );
        expect(id('drain'), findsNothing);
      }
    },
  );

  testWidgets(
    'Appearance writes only preferences, and both choices survive recreation',
    (t) async {
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(device, (call) async => null);
      addTearDown(() => channel.setMockMethodCallHandler(device, null));
      final store = _Preferences();
      Future<void> open() async =>
          mount(t, store.book, store.preferences, library: store);
      await open();
      for (final enabled in [true, false]) {
        await go(t, 0);
        await hit(t, 'dock-search');
        await menu.hit(t, find.text('全部设置'));
        await menu.hit(t, id('appearance'));
        await menu.hit(t, id('calendar-pool-toggle'));
        expect(store.writes.last, enabled);
        await open();
        await go(t, 1);
        expect(id('calendar-pool'), enabled ? findsOneWidget : findsNothing);
      }
    },
  );

  testWidgets(
    'level follows as-of dates, refunds, exclusions, week start and overspend',
    (t) async {
      await _show(t);
      final host = ownerOf(t), pool = _pool(t);
      expect(pool.surface.fill, .5);
      expect(find.text('截至 12/29 · 月预算剩余 50%'), findsOneWidget);
      await t.tapAt(dateCell(t, -3));
      await t.pumpAndSettle();
      expect(pool.surface.fill, .4);
      await t.tapAt(dateCell(t, -1));
      await t.pumpAndSettle();
      expect(pool.surface.fill, .6);
      await hit(t, 'calendar-today');
      host.change(() {
        host.prefs[BudgetCycle.preference] = 'week';
        host.book.weekStart = 2;
      });
      await t.pumpAndSettle();
      expect(pool.surface.fill, .9);
      expect(find.textContaining('周预算剩余 90%'), findsOneWidget);
      host.change(() {
        host.book.weekBudget = 800;
      });
      await t.pumpAndSettle();
      expect(pool.surface.fill, -.25);
      expect(find.textContaining('周预算超出 25%'), findsOneWidget);
      await hit(t, 'calendar-legend');
      expect(find.textContaining('橙色表示超出部分'), findsOneWidget);
      await back(t);
      expect(host.book.records.length, 4);
    },
  );

  testWidgets(
    'hidden and unknown values remove the old reading immediately, including during motion',
    (t) async {
      final b = _book();
      await _show(t, book: b);
      final pool = _pool(t), host = ownerOf(t);
      await t.tapAt(dateCell(t, -3));
      await t.pump();
      await t.pump(const Duration(milliseconds: 45));
      expect(pool.clock.isActive, isTrue);
      host.change(() {
        host.hidden = true;
      });
      await t.pump();
      expect(pool.surface.target, isNull);
      expect(pool.surface.fill, 1);
      expect(pool.surface.rings, isEmpty);
      expect(pool.clock.isActive, isFalse);
      expect(id('calendar-water-label'), findsNothing);
      expect(find.semantics.byLabel(RegExp('月预算剩余|周预算剩余')), findsNothing);
      await hit(t, 'calendar-legend');
      expect(find.textContaining('橙色表示超出部分'), findsNothing);
      await back(t);
      host.change(() {
        host.hidden = false;
        b.add(
          const Entry(
            -3,
            '10:30',
            '境外消费',
            0,
            Kind.food,
            unit: 'USD',
            account: '',
            nativeAmount: 1299,
            quoted: false,
          ),
          captureQuote: false,
        );
      });
      await t.pumpAndSettle();
      expect(pool.surface.target, isNull);
      expect(find.text('月预算 · 待折合'), findsOneWidget);
      host.change(() {
        b.budget = 0;
      });
      await t.pumpAndSettle();
      expect(id('calendar-water-label'), findsNothing);
    },
  );

  testWidgets(
    'touch, damped waves, two-finger zoom, paging and range selection share the same dates',
    (t) async {
      await _show(t, narrow: true);
      final pool = _pool(t), owner = ownerOf(t);
      final origin = dateCell(t, -11);
      final water = t.getRect(id('calendar-water'));
      final g = await t.startGesture(origin);
      await t.pump();
      await t.pump(const Duration(milliseconds: 73));
      final Offset point = pool.surface.rings.single.point;
      expect(point.dx, closeTo((origin.dx - water.left) / water.width, .001));
      expect(point.dy, closeTo((origin.dy - water.top) / water.height, .001));
      expect(
        (pool.surface.height as List<double>).any((y) => y.abs() > .2),
        isTrue,
      );
      await g.up();
      await t.pumpAndSettle();
      expect(owner.calendar.day, -11);
      expect(pool.clock.isActive, isFalse);
      expect(pool.surface.height, everyElement(0));
      await pinch(t, dateCell(t, -11), 28, 65);
      expect(owner.calendar.level, 2);
      await t.fling(id('g-lens'), const Offset(-181, 1), 1400);
      await t.pumpAndSettle();
      expect(owner.calendar.day, -10);
      await pinch(t, t.getCenter(id('g-lens')), 66, 26);
      expect(owner.calendar.level, 1);
      final drag = await dragDates(t, -3, -1);
      await drag.up();
      await t.pumpAndSettle();
      expect(owner.calendar.span, const DaySpan(-3, -1));
      await hit(t, 'calendar-cancel');
      await hit(t, 'calendar-level-0');
      expect(pool.surface.target, isNull);
      expect(id('calendar-water-label'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'a sideways drag leaves momentum; covering the calendar stops it',
    (t) async {
      await _show(t);
      final pool = _pool(t);
      final lens = t.widget(id('calendar-atlas'));
      final g = await t.startGesture(t.getCenter(id('g-lens')));
      await t.pump();
      await g.moveBy(const Offset(-25, 0));
      await t.pump(const Duration(milliseconds: 24));
      await g.cancel();
      final List<double> first = List<double>.of(
        pool.surface.height as List<double>,
      );
      expect(first.first, lessThan(first.last));
      await t.pump(const Duration(milliseconds: 48));
      expect(pool.surface.height, isNot(equals(first)));
      expect(t.widget(id('calendar-atlas')), same(lens));
      await t.tap(id('calendar-legend'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 58));
      expect(pool.clock.isActive, isFalse);
      expect(pool.surface.rings, isEmpty);
      await t.pumpAndSettle();
      await back(t);
      expect(pool.clock.isActive, isFalse);
    },
  );

  testWidgets(
    'entering reduced motion mid-wave retires light and keeps the static layer',
    (t) async {
      await _show(t);
      final pool = _pool(t), host = ownerOf(t);
      final gesture = await t.startGesture(dateCell(t, -2));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await gesture.cancel();
      expect(pool.clock.isActive, isTrue);
      host.change(() => host.reduced = true);
      await t.pumpAndSettle();
      expect(pool.clock.isActive, isFalse);
      expect(pool.surface.light, isNull);
      expect(pool.surface.rings, isEmpty);
      var repaints = 0;
      void changed() => repaints++;
      pool.surface.addListener(changed);
      host.change(() => host.haptics = !host.haptics);
      await t.pumpAndSettle();
      pool.surface.removeListener(changed);
      expect(repaints, 0);
      host.change(() => host.reduced = false);
      await t.pumpAndSettle();
      expect(pool.moving, isTrue);
      await t.tapAt(dateCell(t, -1));
      await t.pumpAndSettle();
      expect(pool.surface.fill, .6);
      expect(pool.clock.isActive, isFalse);
    },
  );

  testWidgets(
    'reduced motion and battery saver show a static meter, without touch ticks',
    (t) async {
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(
        device,
        (call) async => call.method == 'powerSave' ? true : null,
      );
      addTearDown(() => channel.setMockMethodCallHandler(device, null));
      for (final reduced in [false, true]) {
        if (reduced) channel.setMockMethodCallHandler(device, null);
        await _show(t, prefs: {'pool': true, 'reduced': reduced});
        final pool = _pool(t);
        expect(pool.moving, isFalse);
        expect(pool.surface.light, isNull);
        await t.tapAt(dateCell(t, -3));
        await t.pump();
        expect(pool.surface.fill, .4);
        expect(pool.surface.rings, isEmpty);
        expect(pool.clock.isActive, isFalse);
        await t.pumpAndSettle();
      }
    },
  );
}

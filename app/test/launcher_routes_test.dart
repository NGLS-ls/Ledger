import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'posting_test.dart' show press;

class _OnDevice extends Library {
  _OnDevice() : super(Directory('.')) {
    sample = LedgerBook.showcase();
    personal = LedgerBook.blank();
  }

  @override
  Future<bool> save({bool prefsOnly = false}) async => true;
}

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));

  testWidgets(
    'F01 a stale personal book checks the current route after mount',
    (t) async {
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(device, (call) async => null);
      addTearDown(() => channel.setMockMethodCallHandler(device, null));
      final store = _OnDevice()..demo = false;
      setBookDay(DateTime(2021, 11, 3));
      await t.pumpWidget(Ledger(library: store));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('deck')), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'overview keeps the template rail independent of the open drawer and resets on book change',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 720);
      addTearDown(t.view.reset);
      final store = _OnDevice();
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      channel.setMockMethodCallHandler(device, (call) async => null);
      addTearDown(() => channel.setMockMethodCallHandler(device, null));
      await t.pumpWidget(Ledger(library: store));
      await t.pumpAndSettle();
      final rail = find.byKey(const PageStorageKey('quick-templates-rail'));
      final drawer = find.byKey(const PageStorageKey('classic-drawer'));
      double offset(Finder box) => t
          .state<ScrollableState>(
            find.descendant(of: box, matching: find.byType(Scrollable)).first,
          )
          .position
          .pixels;
      Future<void> click(String key) async {
        await t.tap(find.byKey(Key(key)));
        await t.pumpAndSettle();
      }

      await click('drawer-grip');
      final opened = offset(drawer);
      expect(opened, greaterThan(200));
      await click('tab-4');
      await click('tab-0');
      expect(offset(drawer), closeTo(opened, 1));
      expect(offset(rail), 0);
      await t.drag(rail, const Offset(-121, 0));
      await t.pumpAndSettle();
      final horizontal = offset(rail);
      expect(horizontal, greaterThan(15));
      await click('tab-3');
      await click('tab-0');
      expect(offset(drawer), closeTo(opened, 1));
      expect(offset(rail), closeTo(horizontal, 1));
      store.demo = false;
      t.widget<Overview>(find.byType(Overview)).restart();
      await t.pumpAndSettle();
      expect(offset(drawer), 0);
      expect(rail, findsNothing);
      expect(find.text('今天还没记账'), findsWidgets);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'F42 F57 desktop routes leave read-only pages but keep unfinished edits',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 740);
      addTearDown(t.view.reset);
      final store = _OnDevice();
      final channel =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? wanted = 'plans';
      channel.setMockMethodCallHandler(device, (call) async {
        if (call.method != 'consumeRoute') return null;
        final value = wanted;
        wanted = null;
        return value;
      });
      addTearDown(() => channel.setMockMethodCallHandler(device, null));
      await t.pumpWidget(Ledger(library: store));
      await t.pumpAndSettle();
      final dynamic owner = t.state(find.byType(Overview, skipOffstage: false));
      Future<void> launch(String action) async {
        wanted = action;
        unawaited(owner.externalAction() as Future<void>);
        await t.pumpAndSettle();
        expect(wanted, isNull);
        expect(t.takeException(), isNull);
      }

      expect(find.text('周期账单'), findsWidgets);
      await launch('plans');
      await t.tap(find.text('YouTube Premium').first);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('confirm-due')), findsOneWidget);
      await launch('plans');
      expect(find.byKey(const Key('confirm-due')), findsNothing);
      expect(find.textContaining('18 个在扣'), findsOneWidget);
      await launch('report');
      expect(find.byKey(const Key('classic-prev')), findsOneWidget);
      await t.tap(find.byKey(const Key('classic-prev')));
      await t.pumpAndSettle();
      expect(find.text('11月支出'), findsWidgets);
      await launch('report');
      expect(find.text('12月支出'), findsWidgets);
      await launch('home');
      expect(find.byKey(const Key('deck')), findsOneWidget);
      await t.tap(find.byKey(const Key('deck')));
      await t.pumpAndSettle();
      expect(find.text('地铁'), findsWidgets);
      await launch('add');
      expect(find.byKey(const Key('merchant')), findsOneWidget);
      await press(t, '71+6');
      for (final action in ['report', 'home', 'add', 'plans']) {
        await launch(action);
        expect(find.text('71 + 6'), findsOneWidget);
        expect(find.byKey(const Key('merchant')), findsOneWidget);
      }
      expect(store.book.records.length, 1061);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
    },
  );
}

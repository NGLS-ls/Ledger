import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart'
    show BrandCache, Overview, ledgerLocales, device;
import 'package:ledger/services.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;

Future<void> mount(
  WidgetTester t,
  LedgerBook book,
  Json prefs, {
  bool narrow = false,
  bool english = false,
  Library? library,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = narrow ? const Size(320, 650) : const Size(380, 810);
  t.platformDispatcher.textScaleFactorTestValue = narrow ? 1.5 : 1;
  final cache = BrandCache(prefs, () async => null, () async => false);
  addTearDown(() {
    cache.dispose();
    t.view.reset();
    t.platformDispatcher.clearAllTestValues();
  });
  await t.pumpWidget(
    MaterialApp(
      locale: english ? const Locale('en') : ledgerLocales.first,
      supportedLocales: ledgerLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      key: UniqueKey(),
      theme: narrow ? ThemeData.dark() : ThemeData.light(),
      home: Overview(
        library: library,
        memoryBook: book,
        memoryPrefs: prefs,
        brands: cache,
        classic: true,
        restart: () {},
        mode: ThemeMode.system,
        changeMode: (_) {},
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> openHiddenChecklist(WidgetTester t) async {
  expect(by('setup-settings'), findsNothing);
  expect(by('setup-count'), findsNothing);
  await pop(t);
  await t.enterText(by('global-query'), '待设置项');
  await t.pumpAndSettle();
  await hit(t, by('action-待设置项'));
}

void main() {
  setUp(() => setBookDay(sampleDay));

  testWidgets(
    'pending items sit above the ledger group and disappear after the last skip',
    (t) async {
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, LedgerBook.blank(), prefs, narrow: true);
      await hit(t, by('dock-search'));
      await hit(t, find.text('全部设置'));
      final setup = by('setup-settings');
      expect(
        t.getBottomLeft(setup).dy,
        lessThan(t.getTopLeft(find.text('账本')).dy),
      );
      expect(t.getTopLeft(setup).dx, t.getTopLeft(by('book-settings')).dx);
      expect(
        find.descendant(of: setup, matching: by('setup-count')),
        findsOneWidget,
      );
      expect(by('replay-tour'), findsOneWidget);
      await hit(t, setup);
      for (final id in [
        'week',
        'month',
        'plans',
        'brands',
        'network',
        'rates',
      ]) {
        await hit(t, by('setup-skip-$id'));
      }
      await pop(t);
      expect(
        find.descendant(of: setup, matching: find.text('1')),
        findsOneWidget,
      );
      await hit(t, setup);
      await hit(t, by('setup-skip-budget'));
      await pop(t);
      await openHiddenChecklist(t);
      expect(find.text('清单已完成'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'English setup keeps dates and status readable at large text scale',
    (t) async {
      await mount(
        t,
        LedgerBook.blank(),
        {'summaryFirst': true},
        english: true,
        narrow: true,
      );
      await hit(t, by('dock-search'));
      await hit(t, by('action-全部设置'));
      expect(find.text('Take a tour'), findsOneWidget);
      expect(find.text('CNY'), findsOneWidget);
      await hit(t, by('setup-settings'));
      expect(find.text('Mon'), findsOneWidget);
      expect(find.text('Day 1'), findsOneWidget);
      await hit(t, by('setup-budget'));
      expect(find.text('Weekly'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'first install asks only by tap, respects offline and does not prompt twice',
    (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      final requests = <String>[];
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'microphoneAccess') {
          requests.add(call.method);
          return requests.length > 1;
        }
        if (call.method == 'reminders' &&
            call.arguments['operation'] == 'request') {
          requests.add(call.method);
          return {'granted': true};
        }
        if (call.method == 'holdDictation' || call.method == 'dictate') {
          requests.add(call.method);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      final root = (await t.runAsync(
        () => Directory.systemTemp.createTemp('network-setup-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final lib = Library(root, clock: () => sampleDay);
      await t.runAsync(() => lib.open());
      await mount(t, lib.book, lib.preferences, narrow: true, library: lib);
      expect(by('welcome-next'), findsOneWidget);
      expect(by('net-recommend'), findsNothing);
      expect(requests, isEmpty);
      await hit(t, by('allow-mic'));
      expect(find.text('重试'), findsOneWidget);
      await hit(t, by('allow-mic'));
      expect(find.text('重试'), findsNothing);
      await hit(t, by('allow-notifications'));
      expect(lib.preferences['bill.enabled'], true);
      expect(requests, ['microphoneAccess', 'microphoneAccess', 'reminders']);
      await hit(t, by('welcome-next'));
      expect(find.text('联网选项'), findsOneWidget);
      expect(by('net-recommend'), findsOneWidget);
      await hit(t, by('net-brands'));
      await hit(t, by('net-updates'));
      expect(lib.preferences['autoBrand'], isNull);
      expect(lib.preferences[Online.updates.key], isNull);
      await hit(t, by('net-offline'));
      expect(by('try-ticket'), findsOneWidget);
      expect(by('deck'), findsOneWidget);
      await hit(t, by('guide-close'));
      expect(by('try-ticket'), findsNothing);
      await t.pumpWidget(const SizedBox());
      var flushed = false;
      lib.flush().then((_) => flushed = true);
      for (int i = 0; i < 100 && !flushed; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await t.pump(const Duration(milliseconds: 24));
      }
      expect(flushed, isTrue);
      final next = Library(root, clock: () => sampleDay);
      await t.runAsync(() => next.open());
      expect(next.preferences['setup.network.seen'], true);
      expect(next.preferences['autoBrand'], isNull);
      expect(Online.values.any((s) => next.preferences[s.key] == true), false);
      await mount(t, next.book, next.preferences, library: next);
      expect(by('welcome-next'), findsNothing);
      expect(by('try-ticket'), findsNothing);
      expect(by('net-save'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'review preserves earlier manual checks, Wi-Fi settings and repository choice',
    (t) async {
      final prefs = <String, dynamic>{
        'summaryFirst': true,
        'autoBrand': true,
        'brandWifi': false,
        Online.updates.key: true,
        'updatesAuto': false,
        'releaseRepo': 'example/alternate',
        Online.coins.key: true,
        'ratesAuto': true,
      };
      await mount(t, LedgerBook.showcase(), prefs);
      expect(by('net-save'), findsNothing);
      await hit(t, by('dock-search'));
      await hit(t, find.text('全部设置'));
      await openHiddenChecklist(t);
      await hit(t, by('setup-network'));
      await hit(t, by('net-save'));
      expect(prefs[Online.updates.key], true);
      expect(prefs['updatesAuto'], false);
      expect(prefs['releaseRepo'], 'example/alternate');
      expect(prefs['autoBrand'], true);
      expect(prefs['brandWifi'], false);
      expect(prefs['ratesAuto'], true);
      expect(prefs[Online.coins.key], true);
      expect(prefs[Online.chat.key], isNot(true));
    },
  );

  testWidgets(
    'one checklist sheet saves Wi-Fi, updates and quotes independently from AI and search',
    (t) async {
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, LedgerBook.blank(), prefs, narrow: true);
      await hit(t, by('setup-list'));
      await hit(t, by('setup-network'));
      for (final key in ['brands', 'updates', 'fiat']) {
        await hit(t, by('net-$key'));
      }
      expect(prefs.containsKey('autoBrand'), false);
      expect(prefs.containsKey(Online.fiat.key), false);
      await hit(t, by('net-save'));
      expect(prefs['autoBrand'], true);
      expect(prefs['brandWifi'], true);
      expect(prefs['updatesAuto'], true);
      expect(prefs[Online.updates.key], true);
      expect(prefs['ratesAuto'], true);
      expect(prefs[Online.fiat.key], true);
      for (final s in [Online.chat, Online.icons, Online.coins]) {
        expect(prefs[s.key], isNot(true));
      }
      for (final id in ['network', 'brands', 'rates']) {
        expect(by('setup-skip-$id'), findsNothing);
      }
      await hit(t, by('setup-network'));
      await hit(t, by('net-wifi'));
      await hit(t, by('net-updates'));
      await pop(t);
      expect(prefs['brandWifi'], true);
      expect(prefs['updatesAuto'], true);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'recommended network choices are explicit, optional access stays off',
    (t) async {
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, LedgerBook.blank(), prefs, narrow: true);
      await hit(t, by('setup-list'));
      await hit(t, by('setup-network'));
      Semantics state(String name) => t.widget<Semantics>(
        find
            .descendant(of: by('net-$name'), matching: find.byType(Semantics))
            .first,
      );
      expect(state('wifi').properties.enabled, false);
      expect(state('refresh').properties.enabled, false);
      await hit(t, by('net-brands'));
      expect(state('wifi').properties.enabled, true);
      expect(state('wifi').properties.toggled, true);
      await hit(t, by('net-fiat'));
      expect(state('refresh').properties.toggled, true);
      await hit(t, by('net-refresh'));
      await hit(t, by('net-fiat'));
      await hit(t, by('net-fiat'));
      expect(state('refresh').properties.toggled, false);
      expect(prefs['ratesAuto'], isNull);
      await hit(t, by('net-recommend'));
      expect(by('net-save'), findsNothing);
      for (final k in [
        'autoBrand',
        'brandWifi',
        'updatesAuto',
        'ratesAuto',
        Online.fiat.key,
        Online.updates.key,
        Online.icons.key,
      ]) {
        expect(prefs[k], true, reason: k);
      }
      expect(prefs[Online.coins.key], isNot(true));
      expect(prefs[Online.chat.key], isNot(true));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'budget and period only commit together, default days count as confirmed',
    (t) async {
      final book = LedgerBook.blank();
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, book, prefs);
      expect(
        find.descendant(of: by('setup-count'), matching: find.text('7')),
        findsOneWidget,
      );
      expect(find.text('待设置项'), findsOneWidget);
      await hit(t, by('setup-next'));
      await hit(
        t,
        find.descendant(of: by('amount-mode'), matching: find.text('每周预算')),
      );
      await pop(t);
      expect(prefs['budget.focus'], isNull);
      expect(
        find.descendant(of: by('setup-count'), matching: find.text('7')),
        findsOneWidget,
      );
      await hit(t, by('setup-next'));
      await hit(
        t,
        find.descendant(of: by('amount-mode'), matching: find.text('每周预算')),
      );
      await hit(t, by('amount-8'));
      await hit(t, by('amount-0'));
      await hit(t, find.text('完成'));
      expect(prefs['budget.focus'], 'week');
      expect((book.weekBudget, book.budget), (8000, 0));
      await hit(t, by('setup-next'));
      await hit(t, by('week-origin-1'));
      await hit(t, by('setup-next'));
      await hit(t, by('month-origin-1'));
      expect((book.weekStart, book.statementDay), (1, 1));
      expect(
        find.descendant(of: by('setup-count'), matching: find.text('4')),
        findsOneWidget,
      );
      expect(book.records, isEmpty);
      expect(book.plans, isEmpty);
      await mount(t, book, prefs);
      expect(
        find.descendant(of: by('setup-count'), matching: find.text('4')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'existing decisions, skip, restore and global controls stay offline on narrow screens',
    (t) async {
      final book = LedgerBook.blank()
        ..budget = 150000
        ..weekStart = 7
        ..statementDay = 23;
      final prefs = <String, dynamic>{'summaryFirst': true, 'brandAsked': true};
      await mount(t, book, prefs, narrow: true);
      expect(
        find.descendant(of: by('setup-count'), matching: find.text('3')),
        findsOneWidget,
      );
      await hit(t, by('setup-list'));
      expect(by('setup-skip-brands'), findsNothing);
      expect(by('setup-skip-week'), findsNothing);
      for (final s in ['plans', 'network', 'rates']) {
        await hit(t, by('setup-skip-$s'));
      }
      expect(find.text('清单已完成'), findsOneWidget);
      await hit(t, by('setup-skip-network'));
      await hit(t, find.text('不再提醒'));
      await pop(t);
      expect(by('setup-next'), findsNothing);
      await mount(t, book, prefs, narrow: true);
      expect(by('setup-next'), findsNothing);
      await hit(t, by('dock-search'));
      await hit(t, find.text('全部设置'));
      await openHiddenChecklist(t);
      await hit(t, find.text('恢复提醒'));
      expect(prefs['setup.resume'], 0);
      await pop(t);
      expect(by('setup-next'), findsOneWidget);
      expect(
        find.descendant(of: by('setup-count'), matching: find.text('1')),
        findsOneWidget,
      );
      expect(Online.values.any((s) => prefs.containsKey(s.key)), isFalse);
      expect(prefs.containsKey('autoBrand'), isFalse);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'dismissal survives a preferences save and restart, expiration restores only pending tasks',
    (t) async {
      final book = LedgerBook.blank();
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, book, prefs);
      await hit(t, by('setup-more'));
      await hit(t, find.text('跳过「预算与周期」'));
      expect(
        find.descendant(of: by('setup-count'), matching: find.text('6')),
        findsOneWidget,
      );
      await hit(t, by('setup-more'));
      await hit(t, find.text('7 天后提醒'));
      expect(by('setup-next'), findsNothing);
      final loaded = await t.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('setup_test');
        try {
          final lib = Library(dir, clock: () => sampleDay);
          await lib.open(target: false);
          lib.preferences.addAll(prefs);
          expect(await lib.save(), isTrue);
          final again = Library(dir, clock: () => sampleDay);
          await again.open();
          return again;
        } finally {
          await dir.delete(recursive: true);
        }
      });
      expect(loaded!.book.demo, isFalse);
      final data = loaded.preferences;
      expect(
        DateTime.fromMillisecondsSinceEpoch(data['setup.resume'])
            .difference(DateTime.now())
            .inHours,
        inInclusiveRange(167, 168),
      );
      await mount(t, loaded.book, data);
      expect(by('setup-next'), findsNothing);
      data['setup.resume'] = DateTime.now().millisecondsSinceEpoch - 100;
      await mount(t, loaded.book, data);
      expect(
        find.descendant(of: by('setup-count'), matching: find.text('6')),
        findsOneWidget,
      );
      await mount(t, LedgerBook.showcase(), data);
      expect(by('setup-next'), findsNothing);
      expect(find.text('品牌图标未下载'), findsOneWidget);
    },
  );

  testWidgets(
    'service screens require separate consent and opening one does not mark it complete',
    (t) async {
      final b = LedgerBook.blank();
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, b, prefs);
      await hit(t, by('setup-list'));
      for (final s in ['network', 'rates', 'plans']) {
        await hit(t, by('setup-$s'));
        await pop(t);
        expect(by('setup-skip-$s'), findsOneWidget);
      }
      await hit(t, by('setup-brands'));
      expect(find.text('联网下载品牌图标？'), findsOneWidget);
      await hit(t, find.text('暂不开启'));
      expect(by('setup-skip-brands'), findsNothing);
      expect(prefs['autoBrand'], isNot(true));
      expect(Online.values.any((s) => prefs[s.key] == true), isFalse);
      expect(b.plans, isEmpty);
    },
  );
}

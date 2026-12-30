import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show BrandCache, Overview, ledgerLocales;
import 'package:ledger/services.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;

Future<void> mount(
  WidgetTester t,
  LedgerBook book,
  Json prefs, {
  bool narrow = false,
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
      locale: ledgerLocales.first,
      supportedLocales: ledgerLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      key: UniqueKey(),
      theme: narrow ? ThemeData.dark() : ThemeData.light(),
      home: Overview(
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

void main() {
  setUp(() => setBookDay(sampleDay));

  testWidgets(
    'budget and period only commit together, default days count as confirmed',
    (t) async {
      final book = LedgerBook.blank();
      final prefs = <String, dynamic>{'summaryFirst': true};
      await mount(t, book, prefs);
      expect(find.text('清单 · 7'), findsOneWidget);
      await hit(t, by('setup-next'));
      await hit(t, find.text('每周'));
      await pop(t);
      expect(prefs['budget.focus'], isNull);
      expect(find.text('清单 · 7'), findsOneWidget);
      await hit(t, by('setup-next'));
      await hit(t, find.text('每周'));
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
      expect(find.text('清单 · 4'), findsOneWidget);
      expect(book.records, isEmpty);
      expect(book.plans, isEmpty);
      await mount(t, book, prefs);
      expect(find.text('清单 · 4'), findsOneWidget);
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
      expect(find.text('清单 · 3'), findsOneWidget);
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
      await hit(t, by('setup-settings'));
      await hit(t, find.text('恢复提醒'));
      expect(prefs['setup.resume'], 0);
      await pop(t);
      await pop(t);
      if (find.text('全部设置').evaluate().isNotEmpty) await pop(t);
      expect(by('setup-next'), findsOneWidget);
      expect(find.text('清单 · 1'), findsOneWidget);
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
      expect(find.text('清单 · 6'), findsOneWidget);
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
      expect(find.text('清单 · 6'), findsOneWidget);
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

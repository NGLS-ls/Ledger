import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview;
import 'package:ledger/services.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;

// An empty personal ledger with its own disk, clock and simulated host.
// Reopening discards both in-memory services and the active ledger.
final class _Host {
  _Host(this.dir);
  final Directory dir;
  DateTime now = DateTime.utc(2026, 12, 29, 10);
  late Library lib;
  late OnlineServices service;
  LedgerBook get book => lib.book;
  Json? reply;
  int requests = 0;

  Future<void> open({bool first = false}) async {
    lib = Library(dir, clock: () => now);
    await lib.open(target: first ? false : null);
    expect(lib.demo, isFalse);
    service = OnlineServices(
      lib.preferences,
      clock: () => now,
      transport: (uri, headers, body) async {
        requests++;
        return reply ?? (throw const ServiceFailure('模拟离线'));
      },
    );
    if (first) {
      service
        ..setAllowed(Online.fiat, true)
        ..setAllowed(Online.coins, true);
    }
  }

  Future<void> reopen() async {
    expect(await lib.save(), isTrue, reason: lib.problem);
    await lib.flush();
    service.close();
    await open();
  }

  Future<int> refresh([Online source = Online.fiat]) =>
      service.update(source, book);
  bool get due => service.due(Online.fiat, book.options);
}

int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
Json _fiat(DateTime? time, {double usd = .125}) => {
  'result': 'success',
  'base_code': 'CNY',
  'rates': {'CNY': 1, 'USD': usd},
  if (time != null) 'time_last_update_unix': _seconds(time),
};

// A fresh isolate has no access to the original Library or cached globals.
Future<(int?, int?, int, int, bool)> _readFresh(String path, DateTime now) =>
    Isolate.run(() async {
      final disk = Library(Directory(path), clock: () => now);
      await disk.open();
      final b = disk.book;
      return (
        b.rate('USD'),
        b.convert(2000000, 'USD'),
        b.all.sum(Flow.expense),
        b.balance('usd'),
        b.rates['USD']!.manual,
      );
    });

void main() {
  testWidgets('the alternate editor can restore an existing offline price', (
    t,
  ) async {
    await boot(t);
    final dynamic owner = t.state(find.byType(Overview));
    final book = owner.book as LedgerBook;
    book.rates['USD'] = const Quote(7123456, '', '内置');
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.byIcon(Icons.tune_rounded));
    await tap(find.text('汇率与币价'));
    await tap(find.text('美元  USD'));
    await tap(find.text('手动输入报价'));
    await t.enterText(find.byType(TextFormField), '6.987');
    await tap(find.text('保存'));
    expect(book.rate('USD'), 6987000);
    expect(book.rates['USD']!.manual, isTrue);
    await tap(find.text('美元  USD'));
    await tap(find.text('恢复在线报价'));
    expect(book.rate('USD'), 7123456);
    expect(book.rates['USD']!.manual, isFalse);
  });

  group('disk-backed quotes', _diskCases);
}

void _diskCases() {
  late _Host host;
  setUp(() async {
    host = _Host(await Directory.systemTemp.createTemp('ledger-quote-test-'));
    await host.open(first: true);
  });
  tearDown(() async {
    host.service.close();
    await host.dir.delete(recursive: true);
    setBookDay(sampleDay);
  });

  test(
    'F53 a failed retry after clock rollback is throttled across restarts',
    () async {
      final stamp = host.now;
      host.reply = _fiat(stamp);
      expect(await host.refresh(), 1);
      host.now = stamp.subtract(const Duration(days: 2));
      await host.reopen();
      expect(host.due, isTrue);
      host.reply = null;
      await expectLater(host.refresh(), throwsA(isA<ServiceFailure>()));
      host.now = host.now.add(const Duration(minutes: 19, seconds: 59));
      await host.reopen();
      expect(host.due, isFalse);
      expect(await host.refresh(), 0);
      expect(host.requests, 2);
      expect(host.book.rate('USD'), 8000000);
      host.now = host.now.add(const Duration(seconds: 1));
      expect(host.due, isTrue);
      // Corrections at the exact same provider timestamp remain valid.
      host.reply = _fiat(stamp, usd: .2);
      expect(await host.refresh(), 1);
      expect(host.book.rate('USD'), 5000000);
      await host.reopen();
      expect(host.due, isFalse);
    },
  );

  test(
    'F53 stale snapshots do not roll back a price or claim another 20 hours',
    () async {
      final stamp = host.now.subtract(const Duration(hours: 3));
      host.reply = _fiat(stamp);
      expect(await host.refresh(), 1);
      final success = host.book.options['success.fiat'];
      host.now = host.now.add(const Duration(hours: 20));
      await host.reopen();
      host.reply = _fiat(stamp.subtract(const Duration(seconds: 1)), usd: .2);
      await expectLater(host.refresh(), throwsA(isA<ServiceFailure>()));
      await host.reopen();
      expect(host.book.rate('USD'), 8000000);
      expect(host.book.options['cached.USD']['micros'], 8000000);
      expect(host.book.options['success.fiat'], success);
      expect(host.due, isFalse);
      host.now = host.now.add(const Duration(minutes: 20));
      expect(host.due, isTrue);
      host.reply = _fiat(stamp, usd: .2);
      expect(await host.refresh(), 1);
      expect(host.book.rate('USD'), 5000000);
    },
  );

  test(
    'an undated reply cannot displace a dated observation by the same provider',
    () async {
      final observed = host.now.subtract(const Duration(minutes: 7));
      host.reply = _fiat(observed);
      expect(await host.refresh(), 1);
      final success = host.book.options['success.fiat'];
      host.now = host.now.add(const Duration(hours: 20));
      await host.reopen();
      host.reply = _fiat(null, usd: .2);
      await expectLater(host.refresh(), throwsA(isA<ServiceFailure>()));
      expect(host.book.options['success.fiat'], success);
      expect(host.book.rate('USD'), 8000000);
      expect(host.book.rates['USD']!.date, observed.toIso8601String());
    },
  );

  test(
    'F53 a local fallback clock cannot outrank the first real observation',
    () async {
      final stamp = host.now;
      host.now = DateTime.utc(2036);
      host.reply = _fiat(null);
      expect(await host.refresh(), 1);
      expect(LedgerRate(host.book, 'USD').replace('7', host.now), isTrue);
      host.now = stamp;
      await host.reopen();
      host.reply = _fiat(stamp, usd: .2);
      expect(await host.refresh(), 0);
      expect(host.book.rate('USD'), 7000000);
      expect(host.book.rates['USD']!.manual, isTrue);
      await host.reopen();
      expect(host.service.useOnline(host.book, 'USD'), isTrue);
      expect(host.book.rate('USD'), 5000000);
      expect(host.book.rates['USD']!.date, stamp.toIso8601String());
    },
  );

  test(
    'a receipt time cannot mask a later refresh whose exchange closed earlier',
    () async {
      host.reply = _fiat(null);
      expect(await host.refresh(), 1);
      expect(LedgerRate(host.book, 'USD').replace('7', host.now), isTrue);
      final observed = host.now.subtract(const Duration(hours: 1));
      host.now = host.now.add(const Duration(hours: 20));
      await host.reopen();
      host.reply = _fiat(observed, usd: .2);
      expect(await host.refresh(), 0);
      expect(host.service.useOnline(host.book, 'USD'), isTrue);
      expect(host.book.rate('USD'), 5000000);
      // The public timestamp is now authoritative even if the client
      // subsequently changes its clock to a date before that observation.
      host.now = observed.subtract(const Duration(days: 1));
      await host.reopen();
      host.reply = _fiat(observed.subtract(const Duration(seconds: 1)));
      await expectLater(host.refresh(), throwsA(isA<ServiceFailure>()));
      expect(host.book.rate('USD'), 5000000);
    },
  );

  test('F53 mixed coin snapshots compare each source timestamp behind the manual override', () async {
    final stamp = _seconds(host.now);
    host.reply = {
      'bitcoin': {'cny': 310000, 'last_updated_at': stamp},
      'ethereum': {'cny': 13000, 'last_updated_at': stamp - 500},
    };
    expect(await host.refresh(Online.coins), 2);
    expect(LedgerRate(host.book, 'BTC').replace('320000', host.now), isTrue);
    host.book.rates['DOGE'] = Quote(700000, '', Online.coins.origin);
    host.book.rates['SOL'] = const Quote(30000000, '2031-03-03', '迁移报价');
    host.now = host.now.add(const Duration(days: 1));
    await host.reopen();
    host.reply = {
      'bitcoin': {'cny': 290000, 'last_updated_at': stamp - 1},
      'ethereum': {'cny': 14000, 'last_updated_at': stamp - 400},
      'dogecoin': {'cny': .9, 'last_updated_at': stamp},
      'solana': {'cny': 123, 'last_updated_at': stamp},
    };
    expect(await host.refresh(Online.coins), 3);
    await host.reopen();
    expect(host.book.rate('ETH'), 14000000000);
    expect(host.book.rate('DOGE'), 900000);
    expect(host.book.rate('SOL'), 123000000);
    expect(host.book.rate('BTC'), 320000000000);
    expect(host.service.useOnline(host.book, 'BTC'), isTrue);
    expect(host.book.rate('BTC'), 310000000000);
  });

  test(
    'F53 legacy offsets compare as instants and missing timestamps stay usable',
    () async {
      // UTC 09:00, not midnight UTC. No cache exists in this older archive.
      host.book.rates['USD'] = Quote(
        8000000,
        '2026-12-29T00:00:00-09:00',
        Online.fiat.origin,
      );
      host.book.options['success.fiat'] = '2026-12-28T23:00:01+09:00';
      await host.reopen();
      expect(host.due, isFalse);
      host.now = host.now.add(const Duration(seconds: 1));
      expect(host.due, isTrue);
      host.reply = _fiat(DateTime.utc(2026, 12, 29, 8, 59, 59), usd: .2);
      await expectLater(host.refresh(), throwsA(isA<ServiceFailure>()));
      expect(host.book.rate('USD'), 8000000);
      host.reply = _fiat(DateTime.utc(2026, 12, 29, 9), usd: .2);
      expect(
        await host.service.update(Online.fiat, host.book, manual: true),
        1,
      );
      expect(host.book.rate('USD'), 5000000);
    },
  );

  test(
    'a malformed restore cache never makes a saved manual quote unreadable',
    () async {
      final b = host.book;
      expect(LedgerRate(b, 'USD').replace('7', host.now), isTrue);
      final current = b.rates['USD'];
      for (final override in <Json>[
        {'date': 'not a date'},
        {'date': '2026-02-31'},
        {'exactMicros': '7/2'},
        {'exactMicros': false},
        {'from': 'x' * 161},
      ]) {
        b.options['cached.USD'] = {'micros': 8000000, 'date': '', ...override};
        expect(host.service.useOnline(b, 'USD'), isFalse);
        expect(b.rates['USD'], same(current));
      }
      // Previous local snapshots did not require a provider name.
      b.options['cached.USD'] = {'micros': 8000000, 'date': ''};
      expect(host.service.useOnline(b, 'USD'), isTrue);
      await host.reopen();
      expect(host.book.rate('USD'), 8000000);
    },
  );

  test('restoring a saved high precision price survives a cold open without repricing history', () async {
    final b = host.book;
    b.rates['USD'] = Quote(
      7123456,
      '2026-12-28',
      '迁移报价',
      exactMicros: ExactMinor.fromRatio(
        BigInt.from(712345649),
        BigInt.from(100),
      ),
    );
    b.accounts.add(Account('usd', '美元', 4000000, unit: 'USD'));
    final original = b.add(
      const Entry(
        0,
        '08:00',
        '原价',
        14246913,
        Kind.food,
        account: 'usd',
        unit: 'USD',
        nativeAmount: 2000000,
      ),
    );
    expect(original.exactCny, isNotNull);
    expect(LedgerRate(b, 'USD').replace('7', host.now), isTrue);
    await host.reopen();
    expect(await _readFresh(host.dir.path, host.now), (
      7000000,
      14000000,
      14246913,
      2000000,
      true,
    ));
    expect(host.service.useOnline(host.book, 'USD'), isTrue);
    await host.reopen();
    expect(await _readFresh(host.dir.path, host.now), (
      7123456,
      14246913,
      14246913,
      2000000,
      false,
    ));
    expect(encodeEntry(host.book.records[original.id]!), encodeEntry(original));
    // A subsequent server refresh replaces only the current price.
    host.reply = _fiat(host.now);
    expect(await host.refresh(), 1);
    await host.reopen();
    expect(await _readFresh(host.dir.path, host.now), (
      8000000,
      16000000,
      14246913,
      2000000,
      false,
    ));
    expect(encodeEntry(host.book.records[original.id]!), encodeEntry(original));
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview, Ledger, device;
import 'package:ledger/services.dart';
import 'package:ledger/storage.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

// No device or filesystem. Keep this ledger alive across a simulated resume,
// then deliver the two independent price feeds at a known point in a fling.
class _Store extends Library {
  _Store() : super(Directory('.')) {
    preferences['pool'] = false;
    personal = LedgerBook.blank();
    sample = LedgerBook.blank(demo: true);
    for (int i = 0; i < 10; i++) {
      sample.add(Entry(-i, '08:00', '早餐', 1000, Kind.food, account: ''));
    }
    sample.rates['USD'] = const Quote(7000000, '', '初始');
    sample.rates['BTC'] = const Quote(310000000000, '', '初始');
  }

  final saved = <(bool demo, int version, bool prefsOnly)>[];
  bool rotating = false;
  @override
  bool get switching => rotating;

  @override
  Future<bool> save({bool prefsOnly = false}) async {
    saved.add((demo, book.revision, prefsOnly));
    return true;
  }
}

class _Headers implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(Json data) : super(Stream.value(utf8.encode(jsonEncode(data))));
  @override
  int get statusCode => 200;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.reply);
  final Future<Json?> reply;
  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() async {
    final data = await reply;
    if (data == null) throw const SocketException('offline');
    return _Response(data);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client implements HttpClient {
  _Client(this.feeds);
  final Map<String, Completer<Json?>> feeds;
  @override
  Duration? connectionTimeout;
  @override
  String? userAgent;
  @override
  void close({bool force = false}) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) async =>
      _Request(feeds[uri.host]!.future);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _fiat = {
  'result': 'success',
  'base_code': 'CNY',
  'rates': {'CNY': 1, 'USD': .125},
};

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));

  Future<dynamic> boot(WidgetTester t, _Store lib) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 720);
    addTearDown(t.view.reset);
    final channel =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    channel.setMockMethodCallHandler(device, (call) async => null);
    addTearDown(() => channel.setMockMethodCallHandler(device, null));
    await t.pumpWidget(Ledger(library: lib));
    await t.pumpAndSettle();
    return t.state(find.byType(Overview));
  }

  Future<void> coast(WidgetTester t, dynamic state) async {
    state.settle(-5, byTicket: true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 48));
    expect(state.position.isAnimating, isTrue);
    expect(state.position.value, inExclusiveRange(-5, 0));
  }

  Future<void> resume(
    WidgetTester t,
    dynamic s,
    Future<void> Function(Completer<Json?> fiat, Completer<Json?> coins) run,
  ) async {
    final fiat = Completer<Json?>(), coins = Completer<Json?>();
    final feeds = {'open.er-api.com': fiat, 'api.coingecko.com': coins};
    s.prefs['ratesAuto'] = true;
    s.online.setAllowed(Online.fiat, true);
    s.online.setAllowed(Online.coins, true);
    await HttpOverrides.runZoned(() async {
      s.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await t.pump();
      expect(s.updating, containsAll([Online.fiat, Online.coins]));
      await run(fiat, coins);
      await t.pump();
      await t.pumpAndSettle();
      expect(s.updating, isEmpty);
    }, createHttpClient: (_) => _Client(feeds));
  }

  testWidgets(
    'a due JPY bill waits for a current quote and posts exactly once on refresh',
    (t) async {
      final now = DateTime.now();
      setBookDay(now);
      final lib = _Store()..demo = false;
      final b = lib.book;
      b.accounts.add(Account('cny', '人民币卡', 20000));
      b.options['postDue'] = true;
      b.options['success.fiat'] = now
          .subtract(const Duration(hours: 5))
          .toUtc()
          .toIso8601String();
      b.rates['JPY'] = const Quote(65000, '2001-01-01', '旧价');
      final p = b.add(
        const Entry(
          0,
          '00:00',
          '日元订阅',
          6500,
          Kind.cloud,
          unit: 'JPY',
          nativeAmount: 1000,
          account: 'cny',
          flow: Flow.planned,
          settleCny: true,
          auto: true,
        ),
      );
      final s = await boot(t, lib);
      expect(b.records, isEmpty);
      await resume(t, s, (fiat, coins) async {
        expect(b.balance('cny'), 20000);
        fiat.complete({
          'base_code': 'CNY',
          'result': 'success',
          'rates': {'CNY': 1, 'JPY': 20},
          'time_last_update_unix': now.millisecondsSinceEpoch ~/ 1000,
        });
        coins.complete(null);
      });
      expect(b.linked[p.occurrenceKey], b.records.values.single.id);
      expect(b.balance('cny'), 15000);
      expect(b.records.values.single.billPrice, (unit: 'JPY', raw: 1000));
      expect(b.postDue(start: 0, clock: now), 0);
      expect(
        lib.saved.any((s) => !s.$1 && s.$2 == b.revision && !s.$3),
        isTrue,
      );
    },
  );

  testWidgets(
    'F53 failed refresh does not stop a moving ticket, evict its caches or save twice',
    (t) async {
      final lib = _Store(), b = lib.book;
      final s = await boot(t, lib);
      final revision = b.revision, rows = b.all;
      final roll = s.roll, epoch = s.viewEpoch, stats = s.stats;
      await resume(t, s, (fiat, coins) async {
        await coast(t, s);
        fiat.complete(null);
        coins.complete(null);
        await t.pump(const Duration(milliseconds: 16));
        expect(s.position.isAnimating, isTrue);
        expect(lib.saved, isEmpty);
      });
      expect(s.committed, -5);
      expect(b.revision, revision);
      expect(b.all, same(rows));
      expect(s.roll, same(roll));
      expect(s.stats, same(stats));
      expect(s.viewEpoch, epoch);
      expect(b.options['issue.fiat'], isA<String>());
      expect(b.options['issue.coins'], isA<String>());
      expect(lib.saved, [(true, revision, false)]);
    },
  );

  testWidgets(
    'unchanged values and manual overrides only update cache metadata',
    (t) async {
      final lib = _Store(), b = lib.book;
      b.rates['USD'] = const Quote(7100000, '', '手动', manual: true);
      final s = await boot(t, lib);
      final revision = b.revision, rows = b.all, epoch = s.viewEpoch;
      await resume(t, s, (fiat, coins) async {
        fiat.complete(_fiat);
        coins.complete({
          'bitcoin': {'cny': 310000},
        });
      });
      expect(b.rate('USD'), 7100000);
      expect(b.options['cached.USD']['micros'], 8000000);
      expect(b.rates['BTC']!.from, Online.coins.origin);
      expect(b.revision, revision);
      expect(b.all, same(rows));
      expect(s.viewEpoch, epoch);
      expect(lib.saved, [(true, revision, false)]);
    },
  );

  testWidgets(
    'two prices taking effect during a spring publish once without repricing postings',
    (t) async {
      final lib = _Store(), b = lib.book;
      final s = await boot(t, lib);
      final revision = b.revision, epoch = s.viewEpoch;
      final original = b.all.sum(Flow.expense);
      await resume(t, s, (fiat, coins) async {
        await coast(t, s);
        fiat.complete(_fiat);
        coins.complete({
          'bitcoin': {'cny': 312000},
        });
        await t.pump(const Duration(milliseconds: 16));
        expect(s.position.isAnimating, isTrue);
        expect(b.rate('USD'), 7000000);
        expect(lib.saved, isEmpty);
      });
      expect(b.rate('USD'), 8000000);
      expect(b.rate('BTC'), 312000000000);
      expect(b.all.sum(Flow.expense), original);
      expect(s.position.value, -5);
      expect(b.revision, revision + 2);
      expect(s.ledgerRevision.value, b.revision);
      expect(s.viewEpoch, epoch + 1);
      expect(lib.saved, [(true, b.revision, false)]);
    },
  );

  testWidgets(
    'a revoked response waiting on the ticket cannot post after re-enabling access',
    (t) async {
      final lib = _Store(), b = lib.book;
      final s = await boot(t, lib);
      final revision = b.revision;
      await resume(t, s, (fiat, coins) async {
        await coast(t, s);
        fiat.complete(_fiat);
        coins.complete({
          'bitcoin': {'cny': 312000},
        });
        await t.pump(const Duration(milliseconds: 16));
        for (final source in [Online.fiat, Online.coins]) {
          s.online.setAllowed(source, false);
          s.online.setAllowed(source, true);
        }
      });
      expect(b.revision, revision);
      expect(b.rate('USD'), 7000000);
      expect(b.rate('BTC'), 310000000000);
      expect(
        b.options.keys.where(
          (k) => k.startsWith('issue.') || k.startsWith('success.'),
        ),
        isEmpty,
      );
      expect(lib.saved, isEmpty);
    },
  );

  testWidgets(
    'equal displayed prices with different precision do invalidate current valuations',
    (t) async {
      final lib = _Store(), b = lib.book;
      b.rates['USD'] = Quote(
        8000000,
        '',
        '迁移报价',
        exactMicros: ExactMinor.fromRatio(
          BigInt.from(800000049),
          BigInt.from(100),
        ),
      );
      final s = await boot(t, lib);
      final revision = b.revision;
      expect(b.convert(2000000, 'USD'), 16000001);
      await resume(t, s, (fiat, coins) async {
        fiat.complete(_fiat);
        coins.complete({
          'bitcoin': {'cny': 310000},
        });
      });
      expect(b.revision, revision + 1);
      expect(b.convert(2000000, 'USD'), 16000000);
      expect(lib.saved, [(true, b.revision, false)]);
    },
  );

  for (final switching in [true, false]) {
    testWidgets(
      'a response arriving ${switching ? "during" : "after"} a book switch cannot publish or save either ledger',
      (t) async {
        final lib = _Store(), old = lib.book;
        final s = await boot(t, lib);
        final revision = old.revision;
        await resume(t, s, (fiat, coins) async {
          if (switching) {
            lib.rotating = true;
          } else {
            lib.demo = false;
          }
          fiat.complete(_fiat);
          coins.complete(null);
        });
        expect(old.rate('USD'), 7000000);
        expect(old.revision, revision);
        expect(old.options.containsKey('success.fiat'), isFalse);
        expect(old.options.containsKey('issue.coins'), isFalse);
        expect(lib.personal.options, isEmpty);
        expect(lib.saved, isEmpty);
      },
    );
  }

  testWidgets(
    'stationary slots preserve a spring, removing its destination safely realigns it',
    (t) async {
      final lib = _Store(), b = lib.book;
      final s = await boot(t, lib);
      await coast(t, s);
      final y = s.position.value;
      s.mutate(() {
        b.budget = 200000;
      });
      expect(s.position.isAnimating, isTrue);
      expect(s.position.value, y);
      final removed = b.on(-5).single;
      s.change(() {
        b.remove(removed);
      });
      expect(s.position.isAnimating, isFalse);
      expect(s.committed, isNot(-5));
      expect(s.position.value, s.committed);
      await t.pumpAndSettle();
    },
  );
}

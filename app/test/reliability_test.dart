import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';

import 'book_test.dart' show basic, item;
import 'recovery_test.dart' show isolated, personal;

LedgerBook roundTrip(LedgerBook b) => Library.preview(Library.export(b));

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));

  test(
    'archive keeps balances, inclusion and historical movements separate',
    () {
      final b = basic();
      final x = b.transfer('a', 'b', 450);
      b.add(item(1900));
      final p = b.add(item(25).copy(flow: Flow.planned, auto: true));
      final a = b.card('a')!..archived = true;
      expect(b.activeAccounts.map((e) => e.id), ['b']);
      expect((b.balance(a.id), b.position().net), (17650, 23100));
      expect(() => b.transfer('b', 'a', 1), throwsFormatException);
      expect(() => b.add(item(200)), throwsFormatException);
      expect(b.confirm(p), isNull);
      final paused = b.replace(p, p.copy(paused: true));
      b.replace(paused, paused.copy(paused: false));
      expect(() => b.replace(x, x.copy(fen: 400)), throwsFormatException);
      final removed = b.withdraw(x);
      expect(b.reinstate(removed), isTrue);
      final cold = roundTrip(b);
      final old = cold.card('a')!;
      expect(cold.records[x.id]?.received, 450);
      expect(cold.position().net, 23100);
      expect(cold.postDue(start: 0, clock: DateTime(2026, 12, 29, 22)), 0);
      old.included = false;
      expect(cold.position().net, 5450);
      old.included = true;
      old.archived = false;
      expect(cold.postDue(start: 0, clock: DateTime(2026, 12, 29, 22)), 1);
      expect(cold.position().net, 23075);
    },
  );

  test('a payment fee stays on the receiving account and an orphan never enters live state', () {
    final b = basic();
    final peer = b.card('a')!;
    final c = b.openObligation(
      name: '垫付',
      type: AccountType.advance,
      raw: 1500,
      unit: 'CNY',
      peer: peer,
    );
    final payment = b.settle(c, peer, 500, fee: 3);
    final revised = b.postEntry(payment.first, previous: payment.first, fee: 5);
    expect(b.feeOf(revised)?.account, peer.id);
    expect(b.balance('a'), 18995);
    expect(b.outstanding(c), 1000);
    expect(roundTrip(b).position().net, 24995);
    expect(
      () => b.add(item(50).copy(link: 'fee:missing')),
      throwsFormatException,
    );
    expect(
      () => b.add(item(50).copy(occurrence: 'bad')),
      throwsFormatException,
    );
    expect(
      () => b.replace(revised, revised.copy(link: 'lend:missing')),
      throwsFormatException,
    );
    expect(b.position().net, 24995);
    b.reversePayment(revised);
    expect(b.balance('a'), 18500);
    expect(b.outstanding(c), 1500);
    expect(b.position().net, 25000);
  });

  test(
    'an old zero-fen entry cannot gain a historical quote from a current rate',
    () {
      final b = basic();
      b.accounts.add(Account('btc', '数字货币', 100000000, unit: 'BTC'));
      b.add(
        const Entry(
          0,
          '09:00',
          '链上转出',
          0,
          Kind.train,
          unit: 'BTC',
          nativeAmount: 1000000,
          account: 'btc',
        ),
      );
      b.rates['BTC'] = const Quote(635000000000, '2026-12-29', '当前');
      final j = jsonDecode(Library.export(b)) as Json;
      j['entries'][0].remove('quoted');
      final loaded = Library.preview(jsonEncode(j));
      expect(loaded.records.values.single.hasQuote, isFalse);
      expect(loaded.byUnit(loaded.all).single.notQuoted, 1);
    },
  );

  test('preflight rejects unsafe portfolio quotes and reporting currencies without changing old values', () {
    final b = basic(maxUnits, 0);
    b.accounts.add(Account('usd', '美元', maxUnits, unit: 'USD'));
    b.rates['USD'] = const Quote(7100000, '', '原值');
    final before = Library.export(b);
    expect(b.canValue(unit: 'USD', micros: maxUnits), isFalse);
    expect(b.canValue(unit: 'USD', micros: 7300000), isTrue);
    expect(b.canValue(reporting: 'USD', unit: 'USD', micros: 1), isFalse);
    expect(b.canValue(reporting: 'USD', unit: 'USD', micros: 7300000), isTrue);
    expect(b.canValue(reporting: 'BTC'), isFalse);
    expect(b.canValue(unit: 'CNY', micros: 1), isFalse);
    final proposed = Account('usd', '美元', 1, unit: 'USD');
    expect(
      b.canValue(proposed: proposed, unit: 'USD', micros: maxUnits),
      isTrue,
    );
    expect(
      b.canValue(
        proposed: proposed,
        unit: 'USD',
        micros: maxUnits,
        balanceAfter: maxUnits,
      ),
      isFalse,
    );
    proposed.track = false;
    expect(
      b.canValue(
        proposed: proposed,
        unit: 'USD',
        micros: maxUnits,
        balanceAfter: maxUnits,
      ),
      isTrue,
    );
    expect(Library.export(b), before);
    final j = jsonDecode(before) as Json;
    j['rates'][0]['micros'] = maxUnits;
    expect(() => Library.preview(jsonEncode(j)), throwsFormatException);
  });

  test('template merchant survives exports, backups, restore and legacy options without exporting other preferences', () async {
    final dir = await isolated();
    final lib = await personal(dir, clock: () => DateTime(2028, 1, 31));
    lib.preferences['backup'] = true;
    final b = lib.book;
    b.accounts.add(Account('a', '卡', 5000));
    b.templates.add(QuickItem(item(300).copy(id: 't1', title: '咖啡')));
    b.templates.add(QuickItem(item(500).copy(id: 't2', title: '早餐')));
    b.options.addAll({
      'quick.shop.t1': '东门咖啡',
      'quick.shop.t2': '',
      'quick.shop.orphan': '已移除的品牌',
      'key': '私有密钥',
      'questions': [
        {'value': '私人提问'},
      ],
    });
    b.draft = {'title': '临时草稿'};
    final text = await Library.exportChecked(b);
    for (final word in ['已移除的品牌', '私有密钥', '私人提问', '临时草稿', 'quick.shop.']) {
      expect(text, isNot(contains(word)));
    }
    final expected = {'quick.shop.t1': '东门咖啡', 'quick.shop.t2': ''};
    final checked = Library.preview(text);
    expect(checked.options, expected);
    expect(await Library.exportChecked(checked), text);
    expect(await lib.save(), isTrue);
    expect(await lib.createPoint(), isTrue);
    final manual = (await lib.restores()).firstWhere(
      (n) => n.startsWith('manual-'),
    );
    for (final name in [manual, 'auto-2028-01-31']) {
      expect((await lib.restorePreview(name)).options, expected);
    }
    b.options['quick.shop.t1'] = '街角咖啡';
    expect(await lib.save(), isTrue);
    expect(
      (await lib.restorePreview('auto-2028-01-31')).options['quick.shop.t1'],
      '街角咖啡',
    );
    expect(await lib.replace(await lib.restorePreview(manual)), isTrue);
    expect(lib.book.options, expected);
    expect(
      (await lib.restorePreview('before-import')).options['quick.shop.t1'],
      '街角咖啡',
    );
    final legacy = jsonDecode(text) as Json;
    legacy['templates'][0].remove('shop');
    legacy['options'] = {'quick.shop.t1': '旧版品牌', 'quick.shop.t2': '过期品牌'};
    expect(
      (await Library.readPreview(jsonEncode(legacy), local: true)).options,
      {'quick.shop.t1': '旧版品牌', 'quick.shop.t2': ''},
    );
    for (final invalid in [false, '字' * 141]) {
      legacy['templates'][0]['shop'] = invalid;
      expect(() => Library.preview(jsonEncode(legacy)), throwsFormatException);
    }
  });

  test('a 600-instalment projection agrees with sliced windows after an early payment and a reversal', () {
    final b = basic(900000, 0);
    final peer = b.card('a')!;
    final c = b.openObligation(
      name: '长期分期',
      type: AccountType.installment,
      raw: 650011,
      unit: 'CNY',
    );
    final p = b.arrange(c, peer, start: 1, periods: 600);
    final all = b.occurrences(p, firstDay, lastDay).toList();
    expect(all.length, 600);
    expect(all.fold<int>(0, (n, e) => n + e.raw), 650011);
    final paid = b.settle(c, peer, all[6].raw, due: all[6]).first;
    b.settle(c, peer, 10000);
    for (final reverse in [false, true]) {
      if (reverse) b.reversePayment(paid);
      final remaining = b.occurrences(p, firstDay, lastDay).toList();
      expect(remaining.fold<int>(0, (n, e) => n + e.raw), b.outstanding(c));
      for (final index in [0, 4, 6, 7, 180, 582, 590, 599]) {
        final later = b.occurrences(p, all[index].day, lastDay).toList();
        final expected = remaining.where((e) => e.day >= all[index].day);
        expect(
          later.map((e) => (e.day, e.raw)),
          expected.map((e) => (e.day, e.raw)),
        );
      }
    }
  });

  test('custom day cycle runs on civil days, settles exactly once and survives draft, edit and backup', () async {
    setBookDay(DateTime(2028, 2, 16));
    final b = basic();
    final p = b.add(
      item(600).copy(
        flow: Flow.planned,
        repeat: Repeat.daily,
        everyDays: 13,
        limit: 4,
        auto: true,
      ),
    );
    expect(p.cycleLabel, '每 13 天');
    expect(p.repeatInterval, -13);
    expect(p.occurrenceCount(-1), 0);
    expect(p.occurrenceCount(25), 2);
    expect(p.occurrenceCount(26), 3);
    expect(p.occurrenceDay(3), 39);
    expect(b.upcoming(-1900, 180).map((e) => stamp(dateAt(e.day))), [
      '2028-02-16',
      '2028-02-29',
      '2028-03-13',
      '2028-03-26',
    ]);
    expect(b.upcoming(1, 25).single.day, 13);
    expect(b.postDue(start: 0, clock: DateTime(2028, 2, 29, 11, 59)), 1);
    expect(b.postDue(start: 0, clock: DateTime(2028, 2, 29, 12)), 1);
    expect(b.postDue(start: 0, clock: DateTime(2028, 2, 29, 23)), 0);
    expect(b.records.values.map((e) => e.everyDays), [0, 0]);
    final text = Library.export(b);
    final c = Library.preview(text);
    expect(c.nextDue(c.plans[p.id]!)!.day, 26);
    expect(c.postDue(start: 0, clock: DateTime(2028, 12, 31)), 2);
    expect(c.balance('a'), 17600);
    final weekly = b.replace(p, p.copy(repeat: Repeat.weekly));
    expect(
      (weekly.repeat, weekly.everyDays, weekly.cycleLabel),
      (Repeat.weekly, 0, '每周'),
    );
    for (final value in [-1, 0, 10000, '13', true]) {
      final j = jsonDecode(text) as Json;
      j['plans'][0]['everyDays'] = value;
      expect(() => Library.preview(jsonEncode(j)), throwsFormatException);
    }
    final invalid = jsonDecode(text) as Json;
    invalid['plans'][0]['cycle'] = 'monthly';
    expect(() => Library.preview(jsonEncode(invalid)), throwsFormatException);
    final local = jsonDecode(text) as Json;
    local['draft'] = {'cycle': 'daily', 'everyDays': 13};
    expect(
      (await Library.readPreview(
        jsonEncode(local),
        local: true,
      )).draft?['everyDays'],
      13,
    );
    local['draft']['everyDays'] = 0;
    await expectLater(
      Library.readPreview(jsonEncode(local), local: true),
      throwsFormatException,
    );
  });

  test('removed schedules reserve their historical identifiers even if a legacy counter lags', () {
    final b = basic();
    final p = b.add(item(80).copy(id: 'e1', flow: Flow.planned));
    b.confirm(p);
    expect(b.remove(p), isTrue);
    expect(() => b.add(item(50).copy(id: 'e1')), throwsFormatException);
    expect(
      () => b.add(item(50).copy(id: 'x', occurrence: 'x@2026-12-29')),
      throwsFormatException,
    );
    final old = jsonDecode(Library.export(b)) as Json;
    old['next'] = 1;
    final c = Library.preview(jsonEncode(old));
    final added = c.add(item(120));
    expect(added.id, isNot('e1'));
    expect(roundTrip(c).linked.keys, ['e1@2026-12-29']);
  });

  test('rates are checked against planned postings and an entire annual window before replacement', () {
    final b = LedgerBook.blank();
    b.rates['USD'] = const Quote(7100000, '', '原值');
    for (int n = 0; n < 3; n++) {
      b.add(
        const Entry(
          0,
          '06:00',
          '合成外币计划',
          maxUnits,
          Kind.cloud,
          account: '',
          unit: 'USD',
          nativeAmount: maxUnits,
          flow: Flow.planned,
          repeat: Repeat.daily,
        ),
      );
    }
    expect(b.canValue(unit: 'USD', micros: 7300000), isTrue);
    expect(b.canValue(unit: 'USD', micros: maxUnits), isFalse);
    expect(b.canValue(unit: 'USD', micros: 100000000), isFalse);
    expect(b.canValue(reporting: 'JPY', unit: 'JPY', micros: 1), isFalse);
    expect(b.rate('USD'), 7100000);
    final malformed = jsonDecode(Library.export(b)) as Json;
    malformed['rates'][0]['micros'] = 100000000;
    expect(() => Library.preview(jsonEncode(malformed)), throwsFormatException);
  });

  test('transfer and fee preflight is atomic through stale edits, failed undo, re-use and deletion', () {
    final b = basic();
    final tx = b.postEntry(
      const Entry(
        0,
        '12:00',
        '转出',
        1450,
        Kind.train,
        id: 'e1',
        account: 'a',
        to: 'b',
        flow: Flow.transfer,
      ),
      fee: 15,
    );
    final fee = b.feeOf(tx)!;
    expect(fee.id, isNot(tx.id));
    expect(
      (b.records.length, b.position().net, b.balance('a')),
      (2, 24985, 18535),
    );
    final j = jsonDecode(Library.export(b)) as Json;
    for (final pair in [
      ('date', '2026-10-01'),
      ('time', '13:00'),
      ('account', 'b'),
    ]) {
      final row = j['entries'][1] as Json;
      final original = row[pair.$1];
      row[pair.$1] = pair.$2;
      expect(() => Library.preview(jsonEncode(j)), throwsFormatException);
      row[pair.$1] = original;
    }
    final updated = b.postEntry(tx.copy(fen: 1777), previous: tx, fee: 23);
    expect(
      () => b.postEntry(tx, previous: tx, fee: 300),
      throwsFormatException,
    );
    expect(() => b.replace(tx, item(120)), throwsFormatException);
    expect(b.withdraw(tx), isEmpty);
    expect(b.remove(tx), isFalse);
    final verified = Library.export(b);
    expect(
      () => b.postEntry(
        updated.copy(time: '26:12'),
        previous: updated,
        fee: 1200,
      ),
      throwsFormatException,
    );
    expect(
      () => b.postEntry(
        updated.copy(intoAmount: 500),
        previous: updated,
        fee: 12,
      ),
      throwsFormatException,
    );
    expect(Library.export(b), verified);
    final both = b.withdraw(updated);
    expect(b.position().net, 25000);
    expect(b.reinstate([both.last]), isFalse);
    expect(b.reinstate([both.first, both.first]), isFalse);
    expect(b.records, isEmpty);
    final occupied = b.add(item(50).copy(id: fee.id));
    expect(b.reinstate(both), isFalse);
    expect(b.records.values.single, occupied);
    b.remove(occupied);
    expect(b.reinstate(both), isTrue);
    expect((b.position().net, b.balance('b')), (24977, 6777));
    expect(roundTrip(b).feeOf(updated)?.raw, 23);
    expect(b.remove(updated), isTrue);
    expect((b.position().net, b.records.length), (25000, 0));
  });

  test('known sub-cent payments and unpriced digital assets stay distinct after prices change', () {
    final b = basic();
    b.accounts.add(Account('coin', '持币', 100000000, unit: 'BTC'));
    const spending = Entry(
      0,
      '14:15',
      '链上手续费',
      0,
      Kind.home,
      account: 'coin',
      unit: 'BTC',
      nativeAmount: 1,
    );
    final unquoted = b.add(spending);
    expect(unquoted.hasQuote, isFalse);
    expect(b.position().missing, {'BTC'});
    expect(b.position().net, 25000);
    b.rates['BTC'] = const Quote(250000000000, '2026-12-29', '手动');
    expect(b.convert(1, 'BTC'), 0);
    final tiny = b.add(spending);
    expect(tiny.hasQuote, isTrue);
    final oldValue = b.convert(100, 'BTC')!;
    b.add(spending.copy(fen: oldValue, nativeAmount: 100));
    b.rates['BTC'] = const Quote(500000000000, '2026-12-29', '手动');
    expect(b.position().missing, isEmpty);
    expect(b.position().net, 25000 + 49999949);
    final saved = roundTrip(b);
    final totals = saved.byUnit(saved.all).single;
    expect((totals.original, totals.converted, totals.notQuoted), (102, 25, 1));
    saved.rates.remove('BTC');
    expect(saved.position().missing, {'BTC'});
    expect(roundTrip(saved).byUnit(saved.all).single.notQuoted, 1);
  });

  test('large FX operations use signed integer half-up ratios, never a scaled double', () {
    final b = basic();
    b.rates['USD'] = const Quote(7500000, '', '手动');
    b.rates['BTC'] = const Quote(623459123456, '', '手动');
    final numerator = BigInt.from(maxUnits) * BigInt.from(623459123456);
    final ratio = BigInt.from(1000000000000);
    final exact = ((numerator + ratio ~/ BigInt.two) ~/ ratio).toInt();
    expect(b.convert(maxUnits, 'BTC'), exact);
    expect(b.convert(-maxUnits, 'BTC'), -exact);
    expect(b.convert(1, 'USD'), 8);
    expect(b.convert(-1, 'USD'), -8);
    expect(parseUnits(rawUnits(maxUnits, 8), 8), maxUnits);
    expect(parseUnits('1000000.00000000', 8), isNull);
    expect(() => b.add(item(-9223372036854775808)), throwsFormatException);
    b.rates['BTC'] = const Quote(1, '', '手动');
    expect(() => b.convert(maxUnits, 'CNY', 'BTC'), throwsFormatException);
  });

  test('partial principal does not consume a scheduled instalment, fees and hold survive round-trip', () {
    setBookDay(DateTime(2028, 1, 31));
    final b = basic(50000, 0);
    final peer = b.card('a')!;
    final debt = b.openObligation(
      name: '教材分期',
      type: AccountType.installment,
      raw: 10001,
      unit: 'CNY',
    );
    final plan = b.arrange(debt, peer, start: 0, periods: 3, auto: true);
    final first = b.nextDue(plan)!;
    b.settle(debt, peer, 700, due: first);
    expect(b.outstanding(debt), 9301);
    expect(b.linked, isEmpty);
    final due = b.upcoming(0, 91);
    expect(due.map((e) => e.raw), [3333, 3333, 2635]);
    expect(due.map((e) => stamp(dateAt(e.day))), [
      '2028-01-31',
      '2028-02-29',
      '2028-03-31',
    ]);
    final payment = b.settle(debt, peer, 3333, due: first, fee: 50);
    expect(() => b.settle(debt, peer, 3333, due: first), throwsFormatException);
    expect((b.outstanding(debt), b.position().net), (5968, 39949));
    b.reversePayment(payment.first);
    expect(b.position().net, 39999);
    expect(b.records.length, 1);
    final saved = roundTrip(b);
    expect(saved.postDue(start: 0, clock: DateTime(2028, 1, 31, 16)), 0);
    expect(saved.autoHolds, {first.occurrenceKey});
    expect(saved.confirm(first), isNotNull);
    expect(saved.postDue(start: 0, clock: DateTime(2028, 3, 31, 16)), 2);
    expect(saved.outstanding(saved.card(debt.id)!), 0);
    expect(saved.position().net, 39999);
    expect(saved.autoHolds, isEmpty);
    expect(saved.postDue(start: 0, clock: DateTime(2028, 3, 31, 16)), 0);
  });

  test(
    'stale scheduled amount, time or receiver cannot be posted after an edit',
    () {
      final b = basic();
      final p = b.add(
        item(1100).copy(flow: Flow.planned, repeat: Repeat.monthly),
      );
      final edited = b.replace(p, p.copy(fen: 1300));
      expect(b.confirm(p), isNull);
      final moved = b.replace(edited, edited.copy(time: '08:00'));
      expect(b.confirm(edited), isNull);
      final changed = b.replace(moved, moved.copy(account: 'b'));
      expect(b.confirm(moved), isNull);
      expect(b.confirm(changed)?.raw, 1300);
      expect((b.balance('a'), b.balance('b')), (20000, 3700));
    },
  );

  test('local v1 file without counter metadata migrates with dates, private draft and old quote', () async {
    final dir = await isolated();
    final b = basic();
    b.rates['USD'] = const Quote(7230000, '', '历史');
    final p = b.add(item(100).copy(flow: Flow.planned, repeat: Repeat.monthly));
    b.confirm(p);
    b.card('a')!.archived = true;
    final j = jsonDecode(Library.export(b)) as Json;
    j
      ..remove('recordCount')
      ..remove('planCount')
      ..remove('autoHolds');
    j['options'] = {'postDue': false};
    j['draft'] = {'amount': '18.88'};
    await File('${dir.path}/preferences.json').writeAsString('{"demo":false}');
    await File('${dir.path}/personal.json').writeAsString(jsonEncode(j));
    final lib = await personal(dir, clock: () => DateTime.utc(2027, 1, 1));
    expect(lib.book.card('a')!.archived, isTrue);
    expect(lib.book.card('a')!.emblem, isEmpty);
    expect(lib.book.draft?['amount'], '18.88');
    expect(lib.book.linked.keys, ['${p.id}@2026-12-29']);
    expect(lib.book.on(-3).single.raw, 100);
    expect(await lib.save(), true);
    final portable = jsonDecode(await Library.exportChecked(lib.book)) as Json;
    expect(portable.containsKey('draft'), isFalse);
    expect(portable.containsKey('options'), isFalse);
    expect(portable['recordCount'], 1);
    expect(
      (await personal(
        dir,
        clock: () => DateTime(2027, 1, 1),
      )).book.draft?['amount'],
      '18.88',
    );
  });

  test('switching ledgers preserves civil dates while worker and queued writes are active', () async {
    final dir = await isolated();
    var now = DateTime.utc(2028, 1, 31, 23, 58);
    final lib = await personal(dir, clock: () => now);
    final b = lib.book;
    b.accounts.add(Account('a', '现金', 10000));
    final plan = b.add(
      item(100).copy(flow: Flow.planned, auto: true, repeat: Repeat.monthly),
    );
    expect(b.postDue(start: 0, clock: now), 1);
    expect(dayOffset(DateTime(2028, 2, 29)), 29);
    expect(dayOffset(DateTime.utc(2028, 2, 29)), 29);
    final change = lib.changeBook(true);
    expect(today, DateTime(2028, 1, 31));
    expect(await lib.save(), isFalse);
    expect(await change, isTrue);
    expect(today, sampleDay);
    final sampleCount = lib.book.records.length;
    now = DateTime(2028, 3, 1, 0, 1);
    final back = lib.changeBook(false);
    expect(today, sampleDay);
    expect(await back, isTrue);
    expect(today, DateTime(2028, 3, 1));
    expect(lib.book.records.length, 1);
    expect(lib.book.postDue(start: -80, clock: now), 1);
    expect(lib.book.postDue(start: -80, clock: DateTime.utc(2028, 3, 1)), 0);
    expect(lib.book.linked.keys.toSet(), {
      '${plan.id}@2028-01-31',
      '${plan.id}@2028-02-29',
    });
    expect(lib.book.balance('a'), 9800);
    expect(await lib.changeBook(true), isTrue);
    expect(lib.book.records.length, sampleCount);
    expect(await lib.changeBook(false), isTrue);
    expect(lib.book.balance('a'), 9800);
  });

  test(
    'invalid snapshot fails before staging and a later valid retry commits',
    () async {
      final dir = await isolated();
      final lib = await personal(dir);
      final b = lib.book;
      b.accounts.add(Account('a', '储蓄', 2000));
      b.add(item(100));
      expect(await lib.save(), isTrue);
      final file = File('${dir.path}/personal.json');
      final old = await file.readAsString();
      b.add(item(200));
      b.merchants['商户'] = 'bad';
      expect(await lib.save(), isFalse);
      expect(lib.failed, isTrue);
      expect(await file.readAsString(), old);
      b.merchants['商户'] = 'food';
      expect(await lib.save(prefsOnly: true), isTrue);
      expect(lib.failed, isFalse);
      expect((await personal(dir)).book.balance('a'), 1700);
    },
  );

  test('bounded local PNG account emblems round-trip and malformed or over-budget files fail', () async {
    const png =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
    final b = basic();
    final a = b.card('a')!
      ..style = 9
      ..icon = 63
      ..emblem = png;
    final exported = await Library.exportChecked(b);
    final cold = Library.preview(exported);
    expect(
      (cold.card('a')!.style, cold.card('a')!.icon, cold.card('a')!.emblem),
      (9, 63, png),
    );
    expect(cold.card('b')!.emblem, isEmpty);
    for (final bad in [
      'data:image/png;base64,$png',
      base64Encode(base64Decode(png)..[19] = 193),
      base64Encode(base64Decode(png)..[23] = 0),
      base64Encode(base64Decode(png)..[3] = 1),
      base64Encode(base64Decode(png).sublist(0, 59)),
      'A' * 160004,
    ]) {
      final j = jsonDecode(exported) as Json;
      j['accounts'][0]['emblem'] = bad;
      expect(() => Library.preview(jsonEncode(j)), throwsFormatException);
    }
    // Test the aggregate limit independently of PNG content validation.
    for (int i = 0; i < 26; i++) {
      b.accounts.add(Account('x$i', '测试 $i', 0, emblem: 'A' * 160000));
    }
    a.emblem = 'A' * 34304;
    expect(() => b.validateEmblem(png), throwsFormatException);
    b.validateEmblem(png, replacing: a);
  });

  test('F58 a save during civil day rollover commits the latest edits before rebase and survives reopening', () async {
    final dir = await isolated();
    final before = DateTime(2027, 12, 31, 23, 59);
    var now = before;
    final lib = await personal(dir, clock: () => now);
    final b = lib.book;
    b.accounts.add(Account('a', '储蓄', 1000));
    b.add(item(100));
    expect(await lib.save(), isTrue);
    now = DateTime(2028, 1, 1);
    final roll = lib.advanceDay();
    b.add(item(275));
    final save = lib.save();
    b.draft = {'amount': '9.42'};
    lib.preferences['hidden'] = true;
    final preference = lib.save(prefsOnly: true);
    final flush = lib.flush();
    expect(await roll, isFalse);
    expect(today, DateTime(2027, 12, 31));
    await flush;
    final cold = await personal(dir, clock: () => before);
    expect(cold.book.on(0).sum(Flow.expense), 375);
    expect(cold.book.balance('a'), 625);
    expect(cold.book.draft?['amount'], '9.42');
    expect(cold.preferences['hidden'], isTrue);
    expect(await save, isTrue);
    expect(await preference, isTrue);
    expect(await lib.advanceDay(), isTrue);
    expect(lib.book.on(-1).sum(Flow.expense), 375);
    expect(lib.book.balance('a'), 625);
    expect(lib.book.on(0), isEmpty);
  });

  test(
    'F58 a draft and preferences alone count as writes when midnight arrives',
    () async {
      final dir = await isolated();
      final before = DateTime(2027, 12, 31, 23, 59);
      var now = before;
      final lib = await personal(dir, clock: () => now);
      final b = lib.book;
      b.accounts.add(Account('a', '储蓄', 1000));
      expect(await lib.save(), isTrue);
      now = DateTime(2028, 1, 1);
      final roll = lib.advanceDay();
      final version = b.revision;
      b.draft = {'amount': '3+2'};
      lib.preferences['hidden'] = true;
      final save = lib.save();
      expect(b.revision, version);
      expect(await roll, isFalse);
      expect(await save, isTrue);
      final cold = await personal(dir, clock: () => before);
      expect(cold.book.draft?['amount'], '3+2');
      expect(cold.preferences['hidden'], isTrue);
      expect(cold.book.balance('a'), 1000);
    },
  );

  test('midnight retries retain the old civil day, pending writes and active forms on failure', () async {
    final dir = await isolated();
    var now = DateTime(2027, 12, 31, 23, 59);
    final lib = await personal(dir, clock: () => now);
    final b = lib.book;
    b.accounts.add(Account('a', '储蓄', 1000));
    b.add(item(100));
    expect(await lib.save(), isTrue);
    final blocked = await Directory('${dir.path}/personal.next.json').create();
    now = DateTime(2028, 1, 1);
    expect(await lib.advanceDay(), isFalse);
    expect(lib.failed, isTrue);
    expect(today, DateTime(2027, 12, 31));
    expect(lib.book, b);
    await blocked.delete();
    expect(await lib.advanceDay(canApply: () => false), isFalse);
    expect(today, DateTime(2027, 12, 31));
    final pending = lib.advanceDay();
    b.add(item(200));
    expect(await pending, isFalse);
    expect(today, DateTime(2027, 12, 31));
    expect(await lib.advanceDay(), isTrue);
    expect(today, now);
    expect(lib.book.on(-1).sum(Flow.expense), 300);
    expect(lib.book.balance('a'), 700);
    expect(await lib.advanceDay(now: DateTime(2027, 12, 31)), isTrue);
    expect(lib.book.on(0).sum(Flow.expense), 300);
    expect(lib.book.balance('a'), 700);
  });

  test('10k records keep exact balances, bounded query costs and immutable queued snapshots', () async {
    final dir = await isolated();
    final lib = await personal(dir, clock: () => DateTime(2028, 3, 1));
    lib.preferences['backup'] = true;
    final b = lib.book;
    final bank = Account('a', '储蓄', 50000000);
    b.accounts.add(bank);
    int total = 0;
    for (int n = 0; n < 10000; n++) {
      final amount = n % 79 + 1;
      b.add(item(amount, day: -(n % 365)));
      total += amount;
    }
    expect(b.balance('a'), 50000000 - total);
    final index = SpendingIndex(b.all);
    expect(index.sum(const DaySpan(-364, 0), 0), total);
    for (int n = 0; n < 10000; n++) {
      final span = DaySpan(-364 + n % 120, -50);
      final paid = index.sum(span, 0);
      expect(paid, greaterThan(0));
      if (n < 120) expect(paid, b.spent(span));
    }
    final op = lib.save();
    bank.name = '新名称';
    b.add(item(100));
    expect(await op, isTrue);
    final stored = await lib.restorePreview('auto-2028-03-01');
    expect(stored.records.length, 10000);
    expect(stored.card('a')!.name, '储蓄');
    expect(stored.balance('a'), 50000000 - total);
    expect(await lib.save(), isTrue);
    final reopened = await personal(dir, clock: () => DateTime(2028, 3, 2));
    expect(reopened.book.records.length, 10001);
    expect(reopened.book.card('a')!.name, '新名称');
    expect(reopened.book.balance('a'), 50000000 - total - 100);
    expect(reopened.book.on(0), isEmpty);
    expect(await reopened.restores(automatic: true), ['auto-2028-03-01']);
  }, timeout: const Timeout(Duration(seconds: 90)));
}

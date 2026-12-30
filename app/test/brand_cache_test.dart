import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show BrandCache, prepareMark;
import 'package:ledger/services.dart';

void main() {
  test('exact names, unambiguous aliases and plan endings', () {
    expect(matchBrand('招行信用卡 1234'), matchBrand('招商银行'));
    expect(matchBrand('支付宝')!.market, isTrue);
    expect(matchBrand('微信支付')!.name, '微信');
    expect(matchBrand('Netflix 标准')!.name, 'Netflix');
    expect(matchBrand('我的卡1234'), isNull);
    expect(commonBrands.map((e) => e.id).toSet().length, commonBrands.length);
  });
  test('expanded brands resolve by name, alias and partial search', () {
    expect(commonBrands.length, greaterThan(800));
    for (final b in commonBrands) {
      expect(matchBrand(b.name), same(b), reason: b.name);
      expect(b.id, matches(RegExp(r'^[a-z0-9_\.-]+$')));
      if (b.art.isNotEmpty) {
        expect(b.art, matches(RegExp(r'^Purple[a-zA-Z0-9/._~-]+$')));
        expect(b.art, isNot(contains('..')));
      }
    }
    for (final q in [
      '江苏银行信用卡 1234',
      '喜茶',
      '霸王茶姬',
      '哈啰出行',
      '淘宝闪购',
      '饿了么',
      '小象超市',
      '全家',
      '山姆',
      '中通快递',
      '原神月卡',
      '星铁',
      '网易云音乐会员',
      'B站大会员',
      'Apple TV+',
      'iCloud+',
      'WPS',
      '微信读书',
      '京东外卖',
      '浦发',
      '麦当劳',
      '光大',
      '滴滴打车',
      '京东白条',
      '腾讯视频',
    ]) {
      expect(matchBrand(q), isNotNull, reason: q);
    }
    expect(findBrands('银行').length, greaterThan(35));
    expect(findBrands('京东').first.name, '京东');
    expect(findBrands('咖啡').map((b) => b.name), contains('库迪咖啡'));
    expect(findBrands('莫名其妙的品牌'), isEmpty);
  });
  test('visible requests join the active queue once, all is opt-in', () async {
    final dir = await Directory.systemTemp.createTemp('brands-visible-');
    addTearDown(() => dir.delete(recursive: true));
    final list = [
      starterBrands.first,
      matchBrand('南京银行')!,
      matchBrand('中通快递')!,
      matchBrand('成都银行')!,
    ];
    final calls = <Brand>[];
    late BrandCache cache;
    cache = BrandCache(
      {'autoBrand': true},
      () async => dir,
      () async => true,
      catalog: list,
      fetch: (b) async {
        calls.add(b);
        if (b == list.first) {
          cache.request(list[1]);
          cache.request(list[1]);
        }
        return Uint8List(120);
      },
    );
    await cache.start();
    expect(calls, list.take(2));
    cache.request(list[2]);
    await cache.start();
    expect(calls, list.take(3));
    cache.setAll(true);
    await cache.start();
    expect(calls, list);
    cache.dispose();
  });
  test('Wi-Fi reconnect resumes missing icons; revocation wins', () async {
    final dir = await Directory.systemTemp.createTemp('brands-reconnect-');
    addTearDown(() => dir.delete(recursive: true));
    var wifi = false;
    var calls = 0;
    final started = Completer<void>(), release = Completer<void>();
    final cache = BrandCache(
      {},
      () async => dir,
      () async => wifi,
      catalog: [starterBrands.first],
      fetch: (_) async {
        if (++calls == 1) {
          started.complete();
          await release.future;
        }
        return Uint8List(120);
      },
    );
    addTearDown(cache.dispose);
    expect(cache.wifiOnly, isTrue);
    cache.wifiChanged(true);
    expect(cache.running, isFalse);
    cache.setEnabled(true);
    await cache.start();
    expect(cache.waiting, isTrue);
    expect(calls, 0);
    wifi = true;
    cache.wifiChanged(true);
    await started.future;
    wifi = false;
    cache.wifiChanged(false);
    release.complete();
    expect(cache.waiting, isTrue);
    wifi = true;
    cache.wifiChanged(true);
    await cache.start();
    expect(calls, 2);
    expect(cache.count, 1);
    cache.setEnabled(false);
    cache.wifiChanged(true);
    expect(cache.running, isFalse);
  });

  test('mobile data opt-in is effective before the first request', () async {
    final dir = await Directory.systemTemp.createTemp('brands-mobile-');
    addTearDown(() => dir.delete(recursive: true));
    final prefs = <String, dynamic>{};
    final cache = BrandCache(
      prefs,
      () async => dir,
      () async => false,
      catalog: [starterBrands.first],
      fetch: (_) async => Uint8List(120),
    );
    addTearDown(cache.dispose);
    cache.setEnabled(true, wifiOnly: false);
    cache.wifiChanged(false);
    await cache.start();
    expect(cache.count, 1);
    expect(prefs['brandWifi'], isFalse);
  });

  test('opt in, wait for Wi-Fi, offline reopen and clear', () async {
    final dir = await Directory.systemTemp.createTemp('brands-');
    addTearDown(() => dir.delete(recursive: true));
    var calls = 0;
    final prefs = <String, dynamic>{};
    var wifi = false;
    BrandCache open() => BrandCache(
      prefs,
      () async => dir,
      () async => wifi,
      catalog: commonBrands.take(1).toList(),
      fetch: (b) async {
        calls++;
        final data = ByteData(120)
          ..setUint32(0, 0x89504e47)
          ..setUint32(16, 160)
          ..setUint32(20, 160);
        return data.buffer.asUint8List();
      },
    );
    final cache = open();
    await cache.start();
    expect(calls, 0);
    prefs['autoBrand'] = true;
    await cache.start();
    expect(cache.waiting, isTrue);
    expect(calls, 0);
    wifi = true;
    await cache.start();
    expect(calls, 1);
    expect(cache.count, 1);
    cache.dispose();
    final second = open();
    wifi = false;
    await second.start();
    expect(second.count, 1);
    expect(calls, 1);
    await second.clear();
    expect(second.count, 0);
    expect(second.enabled, isFalse);
    expect(dir.listSync(), isEmpty);
    second.dispose();
  });
  test('real store and CDN images decode for automatic selection', () async {
    final job = MarkSearch(OnlineServices({Online.icons.key: true}));
    await Future.wait(
      [
        '支付宝',
        '招商银行',
        '微信',
        'Netflix',
        '浦发银行',
        '霸王茶姬',
        '全家',
        '星铁',
        '喜茶',
        '中通快递',
        'iCloud+',
      ].map((q) async {
        try {
          final bytes = await job.brandBytes(matchBrand(q)!);
          expect((await prepareMark(bytes, brand: true)).original, isNotEmpty);
        } catch (e) {
          fail('$q: $e');
        }
      }),
    );
  }, skip: !const bool.fromEnvironment('LEDGER_LIVE_ICONS'));
}

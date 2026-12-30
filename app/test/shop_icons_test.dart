import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show BrandCache, brandForTitle;
import 'package:ledger/book.dart';
import 'package:ledger/services.dart';

void main() {
  test('branches reuse one public brand, private free text stays local', () {
    for (final text in [
      '瑞幸·科技园店',
      '瑞幸咖啡（南山店）',
      '瑞幸咖啡深圳万象城店',
      '瑞幸咖啡深圳分店',
      'Luckin (深圳店)',
    ]) {
      expect(brandForTitle(text), same(matchBrand('瑞幸咖啡')), reason: text);
    }
    expect(brandForTitle('周末去瑞幸报销'), isNull);
    expect(brandForTitle('我的卡1234'), isNull);
    expect(brandForTitle('麦当劳(滨江店)'), same(matchBrand('麦当劳')));
    for (final text in [
      '李先生 13800000000',
      '../unsafe',
      'Alice@Work',
      'Unit 123456',
      'a',
      'example.test/a',
    ]) {
      expect(DirectoryBrand.forName(text), isNull, reason: text);
    }
    final b = DirectoryBrand.forName('Sample Tool')!;
    expect(b.exact(['sample', 'sample-tool-2']), isNull);
    expect(b.exact(['sample', 'sample-tool']), 'sample-tool');
    expect(b.exact(['sample_tool', 'sample-tool']), isNull);
    expect(b.id, DirectoryBrand.forName('sample-tool.app')!.id);
  });
  test('merchant add and rename use the same queue, load offline, and respect manual art', () async {
    final dir = await Directory.systemTemp.createTemp('shopcache-');
    addTearDown(() => dir.delete(recursive: true));
    final prefs = <String, dynamic>{};
    final b = LedgerBook.showcase();
    final calls = <Brand>[];
    var wifi = false;
    final luckin = matchBrand('瑞幸咖啡')!;
    const label = '瑞幸（北门店）';
    b.shops.set('food', [label, '紫荆食堂', 'Sample Tool']);
    b.titleMarks['Sample Tool'] = 'manual';
    BrandCache open() => BrandCache(
      prefs,
      () async => dir,
      () async => wifi,
      catalog: [luckin],
      fetch: (brand) async {
        calls.add(brand);
        return (ByteData(120)
              ..setUint32(0, 0x89504e47)
              ..setUint32(16, 160)
              ..setUint32(20, 160))
            .buffer
            .asUint8List();
      },
    );
    final c = open();
    c.includeShops(b);
    await c.start();
    expect(c.shortcut(label), same(luckin));
    expect(c.shortcut('Sample Tool'), isNull);
    expect(calls, isEmpty);
    c.setEnabled(true);
    await c.start();
    expect(c.waiting, isTrue);
    wifi = true;
    c.wifiChanged(true);
    await c.start();
    expect(calls, [luckin]);
    b.titleMarks.clear();
    c.includeShops(b);
    await c.start();
    expect(calls.last, isA<DirectoryBrand>());
    b.shops.set('food', ['瑞幸咖啡（西门店）', 'sample-tool.app']);
    c.includeShops(b);
    await c.start();
    expect(calls.length, 2);
    c.setEnabled(false);
    c.dispose();
    final next = open();
    next.includeShops(b);
    await next.start();
    expect(next.count, 2);
    expect(next.slot(next.shortcut('sample-tool.app')!).value, isNotNull);
    expect(calls.length, 2);
    await next.clear();
    expect(dir.listSync(), isEmpty);
    next.dispose();
  });

  test(
    'public brand and exact directory icon both survive offline restart',
    () async {
      final dir = await Directory.systemTemp.createTemp('public-marks-');
      addTearDown(() => dir.delete(recursive: true));
      final b = LedgerBook.showcase();
      final known = matchBrand('瑞幸')!;
      const label = '瑞幸咖啡（示例店）';
      const software = 'Radarr';
      b.shops.set('food', [label, software]);
      BrandCache open(bool on) => BrandCache(
        {'autoBrand': on},
        () async => dir,
        () async => on,
        catalog: [known],
      );
      final c = open(true)..includeShops(b);
      final extra = c.shortcut(software)!;
      expect(extra, isA<DirectoryBrand>());
      await c.start();
      expect(c.slot(known).value, isNotNull, reason: label);
      expect(c.slot(extra).value, isNotNull, reason: software);
      c.dispose();
      final cold = open(false)..includeShops(b);
      await cold.start();
      expect(cold.count, 2);
      cold.dispose();
    },
    skip: !const bool.fromEnvironment('LEDGER_LIVE_ICONS'),
    timeout: const Timeout(Duration(seconds: 100)),
  );
}

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show prepareMark, NormalizedMark;
import 'package:ledger/perfect_layers.dart';
import 'package:ledger/services.dart';

void main() {
  final supported = commonBrands.where((b) => b.perfectPackage != null);
  test('only explicitly mapped catalog entries use Perfect Icons', () {
    expect(supported.length, greaterThanOrEqualTo(190));
    expect(
      supported.map((b) => b.perfectPackage).toSet(),
      hasLength(supported.length),
    );
    for (final b in supported) {
      expect(b.perfectPackage, matches(RegExp(r'^[a-zA-Z0-9_.]+$')));
    }
    expect(matchBrand('天猫')!.perfectPackage, 'com.tmall.wireless');
    expect(matchBrand('唯品会')!.perfectPackage, 'com.achievo.vipshop');
    expect(matchBrand('支付宝')!.perfectPackage, 'com.eg.android.AlipayGphone');
    expect(matchBrand('GitHub')!.perfectPackage, isNull);
    expect(findBrands('我的非目录商家'), isEmpty);
  });

  test('network permission applies before retrieving either layer', () async {
    final brand = matchBrand('淘宝')!;
    final api = OnlineServices({});
    await expectLater(
      MarkSearch(api).brandBytes(brand),
      throwsA(isA<ServiceCancelled>()),
    );
    api.setAllowed(Online.icons, true);
    final job = MarkSearch(api)..cancel();
    await expectLater(job.brandBytes(brand), throwsA(isA<ServiceCancelled>()));
    api.close();
  });

  test('pinned pairs render through the app normalization pipeline', () async {
    final root = Directory('build/perfect-icons');
    for (final b in supported) {
      final pkg = b.perfectPackage!;
      final bytes = await composePerfect(
        await File('${root.path}/$pkg.0.png').readAsBytes(),
        await File('${root.path}/$pkg.1.png').readAsBytes(),
      );
      final png = (await prepareMark(
        bytes,
        brand: true,
        keepOriginal: false,
      )).preferred;
      final header = ByteData.sublistView(png);
      expect(header.getUint32(16), 160, reason: b.name);
      expect(header.getUint32(20), 160, reason: b.name);
      await File('${root.path}/$pkg.out.png').writeAsBytes(png);
    }
  }, skip: !const bool.fromEnvironment('LEDGER_TEST_LAYERS'));

  test(
    'default retrieval uses both pinned layers for common brands',
    () async {
      final api = OnlineServices({Online.icons.key: true});
      final job = MarkSearch(api);
      addTearDown(api.close);
      for (final n in ['天猫', '唯品会', '微信']) {
        final result = await job.loadBrand(
          matchBrand(n)!,
          allowFallback: false,
        );
        expect(result.perfect, isTrue, reason: n);
        expect(supportedMark(result.data), isTrue);
      }
    },
    skip: !const bool.fromEnvironment('LEDGER_LIVE_PERFECT'),
    timeout: const Timeout(Duration(seconds: 90)),
  );
}

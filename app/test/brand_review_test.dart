import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show BrandCache, prepareMark, initialBrands;
import 'package:ledger/services.dart';

void main() {
  final reviewed = commonBrands.where((b) => b.reviewed.isNotEmpty);
  test('reviewed sources are HTTPS, pinned and prefetched', () {
    expect(reviewed.length, greaterThanOrEqualTo(20));
    for (final b in reviewed) {
      expect(
        initialBrands.contains(b) || featuredBrands.contains(b),
        isTrue,
        reason: b.name,
      );
      for (final (url, digest) in b.reviewed) {
        expect(Uri.parse(url).scheme, 'https');
        expect(digest, matches(RegExp(r'^[a-f0-9]{64}$')));
      }
    }
    expect(reviewedSmallMark(Uint8List(200)), isFalse);
    expect(findBrands('淘宝').first, matchBrand('淘宝'));
  });

  test('cache upgrade survives offline and failed requests', () async {
    final b = matchBrand('京东')!;
    final dir = await Directory.systemTemp.createTemp('brand-upgrade-');
    addTearDown(() => dir.delete(recursive: true));
    final stale = File('${dir.path}/${b.id}.v2.png');
    final old =
        (ByteData(120)
              ..setUint32(0, 0x89504e47)
              ..setUint32(16, 160)
              ..setUint32(20, 160))
            .buffer
            .asUint8List();
    final fresh = Uint8List.fromList(old)..last = 1;
    await stale.writeAsBytes(old);
    final reviewedCopy = File('${dir.path}/${b.id}.v3.png');
    final reviewedBytes = Uint8List.fromList(old)..last = 2;
    await reviewedCopy.writeAsBytes(reviewedBytes);
    var wifi = false, failed = true, calls = 0;
    BrandCache open() => BrandCache(
      {'autoBrand': true},
      () async => dir,
      () async => wifi,
      catalog: [b],
      fetch: (brand) async {
        calls++;
        if (failed) throw const FormatException();
        return fresh;
      },
    );
    final cache = open();
    await cache.start();
    expect(calls, 0);
    expect(cache.slot(b).value, reviewedBytes);
    wifi = true;
    await cache.start(force: true);
    expect(cache.slot(b).value, reviewedBytes);
    expect(stale.existsSync(), isTrue);
    failed = false;
    await cache.start(force: true);
    expect(cache.slot(b).value, fresh);
    expect(stale.existsSync(), isFalse);
    expect(reviewedCopy.existsSync(), isFalse);
    expect(cache.file(dir, b).path, endsWith('.v4.png'));
    cache.dispose();
    final again = open();
    await again.start();
    expect(again.slot(b).value, fresh);
    expect(calls, 2);
    await again.clear();
    expect(dir.listSync(), isEmpty);
    again.dispose();
  });

  test(
    'all approved downloads decode through the production pipeline',
    () async {
      final errors = <String>[];
      for (final brand in reviewed) {
        for (final (url, hash) in brand.reviewed) {
          try {
            final path = sha256.convert(url.codeUnits);
            final bytes = await File('build/brand-review/$path.img')
                .readAsBytes();
            expect(sha256.convert(bytes).toString(), hash);
            final art = await prepareMark(
              bytes,
              brand: true,
              keepOriginal: false,
            );
            expect(art.lifted ?? art.original, isNotEmpty);
          } catch (e) {
            errors.add('${brand.name} $url $e');
          }
        }
      }
      expect(errors, isEmpty);
    },
    skip: !const bool.fromEnvironment('LEDGER_REVIEW_ICONS'),
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ledger/main.dart';

import 'overview_test.dart' show boot;

void main() {
  test(
    'weather groups preserve clear nights and distinguish storms from snow',
    () {
      expect(Sky.decode(0, day: false), Sky.night);
      expect(Sky.decode(0), Sky.clear);
      expect(Sky.decode(86), Sky.snow);
      expect(Sky.decode(95), Sky.storm);
      expect(Sky.decode(65), Sky.downpour);
      expect(Sky.decode(123), Sky.overcast);
    },
  );

  testWidgets('pool drains and snow preview stays offline', (t) async {
    Future<void> tap(String key) async {
      final finder = find.byKey(Key(key));
      if (finder.hitTestable().evaluate().isEmpty) {
        await t.ensureVisible(finder);
      }
      await t.pump();
      await t.tap(finder);
      await t.pump();
      await t.pump(const Duration(milliseconds: 520));
    }

    await boot(t);
    await tap('tab-1');
    await tap('weather-open');
    await tap('pool-toggle');
    await tap('preview-8');
    expect(find.text('预览 · 雪'), findsOneWidget);
    await tap('drain');
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(find.byKey(const Key('drain')), findsNothing);
    await t.pump(const Duration(milliseconds: 400));
    await tap('weather-open');
    await tap('city-picker');
    expect(find.text('允许日历天气联网？'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 460));
    await t.tap(find.text('退出预览'));
    await t.pumpAndSettle();
    expect(find.text('退出预览'), findsNothing);
    expect(t.takeException(), isNull);
  });
}

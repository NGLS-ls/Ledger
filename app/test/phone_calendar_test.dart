import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import '../tool/journey_probe.dart' as probe;
import 'overview_test.dart' show boot;

void main() {
  setUp(() => setBookDay(sampleDay));
  testWidgets(
    'native phone layout opens a January subscription after a horizontal month drag',
    (t) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await boot(t, classic: true, referenceSurface: true);
      t.view.devicePixelRatio = 3.25;
      t.view.physicalSize = const Size(1280, 2772);
      t.view.padding = const FakeViewPadding(top: 118, bottom: 63);
      await t.pumpAndSettle();
      Future<void> press(String key) async {
        await t.tapAt(probe.item(key).center);
        await t.pump();
        await t.pump(const Duration(milliseconds: 495));
        await t.pumpAndSettle();
      }

      await press('tab-1');
      await press('date-1');
      expect(probe.keyOn('calendar-no-due'), isTrue);
      final rect = probe.item('calendar-swipe');
      await t.timedDragFrom(
        rect.center + Offset(rect.width * .37, 0),
        Offset(-rect.width * .74, 0),
        const Duration(milliseconds: 455),
        frequency: 96,
      );
      await t.pumpAndSettle();
      expect(probe.keyOn('date-6'), isTrue);
      await press('date-6');
      expect(find.text('1月4日 周一'), findsOneWidget);
      expect(probe.reads('X 订阅'), isTrue);
      final p = probe.book.plans.values.firstWhere((e) => e.title == 'X 订阅');
      await press('calendar-day-${p.id}-6');
      expect(probe.reads('标记已扣'), isTrue);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(probe.reads('X 订阅'), isTrue);
    },
  );
}

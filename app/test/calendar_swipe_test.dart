import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart' show dateAt, sampleDay, setBookDay;
import 'package:ledger/main.dart' show Overview;
import 'package:material_ui/material_ui.dart';

import 'overview_test.dart' show boot;

Finder _key(String name) => find.byKey(Key(name));
const _tick = Duration(microseconds: 8333);

Future<void> _open(WidgetTester t) async {
  await boot(t, classic: true, referenceSurface: true);
  t.view.devicePixelRatio = 3.25;
  t.view.physicalSize = const Size(1280, 2772);
  await t.pumpAndSettle();
  await t.tap(_key('tab-1'));
  await t.pumpAndSettle();
}

Map<int, Element> _cells() {
  final all = find.descendant(
    of: _key('calendar-swipe'),
    matching: find.byType(GestureDetector),
  );
  final result = <int, Element>{};
  for (final item in all.evaluate()) {
    final key = item.widget.key;
    if (key is ValueKey<String> && key.value.startsWith('date-')) {
      result[int.parse(key.value.substring(5))] = item;
    }
  }
  return result;
}

void main() {
  setUp(() => setBookDay(sampleDay));

  for (final (cadence, finish) in [
    (9, 685),
    (17, 685),
    (9, 350),
    (17, 350),
    (17, 400),
  ]) {
    testWidgets(
      'F17 cross-year swipe and January 4 charge at 3.25x, ${cadence}ms move intervals, ${finish}ms tap',
      (t) async {
        await _open(t);
        final dynamic owner = t.state(find.byType(Overview));
        Future<void> frame(int total) async {
          while (total > 0) {
            final ms = total.clamp(1, cadence);
            await t.pump(Duration(milliseconds: ms));
            total -= ms;
          }
        }

        Future<void> tap(String key) async {
          final box = t.renderObject<RenderBox>(_key(key));
          final rect = box.localToGlobal(Offset.zero) & box.size;
          final touch = await t.startGesture(rect.center);
          await frame(28);
          await touch.up();
          await frame(495);
        }

        await tap('date-1');
        expect(_key('calendar-no-due'), findsOneWidget);
        final pane = t.getRect(_key('calendar-swipe'));
        final offset = Offset(pane.width * .37, 0);
        final start = pane.center + offset;
        final drag = await t.startGesture(start);
        var elapsed = 0;
        while (elapsed < 455) {
          await t.pump(Duration(milliseconds: cadence));
          elapsed += cadence;
          await drag.moveTo(
            Offset.lerp(
              start,
              pane.center - offset,
              (elapsed / 455).clamp(0.0, 1.0),
            )!,
            timeStamp: Duration(milliseconds: elapsed),
          );
        }
        await drag.up(timeStamp: Duration(milliseconds: elapsed));
        final pages = t.widget<PageView>(_key('calendar-swipe')).controller!;
        await frame(finish);
        expect(pages.position.isScrollingNotifier.value, isFalse);
        expect(_key('date-6').hitTestable(), findsOneWidget);

        expect(owner.calendar.day, 3);
        await tap('date-6');
        expect(owner.calendar.day, 6);
        final dynamic due = owner.book.plans.values.firstWhere(
          (dynamic p) => p.title == 'X 订阅',
        );
        final id = 'calendar-day-${due.id}-6';
        expect(_key(id).hitTestable(), findsOneWidget);
        expect(
          find.descendant(of: _key(id), matching: find.text('X 订阅')),
          findsOneWidget,
        );
        await tap(id);
        expect(_key('confirm-due'), findsOneWidget);
        await t.binding.handlePopRoute();
        await frame(480);
        expect(owner.calendar.day, 6);
        expect(_key(id).hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final sign in [1, -1]) {
    testWidgets(
      'month $sign builds only entering columns and keeps the pager stable',
      (t) async {
        await _open(t);
        final swipe = _key('calendar-swipe');
        final pager = t.widget<PageView>(swipe);
        final year = t.widget(_key('calendar-year'));
        final add = t.widget(_key('calendar-add'));
        final pages = pager.controller!;
        final start = pages.page!;
        final days = sign > 0
            ? List.generate(31, (i) => i + 3)
            : List.generate(30, (i) => i - 58);
        final area = t.getRect(swipe);
        final width = area.width / 7;
        expect(_cells().length, 31);
        final drag = await t.startGesture(
          area.center + Offset(sign * area.width * .4, 0),
        );
        await drag.moveBy(Offset(-sign * 29.0, 0));
        await t.pump(_tick);
        final seen = <int, Element>{};
        for (int i = 0; i < 14; i++) {
          await drag.moveBy(Offset(-sign * 20.0, 0));
          await t.pump(_tick);
          final shift = (start + sign - pages.page!) * area.width;
          final now = _cells();
          for (final day in days) {
            final column = dateAt(day).weekday - 1;
            final x = shift + column * width;
            final exposed = x < area.width && x + width > 0;
            if (exposed) {
              expect(
                now.containsKey(day),
                isTrue,
                reason: 'missing visible day $day at $x',
              );
              final box = now[day]!.renderObject! as RenderBox;
              expect(
                box.localToGlobal(box.size.center(Offset.zero)).dx,
                closeTo(area.left + x + width / 2, 4),
              );
            }
            if (seen.containsKey(day)) expect(now[day], same(seen[day]));
            if (now.containsKey(day)) seen[day] = now[day]!;
          }
          if (i == 0) expect(seen.length, inInclusiveRange(4, 12));
          expect(t.widget(swipe), same(pager));
          expect(t.widget(_key('calendar-year')), same(year));
          expect(t.widget(_key('calendar-add')), same(add));
        }
        await drag.up();
        await t.pumpAndSettle();
        expect(pages.page, start + sign);
        expect(_cells().keys, unorderedEquals(days));
        final dynamic host = t.state(find.byType(Overview));
        expect(host.calendar.day, days.first);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'F17 interrupting an unsettled month with another swipe never opens a day',
    (t) async {
      await _open(t);
      final dynamic owner = t.state(find.byType(Overview));
      final pager = _key('calendar-swipe');
      final pages = t.widget<PageView>(pager).controller!;
      final start = pages.page!;
      Future<void> swipe(double direction) async {
        final box = t.getRect(pager);
        final half = Offset(direction * box.width * .34, 0);
        await t.timedDragFrom(
          box.center + half,
          half * -2,
          const Duration(milliseconds: 315),
          frequency: 120,
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 54));
        expect(pages.position.isScrollingNotifier.value, isTrue);
      }

      await swipe(1);
      await swipe(-1);
      await swipe(1);
      await t.pump(const Duration(milliseconds: 350));
      await t.pump();
      expect(pages.page, start + 1);
      expect(pages.position.isScrollingNotifier.value, isFalse);
      expect(find.byType(BottomSheet), findsNothing);
      expect(owner.calendar.day, 3);
      await t.tap(_key('date-6'));
      await t.pumpAndSettle();
      expect(owner.calendar.day, 6);
      expect(find.byType(BottomSheet), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'crossing back in one drag restores the starting day and avoids repeated clicks',
    (t) async {
      await _open(t);
      final dynamic host = t.state(find.byType(Overview));
      await t.tap(_key('date--9'));
      await t.pumpAndSettle();
      expect(host.calendar.day, -9);
      final haptics = <Object?>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final area = t.getRect(_key('calendar-swipe'));
      final drag = await t.startGesture(area.centerRight - const Offset(4, 0));
      await drag.moveBy(const Offset(-30, 0));
      await t.pump(_tick);
      for (var n = 0; n < 2; n++) {
        await drag.moveBy(Offset(-area.width * .61, 0));
        await t.pump(_tick);
        expect(host.calendar.day, 3);
        await drag.moveBy(Offset(area.width * .61, 0));
        await t.pump(_tick);
        expect(host.calendar.day, -9);
      }
      await drag.cancel();
      await t.pumpAndSettle();
      expect(host.calendar.day, -9);
      expect(haptics, ['HapticFeedbackType.selectionClick']);
      await t.drag(_key('calendar-swipe'), const Offset(-260, 0));
      await t.pumpAndSettle();
      expect(host.calendar.day, 3);
      expect(haptics.length, 2);
      expect(t.takeException(), isNull);
    },
  );
}

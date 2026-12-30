import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show MotionMeter, MotionPanel, Overview;
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'overview_test.dart' show boot;

ui.FrameTiming frame(int number, int build, int raster) {
  final start = 1000000 + number * 100000;
  final end = start + build + raster;
  return ui.FrameTiming(
    frameNumber: number,
    vsyncStart: start - 100,
    buildStart: start,
    buildFinish: start + build,
    rasterStart: start + build,
    rasterFinish: end,
    rasterFinishWallTime: end,
  );
}

// The test engine provides no platform display or Android frame numbers.
// Use the real post-frame and timings callbacks with synthetic engine data.
class _Display {
  _Display(this.t);
  final WidgetTester t;
  int number = 230;
  double hz = 60;
  late final meter = MotionMeter(
    frameNumber: () => number,
    refreshRate: () => hz,
  );
  Future<int> draw({int after = 10, double? rate}) async {
    number += 2;
    if (rate != null) hz = rate;
    t.binding.scheduleFrame();
    await t.pump(Duration(milliseconds: after));
    return number;
  }

  void send(List<ui.FrameTiming> batch) =>
      t.platformDispatcher.onReportTimings?.call(batch);
}

void main() {
  testWidgets('idle meter ignores actions and never requests a frame', (
    t,
  ) async {
    final display = _Display(t), meter = display.meter;
    final previous = t.platformDispatcher.onReportTimings;
    expect(meter.started, isFalse);
    meter.mark('翻票');
    expect(meter.results, isEmpty);
    expect(t.platformDispatcher.onReportTimings, previous);
    meter.start();
    meter.mark('1234.56');
    expect(meter.results, isEmpty);
    meter.mark('翻票');
    await display.draw();
    expect(t.binding.hasScheduledFrame, isFalse);
    meter.clear();
    expect(meter.results, isEmpty);
    expect(meter.started || meter.finishing || meter.running, isFalse);
    expect(t.platformDispatcher.onReportTimings, previous);
    meter.dispose();
  });

  testWidgets(
    'delayed and duplicate batches use frame identity, not current tab or refresh rate',
    (t) async {
      final display = _Display(t), meter = display.meter;
      final before = display.number;
      meter.start();
      meter.mark('翻票');
      final one = await display.draw();
      final two = await display.draw();
      meter.mark('切到报告');
      final three = await display.draw(rate: 120);
      final four = await display.draw(rate: 60);
      final five = await display.draw(rate: 0);
      meter.stop();
      expect(meter.running, isFalse);
      expect(meter.finishing, isTrue);
      final delayed = await display.draw();
      display.send([
        frame(before, 99000, 90000),
        frame(one, 16000, 16000),
        frame(one, 99000, 99000),
        frame(three, 8400, 8400),
        frame(delayed, 90000, 90000),
      ]);
      expect(meter.finishing, isTrue);
      display.send([
        frame(two, 7000, 17000),
        frame(four, 8400, 8400),
        frame(five, 21000, 10000),
      ]);
      expect(meter.finishing, isFalse);
      final groups = meter.results.toList();
      expect(groups.map((s) => s.action), ['翻票', '切到报告']);
      final a = groups.first, b = groups.last;
      expect((a.frames, a.overBudget, a.rated), (2, 1, 2));
      expect((a.build, a.raster), ((16000, 16000), (17000, 17000)));
      expect((b.frames, b.overBudget, b.rated), (3, 1, 2));
      expect((b.lowHz, b.highHz), (60, 120));
      expect((b.build, b.raster), ((21000, 21000), (10000, 10000)));
      meter.dispose();
    },
  );

  testWidgets(
    'a gesture dispatched at the start of a drawing frame includes its first response',
    (t) async {
      final display = _Display(t), meter = display.meter;
      meter.start();
      meter.mark('翻票');
      final first = await display.draw();
      t.binding.scheduleFrameCallback((_) => meter.mark('切到日历'));
      final second = await display.draw();
      display.send([frame(first, 18200, 6100), frame(second, 20000, 1800)]);
      meter.stop();
      expect(meter.results.map((s) => s.action), ['翻票', '切到日历']);
      expect(meter.results.map((s) => s.frames), [1, 1]);
      expect(meter.results.last.build, (20000, 20000));
      meter.dispose();
    },
  );

  testWidgets(
    'missing frame ids never assign a late batch to the current action',
    (t) async {
      final display = _Display(t);
      final meter = MotionMeter(frameNumber: () => -1, refreshRate: () => 120);
      meter.start();
      meter.mark('翻票');
      await display.draw();
      meter.mark('切到报告');
      await display.draw();
      display.send([frame(-1, 20000, 30000), frame(100, 18000, 19000)]);
      meter.stop();
      expect(meter.results.map((s) => s.frames), [0, 0]);
      expect(meter.finishing, isFalse);
      meter.dispose();
    },
  );

  testWidgets(
    'nearest-rank p95 pools repeated gestures and counts one overrun per frame',
    (t) async {
      final display = _Display(t), meter = display.meter;
      meter.start();
      final batch = <ui.FrameTiming>[];
      for (int i = 1; i <= 20; i++) {
        if (i == 1 || i == 9) meter.mark('拖日期尺');
        batch.add(frame(await display.draw(), i * 1000, (21 - i) * 1000 + 1));
      }
      display.send(batch.reversed.toList());
      meter.stop();
      final s = meter.results.single;
      expect((s.attempts, s.frames, s.overBudget), (2, 20, 8));
      expect(s.build, (19000, 20000));
      expect(s.raster, (19001, 20001));
      expect(meter.finishing, isFalse);
      meter.dispose();
    },
  );

  testWidgets(
    '1.4 second windows exclude idle frames and the 60 second deadline drains the final batch',
    (t) async {
      final display = _Display(t), meter = display.meter;
      meter.start();
      meter.mark('查看日票');
      final inRange = await display.draw(after: 1399);
      final idle = await display.draw(after: 1);
      await t.pump(const Duration(milliseconds: 58598));
      expect(meter.running, isTrue);
      meter.mark('展开汇总');
      final last = await display.draw(after: 1);
      await t.pump(const Duration(milliseconds: 1));
      expect(meter.running, isFalse);
      expect(meter.finishing, isTrue);
      await t.pump(const Duration(milliseconds: 1100));
      display.send([
        frame(inRange, 2100, 1700),
        frame(idle, 20000, 25000),
        frame(last, 1500, 1500),
      ]);
      expect(meter.finishing, isFalse);
      expect(meter.results.map((s) => s.frames), [1, 1]);
      expect(meter.results.first.overBudget, 0);
      meter.dispose();
    },
  );

  testWidgets(
    'missing raster jobs time out, late callbacks cannot mutate restarted or cleared sessions',
    (t) async {
      final display = _Display(t), meter = display.meter;
      meter.start();
      meter.mark('切到钱包');
      final old = await display.draw();
      meter.stop();
      meter.start();
      meter.mark('切换账户');
      final fresh = await display.draw();
      display.send([frame(old, 22000, 22000)]);
      expect(meter.results.single.frames, 0);
      meter.stop();
      await t.pump(const Duration(milliseconds: 1600));
      expect(meter.finishing, isFalse);
      display.send([frame(fresh, 4000, 2600)]);
      expect(meter.results.single.frames, 0);
      meter.clear();
      meter.start();
      meter.mark('日历翻月');
      final id = await display.draw();
      meter.stop();
      meter.clear();
      display.send([frame(id, 6000, 2000)]);
      expect(meter.results, isEmpty);
      meter.start();
      meter.mark('翻预算牌');
      meter.dispose();
      await t.pump(const Duration(minutes: 2));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'diagnostic output is compile-time opt-in and includes only aggregate timing data',
    (t) async {
      final display = _Display(t), meter = display.meter;
      final printed = <String>[];
      final previous = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) printed.add(message);
      };
      try {
        meter.start();
        meter.mark('翻票');
        display.send([frame(await display.draw(), 3460, 20670)]);
        meter.stop();
        meter.dispose();
      } finally {
        debugPrint = previous;
      }
      expect(
        printed,
        const bool.fromEnvironment('LEDGER_FRAME_LOG')
            ? [
                'LEDGER_FRAME action=翻票 n=1 ui_p95_ms=3.46 ui_max_ms=3.46 '
                    'raster_p95_ms=20.67 raster_max_ms=20.67 over_budget=1 '
                    'budget_frames=1 hz_lo=60.00 hz_hi=60.00',
              ]
            : isEmpty,
      );
    },
  );

  testWidgets(
    'the wallet version long press opens local controls and ordinary tap keeps licenses',
    (t) async {
      await boot(
        t,
        classic: true,
        night: true,
        size: const Size(320, 532),
        scale: 2,
      );
      final dynamic state = t.state(find.byType(Overview));
      final meter = state.meter as MotionMeter;
      expect(meter.running, isFalse);
      await hit(t, by('tab-4'));
      await hit(t, find.byIcon(Icons.settings_outlined).first);
      await hit(t, find.text('关于'));
      await hit(t, by('about-license'));
      expect(find.byType(LicensePage), findsOneWidget);
      expect(by('motion-start'), findsNothing);
      await pop(t);
      await t.longPress(by('about-license'));
      await t.pumpAndSettle();
      expect(find.text('帧耗时'), findsOneWidget);
      expect(meter.running, isFalse);
      await hit(t, by('motion-start'));
      expect(meter.running, isTrue);
      expect(find.text('正在采集'), findsOneWidget);
      await hit(t, by('motion-stop'));
      expect(meter.running, isFalse);
      await hit(t, by('motion-start'));
      expect(meter.running, isTrue);
      await t.pump(const Duration(seconds: 60));
      await t.pumpAndSettle();
      expect(meter.running, isFalse);
      expect(find.text('已停止'), findsOneWidget);
      await hit(t, by('motion-clear'));
      expect(meter.started, isFalse);
      expect(by('motion-clear'), findsNothing);
    },
  );

  testWidgets(
    'diagnostic persists across back navigation and stops when leaving the foreground',
    (t) async {
      await boot(t, classic: true, size: const Size(360, 740));
      final dynamic state = t.state(find.byType(Overview));
      final meter = state.meter as MotionMeter;
      await hit(t, by('tab-4'));
      await hit(t, find.byIcon(Icons.settings_outlined).first);
      await hit(t, find.text('关于'));
      await t.longPress(by('about-license'));
      await t.pumpAndSettle();
      await hit(t, by('motion-start'));
      for (int i = 0; i < 3; i++) {
        await pop(t);
      }
      expect(meter.running, isTrue);
      await hit(t, by('tab-0'));
      await t.drag(by('deck'), const Offset(132, 0));
      await t.pumpAndSettle();
      expect(meter.results.map((s) => s.action), containsAll(['切到概览', '翻票']));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      expect(meter.running, isFalse);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump(const Duration(seconds: 2));
      expect(meter.finishing, isFalse);
      expect(meter.results, isNotEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'the compact results panel names milliseconds and unknown display samples',
    (t) async {
      final display = _Display(t), meter = display.meter;
      meter.start();
      meter.mark('日历翻月');
      display.send([
        frame(await display.draw(rate: 60), 4200, 8100),
        frame(await display.draw(rate: 120), 3500, 8600),
        frame(await display.draw(rate: double.nan), 11000, 9200),
      ]);
      meter.stop();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 532);
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        t.view.reset();
        t.platformDispatcher.clearAllTestValues();
      });
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MotionPanel(meter),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(by('motion-result-日历翻月'), findsOneWidget);
      expect(find.text('1 次操作 · 3 帧'), findsOneWidget);
      expect(find.text('UI 构建'), findsOneWidget);
      expect(find.text('11.00'), findsNWidgets(2));
      expect(find.text('9.20'), findsNWidgets(2));
      expect(find.text('超预算 1 / 2 帧'), findsOneWidget);
      expect(
        find.textContaining('60–120 Hz · 每帧 8.33–16.67 毫秒'),
        findsOneWidget,
      );
      expect(find.textContaining('1 帧刷新率未知'), findsOneWidget);
      expect(t.takeException(), isNull);
      meter.dispose();
    },
  );
}

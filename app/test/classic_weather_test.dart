import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/services.dart' show Online;
import 'package:ledger/main.dart';
import 'package:ledger/period.dart';
import 'package:ledger/book.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;

Json sampleWeather() => {
  'place': {
    'name': '云城',
    'region': '示例',
    'lat': 1.0,
    'lon': 2.0,
    'location': false,
  },
  'current': <String, dynamic>{
    'weather_code': 0,
    'temperature_2m': 19,
    'apparent_temperature': 17,
    'is_day': 0,
    'wind_speed_10m': 5,
    'relative_humidity_2m': 68,
  },
  'daily': {
    'time': [for (int i = 0; i < 7; i++) stamp(dateAt(i))],
    'weather_code': [61, 3, 80, 85, 65, 86, 71],
    'temperature_2m_min': [5, 4, 3, 3, 0, -1, -2],
    'temperature_2m_max': [9, 8, 7, 7, 10, 1, 8],
    'precipitation_probability_max': [0, 48, 100, 88, 70, 90, 55],
  },
  'at': DateTime.now().toIso8601String(),
  'timezone': 'UTC',
};

Finder k(String key) => find.byKey(Key(key));
Future<void> animate(WidgetTester t, [int ms = 540]) async {
  await t.pump();
  await t.pump(Duration(milliseconds: ms));
  await t.pump();
}

Future<void> hit(WidgetTester t, Finder f) async {
  if (f.hitTestable().evaluate().isEmpty) {
    await t.ensureVisible(f);
    await animate(t);
  }
  await t.tap(f);
  await animate(t);
}

Future<void> open(WidgetTester t) async {
  await hit(t, k('dock-search'));
  await t.pumpAndSettle();
  await t.enterText(k('global-query'), '水池');
  await t.pumpAndSettle();
  await hit(t, k('action-天气'));
  expect(k('forecast-card'), findsOneWidget);
}

Future<void> dismiss(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await animate(t);
}

List<String> useSettings({bool saving = false, bool allowed = false}) {
  final calls = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(device, (call) async {
    calls.add(call.method);
    return switch (call.method) {
      'locationState' => {'granted': allowed, 'enabled': true},
      'powerSave' => saving,
      'openAppSettings' || 'openSystemLocation' => true,
      _ => null,
    };
  });
  addTearDown(() => messenger.setMockMethodCallHandler(device, null));
  return calls;
}

class _OfflineClient implements HttpClient {
  final List<Uri> calls;
  _OfflineClient(this.calls);
  @override
  Duration? connectionTimeout;
  @override
  String? userAgent;
  @override
  void close({bool force = false}) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) async {
    calls.add(uri);
    throw const SocketException('simulated offline');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'offline forecast refresh reports the failure and preserves the last city and seven days',
    (t) async {
      final calls = <Uri>[];
      useSettings(saving: true);
      await boot(t, classic: true, referenceSurface: true);
      final dynamic state = t.state(find.byType(Overview));
      final prior = sampleWeather();
      state.prefs['weatherData'] = prior;
      state.online.setAllowed(Online.weather, true);
      await open(t);
      await HttpOverrides.runZoned(() async {
        await hit(t, k('weather-refresh'));
        await t.pumpAndSettle();
      }, createHttpClient: (_) => _OfflineClient(calls));
      expect(calls, hasLength(1));
      expect(find.textContaining('连接失败'), findsOneWidget);
      expect(state.prefs['weatherData'], same(prior));
      expect(find.text('云城'), findsOneWidget);
      expect(find.text('未来 7 天预报'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  test('weather cache checks each field and discards unrenderable dates and numbers', () {
    final valid = sampleWeather();
    expect(readWeatherSnapshot(valid), same(valid));
    expect(readWeatherSnapshot({'current': true}), isNull);
    final invalid = sampleWeather();
    invalid['daily']['time'][1] = '2026-02-31';
    expect(readWeatherSnapshot(invalid), isNull);
    final missing = sampleWeather();
    missing['daily']['temperature_2m_min'].removeLast();
    expect(readWeatherSnapshot(missing), isNull);
    final broken = sampleWeather();
    broken['current']['temperature_2m'] = double.infinity;
    expect(readWeatherSnapshot(broken), isNull);
    for (final mutate in <void Function(Json)>[
      (m) => m['current']['is_day'] = 2,
      (m) => m['current']['relative_humidity_2m'] = -1,
      (m) => m['current']['wind_speed_10m'] = -999,
      (m) => m['daily']['time'][2] = m['daily']['time'][0],
      (m) => m['daily']['time'][2] = '2026/12/31',
      (m) => m['daily']['precipitation_probability_max'][2] = 101,
      (m) => m['offset'] = 9999999999999,
      (m) => m['offset'] = '1',
    ]) {
      final corrupt = sampleWeather();
      mutate(corrupt);
      expect(readWeatherSnapshot(corrupt), isNull);
    }
  });

  testWidgets('privacy masks day amounts independently from weather consent', (
    t,
  ) async {
    useSettings(saving: true);
    setBookDay(sampleDay);
    await boot(
      t,
      classic: true,
      referenceSurface: true,
      size: const Size(320, 680),
      scale: 2,
    );
    final dynamic host = t.state(find.byType(Overview));
    final data = sampleWeather();
    data['timezone'] = 'Example/City';
    host.prefs['weatherData'] = data;
    host.online.setAllowed(Online.weather, true);
    await hit(t, k('tab-1'));
    expect(find.textContaining('云城'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('2026年12月29日，支出')), findsOneWidget);
    expect(find.text('5°/9°'), findsOneWidget);
    host.change(() => host.hidden = true);
    await animate(t);
    expect(find.textContaining('云城'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('2026年12月29日，支出')), findsNothing);
    expect(find.bySemanticsLabel(RegExp('2026年12月29日，金额已隐藏')), findsOneWidget);
    await hit(t, k('date-1'));
    expect(find.text('4°/8°'), findsOneWidget);
    await hit(t, k('weather-open'));
    expect(find.text('云城'), findsOneWidget);
    expect(find.text('Example/City'), findsOneWidget);
    await hit(t, k('weather-consent'));
    await dismiss(t);
    expect(k('weather-open'), findsNothing);
    expect(find.text('4°/8°'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'no GPS for denied consent, manual choice, or failed permission until explicit request',
    (t) async {
      final log = useSettings();
      await boot(t, classic: true, referenceSurface: true);
      await open(t);
      await hit(t, k('city-picker'));
      await hit(t, find.text('取消').last);
      expect(k('city-query'), findsNothing);
      await hit(t, k('city-picker'));
      await hit(t, find.text('允许').last);
      expect(k('city-query'), findsOneWidget);
      expect(k('city-shenzhen'), findsOneWidget);
      await dismiss(t);
      expect(log, isNot(contains('locateCity')));
      await hit(t, k('weather-position'));
      expect(find.text('使用大致位置？'), findsOneWidget);
      await hit(t, find.text('继续').last);
      expect(log.where((s) => s == 'locateCity'), hasLength(1));
      expect(k('weather-settings'), findsOneWidget);
      expect(log, isNot(contains('openAppSettings')));
      await hit(t, k('weather-settings'));
      expect(log, contains('openAppSettings'));
      await hit(t, k('weather-consent'));
      await dismiss(t);
      await hit(t, k('tab-1'));
      expect(k('weather-open'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'offline rain and snow previews, power saver, calendar touches and reset',
    (t) async {
      final log = useSettings(saving: true);
      await boot(
        t,
        classic: true,
        referenceSurface: true,
        size: const Size(320, 660),
        scale: 1.5,
        night: true,
      );
      await open(t);
      await t.drag(k('weather-previews'), const Offset(-450, 0));
      await animate(t);
      await hit(t, k('preview-6'));
      await dismiss(t);
      await hit(t, k('tab-1'));
      expect(find.text('预览 · 大雨'), findsOneWidget);
      await hit(t, k('date--1'));
      expect(find.text('12月28日 周一'), findsOneWidget);
      await hit(t, k('weather-open'));
      await t.drag(k('weather-previews'), const Offset(-500, 0));
      await animate(t);
      await hit(t, k('preview-8'));
      await dismiss(t);
      expect(find.text('预览 · 雪'), findsOneWidget);
      await hit(t, k('weather-open'));
      await hit(t, k('sky-reset'));
      await dismiss(t);
      expect(k('weather-open'), findsNothing);
      expect(log, contains('powerSave'));
      expect(log, isNot(contains('locateCity')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'cached forecast can be reviewed, authorised, revoked and erased offline',
    (t) async {
      useSettings(saving: true);
      await boot(
        t,
        classic: true,
        referenceSurface: true,
        size: const Size(320, 670),
        scale: 1.45,
        night: true,
      );
      final dynamic state = t.state(find.byType(Overview));
      state.prefs['weatherData'] = sampleWeather();
      await open(t);
      expect(find.text('云城'), findsOneWidget);
      expect(find.text('未来 7 天预报'), findsOneWidget);
      expect(find.textContaining('本地缓存'), findsOneWidget);
      await hit(t, k('weather-consent'));
      await hit(t, find.text('允许').last);
      await hit(t, k('weather-auto'));
      expect(state.prefs['weatherAuto'], isTrue);
      await hit(t, k('weather-consent'));
      expect(state.prefs['weatherAuto'], isFalse);
      await hit(t, k('weather-clear'));
      await hit(t, find.text('清除').last);
      expect(state.prefs['weatherData'], isNull);
      expect(find.text('未获取城市'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'dragging stopper pauses mid-pull, drains, refills and never changes months',
    (t) async {
      useSettings();
      await boot(t, classic: true, referenceSurface: true);
      await hit(t, k('tab-1'));
      final p = t.getCenter(k('drain'));
      final partial = await t.startGesture(p);
      await partial.moveBy(const Offset(-22, 0));
      await t.pump();
      await partial.up();
      await animate(t);
      expect(find.bySemanticsLabel('拔塞排水'), findsOneWidget);
      await t.timedDrag(
        k('drain'),
        const Offset(-75, 0),
        const Duration(milliseconds: 320),
      );
      await animate(t, 2100);
      expect(find.bySemanticsLabel('塞上蓄水'), findsOneWidget);
      await t.timedDrag(
        k('drain'),
        const Offset(75, 0),
        const Duration(milliseconds: 320),
      );
      await animate(t, 1700);
      expect(find.bySemanticsLabel('拔塞排水'), findsOneWidget);
      await hit(t, k('date-2'));
      expect(find.textContaining('12月31日'), findsWidgets);
      expect(t.takeException(), isNull);
    },
  );
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show Overview;
import 'package:ledger/services.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import 'bills_test.dart' show by, pop;
import 'classic_weather_test.dart'
    show animate, open, sampleWeather, useSettings, hit;
import 'overview_test.dart' show boot;

// An in-memory GET transport below the real request, validation, UI and
// caching layers. Unexpected requests fail here and cannot reach a network.
class _FakeGet implements HttpClient {
  _FakeGet(this.answer);
  final Future<Json> Function(Uri) answer;
  final requests = <Uri>[];
  @override
  Duration? connectionTimeout;
  @override
  String? userAgent;
  @override
  void close({bool force = false}) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    expect(method, 'GET');
    requests.add(url);
    return _Request(answer(url));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.reply);
  final Future<Json> reply;
  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() async => _Response(await reply);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(Json data) : super(Stream.value(utf8.encode(jsonEncode(data))));
  @override
  int get statusCode => 200;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Json _city(String name, String region, num lat) => {
  'name': name,
  'admin1': region,
  'country': '模拟地区',
  'latitude': lat,
  'longitude': 36.647,
};

void main() {
  setUp(() => setBookDay(sampleDay));

  testWidgets(
    'F19 F20 F22 F23 appearance permits offline previews without consent, location or any request',
    (t) async {
      final log = useSettings();
      final fake = _FakeGet((_) => throw StateError('No request expected'));
      await HttpOverrides.runZoned(() async {
        await boot(t, classic: true, referenceSurface: true);
        final dynamic host = t.state(find.byType(Overview));
        final initialPool = host.prefs['pool'];
        final effects = host.prefs['skyEffects'];
        await hit(t, by('tab-4'));
        await hit(t, find.byIcon(Icons.settings_outlined).first);
        await hit(t, by('appearance'));
        expect(find.textContaining('可离线预览'), findsOneWidget);
        expect(find.text('天气城市与定位'), findsNothing);
        await t.ensureVisible(by('calendar-weather-switch'));
        await t.pumpAndSettle();
        await t.longPress(by('calendar-weather-switch'));
        await t.pumpAndSettle();
        expect(by('city-picker'), findsOneWidget);
        expect(by('weather-position'), findsOneWidget);
        expect(by('weather-previews'), findsOneWidget);
        expect(host.prefs['skyEffects'], effects);
        expect(host.prefs['skyPreview'], isNull);
        await hit(t, by('preview-0'));
        expect(host.prefs['skyPreview'], 0);
        await hit(t, by('sky-reset'));
        await pop(t);
        expect(host.prefs['skyPreview'], isNull);
        expect(host.prefs['weatherData'], isNull);
        expect(host.prefs['pool'], initialPool);
        expect(host.online.enabled(Online.weather), isFalse);
      }, createHttpClient: (_) => fake);
      expect(fake.requests, isEmpty);
      expect(log, isNot(contains('locateCity')));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'F20 F21 F23 same-name cities stay separate, the latest query wins and forecasts use only the chosen coordinates',
    (t) async {
      final logs = useSettings();
      await boot(t, classic: true, referenceSurface: true);
      final dynamic host = t.state(find.byType(Overview));
      final first = Completer<Json>();
      final fake = _FakeGet((url) async {
        if (url.host == 'api.open-meteo.com') return sampleWeather();
        if (url.queryParameters['name'] == 'west') return first.future;
        return {
          'results': [_city('同名城', '西部', 7), _city('同名城', '东部', 6.126)],
        };
      });
      await HttpOverrides.runZoned(() async {
        await open(t);
        await hit(t, by('city-picker'));
        await hit(t, find.text('允许').last);
        for (final value in ['west', 'east']) {
          await t.enterText(by('city-query'), value);
          await t.pump(const Duration(milliseconds: 540));
        }
        first.complete({
          'results': [_city('旧城', '西部', 4)],
        });
        await animate(t);
        expect(find.text('旧城'), findsNothing);
        expect(find.text('同名城'), findsNWidgets(2));
        await hit(t, find.text('东部 · 模拟地区'));
        expect(find.text('未来 7 天预报'), findsOneWidget);
        expect(find.text('同名城'), findsOneWidget);
        expect(host.prefs['weatherData']['place']['region'], '东部 · 模拟地区');
        expect(logs, isNot(contains('locateCity')));
        expect(fake.requests, hasLength(3));
        final forecast = fake.requests.last.queryParameters;
        expect(forecast['latitude'], '6.13');
        expect(forecast['longitude'], '36.65');
        expect(forecast['forecast_days'], '7');
        expect(forecast, isNot(contains('name')));
        await pop(t);
        await hit(t, by('tab-1'));
        expect(find.textContaining('同名城'), findsOneWidget);
        expect(find.text('5°/9°'), findsOneWidget);
        await hit(t, by('date-1'));
        expect(find.text('4°/8°'), findsOneWidget);
      }, createHttpClient: (_) => fake);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'F20 city shortcuts reject bad coordinates and distinguish homonyms by administrative region',
    (t) async {
      useSettings();
      await boot(t, classic: true, referenceSurface: true);
      final dynamic host = t.state(find.byType(Overview));
      host.online.setAllowed(Online.weather, true);
      final fake = _FakeGet(
        (uri) async => uri.host == 'api.open-meteo.com'
            ? sampleWeather()
            : {
                'results': [
                  _city('杭州', '其他地区', 11),
                  _city('杭州', '浙江省', 124),
                  _city('杭州市', '浙江省', 22),
                ],
              },
      );
      await HttpOverrides.runZoned(() async {
        await open(t);
        await hit(t, by('city-picker'));
        await hit(t, by('city-hangzhou'));
      }, createHttpClient: (_) => fake);
      expect(fake.requests, hasLength(2));
      expect(fake.requests.first.queryParameters['name'], 'hangzhou');
      expect(fake.requests.last.queryParameters['latitude'], '22.00');
      expect(host.prefs['weatherData']['place']['name'], '杭州市');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'F54 a one-time check asks first and ignores a foreign download link in the release payload',
    (t) async {
      final log = useSettings();
      await boot(t, classic: true, referenceSurface: true);
      final dynamic host = t.state(find.byType(Overview));
      host.prefs['releaseRepo'] = 'demo/ledger';
      final fake = _FakeGet(
        (uri) async => {
          'tag_name': 'v9.2.1',
          'html_url': 'https://example.invalid/irrelevant',
        },
      );
      await HttpOverrides.runZoned(() async {
        await hit(t, by('dock-search'));
        await t.enterText(by('global-query'), '版本与来源');
        await animate(t);
        await hit(t, by('action-版本与来源'));
        await hit(t, by('about-check'));
        await hit(t, find.text('取消').last);
        expect(fake.requests, isEmpty);
        await hit(t, by('about-check'));
        await hit(t, find.text('检查').last);
        expect(by('about-release'), findsOneWidget);
        expect(host.prefs['releaseVersion'], 'v9.2.1');
        expect(host.online.enabled(Online.updates), isFalse);
        expect(host.prefs['updatesAuto'], isNot(true));
        expect(
          fake.requests.single.toString(),
          'https://api.github.com/repos/demo/ledger/releases/latest',
        );
      }, createHttpClient: (_) => fake);
      expect(log, isNot(contains('openLink')));
      expect(t.takeException(), isNull);
    },
  );
}

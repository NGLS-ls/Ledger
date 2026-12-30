import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show readWeatherSnapshot;
import 'package:ledger/services.dart';

// Run only when explicitly requested. No app storage, user location or keys.
void main() {
  const live = bool.fromEnvironment('LEDGER_LIVE_WEATHER');
  test('Open-Meteo accepts the calendar queries for Zurich', () async {
    final service = OnlineServices(<String, dynamic>{});
    addTearDown(service.close);
    service.setAllowed(Online.weather, true);
    final matches = await service.cities('Zurich');
    expect(
      matches.any(
        (city) =>
            (city['lat'] - 47.38).abs() < .15 &&
            (city['lon'] - 8.54).abs() < .15,
      ),
      isTrue,
    );
    final forecast = await service.forecast({
      'lat': 47.38,
      'lon': 8.54,
      'name': 'Zurich',
      'region': 'CH',
      'location': false,
    });
    expect(readWeatherSnapshot(forecast), same(forecast));
    expect(forecast['daily']['time'], hasLength(7));
  }, skip: live ? false : 'Opt in with --dart-define=LEDGER_LIVE_WEATHER=true');
}

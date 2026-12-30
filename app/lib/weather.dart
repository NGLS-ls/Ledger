part of 'main.dart';

enum Sky {
  clear('晴', Icons.wb_sunny_outlined, 0xffecad55),
  night('晴夜', Icons.dark_mode_outlined, 0xff5c69a3),
  broken('多云', Icons.cloud_queue_rounded, 0xff8db7ca),
  overcast('阴', Icons.cloud_outlined, 0xff8795a9),
  mist('雾', Icons.foggy, 0xffadacac),
  lightRain('小雨', Icons.grain_rounded, 0xff5d94b6),
  downpour('大雨', Icons.water_drop_outlined, 0xff46768f),
  storm('雷雨', Icons.thunderstorm_outlined, 0xff646799),
  snow('雪', Icons.ac_unit_rounded, 0xff90bcd3);

  const Sky(this.name, this.icon, this.rgb);
  final String name;
  final IconData icon;
  final int rgb;
  Color get color => Color(rgb);
  static Sky decode(num code, {bool day = true}) => switch (code.toInt()) {
    0 => day ? clear : night,
    1 || 2 => broken,
    45 || 48 => mist,
    51 || 53 || 55 || 56 || 57 || 61 || 63 || 66 || 80 || 81 => lightRain,
    65 || 67 || 82 => downpour,
    71 || 73 || 75 || 77 || 85 || 86 => snow,
    95 || 96 || 99 => storm,
    _ => overcast,
  };
}

/// Preferences can outlive the service schema. Ignore incomplete or damaged
/// snapshots rather than failing the calendar during launch.
Json? readWeatherSnapshot(Object? value) {
  if (value is! Json) return null;
  final place = value['place'],
      current = value['current'],
      daily = value['daily'];
  if (place is! Json || current is! Json || daily is! Json) return null;
  final lat = place['lat'], lon = place['lon'];
  final offset = value['offset'];
  if (offset != null && (offset is! int || offset.abs() > 50400)) return null;
  if (place['name'] is! String ||
      (place['name'] as String).trim().isEmpty ||
      place['region'] is! String ||
      lat is! num ||
      lon is! num ||
      !lat.isFinite ||
      !lon.isFinite ||
      lat.abs() > 90 ||
      lon.abs() > 180 ||
      value['at'] is! String ||
      DateTime.tryParse(value['at']) == null ||
      value['timezone'] != null && value['timezone'] is! String) {
    return null;
  }
  for (final key in [
    'temperature_2m',
    'weather_code',
    'is_day',
    'relative_humidity_2m',
    'apparent_temperature',
    'wind_speed_10m',
  ]) {
    final v = current[key];
    if (v is! num || !v.isFinite) return null;
  }
  if ((current['is_day'] != 0 && current['is_day'] != 1) ||
      current['wind_speed_10m'] < 0 ||
      current['relative_humidity_2m'] < 0 ||
      current['relative_humidity_2m'] > 100) {
    return null;
  }

  for (final key in [
    'time',
    'weather_code',
    'temperature_2m_min',
    'temperature_2m_max',
    'precipitation_probability_max',
  ]) {
    final rows = daily[key];
    if (rows is! List || rows.length != 7) return null;
    int? previous;
    for (final n in rows) {
      if (key == 'time') {
        if (n is! String) return null;
        final day = parseDate(n);
        if (day == null ||
            stamp(dateAt(day)) != n ||
            previous != null && day != previous + 1) {
          return null;
        }
        previous = day;
      } else if (n is! num || !n.isFinite) {
        return null;
      }
    }
  }
  for (int i = 0; i < 7; i++) {
    final probability = daily['precipitation_probability_max'][i];
    if (probability < 0 ||
        probability > 100 ||
        daily['temperature_2m_min'][i] > daily['temperature_2m_max'][i]) {
      return null;
    }
  }
  return value;
}

final _weatherObservers = Expando<Set<VoidCallback>>();

extension _Weather on _OverviewState {
  Json? get weatherData => readWeatherSnapshot(prefs['weatherData']);
  bool get previewing =>
      prefs['skyPreview'] is int &&
      prefs['skyPreview'] >= 0 &&
      prefs['skyPreview'] < Sky.values.length;
  Sky? get sky => skyFor(
    online.enabled(Online.weather) && !previewing ? weatherData : null,
  );

  Sky? skyFor(Json? data) {
    if (previewing) return Sky.values[prefs['skyPreview']];
    if (data == null || prefs['skyEffects'] == false) return null;
    final current = data['current'];
    return Sky.decode(current['weather_code'], day: current['is_day'] == 1);
  }

  Future<String?> refreshWeather({Json? from, bool manual = true}) async {
    const service = Online.weather;
    if (updating.contains(service)) return '正在获取天气';
    if (!manual &&
        (!online.due(service, prefs) || prefs['weatherAuto'] != true)) {
      return null;
    }
    final original = prefs['weatherData'];
    final place = from ?? weatherData?['place'];
    if (place == null || !online.enabled(service)) return null;
    updating.add(service);
    prefs['attempt.weather'] = DateTime.now().toIso8601String();
    try {
      final result = await online.forecast(place);
      if (readWeatherSnapshot(result) == null) {
        throw const ServiceFailure('天气数据不完整，已保留上次预报。');
      }
      if (mounted &&
          online.enabled(service) &&
          identical(original, prefs['weatherData'])) {
        prefs['success.weather'] = result['at'];
        if (from != null) {
          prefs['skyPreview'] = null;
          prefs['skyEffects'] = true;
        }
        setPreference('weatherData', result);
      }
      return null;
    } catch (e) {
      if (mounted) unawaited(persist(settingsOnly: true));
      return e is ServiceFailure ? e.message : '获取失败，暂时保留上一次天气';
    } finally {
      updating.remove(service);
      for (final notify
          in _weatherObservers[online] ?? const <VoidCallback>{}) {
        notify();
      }
    }
  }

  Future<void> weatherPage() async {
    if (classic) return classicWeatherPage();
    String? status;
    bool busy = false;
    await panel(
      '天气与日历',
      (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          void update([String? text]) {
            if (ctx.mounted) refresh(() => status = text);
          }

          final data = weatherData;
          final permitted = online.enabled(Online.weather);
          Future<void> location(int mode) async {
            if (busy || !await allow(Online.weather) || !ctx.mounted) return;
            busy = true;
            update();
            try {
              Json? place;
              if (mode == 0) {
                place = await panel<Json>(
                  '选择城市',
                  (ctx) => _Locations(online),
                  full: true,
                );
                if (place == null) return;
              } else if (mode == 1) {
                if (!await confirmAction(
                      '使用大致位置？',
                      '仅定位这一次，向 Open-Meteo 提供保留两位小数的经纬度。',
                      action: '继续',
                    ) ||
                    !ctx.mounted) {
                  return;
                }
                final pair = await device.invokeMapMethod<String, dynamic>(
                  'locateCity',
                );
                if (pair == null) {
                  update('未获取到位置，可手动搜索城市。');
                  return;
                }
                place = {
                  ...pair,
                  'location': true,
                  'name': '当前位置',
                  'region': '大致位置',
                };
              }
              if (!mounted || !ctx.mounted) return;
              update(await refreshWeather(from: place));
            } catch (_) {
              update('定位不可用，可以手动选择城市。');
            } finally {
              busy = false;
              if (ctx.mounted) refresh(() {});
            }
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (data != null)
                _WeatherNow(
                  data,
                  refresh: () => location(2),
                  refreshing: busy,
                  enabled: permitted,
                )
              else
                Container(
                  height: 123,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(23),
                    gradient: LinearGradient(
                      colors: ctx.dark
                          ? [const Color(0xff25425e), const Color(0xff455871)]
                          : [const Color(0xff75a3c3), const Color(0xff385f81)],
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.cloud_outlined,
                        color: Colors.white,
                        size: 54,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '七日天气',
                              style: type(
                                20,
                                color: Colors.white,
                                weight: strong,
                              ),
                            ),
                            const SizedBox(height: 7),
                            Text(
                              '选择城市即可查看预报',
                              style: type(
                                13.5,
                                color: Colors.white.withValues(alpha: .87),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 11),
              Row(
                children: [
                  Expanded(
                    child: _Button(
                      data == null ? '选择城市' : '更换城市',
                      () => location(0),
                      key: const Key('city-picker'),
                      primary: true,
                      fill: true,
                      icon: Icons.place_outlined,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Button(
                      '使用定位',
                      () => location(1),
                      icon: Icons.my_location_rounded,
                      fill: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 11),
              if (busy) const LinearProgressIndicator(),
              if (status != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(status!, style: type(14, color: ctx.accent)),
                ),
              if (data != null) _WeekWeather(data),
              const SizedBox(height: 5),
              Row(
                children: [
                  Expanded(
                    child: Text('天气预览', style: type(16, weight: strong)),
                  ),
                  if (previewing)
                    TextButton(
                      onPressed: () {
                        setPreference('skyPreview', null);
                        update();
                      },
                      child: const Text('退出预览'),
                    ),
                ],
              ),
              const SizedBox(height: 9),
              Wrap(
                spacing: 7,
                runSpacing: 8,
                children: [
                  for (final item in Sky.values)
                    _Button(
                      item.name,
                      () {
                        final current = previewing && sky == item;
                        setPreference(
                          'skyPreview',
                          current ? null : item.index,
                        );
                        update();
                        if (!current) {
                          Navigator.popUntil(ctx, (r) => r.isFirst);
                          navigate(1);
                        }
                      },
                      key: Key('preview-${item.index}'),
                      icon: item.icon,
                      small: true,
                      primary: previewing && item == sky,
                    ),
                ],
              ),
              const SizedBox(height: 15),
              _Section(
                [
                  _Option(
                    '日历水池',
                    () {
                      setPreference('pool', prefs['pool'] != true);
                      update();
                    },
                    key: const Key('pool-toggle'),
                    icon: Icons.water_rounded,
                    flag: prefs['pool'] == true,
                  ),
                  _Option(
                    '允许天气联网',
                    () async {
                      if (permitted) {
                        change(() => online.setAllowed(Online.weather, false));
                        unawaited(persist(settingsOnly: true));
                      } else {
                        await allow(Online.weather);
                      }
                      update();
                    },
                    icon: Icons.language_rounded,
                    flag: permitted,
                  ),
                  if (permitted && data != null) ...[
                    _Option(
                      '跟随实况',
                      () {
                        prefs.remove('skyPreview');
                        setPreference(
                          'skyEffects',
                          prefs['skyEffects'] == false,
                        );
                        update();
                      },
                      icon: Icons.cloud_outlined,
                      flag: prefs['skyEffects'] != false && !previewing,
                    ),
                    _Option(
                      '自动刷新',
                      () {
                        setPreference(
                          'weatherAuto',
                          prefs['weatherAuto'] != true,
                        );
                        update();
                      },
                      flag: prefs['weatherAuto'] == true,
                      icon: Icons.refresh_rounded,
                    ),
                  ],
                  if (data != null && !busy)
                    _Option('清除地点与预报', () async {
                      if (!await confirmAction(
                            '清除天气数据？',
                            '移除所选地点与缓存，关闭自动刷新。',
                            danger: true,
                            action: '清除',
                          ) ||
                          !ctx.mounted) {
                        return;
                      }
                      prefs['weatherAuto'] = false;
                      prefs.remove('success.weather');
                      prefs.remove('attempt.weather');
                      setPreference('weatherData', null);
                      update();
                    }, danger: true),
                ],
                note: previewing ? '预览效果不会修改实况或预报。' : '预览和水池可离线使用。自动刷新只使用已选地点。',
              ),
              sources(forecasts: true),
            ],
          );
        },
      ),
    );
  }

  Widget calendarTotals(DaySpan span) {
    final paid = stats.sum(span, 0), income = stats.sum(span, 1);
    final snapshot = weatherData;
    final temp = snapshot?['current']?['temperature_2m'];
    final name = snapshot?['place']?['name'];
    final label = previewing
        ? '预览 · ${sky!.name}'
        : temp == null || !online.enabled(Online.weather)
        ? '选择城市'
        : '$name ${temp.round()}°';
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 3, 19, 13),
      child: Row(
        children: [
          Expanded(
            flex: 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${stats.rows(span).length} 笔  ·  支出',
                  style: type(13, color: context.secondary),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 42,
                  child: Amount(
                    book.inBase(paid),
                    unit: book.base,
                    size: 33,
                    hidden: hidden,
                    align: Alignment.centerLeft,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _Button(
                  label,
                  weatherPage,
                  key: const Key('weather-open'),
                  icon: sky?.icon ?? Icons.place_outlined,
                  small: true,
                ),
                const SizedBox(height: 6),
                fitText(
                  hidden ? '收入  ••••' : '收入  ${book.showTotal(income)}',
                  type(14, color: context.secondary, weight: semibold),
                  alignment: Alignment.centerRight,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Locations extends StatefulWidget {
  const _Locations(this.online);
  final OnlineServices online;
  @override
  State<_Locations> createState() => _LocationsState();
}

class _LocationsState extends State<_Locations> {
  String? status;
  int revision = 0;
  Timer? idle;
  List<Json> places = [];
  bool working = false;
  Future<void> find(String q, int tag) async {
    if (!mounted || q.trim().isEmpty) return;
    setState(() => working = true);
    try {
      final result = await widget.online.cities(q);
      if (!mounted || tag != revision) return;
      setState(() {
        places = result;
        status = result.isEmpty ? '没找到匹配城市，试试英文名' : null;
      });
    } catch (e) {
      if (mounted && tag == revision) {
        setState(() => status = e is ServiceFailure ? e.message : '城市查询失败');
      }
    } finally {
      if (mounted && tag == revision) setState(() => working = false);
    }
  }

  void typeCity(String s, {bool submit = false}) {
    idle?.cancel();
    final tag = ++revision;
    setState(() {
      places = [];
      working = false;
      status = null;
    });
    if (submit) {
      find(s, tag);
      return;
    }
    if (s.trim().length < 2) return;
    idle = Timer(const Duration(milliseconds: 580), () => find(s, tag));
  }

  @override
  void dispose() {
    idle?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: TextField(
          autofocus: true,
          key: const Key('city-query'),
          textInputAction: TextInputAction.search,
          onChanged: typeCity,
          onSubmitted: (s) => typeCity(s, submit: true),
          decoration: InputDecoration(
            filled: true,
            fillColor: context.surface,
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: '城市名或英文拼写',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(17),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
      if (working) const LinearProgressIndicator(),
      if (status != null)
        Padding(
          padding: const EdgeInsets.all(25),
          child: Text(status!, style: type(15, color: context.secondary)),
        ),
      if (places.isNotEmpty)
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: places.length,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemBuilder: (ctx, i) => ListTile(
              onTap: () => Navigator.pop(ctx, places[i]),
              leading: Icon(Icons.location_on_outlined, color: ctx.secondary),
              title: Text(places[i]['name'], style: type(17, weight: semibold)),
              subtitle: Text(
                places[i]['region'],
                style: type(13.5, color: ctx.secondary),
              ),
            ),
          ),
        ),
      const SizedBox(height: 19),
    ],
  );
}

class _WeatherNow extends StatelessWidget {
  const _WeatherNow(
    this.data, {
    required this.refresh,
    required this.enabled,
    required this.refreshing,
  });
  final Json data;
  final VoidCallback refresh;
  final bool enabled, refreshing;
  @override
  Widget build(BuildContext context) {
    final c = data['current'], p = data['place'];
    final sky = Sky.decode(c['weather_code'], day: c['is_day'] == 1);
    Widget chip(String value) => Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: fitText(
          value,
          type(12.5, color: Colors.white, weight: semibold),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(23),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            mix(sky.color, const Color(0xff203045), .45),
            mix(sky.color, const Color(0xff192132), .72),
          ],
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    fitText(
                      p['name'],
                      type(22, weight: strong, color: Colors.white),
                      alignment: Alignment.centerLeft,
                    ),
                    const SizedBox(height: 6),
                    fitText(
                      p['region'],
                      type(13, color: Colors.white70),
                      alignment: Alignment.centerLeft,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(sky.icon, color: Colors.white, size: 31),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${c['temperature_2m'].round()}°',
                    style: type(30, weight: strong, color: Colors.white),
                  ),
                  Text(sky.name, style: type(14, color: Colors.white70)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              chip('体感 ${c['apparent_temperature'].round()}°'),
              chip('湿度 ${c['relative_humidity_2m'].round()}%'),
              chip('风 ${c['wind_speed_10m'].round()} km/h'),
            ],
          ),
          const SizedBox(height: 11),
          Row(
            children: [
              Expanded(
                child: fitText(
                  '${enabled ? '' : '缓存 · '}${briefDate(data['at'])}',
                  type(12.5, color: Colors.white70),
                  alignment: Alignment.centerLeft,
                ),
              ),
              TextButton.icon(
                onPressed: refreshing ? null : refresh,
                icon: const Icon(
                  Icons.refresh_rounded,
                  color: Colors.white,
                  size: 15,
                ),
                label: Text('刷新', style: type(13, color: Colors.white)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WeekWeather extends StatelessWidget {
  const _WeekWeather(this.data);
  final Json data;
  @override
  Widget build(BuildContext context) {
    final d = data['daily'];
    final low = (d['temperature_2m_min'] as List).cast<num>();
    final high = (d['temperature_2m_max'] as List).cast<num>();
    final a = low.reduce(math.min),
        b = high.reduce(math.max),
        range = math.max(b - a, 1);
    final offset = data['offset'];
    final now = offset is int
        ? DateTime.now().toUtc().add(Duration(seconds: offset))
        : DateTime.now();
    final local = DateTime(now.year, now.month, now.day);
    Widget row(int i) {
      final date = DateTime.parse(d['time'][i]);
      final sky = Sky.decode(d['weather_code'][i]);
      final rain = (d['precipitation_probability_max'][i] as num).round().clamp(
        0,
        100,
      );
      final label = date.isBefore(local)
          ? '${date.month}/${date.day}'
          : date == local
          ? '今天'
          : date == DateTime(local.year, local.month, local.day + 1)
          ? '明天'
          : week(date);
      return SizedBox(
        height: 42,
        child: Row(
          children: [
            SizedBox(
              width: 42,
              child: fitText(
                label,
                type(14.5, weight: strong),
                alignment: Alignment.centerLeft,
              ),
            ),
            Icon(sky.icon, size: 18, color: sky.color),
            const SizedBox(width: 5),
            Expanded(
              child: fitText(
                sky.name,
                type(13, color: context.secondary),
                alignment: Alignment.centerLeft,
              ),
            ),
            SizedBox(
              width: 40,
              child: fitText(
                rain >= 10 ? '$rain%' : '',
                type(
                  12,
                  weight: semibold,
                  color: context.dark
                      ? const Color(0xff9bcfff)
                      : const Color(0xff39689a),
                ),
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 28,
              child: fitText(
                '${low[i].round()}°',
                type(13, color: context.secondary),
                alignment: Alignment.centerRight,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: LayoutBuilder(
                builder: (ctx, box) => Container(
                  height: 6,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: ctx.secondary.withValues(alpha: .12),
                  ),
                  child: Stack(
                    children: [
                      Positioned(
                        left:
                            (low[i] - a) /
                            range *
                            math.max(0.0, box.maxWidth - 3),
                        top: 0,
                        bottom: 0,
                        width: math.max(
                          3.0,
                          (high[i] - low[i]) /
                              range *
                              math.max(0.0, box.maxWidth - 3),
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            gradient: const LinearGradient(
                              colors: [Color(0xff68a5cf), Color(0xfff3b764)],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 29,
              child: fitText(
                '${high[i].round()}°',
                type(13, weight: strong),
                alignment: Alignment.centerRight,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: context.classic
            ? (context.dark ? const Color(0xff2d2d33) : const Color(0xfff0f0f3))
            : context.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Flexible(
                child: fitText(
                  context.classic ? '未来 7 天预报' : '七日预报',
                  type(14.5, weight: strong, color: context.secondary),
                  alignment: Alignment.centerLeft,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: fitText(
                  data['timezone'] is String &&
                          (data['timezone'] as String).isNotEmpty
                      ? data['timezone']
                      : 'Open-Meteo',
                  type(12, color: context.secondary),
                  alignment: Alignment.centerRight,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (int i = 0; i < 7; i++) ...[if (i > 0) _rule(context), row(i)],
        ],
      ),
    );
  }
}

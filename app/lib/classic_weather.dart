part of 'main.dart';

extension _ClassicWeather on _OverviewState {
  Future<void> classicWeatherPage() async {
    await receiptPanel<void>((ctx) => _WeatherSettings(this), clearance: 24);
  }
}

enum _WeatherChoice { manual, position, refresh }

class _WeatherSettings extends StatefulWidget {
  const _WeatherSettings(this.owner);
  final _OverviewState owner;
  @override
  State<_WeatherSettings> createState() => _WeatherSettingsState();
}

class _WeatherSettingsState extends State<_WeatherSettings>
    with WidgetsBindingObserver {
  _OverviewState get owner => widget.owner;
  bool busy = false;
  bool? granted, enabled;
  bool saving = false;
  String? message;
  int request = 0;
  bool get allowed => owner.online.enabled(Online.weather);
  bool get onlineBusy => owner.updating.contains(Online.weather);
  Json get prefs => owner.prefs;
  Json? get data => owner.weatherData;
  bool get position => data?['place']?['location'] != false;
  late final ScrollController effects = ScrollController(
    initialScrollOffset: owner.previewing
        ? math.max(0.0, (owner.sky!.index - 1) * 73.0)
        : 0.0,
  );
  Color get chipFill =>
      context.dark ? const Color(0xff2b2b31) : const Color(0xfff0f0f3);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    (_weatherObservers[owner.online] ??= <VoidCallback>{}).add(dataChanged);
    readSystem();
  }

  void dataChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) readSystem();
  }

  @override
  void dispose() {
    request++;
    effects.dispose();
    _weatherObservers[owner.online]?.remove(dataChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> readSystem() async {
    final token = ++request;
    try {
      final state = await device.invokeMapMethod<String, dynamic>(
        'locationState',
      );
      if (!mounted || token != request) return;
      setState(() {
        granted = state?['granted'] as bool?;
        enabled = state?['enabled'] as bool?;
      });
    } catch (_) {
      /* Permission state isn't available on every platform. */
    }
    try {
      final on = await device.invokeMethod<bool>('powerSave') == true;
      if (mounted && token == request && saving != on) {
        setState(() => saving = on);
      }
    } catch (_) {
      /* No native power service. */
    }
  }

  Future<void> openSettings(String method) async {
    try {
      final opened = await device.invokeMethod<bool>(method);
      if (opened == true) return;
    } catch (_) {
      /* Show a manual path on unsupported devices. */
    }
    if (mounted) setState(() => message = '请在系统设置中检查位置权限，或手动选城。');
  }

  Future<void> select(_WeatherChoice action) async {
    if (busy || onlineBusy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      if (!await owner.allow(Online.weather) || !mounted || !allowed) return;
      Json? place;
      if (action == _WeatherChoice.manual ||
          action == _WeatherChoice.refresh && data == null) {
        place = await owner.receiptPanel<Json>(
          (ctx) => _WeatherCities(owner.online),
          clearance: 53,
        );
        if (!mounted || !allowed || place == null) return;
        if (place['locate'] == true) {
          action = _WeatherChoice.position;
        }
      }
      if (action == _WeatherChoice.position) {
        if (!await owner.confirmAction(
              '使用大致位置？',
              '仅定位一次。查询天气时将两位小数的经纬度发给 Open-Meteo。',
              action: '继续',
            ) ||
            !mounted ||
            !allowed) {
          return;
        }
        final result = await device.invokeMapMethod<String, dynamic>(
          'locateCity',
        );
        if (!mounted || !allowed) return;
        await readSystem();
        if (!mounted || !allowed) return;
        if (result == null) {
          setState(() => message = '未获取到位置，可检查系统设置或手动选城。');
          return;
        }
        place = {...result, 'location': true, 'name': '当前位置', 'region': '大致位置'};
      }
      final status = await owner.refreshWeather(from: place);
      if (!mounted || !allowed) return;
      setState(() => message = status);
    } catch (e) {
      if (mounted && allowed) {
        setState(
          () => message = e is ServiceFailure ? e.message : '暂未获取到位置，可手动选择城市。',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void preview(Sky? effect) {
    owner.tick();
    final reset = effect == null || owner.previewing && owner.sky == effect;
    prefs['skyEffects'] = true;
    owner.setPreference('skyPreview', reset ? null : effect.index);
    setState(() {
      message = null;
    });
  }

  Future<void> permission() async {
    if (allowed) {
      owner.change(() {
        prefs.remove('skyPreview');
        owner.online.setAllowed(Online.weather, false);
      });
      unawaited(owner.persist(settingsOnly: true));
    } else {
      if (!await owner.allow(Online.weather)) return;
    }
    if (mounted) setState(() => message = null);
  }

  Future<void> forget() async {
    final yes = await owner.confirmAction(
      '清除天气数据？',
      '移除已选地点和本地预报，关闭自动刷新。',
      action: '清除',
      danger: true,
    );
    if (!yes || !mounted) return;
    prefs['weatherAuto'] = false;
    prefs.remove('success.weather');
    prefs.remove('attempt.weather');
    owner.setPreference('weatherData', null);
    setState(() => message = null);
  }

  Widget button(
    String text,
    IconData icon,
    VoidCallback? tap, {
    required String key,
    bool selected = false,
  }) {
    return Semantics(
      button: true,
      enabled: tap != null,
      child: GestureDetector(
        key: Key(key),
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Opacity(
          opacity: tap == null ? .5 : 1,
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected ? context.text : chipFill,
              borderRadius: BorderRadius.circular(17),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 17,
                    color: selected ? context.surface : context.text,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    text,
                    style: type(
                      14,
                      color: selected ? context.surface : context.text,
                      weight: strong,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget problem() {
    final noPermission = granted == false;
    final needsSettings = enabled == false || noPermission;
    final info =
        message ??
        (noPermission ? '尚未授予位置权限，可授权或手动选择城市。' : '系统定位已关闭，可前往设置或手动选城。');
    final tone = context.dark
        ? const Color(0xffff9f73)
        : const Color(0xffae481a);
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: .085),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tone.withValues(alpha: .24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, size: 17, color: tone),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  info,
                  style: type(13, color: context.text, height: 1.36),
                ),
              ),
            ],
          ),
          if (!busy && allowed && needsSettings) ...[
            const SizedBox(height: 9),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                if (noPermission && message == null)
                  _WeatherChip(
                    '授予位置权限',
                    () => select(_WeatherChoice.position),
                    selected: true,
                    key: const Key('weather-grant'),
                  )
                else
                  _WeatherChip(
                    noPermission ? '应用权限' : '定位设置',
                    () => openSettings(
                      noPermission ? 'openAppSettings' : 'openSystemLocation',
                    ),
                    selected: true,
                    key: const Key('weather-settings'),
                  ),
                _WeatherChip('手动选城', () => select(_WeatherChoice.manual)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget previews() {
    final preview = owner.previewing;
    final items = <Sky?>[null, ...Sky.values];
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: fitText(
                '日历视觉效果',
                type(14, color: context.secondary, weight: strong),
                alignment: Alignment.centerLeft,
              ),
            ),
            if (preview)
              TextButton(
                onPressed: () => this.preview(null),
                key: const Key('sky-reset'),
                child: Text(
                  '恢复实时天气',
                  style: type(13, color: context.link, weight: semibold),
                ),
              )
            else
              Flexible(
                child: SizedBox(
                  height: 42,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: fitText(
                      prefs['skyEffects'] == false
                          ? '已暂停'
                          : allowed
                          ? '跟随实时天气'
                          : '离线预览',
                      type(12.5, color: context.secondary),
                    ),
                  ),
                ),
              ),
          ],
        ),
        SizedBox(
          height: 34,
          child: SingleChildScrollView(
            controller: effects,
            scrollDirection: Axis.horizontal,
            key: const Key('weather-previews'),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in items) ...[
                  if (item != null) const SizedBox(width: 8),
                  _WeatherChip(
                    item?.name ?? '实时',
                    () => this.preview(item),
                    selected: item == null
                        ? !preview && prefs['skyEffects'] != false
                        : preview && owner.sky == item,
                    icon: item?.icon ?? Icons.auto_awesome_rounded,
                    key: Key(
                      item == null ? 'preview-live' : 'preview-${item.index}',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 13),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final place = data;
    final hasData = place != null, spinning = busy || onlineBusy;
    final warning =
        message != null ||
        allowed && position && (enabled == false || granted == false);
    final manual = hasData && !position;
    void toggle(String name, bool value) {
      owner.setPreference(name, value);
      setState(() {});
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _ReceiptGrip(dismissible: true),
        Flexible(
          child: SingleChildScrollView(
            key: const Key('weather-settings-scroll'),
            padding: const EdgeInsets.fromLTRB(18, 5, 18, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ForecastCard(
                  place,
                  allowed: allowed,
                  spinning: spinning,
                  onRefresh: () => select(_WeatherChoice.refresh),
                ),
                if (warning) problem(),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: button(
                        hasData ? '更换城市' : '手动选择城市',
                        Icons.place_outlined,
                        spinning ? null : () => select(_WeatherChoice.manual),
                        key: 'city-picker',
                        selected: manual,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: button(
                        '使用系统定位',
                        Icons.my_location_rounded,
                        spinning ? null : () => select(_WeatherChoice.position),
                        key: 'weather-position',
                        selected: position,
                      ),
                    ),
                  ],
                ),
                if (hasData) ...[
                  const SizedBox(height: 8),
                  _WeekWeather(place),
                ],
                previews(),
                Text(
                  '按系统定位或所选城市查询，不通过 IP 定位。${saving
                      ? "省电模式下暂停动画。"
                      : owner.reduce
                      ? "已减弱动效。"
                      : ""}',
                  style: type(12.5, color: context.secondary, height: 1.45),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: owner.sources(forecasts: true),
                ),
                const SizedBox(height: 6),
                _Section([
                  _Option(
                    '日历水池',
                    () => toggle('pool', prefs['pool'] != true),
                    key: const Key('pool-toggle'),
                    icon: Icons.water_rounded,
                    flag: prefs['pool'] == true,
                  ),
                  _Option(
                    '允许天气联网',
                    permission,
                    key: const Key('weather-consent'),
                    icon: Icons.language_rounded,
                    flag: allowed,
                  ),
                  if (allowed && hasData) ...[
                    _Option(
                      '跟随实况',
                      () {
                        final next =
                            owner.previewing || prefs['skyEffects'] == false;
                        prefs.remove('skyPreview');
                        toggle('skyEffects', next);
                      },
                      icon: Icons.cloud_outlined,
                      flag: prefs['skyEffects'] != false && !owner.previewing,
                    ),
                    _Option(
                      '自动刷新',
                      () => toggle('weatherAuto', prefs['weatherAuto'] != true),
                      icon: Icons.refresh_rounded,
                      flag: prefs['weatherAuto'] == true,
                      key: const Key('weather-auto'),
                    ),
                  ],
                  if (prefs['weatherData'] != null && !spinning)
                    _Option(
                      '清除地点与预报',
                      forget,
                      danger: true,
                      key: const Key('weather-clear'),
                    ),
                ], note: allowed && hasData ? '自动刷新仅使用已选地点，间隔至少 45 分钟。' : null),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _WeatherChip extends StatelessWidget {
  const _WeatherChip(
    this.label,
    this.tap, {
    this.selected = false,
    this.icon,
    super.key,
  });
  final String label;
  final VoidCallback tap;
  final bool selected;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final color = selected ? context.surface : context.text;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: AnimatedContainer(
          duration: Duration(
            milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 165,
          ),
          curve: Curves.easeOutCubic,
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: selected
                ? context.text
                : context.dark
                ? const Color(0xff2e2e34)
                : const Color(0xfff0f0f3),
            borderRadius: BorderRadius.circular(19),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: color),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: type(13.5, color: color, weight: semibold),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ForecastCard extends StatelessWidget {
  const _ForecastCard(
    this.data, {
    required this.allowed,
    required this.spinning,
    required this.onRefresh,
  });
  final Json? data;
  final bool allowed, spinning;
  final VoidCallback onRefresh;

  String age(String? timestamp) {
    final when = DateTime.tryParse(timestamp ?? '');
    if (when == null) return '尚未获取天气数据';
    final minutes = DateTime.now().difference(when).inMinutes;
    if (!allowed) return '本地缓存 · ${briefDate(timestamp)}';
    if (minutes < 0 || minutes > 120) return briefDate(timestamp);
    return minutes < 1 ? '刚刚更新' : '$minutes 分钟前更新';
  }

  String location(Json place) {
    final lat = place['lat'] as num, lon = place['lon'] as num;
    return '${lat.abs().toStringAsFixed(2)}°${lat < 0 ? "S" : "N"}, ${lon.abs().toStringAsFixed(2)}°${lon < 0 ? "W" : "E"}';
  }

  @override
  Widget build(BuildContext context) {
    final current = data?['current'] as Json?, place = data?['place'] as Json?;
    final available = current != null;
    final fromDevice = place?['location'] != false;
    final sky = current == null
        ? null
        : Sky.decode(current['weather_code'], day: current['is_day'] == 1);
    final tint = sky == Sky.overcast || sky == null
        ? const Color(0xff414650)
        : mix(
            sky.color,
            const Color(0xff151c31),
            current?['is_day'] == 0 ? .85 : .58,
          );
    final name = place == null ? '未获取城市' : place['name'] as String;
    final region = fromDevice
        ? ''
        : (place?['region'] as String? ?? '').split(' · ').first;
    Widget chip(IconData icon, String text) => Expanded(
      child: Container(
        height: 29,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .135),
          borderRadius: BorderRadius.circular(12),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white70, size: 13),
              const SizedBox(width: 3),
              Text(
                text,
                style: type(12, color: Colors.white, weight: semibold),
              ),
            ],
          ),
        ),
      ),
    );
    return AnimatedContainer(
      key: const Key('forecast-card'),
      duration: const Duration(milliseconds: 330),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(25),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            mix(tint, Colors.black, .105),
            mix(tint, Colors.white, .094),
          ],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(17, 18, 17, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: 26,
                      child: Row(
                        children: [
                          Icon(
                            fromDevice
                                ? Icons.my_location_rounded
                                : Icons.place_outlined,
                            size: 15,
                            color: Colors.white70,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: fitText(
                              name,
                              type(20, weight: strong, color: Colors.white),
                              alignment: Alignment.centerLeft,
                            ),
                          ),
                          if (region.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: fitText(
                                region,
                                type(12.5, color: Colors.white70),
                                alignment: Alignment.centerLeft,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 16,
                      child: fitText(
                        fromDevice ? '系统定位（不使用 IP）' : '手动选择城市',
                        type(12.5, color: Colors.white70),
                      ),
                    ),
                    if (place != null)
                      SizedBox(
                        height: 17,
                        child: fitText(
                          location(place),
                          type(12, color: Colors.white70),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        sky?.icon ?? Icons.cloud_outlined,
                        size: available ? 27 : 31,
                        color: Colors.white,
                      ),
                      if (available) ...[
                        const SizedBox(width: 6),
                        SizedBox(
                          height: 34,
                          child: fitText(
                            '${current['temperature_2m'].round()}°',
                            type(31, color: Colors.white, weight: strong),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (sky != null) ...[
                    const SizedBox(height: 5),
                    SizedBox(
                      height: 17,
                      child: fitText(sky.name, type(13, color: Colors.white70)),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (available) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                chip(
                  Icons.thermostat_outlined,
                  '体感 ${current['apparent_temperature'].round()}°',
                ),
                chip(
                  Icons.water_drop_outlined,
                  '湿度 ${current['relative_humidity_2m'].round()}%',
                ),
                chip(
                  Icons.air_rounded,
                  '风速 ${current['wind_speed_10m'].round()} km/h',
                ),
              ],
            ),
          ],
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(
                child: fitText(
                  age(data?['at']),
                  type(12.5, color: Colors.white70),
                  alignment: Alignment.centerLeft,
                ),
              ),
              const SizedBox(width: 9),
              Semantics(
                button: true,
                label: '刷新',
                enabled: !spinning,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  key: const Key('weather-refresh'),
                  onTap: spinning ? null : onRefresh,
                  child: Container(
                    width: 70,
                    height: 33,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .15),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: .25),
                      ),
                      borderRadius: BorderRadius.circular(17),
                    ),
                    alignment: Alignment.center,
                    child: spinning
                        ? const SizedBox.square(
                            dimension: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.7,
                              color: Colors.white,
                            ),
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.refresh_rounded,
                                size: 15,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 4),
                              SizedBox(
                                height: 17,
                                child: fitText(
                                  '刷新',
                                  type(
                                    12.5,
                                    color: Colors.white,
                                    weight: semibold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// Common city labels are resolved by the same geocoder as a typed search.
// No unverified coordinates or IP-derived default location are bundled.
const _cityShortcuts = <(String, String, String)>[
  ('北京', '北京', 'beijing'),
  ('上海', '上海', 'shanghai'),
  ('广州', '广东', 'guangzhou'),
  ('深圳', '广东', 'shenzhen'),
  ('杭州', '浙江', 'hangzhou'),
  ('成都', '四川', 'chengdu'),
  ('南京', '江苏', 'nanjing'),
  ('武汉', '湖北', 'wuhan'),
  ('重庆', '重庆', 'chongqing'),
  ('西安', '陕西', 'xian'),
  ('苏州', '江苏', 'suzhou'),
  ('厦门', '福建', 'xiamen'),
  ('天津', '天津', 'tianjin'),
  ('长沙', '湖南', 'changsha'),
  ('青岛', '山东', 'qingdao'),
  ('郑州', '河南', 'zhengzhou'),
  ('济南', '山东', 'jinan'),
  ('南宁', '广西', 'nanning'),
  ('福州', '福建', 'fuzhou'),
  ('宁波', '浙江', 'ningbo'),
  ('合肥', '安徽', 'hefei'),
  ('昆明', '云南', 'kunming'),
  ('大连', '辽宁', 'dalian'),
  ('哈尔滨', '黑龙江', 'haerbin'),
  ('沈阳', '辽宁', 'shenyang'),
  ('珠海', '广东', 'zhuhai'),
  ('三亚', '海南', 'sanya'),
  ('长春', '吉林', 'changchun'),
  ('南昌', '江西', 'nanchang'),
  ('无锡', '江苏', 'wuxi'),
];

class _WeatherCities extends StatefulWidget {
  const _WeatherCities(this.online);
  final OnlineServices online;
  @override
  State<_WeatherCities> createState() => _WeatherCitiesState();
}

class _WeatherCitiesState extends State<_WeatherCities> {
  final field = TextEditingController();
  final scroll = ScrollController();
  String? error;
  Timer? timer;
  int revision = 0;
  bool busy = false;
  List<Json> matches = [];
  @override
  void dispose() {
    revision++;
    timer?.cancel();
    field.dispose();
    scroll.dispose();
    super.dispose();
  }

  void changed(String input, {bool submit = false}) {
    final query = input.trim();
    timer?.cancel();
    final ticket = ++revision;
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      error = null;
      busy = false;
      matches = [];
    });
    if (query.isEmpty || query.length < 2 && !submit) return;
    if (submit) {
      search(query, ticket);
      return;
    }
    timer = Timer(
      const Duration(milliseconds: 510),
      () => search(query, ticket),
    );
  }

  Future<void> shortcut((String, String, String) city) async {
    if (busy || !widget.online.enabled(Online.weather)) return;
    timer?.cancel();
    final ticket = ++revision;
    await search(city.$3, ticket, preferred: (city.$1, city.$2));
  }

  Future<void> search(
    String query,
    int ticket, {
    (String, String)? preferred,
  }) async {
    if (!mounted ||
        !widget.online.enabled(Online.weather) ||
        ticket != revision) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final list = await widget.online.cities(query);
      if (!mounted ||
          !widget.online.enabled(Online.weather) ||
          ticket != revision) {
        return;
      }
      if (preferred != null) {
        // A shortcut represents a city and its province. Do not silently
        // take the first homonym from an unrelated region.
        final (name, province) = preferred;
        final hits = list.where((city) {
          final region = (city['region'] as String).split(' · ').first;
          return (city['name'] == name || city['name'] == '$name市') &&
              (region == province ||
                  region == '$province市' ||
                  region == '$province省' ||
                  region.startsWith(province) && region.endsWith('自治区'));
        });
        if (hits.length == 1) {
          Navigator.pop(context, hits.single);
          return;
        }
        field.text = name;
      }
      setState(() {
        matches = list;
        if (list.isEmpty) error = '没有匹配的城市，试试拼音或英文名。';
      });
    } catch (e) {
      if (mounted && ticket == revision) {
        setState(
          () => error = e is ServiceFailure ? e.message : '城市查询失败，请稍后重试。',
        );
      }
    } finally {
      if (mounted && ticket == revision) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = field.text.trim().toLowerCase();
    final popular = query.isEmpty;
    final cities = _cityShortcuts
        .where(
          (item) =>
              popular || item.$1.contains(query) || item.$3.contains(query),
        )
        .toList();
    final text = context.text, secondary = context.secondary;
    final fill = context.dark
        ? const Color(0xff2b2b31)
        : const Color(0xfff0f0f3);
    Widget heading(String label) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        label,
        style: type(13.5, weight: strong, color: secondary),
      ),
    );
    Widget row(String name, String region, VoidCallback tap) => Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: secondary.withValues(alpha: .145),
                width: .7,
              ),
            ),
          ),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 7, right: 21),
                child: Icon(Icons.place_outlined, size: 18, color: secondary),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: 22,
                      child: fitText(
                        name,
                        type(16, color: text, weight: semibold),
                      ),
                    ),
                    const SizedBox(height: 3),
                    SizedBox(
                      height: 16,
                      child: fitText(region, type(13, color: secondary)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Column(
      children: [
        const _ReceiptGrip(dismissible: true),
        Expanded(
          child: ListView(
            controller: scroll,
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Text(
                '选择天气城市',
                style: type(19, color: text, weight: strong),
              ),
              const SizedBox(height: 6),
              Text(
                '选择后保存地点，不通过 IP 推断城市。',
                style: type(13, height: 1.4, color: secondary),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('city-query'),
                controller: field,
                onChanged: changed,
                onSubmitted: (s) => changed(s, submit: true),
                maxLength: 80,
                textInputAction: TextInputAction.search,
                style: type(15, color: text),
                decoration: _receiptFieldDecoration(
                  context,
                  '城市名或拼音，比如 hangzhou',
                  icon: Icons.search_rounded,
                  suffix: popular
                      ? null
                      : IconButton(
                          onPressed: () {
                            field.clear();
                            changed('');
                          },
                          icon: Icon(
                            Icons.close_rounded,
                            size: 19,
                            color: secondary,
                          ),
                          tooltip: '清除',
                        ),
                ),
              ),
              const SizedBox(height: 11),
              if (busy) const LinearProgressIndicator(minHeight: 2),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(error!, style: type(14, color: context.accent)),
                ),
              if (popular) ...[
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  key: const Key('city-use-position'),
                  onTap: () =>
                      Navigator.pop(context, <String, dynamic>{'locate': true}),
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: fill,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.my_location_rounded,
                          size: 18,
                          color: context.link,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: fitText(
                            '使用手机系统定位',
                            type(15, weight: strong, color: context.link),
                            alignment: Alignment.centerLeft,
                          ),
                        ),
                        const SizedBox(width: 7),
                        SizedBox(
                          height: 18,
                          child: fitText('不使用 IP', type(12, color: secondary)),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 13),
                heading('热门城市'),
                Wrap(
                  spacing: 9,
                  runSpacing: 8,
                  children: [
                    for (final place in _cityShortcuts.take(12))
                      _WeatherChip(
                        place.$1,
                        () => shortcut(place),
                        key: Key('city-${place.$3}'),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                heading('全部常用城市'),
              ],
              if (matches.isNotEmpty)
                for (final match in matches)
                  row(
                    match['name'],
                    match['region'],
                    () => Navigator.pop(context, match),
                  )
              else
                for (final place in cities)
                  row(place.$1, place.$2, () => shortcut(place)),
            ],
          ),
        ),
      ],
    );
  }
}

part of 'main.dart';

String _widgetVisibilityKey(LedgerBook book) =>
    book.demo ? 'widget.show.sample' : 'widget.show.personal';

bool _showWidgetAmounts(LedgerBook book, Json preferences) =>
    (preferences[_widgetVisibilityKey(book)] ?? book.demo) == true;

/// Only preformatted aggregates cross the platform channel. The host uses
/// civil dates to select a row after midnight, even if Flutter isn't open.
/// Nothing in the masked payload encodes amounts or budget utilisation.
Json desktopDigest(
  LedgerBook book,
  SpendingIndex index,
  Json preferences, {
  required bool hidden,
}) {
  final masked = hidden || !_showWidgetAmounts(book, preferences);
  final theme = preferences['theme'];
  final summary = <String, dynamic>{
    'date': stamp(today),
    'demo': book.demo,
    'theme': theme == 'dark' || theme == 'light' ? theme : 'system',
    'masked': masked,
  };
  if (masked) return summary;
  if (book.rate(book.base) == null) return {...summary, 'unavailable': true};
  final totals = index.forBook(book);
  final limit = book.inBase(book.budget);
  final days = <String, dynamic>{};
  final months = <String, dynamic>{};
  // A day either side of the current time zone covers travels across the
  // date line. Future days carry booked amounts only, never pending plans.
  const back = -2;
  final last = book.demo ? 0 : 35;
  for (int d = book.demo ? 0 : back; d <= last; d++) {
    final key = stamp(dateAt(d));
    final paid = totals.total(d, d, 0), income = totals.total(d, d, 1);
    final range = DaySpan(d, d);
    final debit = totals.coverage(range, flow: Flow.expense);
    final credit = totals.coverage(range, flow: Flow.income);
    if (d == 0 || paid != 0 || income != 0 || !debit.exact || !credit.exact) {
      days[key] = {
        'paid': debit.describe(book.displayUnits(paid)),
        'income': credit.describe(book.displayUnits(income)),
      };
    }
    months.putIfAbsent(key.substring(0, 7), () {
      final span = Period.month.at(d);
      final spent = totals.sum(span, 0), earned = totals.sum(span, 1);
      final spending = totals.coverage(span, flow: Flow.expense);
      final earning = totals.coverage(span, flow: Flow.income);
      return {
        'paid': spending.describe(book.displayUnits(spent)),
        'income': earning.describe(book.displayUnits(earned)),
        'balance': totals
            .coverage(span)
            .describe(book.displayUnits(totals.net(span))),
        if (limit > 0 && spending.missing == 0) ...{
          'remaining': spending.describe(
            book.displayUnits((limit - spent).abs()),
          ),
          'over': spent > limit,
          'percent': (spent * 100 / limit).round(),
        },
      };
    });
  }
  return {
    ...summary,
    'zero': book.displayUnits(0),
    'days': days,
    'months': months,
    'from': stamp(dateAt(book.demo ? 0 : back)),
    'through': stamp(dateAt(last)),
  };
}

extension _HomeWidgets on _OverviewState {
  String _desktopData() {
    try {
      return jsonEncode(desktopDigest(book, stats, prefs, hidden: hidden));
    } catch (_) {
      // No fallback to an earlier book if conversion fails.
      return jsonEncode({
        'date': stamp(today),
        'demo': book.demo,
        'masked': true,
      });
    }
  }

  Future<void> syncWidgets() async {
    if (!mounted) return;
    try {
      await device.invokeMethod<void>('syncWidgets', _desktopData());
    } on MissingPluginException {
      return;
    } on PlatformException {
      // A launcher is optional. Saving the ledger must never depend on it.
      return;
    }
  }

  Future<void> widgetPage() async {
    await preferenceScreen('桌面组件', (ctx, refresh) => [_DesktopGallery(this)]);
  }
}

class _DesktopGallery extends StatefulWidget {
  const _DesktopGallery(this.owner);
  final _OverviewState owner;

  @override
  State<_DesktopGallery> createState() => _DesktopGalleryState();
}

class _DesktopGalleryState extends State<_DesktopGallery>
    with WidgetsBindingObserver {
  _OverviewState get owner => widget.owner;
  static const manual = '长按桌面空白处，打开小组件，搜索 Ledger 后拖到桌面。';
  Map<String, dynamic>? host;
  String? message, pendingKind;
  int initialCount = 0;
  bool get installed {
    final count = host?[pendingKind];
    return pendingKind != null && count is int && count > initialCount;
  }

  int generation = 0;
  bool pinning = false;
  bool busy = true;
  late String raw;
  final images = <String, Uint8List>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) reload();
  }

  Future<void> reload() async {
    final id = ++generation;
    final next = owner._desktopData();
    if (images.isEmpty || raw != next) {
      images.clear();
      busy = true;
    }
    raw = next;
    if (mounted) setState(() {});
    await owner.syncWidgets();
    try {
      final state = await device.invokeMapMethod<String, dynamic>(
        'widgetState',
      );
      if (!mounted || id != generation) return;
      host = state;
      if (installed) {
        message = pendingKind = null;
      }
      for (final name in ['today', 'month']) {
        final bytes = await device.invokeMethod<Uint8List>('widgetPreview', {
          'kind': name,
          'snapshot': next,
        });
        if (!mounted || id != generation) return;
        if (bytes != null) setState(() => images[name] = bytes);
      }
    } catch (_) {
      if (!mounted || id != generation) return;
      host ??= {'supported': false};
    } finally {
      if (mounted && id == generation) setState(() => busy = false);
    }
  }

  Future<void> add(String kind) async {
    if (pinning) return;
    setState(() {
      pinning = true;
      pendingKind = kind;
      initialCount = host?[kind] as int? ?? 0;
      message = null;
    });
    bool sent = false;
    try {
      sent = await device.invokeMethod<bool>('pinWidget', kind) == true;
    } catch (_) {
      sent = false;
    }
    if (!mounted) return;
    setState(() {
      pinning = false;
      if (!sent) pendingKind = null;
      message = sent
          ? pendingKind == null || installed
                ? null
                : '请在桌面确认添加'
          : manual;
    });
  }

  void toggle() {
    final allowed = _showWidgetAmounts(owner.book, owner.prefs);
    owner.setPreference(_widgetVisibilityKey(owner.book), !allowed);
    message = null;
    reload();
  }

  Widget preview(String name, String title, bool canPin) {
    final bytes = images[name];
    final count = host?[name] ?? 0;
    final month = name == 'month';
    final ratio = month ? 316 / 158 : 260 / 126;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: fitText(
                  title,
                  type(17, weight: strong),
                  alignment: Alignment.centerLeft,
                ),
              ),
              if (count is int && count > 0)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Text(
                    '$count 个',
                    style: type(13, color: context.secondary),
                  ),
                ),
              if (canPin)
                _Button(
                  '添加',
                  pinning ? null : () => add(name),
                  key: Key('pin-$name'),
                  icon: Icons.add_rounded,
                  small: true,
                  primary: true,
                ),
            ],
          ),
          const SizedBox(height: 9),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(25),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: context.dark
                    ? const [
                        Color(0xff555057),
                        Color(0xff3a3a44),
                        Color(0xff31343a),
                      ]
                    : const [
                        Color(0xffe7ded1),
                        Color(0xffd1d6dc),
                        Color(0xffb6bfc9),
                      ],
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(17),
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: month ? 316 : 260),
                  child: AspectRatio(
                    aspectRatio: ratio,
                    child: bytes == null
                        ? Center(
                            child: busy
                                ? const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text('此设备暂不支持预览', style: type(13)),
                          )
                        : Image.memory(
                            bytes,
                            fit: BoxFit.contain,
                            semanticLabel: '$title 桌面预览',
                            gaplessPlayback: false,
                          ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 7),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              month ? '轻触查看月度报告' : '轻触回到今天，点加号记一笔',
              style: type(12.5, color: context.secondary),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final permitted = host?['supported'] == true;
    final allowed = _showWidgetAmounts(owner.book, owner.prefs);
    final status = message ?? (host != null && !permitted ? manual : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section(
          [
            _Option(
              '桌面显示金额',
              owner.hidden ? null : toggle,
              key: const Key('desktop-amounts'),
              icon: owner.hidden || !allowed
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              flag: !owner.hidden && allowed,
            ),
          ],
          note: owner.hidden
              ? '全局已隐藏金额'
              : owner.book.demo
              ? '当前为示例账本，个人账本单独设置。'
              : '仅显示收支汇总，商户和备注保留在账本里。',
        ),
        if (status != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 15),
            child: Text(
              status,
              style: type(14, color: context.secondary, height: 1.45),
            ),
          ),
        preview('today', '今日小票', permitted),
        preview('month', '本月收支', permitted),
      ],
    );
  }
}

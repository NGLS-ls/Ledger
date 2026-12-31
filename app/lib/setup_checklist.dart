part of 'main.dart';

// Only choices the ledger can't infer (e.g. explicitly keeping Monday) need
// a preference. Dismissing a suggestion never grants a service permission.
enum _Setup {
  budget('预算与周期', LucideIcons.target),
  week('每周起始日', LucideIcons.calendar_range),
  month('月报起始日', LucideIcons.calendar_days),
  plans('周期账单', LucideIcons.repeat),
  brands('品牌图标', LucideIcons.image),
  network('联网选项', LucideIcons.globe),
  rates('汇率', LucideIcons.arrow_right_left);

  const _Setup(this.label, this.icon);
  final String label;
  final IconData icon;
  String get confirmed => 'setup.confirmed.$name';
  String get skip => 'setup.skip.$name';
}

extension _SetupChecklist on _OverviewState {
  static const _until = 'setup.resume';

  bool _configured(_Setup task) =>
      prefs[task.confirmed] == true ||
      switch (task) {
        _Setup.budget => book.budget > 0 || book.weekBudget > 0,
        _Setup.week => book.weekStart != 1,
        _Setup.month => book.statementDay != 1,
        _Setup.plans => book.plans.isNotEmpty,
        _Setup.brands =>
          prefs['brandAsked'] == true ||
              prefs.containsKey('autoBrand') ||
              brandStore?.enabled == true,
        _Setup.network => prefs.containsKey(Online.updates.key),
        _Setup.rates =>
          book.base != 'CNY' ||
              book.rates.isNotEmpty ||
              prefs.containsKey(Online.fiat.key) ||
              prefs.containsKey(Online.coins.key),
      };

  Iterable<_Setup> get _available => _Setup.values.where(
    (s) =>
        (!book.demo ||
            s == _Setup.network ||
            s == _Setup.brands ||
            s == _Setup.rates) &&
        (s != _Setup.brands || brandStore != null),
  );
  Iterable<_Setup> get _pending =>
      _available.where((s) => prefs[s.skip] != true && !_configured(s));
  // Muting removes the reminder everywhere without hiding the actual choices
  // from a user who opens Setup directly via Search.
  Iterable<_Setup> get _setupReminders =>
      _pauseLabel == null ? _pending : const [];

  String _value(BuildContext ctx, _Setup s) => switch (s) {
    _Setup.budget =>
      book.budget > 0 && book.weekBudget > 0
          ? '周、月'
          : book.weekBudget > 0
          ? '每周'
          : book.budget > 0
          ? '每月'
          : '未设置',
    _Setup.week => ctx.shortWeekday(book.weekStart),
    _Setup.month => ctx.dayNumber(book.statementDay),
    _Setup.plans => ctx.itemCount(book.plans.length),
    _Setup.brands =>
      brandStore?.enabled != true
          ? '关闭'
          : brandStore!.wifiOnly
          ? '仅 Wi-Fi'
          : '已开启',
    _Setup.network =>
      Online.values.any(online.enabled) || brandStore?.enabled == true
          ? '已开启'
          : '关闭',
    _Setup.rates => book.base,
  };

  String? get _pauseLabel {
    final value = prefs[_until];
    if (value == -1) return '不再提醒';
    if (value is int && value > DateTime.now().millisecondsSinceEpoch) {
      return '已暂缓';
    }
    return null;
  }

  Future<void> _openSetup(_Setup task) async {
    switch (task) {
      case _Setup.budget:
        final week = await choice<bool>(context.uiLabel('预算周期'), [
          (true, context.uiLabel('每周')),
          (false, context.uiLabel('每月')),
        ], current: weeklyFocus);
        if (week != null && mounted) {
          await _classicBudget(weekly: week, focus: true);
        }
      case _Setup.week:
      case _Setup.month:
        await setStart(week: task == _Setup.week);
      case _Setup.plans:
        await plansPage();
      case _Setup.brands:
        if (brandStore?.enabled == true) {
          await manageBrands();
        } else {
          await offerBrands(startWifiOnly: true);
        }
      case _Setup.network:
        await networkSetup();
      case _Setup.rates:
        await ratesPage();
    }
  }

  void _pauseSetup(int days) {
    setPreference(
      _until,
      days <= 0
          ? days
          : DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch,
    );
  }

  Future<void> _setupOptions(_Setup first) async {
    final answer = await choice<int>(context.uiLabel('设置提醒'), [
      (
        1,
        context.english
            ? 'Skip ${context.uiLabel(first.label)}'
            : '跳过「${first.label}」',
      ),
      (7, context.uiLabel('7 天后提醒')),
      (-1, context.uiLabel('不再提醒')),
    ]);
    if (!mounted || answer == null) return;
    if (answer == 1) {
      setPreference(first.skip, true);
    } else {
      _pauseSetup(answer);
    }
  }

  Widget setupHint() {
    final tasks = _setupReminders.toList(growable: false);
    if (tasks.isEmpty) return const SizedBox.shrink();
    final first = tasks.first;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.link.withValues(alpha: context.dark ? .13 : .075),
          borderRadius: BorderRadius.circular(17),
        ),
        child: Row(
          children: [
            TextButton(
              key: const Key('setup-list'),
              onPressed: setupPage,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.only(left: 14, right: 8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.uiLabel('待设置项'),
                    style: type(15, color: context.text, weight: semibold),
                  ),
                  const SizedBox(width: 7),
                  _PendingCount(tasks.length),
                ],
              ),
            ),
            Expanded(
              child: TextButton(
                key: const Key('setup-next'),
                onPressed: () => _openSetup(first),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.centerRight,
                ),
                child: fitText(
                  context.uiLabel(
                    first == _Setup.brands ? '品牌图标未下载' : first.label,
                  ),
                  type(14, color: context.link, weight: semibold),
                  alignment: Alignment.centerRight,
                ),
              ),
            ),
            IconButton(
              tooltip: context.uiLabel('设置提醒'),
              key: const Key('setup-more'),
              onPressed: () => _setupOptions(first),
              icon: Icon(
                Icons.more_horiz_rounded,
                color: context.secondary,
                size: 20,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> setupPage() => preferenceScreen('待设置项', (ctx, refresh) {
    Widget item(_Setup task) {
      final done = _configured(task);
      final skipped = !done && prefs[task.skip] == true;
      return Row(
        children: [
          Expanded(
            child: _ServiceRow(
              task.label,
              () async {
                await _openSetup(task);
                if (mounted && ctx.mounted) refresh();
              },
              key: Key('setup-${task.name}'),
              icon: done ? LucideIcons.circle_check : task.icon,
              value: _value(ctx, task),
            ),
          ),
          if (!done)
            TextButton(
              key: Key('setup-skip-${task.name}'),
              onPressed: () {
                setPreference(task.skip, !skipped);
                refresh();
              },
              child: Text(
                ctx.uiLabel(skipped ? '恢复' : '跳过'),
                style: type(14, color: skipped ? ctx.link : ctx.secondary),
              ),
            ),
        ],
      );
    }

    void pause(int days) {
      _pauseSetup(days);
      refresh();
    }

    final paused = _pauseLabel;
    return [
      if (!book.demo)
        _Section.preferences([
          for (final s in [
            _Setup.budget,
            _Setup.week,
            _Setup.month,
            _Setup.plans,
          ])
            item(s),
        ], title: '记账'),
      _Section.preferences([
        item(_Setup.network),
        if (brandStore != null) item(_Setup.brands),
        item(_Setup.rates),
      ], title: '可选服务'),
      if (_pending.isNotEmpty)
        if (paused != null)
          _Section.preferences([
            _ServiceRow(
              '恢复提醒',
              () => pause(0),
              value: paused,
              icon: LucideIcons.bell,
            ),
          ])
        else
          Wrap(
            alignment: WrapAlignment.spaceEvenly,
            children: [
              TextButton(
                onPressed: () => pause(7),
                child: Text(
                  ctx.uiLabel('7 天后提醒'),
                  style: type(15, color: ctx.link),
                ),
              ),
              TextButton(
                onPressed: () => pause(-1),
                child: Text(
                  ctx.uiLabel('不再提醒'),
                  style: type(15, color: ctx.secondary),
                ),
              ),
            ],
          )
      else
        Center(
          child: Text(
            ctx.uiLabel('清单已完成'),
            style: type(15, color: ctx.secondary),
          ),
        ),
    ];
  });
}

class _PendingCount extends StatelessWidget {
  const _PendingCount(this.count) : assert(count > 0);
  final int count;

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.english ? '$count remaining' : '剩余 $count 项',
    excludeSemantics: true,
    child: Container(
      key: const Key('setup-count'),
      constraints: BoxConstraints(
        minWidth: math.max(
          20,
          MediaQuery.textScalerOf(context).scale(12.5) * 1.18 + 4,
        ),
        minHeight: 20,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: const ShapeDecoration(
        color: Color(0xffd32d40),
        shape: StadiumBorder(),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          '$count',
          style: type(12.5, color: Colors.white, weight: strong),
        ),
      ),
    ),
  );
}

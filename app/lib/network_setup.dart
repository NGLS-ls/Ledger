part of 'main.dart';

/// Keep the switches local until the user confirms. In particular, moving a
/// switch must not start a download or revoke an existing manual permission.
class _NetworkDraft {
  _NetworkDraft(_OverviewState host)
    : permissions = {
        for (final id in Online.values) id: host.online.enabled(id),
      },
      download = host.brandStore?.enabled ?? false,
      wifiOnly = host.brandStore?.wifiOnly ?? true,
      refreshRates =
          host.online.enabled(Online.fiat) || host.online.enabled(Online.coins)
          ? host.prefs['ratesAuto'] == true
          : host.prefs['network.autoRates'] != false,
      checkUpdates =
          host.online.enabled(Online.updates) &&
          host.prefs['updatesAuto'] == true;
  final Map<Online, bool> permissions;
  bool download, wifiOnly, refreshRates, checkUpdates;
  bool get prices => permissions[Online.fiat]! || permissions[Online.coins]!;
  bool get offline =>
      !download &&
      !checkUpdates &&
      !permissions.entries.any((e) => e.key != Online.updates && e.value);

  void recommend() {
    download = wifiOnly = refreshRates = checkUpdates = true;
    permissions[Online.fiat] = permissions[Online.icons] = true;
  }

  void apply(_OverviewState host) {
    final prefs = host.prefs;
    final cache = host.brandStore;
    if (cache != null) {
      prefs['brandAsked'] = true;
      if (download != cache.enabled ||
          (download && wifiOnly != cache.wifiOnly)) {
        cache.setEnabled(download, wifiOnly: wifiOnly);
      }
    }
    for (final item in permissions.entries) {
      if (item.key != Online.updates &&
          item.value != host.online.enabled(item.key)) {
        host.online.setAllowed(item.key, item.value);
      }
    }
    prefs['network.autoRates'] = refreshRates;
    prefs['ratesAuto'] = prices && refreshRates;
    final wasAuto =
        host.online.enabled(Online.updates) && prefs['updatesAuto'] == true;
    if (checkUpdates != wasAuto) {
      if (checkUpdates && !repositoryName(prefs['releaseRepo'] ?? '')) {
        prefs['releaseRepo'] = projectRepo;
      }
      host.online.setAllowed(Online.updates, checkUpdates);
      prefs['updatesAuto'] = checkUpdates;
    }
    prefs[_Setup.network.confirmed] = true;
    prefs[_Setup.rates.confirmed] = true;
  }
}

extension _NetworkSetup on _OverviewState {
  List<Widget> networkGroups(
    BuildContext ctx,
    _NetworkDraft draft,
    VoidCallback changed,
    VoidCallback recommended, {
    VoidCallback? settings,
  }) {
    Widget option(
      String id,
      String title,
      IconData icon,
      bool value,
      ValueChanged<bool> update, {
      bool active = true,
      String detail = '',
      bool child = false,
    }) {
      final row = _ServiceRow(
        title,
        active
            ? () {
                tick();
                update(!value);
                changed();
              }
            : null,
        icon: child ? null : icon,
        on: active && value,
        key: Key('net-$id'),
        detail: ctx.uiLabel(detail),
      );
      if (!child) return row;
      return Padding(
        padding: const EdgeInsets.only(left: 36),
        child: AnimatedOpacity(
          opacity: active ? 1 : .94,
          duration: reduce ? Duration.zero : const Duration(milliseconds: 150),
          child: row,
        ),
      );
    }

    Widget service(Online id, IconData icon, {String detail = ''}) => option(
      id.name,
      id.label,
      icon,
      draft.permissions[id]!,
      (value) => draft.permissions[id] = value,
      detail: detail,
    );
    final repo = prefs['releaseRepo'];
    return [
      Padding(
        padding: const EdgeInsets.only(left: 8),
        child: OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 8,
          children: [
            Text(
              ctx.uiLabel('推荐'),
              style: type(13, weight: semibold, color: ctx.secondary),
            ),
            TextButton(
              key: const Key('net-recommend'),
              onPressed: recommended,
              child: Text(
                ctx.uiLabel('使用推荐设置'),
                style: type(14, color: ctx.link, weight: semibold),
              ),
            ),
          ],
        ),
      ),
      _Section.preferences([
        if (brandStore != null) ...[
          option(
            'brands',
            '品牌图标',
            LucideIcons.image,
            draft.download,
            (value) => draft.download = value,
            detail: '关闭时显示首字或简图',
          ),
          option(
            'wifi',
            '仅用 Wi-Fi 下载',
            LucideIcons.wifi,
            draft.wifiOnly,
            (value) => draft.wifiOnly = value,
            active: draft.download,
            child: true,
          ),
        ],
        service(Online.icons, LucideIcons.search, detail: '搜索时发送关键词或域名'),
        option(
          'updates',
          '自动检查更新',
          LucideIcons.download,
          draft.checkUpdates,
          (value) => draft.checkUpdates = value,
          detail: repo is String && repositoryName(repo) && repo != projectRepo
              ? repo
              : '',
        ),
        service(Online.fiat, LucideIcons.arrow_right_left),
        option(
          'refresh',
          '自动更新报价',
          LucideIcons.refresh_cw,
          draft.refreshRates,
          (value) => draft.refreshRates = value,
          active: draft.prices,
          child: true,
        ),
      ], space: 9),
      _Section.preferences(
        [
          service(Online.coins, LucideIcons.coins),
          service(Online.chat, LucideIcons.sparkles, detail: '先发问题，账本数据另行确认'),
        ],
        title: '可选服务',
        space: 8,
      ),
      if (settings != null && brandStore != null)
        _Section.preferences([
          _ServiceRow(
            '图标缓存',
            () async {
              await manageBrands();
              settings();
            },
            icon: LucideIcons.hard_drive,
            value: ctx.itemCount(brandStore!.count),
          ),
        ], space: 6),
    ];
  }

  Future<void> saveNetwork(_NetworkDraft choices) async {
    change(() => choices.apply(this));
    await persist(settingsOnly: true);
    if (mounted) unawaited(refreshOnline());
  }

  Future<void> networkSetup({bool firstLaunch = false}) async {
    var choices = _NetworkDraft(this);
    final accepted = await receiptPanel<bool>(
      (ctx) => StatefulBuilder(
        builder: (ctx, redraw) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _ReceiptGrip(dismissible: true),
              serviceTitle(ctx.uiLabel('联网选项')),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    children: networkGroups(
                      ctx,
                      choices,
                      () => redraw(() {}),
                      () {
                        choices = _NetworkDraft(this)..recommend();
                        Navigator.pop(ctx, true);
                      },
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: _Button(
                        firstLaunch ? '稍后' : '取消',
                        () => Navigator.pop(ctx, false),
                        fill: true,
                        key: const Key('net-later'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: _Button(
                        firstLaunch && choices.offline ? '离线使用' : '保存',
                        () => Navigator.pop(ctx, true),
                        fill: true,
                        primary: true,
                        key: const Key('net-save'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted) return;
    if (accepted != true) {
      if (firstLaunch) setPreference('setup.network.seen', true);
      return;
    }
    await saveNetwork(choices);
  }
}

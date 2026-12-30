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
      refreshRates = host.prefs['ratesAuto'] == true,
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
  Future<void> networkSetup({bool firstLaunch = false}) async {
    final choices = _NetworkDraft(this);
    final repo = prefs['releaseRepo'] as String? ?? '';
    final accepted = await receiptPanel<bool>(
      (ctx) => StatefulBuilder(
        builder: (ctx, redraw) {
          Widget option(
            String id,
            String title,
            IconData icon,
            bool on,
            ValueChanged<bool> set, {
            String detail = '',
          }) => _ServiceRow(
            title,
            () {
              tick();
              redraw(() => set(!on));
            },
            icon: icon,
            on: on,
            key: Key('net-$id'),
            detail: ctx.uiLabel(detail),
          );
          Widget permission(Online service, IconData icon, String detail) =>
              option(
                service.name,
                service.label,
                icon,
                choices.permissions[service]!,
                (enabled) => choices.permissions[service] = enabled,
                detail: detail,
              );
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _ReceiptGrip(dismissible: true),
              serviceTitle(ctx.uiLabel('联网选项')),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Column(
                    children: [
                      if (brandStore != null) ...[
                        option(
                          'brands',
                          '品牌图标',
                          LucideIcons.image,
                          choices.download,
                          (v) => choices.download = v,
                          detail: choices.download ? '' : '关闭时显示首字或简图',
                        ),
                        if (choices.download)
                          option(
                            'wifi',
                            '仅用 Wi-Fi 下载',
                            LucideIcons.wifi,
                            choices.wifiOnly,
                            (v) => choices.wifiOnly = v,
                            detail: choices.wifiOnly ? '' : '会使用移动数据',
                          ),
                      ],
                      option(
                        'updates',
                        '自动检查更新',
                        LucideIcons.download,
                        choices.checkUpdates,
                        (v) => choices.checkUpdates = v,
                        detail:
                            'GitHub · ${repositoryName(repo) ? repo : projectRepo}',
                      ),
                      Divider(
                        height: 16,
                        indent: 16,
                        endIndent: 16,
                        color: ctx.text.withValues(alpha: .09),
                      ),
                      permission(
                        Online.fiat,
                        LucideIcons.arrow_right_left,
                        Online.fiat.origin,
                      ),
                      permission(
                        Online.coins,
                        LucideIcons.coins,
                        Online.coins.origin,
                      ),
                      if (choices.prices)
                        option(
                          'refresh',
                          '自动更新报价',
                          LucideIcons.refresh_cw,
                          choices.refreshRates,
                          (v) => choices.refreshRates = v,
                        ),
                      Divider(
                        height: 16,
                        indent: 16,
                        endIndent: 16,
                        color: ctx.text.withValues(alpha: .09),
                      ),
                      permission(
                        Online.icons,
                        LucideIcons.search,
                        '搜索时发送关键词或域名',
                      ),
                      permission(Online.chat, LucideIcons.sparkles, '发送前先确认内容'),
                    ],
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
    change(() => choices.apply(this));
    await persist(settingsOnly: true);
    if (mounted) unawaited(refreshOnline());
  }
}

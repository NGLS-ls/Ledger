part of 'main.dart';

extension _AssistantSetup on _OverviewState {
  Future<void> assistantSettings({bool inside = false}) async {
    if (classic) return classicAssistantSettings();
    bool busy = false;
    String status = '';
    Future<bool> hasKey() async {
      if (online.root.isEmpty) return false;
      try {
        return await accessKey<bool>(online.scope, 'exists') == true;
      } catch (_) {
        return false;
      }
    }

    bool stored = await hasKey();
    if (!mounted) return;
    final go = await panel<bool>(
      '助手设置',
      (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          void update([String? info]) {
            if (ctx.mounted) {
              refresh(() {
                if (info != null) status = info;
              });
            }
          }

          final configured = online.root.isNotEmpty;
          final use =
              online.enabled(Online.chat) && prefs['respondOnline'] == true;
          final custom = online.providerId == 'custom';
          Future<void> test() async {
            if (busy || !stored || !await allow(Online.chat) || !ctx.mounted) {
              return;
            }
            final before = online.scope;
            busy = true;
            update('');
            try {
              final models = await online.models();
              if (!ctx.mounted || online.scope != before) return;
              final selected = await choice<String>(
                '选择模型',
                models.take(300).map((v) => (v, v)),
                current: online.model,
              );
              if (selected != null && mounted) {
                setPreference('model.${online.providerId}', selected);
              }
              update('连接成功，返回 ${models.length} 个模型');
            } catch (e) {
              update(e is ServiceFailure ? e.message : '连接失败，请核对地址和密钥');
            } finally {
              busy = false;
              update();
            }
          }

          return Column(
            children: [
              _Section(
                [
                  _Option(
                    '服务商',
                    () async {
                      final id = await choice(
                        '选择服务商',
                        providers.entries.map((e) => (e.key, e.value.label)),
                        current: online.providerId,
                      );
                      if (id != null &&
                          id != online.providerId &&
                          ctx.mounted) {
                        prefs['respondOnline'] = false;
                        setPreference('provider', id);
                        stored = await hasKey();
                        update('');
                      }
                    },
                    value: online.title,
                    icon: Icons.hub_outlined,
                  ),
                  if (custom) ...[
                    _Option('服务名称', () async {
                      final name = await input(
                        '服务名称',
                        initial: online.title,
                        max: 35,
                      );
                      if (name != null && name.isNotEmpty) {
                        setPreference('customName', name);
                        update();
                      }
                    }, value: online.title),
                    _Option('接口地址', () async {
                      final value = await input(
                        '接口地址',
                        initial: online.root,
                        hint: 'https://example.com/v1',
                        max: 350,
                        note: '密钥只用于对应的接口。变更地址会关闭在线回答。',
                        check: (s) {
                          try {
                            fixedRoot(s);
                            return null;
                          } on ServiceFailure catch (e) {
                            return e.message;
                          }
                        },
                      );
                      if (value != null &&
                          ctx.mounted &&
                          fixedRoot(value) != online.root) {
                        prefs['respondOnline'] = false;
                        prefs.remove('model.custom');
                        setPreference('customRoot', fixedRoot(value));
                        stored = await hasKey();
                        update('');
                      }
                    }, value: configured ? Uri.parse(online.root).host : '填写'),
                  ],
                  if (configured) ...[
                    _Option(
                      'API 密钥',
                      () async {
                        await configureToken(online.scope, online.title);
                        stored = await hasKey();
                        update('');
                      },
                      value: stored ? '已保存' : '去填写',
                      icon: Icons.key_outlined,
                    ),
                    _Option(
                      '模型 ID',
                      () async {
                        final name = await input(
                          '模型 ID',
                          initial: online.model,
                          max: 140,
                          note: '可以手动填写，或从服务商返回的模型列表中选择。',
                          check: (v) => v.isEmpty ? '请输入模型 ID' : null,
                        );
                        if (name != null && ctx.mounted) {
                          setPreference('model.${online.providerId}', name);
                          update();
                        }
                      },
                      value: online.model.isEmpty ? '未选择' : online.model,
                      icon: Icons.layers_outlined,
                    ),
                    if (online.providerId == 'deepseek')
                      _Option(
                        '深度思考',
                        () {
                          setPreference('thinking', prefs['thinking'] != true);
                          update();
                        },
                        flag: prefs['thinking'] == true,
                        icon: Icons.lightbulb_outline,
                      ),
                    if (stored)
                      _Option(
                        '测试连接并选择模型',
                        busy ? null : test,
                        value: busy ? '连接中' : '',
                        icon: Icons.network_check_rounded,
                      ),
                    _Option(
                      '在线回答',
                      () async {
                        if (use) {
                          setPreference('respondOnline', false);
                          update();
                          return;
                        }
                        if (!stored || online.model.isEmpty) {
                          update('请先保存密钥并选择模型');
                          return;
                        }
                        if (!await allow(Online.chat) || !ctx.mounted) return;
                        setPreference('respondOnline', true);
                        update('');
                      },
                      flag: use,
                      icon: Icons.language_rounded,
                    ),
                  ],
                ],
                note: status.isNotEmpty
                    ? status
                    : configured
                    ? '${Uri.parse(online.root).host} · 测试只请求模型列表。在线问答前可核对发送内容。'
                    : '请填写提供商的 HTTPS 地址。',
              ),
              _Section([
                _Option(
                  '保留本机对话',
                  () async {
                    final keep = prefs['rememberChat'] != false;
                    if (keep &&
                        !await confirmAction(
                          '关闭并清空当前账本的对话？',
                          '新对话会在离开助手时消失。账本不受影响。',
                          action: '清空',
                          danger: true,
                        )) {
                      return;
                    }
                    if (!ctx.mounted) return;
                    if (keep) book.options.remove('questions');
                    setPreference('rememberChat', !keep);
                    unawaited(persist());
                    update();
                  },
                  flag: prefs['rememberChat'] != false,
                  icon: Icons.forum_outlined,
                ),
                if (!inside)
                  _Option(
                    '打开助手',
                    () => Navigator.pop(ctx, true),
                    icon: Icons.smart_toy_outlined,
                  ),
              ], note: '只在本机留存最近 200 条消息，不随手动备份导出。'),
            ],
          );
        },
      ),
    );
    if (go == true && mounted) await assistantPage();
  }

  Future<Json?> previewMessage(
    String text, {
    List<String> turns = const [],
  }) async {
    if (classic) return classicPreview(text, turns: turns);
    final epoch = privacyEpoch.value;
    final origin = book;
    bool summary = true, categories = false, finances = false;
    return panel<Json>(
      '发送给 ${online.title}',
      (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          if (hidden ||
              epoch != privacyEpoch.value ||
              !identical(origin, book)) {
            return emptyMessage('本次预览已取消，请重新提问');
          }
          final payload = promptPreview(
            book,
            text,
            summary: summary,
            categories: categories,
            finances: finances,
            cached: stats,
          );
          return Column(
            children: [
              _Section([
                _Option(
                  '期间收支',
                  () => refresh(() => summary = !summary),
                  flag: summary,
                ),
                _Option(
                  '分类名称与支出',
                  () => refresh(() => categories = !categories),
                  flag: categories,
                ),
                _Option(
                  '资产与负债合计',
                  () => refresh(() => finances = !finances),
                  flag: finances,
                ),
              ], note: '${Uri.parse(online.root).host} · ${online.model}'),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: ctx.surface,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(
                  const JsonEncoder.withIndent('  ').convert(payload),
                  style: type(14, height: 1.45),
                ),
              ),
              const SizedBox(height: 15),
              _Button(
                '确认发送',
                () => Navigator.pop(ctx, payload),
                fill: true,
                primary: true,
              ),
              const SizedBox(height: 7),
              _Button(
                '仅在本机回答',
                () => Navigator.pop(ctx, <String, dynamic>{}),
                fill: true,
              ),
            ],
          );
        },
      ),
    );
  }
}

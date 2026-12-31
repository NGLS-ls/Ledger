part of 'main.dart';

// Every successful transition starts a fresh conversation, even if the
// switch changes twice before the settings route closes. Listeners never
// observe a tentative deletion or promote a temporary chat to saved history.
class _ChatRetention extends ChangeNotifier {
  bool saving = false;

  Future<void> toggle(_OverviewState owner, BuildContext ctx) async {
    if (saving) return;
    final ledger = owner.book;
    final prefs = owner.prefs;
    final prior = prefs['rememberChat'];
    final keep = prior != false;
    if (keep &&
        !await owner.confirmAction(
          '关闭并清空当前账本的对话？',
          '清空后无法恢复。账本流水会保留。',
          action: '清空',
          danger: true,
        )) {
      return;
    }
    if (!owner.mounted ||
        !ctx.mounted ||
        saving ||
        !identical(ledger, owner.book) ||
        prefs['rememberChat'] != prior) {
      return;
    }
    saving = true;
    try {
      final removed = keep ? ledger.options.remove('questions') : null;
      prefs['rememberChat'] = !keep;
      final saved = await owner.persist();
      if (!owner.mounted || !identical(ledger, owner.book)) return;
      if (!saved && owner.widget.library?.failedStage != WriteStage.backup) {
        if (removed != null) ledger.options['questions'] = removed;
        if (prior == null) {
          prefs.remove('rememberChat');
        } else {
          prefs['rememberChat'] = prior;
        }
        owner.notice('保存失败，请重试');
        return;
      }
      notifyListeners();
    } finally {
      saving = false;
    }
  }
}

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
                    if (online.effort != null)
                      _Option(
                        '思考强度',
                        () async {
                          await pickEffort();
                          if (ctx.mounted) update();
                        },
                        value: effortNames[online.effort]!,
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
                    ? '${Uri.parse(online.root).host} · 测试只请求模型列表。问题直接发送，账本按次授权。'
                    : '请填写提供商的 HTTPS 地址。',
              ),
              _Section([
                _Option(
                  '保留对话',
                  () async {
                    await _chatRetention.toggle(this, ctx);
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
}

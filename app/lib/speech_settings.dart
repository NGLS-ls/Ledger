part of 'main.dart';

// Both tools use the same on-device model, but opt in independently.
enum _CleanupTool {
  speech('speechCleanup', ''),
  receipt('receiptCleanup', 'basic');

  const _CleanupTool(this.key, this.basic);
  final String key, basic;
  bool usesModel(Json prefs) => prefs[key] == 'local-v1';
}

extension _SpeechOptions on _OverviewState {
  bool get localSemantics => _CleanupTool.speech.usesModel(prefs);
  String get speechModeLabel => online.canCleanSpeech
      ? '在线'
      : localSemantics
      ? '端侧模型'
      : '快速整理';

  Future<void> openSpeechSettings() async {
    await speechSettings(returnToDraft: false);
  }

  // Reuse endpoint presets and stored keys. An independent profile never
  // changes which provider receives questions or turns on online replies.
  AiDestination _voicePreset(String id) {
    final saved = online.voiceProfile(id);
    final preset = _modes(_vendorType(id)).firstOrNull;
    return (
      providerId: id,
      title: saved.title,
      root: saved.root,
      model: saved.model.isNotEmpty
          ? saved.model
          : preset?.id ?? _modelNetworks[id] ?? '',
    );
  }

  void _setVoiceProfile(AiDestination? target) {
    online.selectVoice(target);
    setPreference('speechProvider', target?.providerId ?? '');
  }

  Future<void> _voiceCredentials(bool stored) => serviceSheet<void>(
    (ctx) => _CredentialSheet(this, stored, voice: true),
    bottom: 16,
  );

  Future<bool> speechSettings({bool returnToDraft = true}) =>
      cleanupSettings(_CleanupTool.speech, fromDraft: returnToDraft);

  List<Widget> _voiceChoices(
    BuildContext ctx,
    VoidCallback refresh,
    _CleanupSession state,
    VoidCallback selected,
  ) {
    final target = online.speechDestination;
    final follow = online.speechFollowsAssistant;
    final ready = state.stored && validModelId(target.model);
    final host = Uri.tryParse(target.root)?.host ?? '';
    final active = ready && online.canCleanSpeech;
    bool current() =>
        mounted && ctx.mounted && ModalRoute.isCurrentOf(ctx) == true;

    Future<void> configure(String action) async {
      if (!current() || state.busy || target != online.speechDestination) {
        return;
      }
      state.busy = true;
      try {
        if (action == 'basic' || action == 'local' || action == 'remove') {
          final ok = await _localCleanup(
            _CleanupTool.speech,
            action,
            state.installed,
          );
          if (!ok || !current()) return;
          if (action == 'local') state.installed = true;
          if (action == 'remove') {
            state.installed = false;
          } else {
            selected();
          }
        } else if (action == 'follow') {
          final last = prefs['speechLastProvider'];
          _setVoiceProfile(
            follow
                ? _voicePreset(
                    last is String && providers.containsKey(last)
                        ? last
                        : target.providerId,
                  )
                : null,
          );
        } else if (action == 'provider' ||
            action == 'online' && !ready && follow) {
          final picked = await _providerOptions(
            follow ? '' : _vendorType(target.providerId),
          );
          if (!current() || picked == null) return;
          final preset = !follow && picked == _vendorType(target.providerId)
              ? target
              : _voicePreset(picked);
          _setVoiceProfile(preset);
          final found = await savedKey(preset.root);
          if (!current()) return;
          if (!found || picked == 'custom') await _voiceCredentials(found);
        } else if (action == 'key' || action == 'online' && !state.stored) {
          await _voiceCredentials(state.stored);
        } else if (action == 'model' || action == 'online' && !ready) {
          await _pickModel(state.stored, voice: true);
          if (current() &&
              active &&
              online.canCleanSpeech &&
              online.speechDestination != target) {
            selected();
          }
        } else if (action == 'online') {
          if (!await allow(Online.chat) || !current()) return;
          if (!await savedKey(target.root) ||
              !current() ||
              target != online.speechDestination ||
              !online.enabled(Online.chat)) {
            return;
          }
          // Explicit consent belongs only to the disclosed host and model.
          online.selectVoice(follow ? null : target);
          setPreference('speechCleanup', target.consent);
          selected();
        }
      } finally {
        if (current()) {
          state.stored = await savedKey(online.speechDestination.root);
          if (current()) refresh();
        }
        state.busy = false;
      }
    }

    return [
      _Section.preferences([_SpeechPackRow(this)]),
      _Section.preferences([
        _PreferenceChoice(
          '快速整理',
          () => configure('basic'),
          !localSemantics && !active,
          detail: ctx.uiLabel('完全离线'),
          icon: Icons.bolt_rounded,
          key: const Key('speech-basic'),
        ),
        _PreferenceChoice(
          '端侧模型',
          () => configure('local'),
          localSemantics,
          detail: ctx.uiLabel(
            state.installed
                ? 'Qwen3 · 本机提取商家和用途'
                : '下载 Qwen3 · 347 MB · 仅在本机运行',
          ),
          icon: LucideIcons.sparkles,
          key: const Key('speech-local'),
        ),
        _PreferenceChoice(
          '在线整理',
          () => configure('online'),
          active,
          detail: ready
              ? ctx.english
                    ? 'Transcript only · $host · ${target.model}'
                    : '仅发转写文字 · $host · ${target.model}'
              : ctx.english
              ? 'Set up a service'
              : '选择服务商和模型',
          icon: LucideIcons.globe,
          key: const Key('speech-online'),
        ),
      ], title: ctx.english ? 'After transcription' : '转写后整理'),
      _Section.preferences([
        _ServiceRow(
          ctx.english ? 'Use assistant settings' : '跟随助手配置',
          () => configure('follow'),
          key: const Key('speech-follow'),
          on: follow,
          icon: Icons.link_rounded,
        ),
        if (!follow) ...[
          _ServiceRow(
            'AI 服务商',
            () => configure('provider'),
            key: const Key('speech-provider'),
            value: target.title,
            icon: Icons.dns_outlined,
          ),
          _ServiceRow(
            'API 密钥',
            () => configure('key'),
            key: const Key('speech-key'),
            value: ctx.uiLabel(state.stored ? '已保存' : '未设置'),
            icon: Icons.key_rounded,
          ),
        ],
        if (active || !follow)
          _ServiceRow(
            '整理模型',
            () => configure('model'),
            key: const Key('speech-model'),
            value: target.model.isEmpty ? ctx.uiLabel('选择') : target.model,
            icon: Icons.auto_awesome_outlined,
          ),
      ], title: ctx.english ? 'Online service' : '在线服务'),
      if (state.installed)
        _Section([
          _ServiceRow(
            '移除端侧模型',
            () => configure('remove'),
            key: const Key('speech-remove'),
            value: '347 MB',
            icon: Icons.delete_outline_rounded,
          ),
        ]),
    ];
  }
}

// One route and one local installation, with independent destinations and
// grants. Returning to a draft must never change the other input method.
class _CleanupSession {
  bool installed = false, stored = false, busy = false;
}

extension _CleanupPreferences on _OverviewState {
  Future<bool> cleanupSettings(
    _CleanupTool initial, {
    bool fromDraft = false,
  }) async {
    var current = initial;
    final state = _CleanupSession();
    var applied = false;
    final viewed = <_CleanupTool>{initial};
    final ledger = book;
    Future<void> load(_CleanupTool tab) async {
      state.installed = await _semanticReady();
      if (!mounted) return;
      state.stored = await savedKey(
        tab == _CleanupTool.speech
            ? online.speechDestination.root
            : online.receiptDestination.root,
      );
    }

    await load(current);
    if (!mounted || !identical(ledger, book)) return false;
    final title = !fromDraft
        ? SettingPage.speech.title
        : initial == _CleanupTool.speech
        ? '语音整理'
        : '图片整理';
    await preferenceScreen(title, (ctx, refresh) {
      bool visible() =>
          mounted && ctx.mounted && ModalRoute.isCurrentOf(ctx) == true;
      Future<void> select(int index) async {
        final tab = _CleanupTool.values[index];
        if (tab == current || state.busy || !visible()) return;
        tick();
        state.busy = true;
        try {
          await load(tab);
          if (!visible()) return;
          current = tab;
          viewed.add(tab);
          refresh();
        } finally {
          state.busy = false;
        }
      }

      void selected() {
        applied = true;
        if (fromDraft && visible()) Navigator.pop(ctx);
      }

      return [
        if (!fromDraft)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _Segments(
              const ['语音', '图片'],
              current.index,
              select,
              key: const Key('cleanup-tabs'),
              height: 39,
              touchHeight: 48,
              reduce: reduce,
              itemKey: (i) =>
                  Key(i == 0 ? 'cleanup-voice' : 'receipt-settings'),
            ),
          ),
        if (current == _CleanupTool.speech)
          ..._voiceChoices(ctx, refresh, state, selected)
        else
          ..._pictureChoices(ctx, refresh, state),
      ];
    });
    if (!fromDraft && mounted && identical(ledger, book) && !ledger.demo) {
      _setSetupSkipped(
        [
          for (final tab in viewed)
            tab == _CleanupTool.speech ? _Setup.voice : _Setup.receipt,
        ].where((s) => !_configured(s)),
        true,
      );
    }
    return applied;
  }
}

extension _SharedCleanup on _OverviewState {
  Future<bool> _semanticReady() async {
    try {
      return await device.invokeMethod<bool>('semanticReady') == true;
    } on Exception {
      return false;
    }
  }

  Future<bool> _localCleanup(
    _CleanupTool tool,
    String mode,
    bool installed,
  ) async {
    if (mode == 'remove') {
      final en = context.english;
      final effects = [
        if (localSemantics) en ? 'Voice will use quick cleanup.' : '语音将恢复快速整理。',
        if (localReceiptSemantics)
          en ? 'Receipts will use quick cleanup.' : '图片将恢复快速整理。',
      ];
      if (!await confirmAction(
        en ? 'Remove the shared model?' : '移除端侧模型？',
        effects.isEmpty
            ? (en ? 'Free up 347 MB.' : '释放约 347 MB 空间。')
            : effects.join(en ? ' ' : ''),
        action: en ? 'Remove' : '移除',
        danger: true,
      )) {
        return false;
      }
      if (!mounted) return false;
      try {
        if (await device.invokeMethod<bool>('semanticRemove') != true) {
          throw const FormatException();
        }
        if (!mounted) return false;
        if (_CleanupTool.values.any((item) => item.usesModel(prefs))) {
          change(() {
            for (final item in _CleanupTool.values) {
              if (item.usesModel(prefs)) prefs[item.key] = item.basic;
            }
          });
          unawaited(persist(settingsOnly: true));
        }
        return true;
      } on Exception {
        if (mounted) notice(en ? 'Could not remove model' : '移除失败');
      }
      return false;
    }
    if (mode == 'local' && !installed) {
      final source = await serviceSheet<String>(
        (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            serviceTitle('Qwen3 · 347 MB'),
            _ServiceRow(
              '下载模型',
              () => Navigator.pop(ctx, 'download'),
              key: const Key('semantic-download'),
              icon: Icons.download_rounded,
              detail: ctx.uiLabel('Hugging Face · 建议使用 Wi-Fi'),
            ),
            _ServiceRow(
              '从文件导入',
              () => Navigator.pop(ctx, 'file'),
              icon: Icons.folder_open_rounded,
              key: const Key('semantic-file'),
            ),
            _ServiceRow(
              '复制下载链接',
              () => Navigator.pop(ctx, 'url'),
              icon: Icons.link_rounded,
              key: const Key('semantic-url'),
            ),
          ],
        ),
      );
      if (!mounted || source == null) return false;
      if (source == 'url') {
        try {
          final url = await device.invokeMethod<String>('semanticUrl');
          if (url != null) {
            await Clipboard.setData(ClipboardData(text: url));
            if (mounted) notice(context.uiLabel('已复制模型下载链接'));
          }
        } on Exception {
          if (mounted) notice(context.uiLabel('无法复制链接'));
        }
        return false;
      }
      final ok = await serviceSheet<bool>(
        (ctx) => _SemanticDownload(file: source == 'file'),
      );
      if (!mounted || ok != true) {
        if (mounted && ok == false) {
          notice(
            context.uiLabel(source == 'file' ? '文件不匹配，请使用指定模型' : '下载失败，可从文件导入'),
          );
        }
        return false;
      }
    }
    if (!mounted) return false;
    setPreference(tool.key, mode == 'local' ? 'local-v1' : tool.basic);
    return true;
  }
}

class _SemanticDownload extends StatefulWidget {
  const _SemanticDownload({required this.file});
  final bool file;
  @override
  State<_SemanticDownload> createState() => _SemanticDownloadState();
}

class _SemanticDownloadState extends State<_SemanticDownload> {
  Timer? poll;
  bool finished = false, checking = false;
  int progress = 0;
  @override
  void initState() {
    super.initState();
    poll = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      if (checking || finished) return;
      checking = true;
      try {
        final n = await device.invokeMethod<int>('semanticProgress');
        if (mounted && n != null && n >= 0) setState(() => progress = n);
      } on Exception {
        /* Install reports its own result. */
      } finally {
        checking = false;
      }
    });
    start();
  }

  Future<void> start() async {
    bool? ok;
    try {
      ok = await device.invokeMethod<bool>(
        widget.file ? 'pickSemantic' : 'semanticInstall',
      );
    } on Exception {
      ok = false;
    }
    finished = true;
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, ok);
    }
  }

  @override
  void dispose() {
    poll?.cancel();
    if (!finished) {
      unawaited(device.invokeMethod<void>('semanticCancel').catchError((_) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Qwen3 · $progress%',
                style: type(17, weight: semibold),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.uiLabel('取消')),
            ),
          ],
        ),
        LinearProgressIndicator(value: progress / 100),
      ],
    ),
  );
}

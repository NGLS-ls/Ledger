part of 'main.dart';

extension _SpeechOptions on _OverviewState {
  bool get localSemantics => prefs['speechCleanup'] == 'local-v1';
  String get speechModeLabel => online.canCleanSpeech
      ? '在线'
      : localSemantics
      ? '端侧模型'
      : '基础识别';

  Future<void> openSpeechSettings() async {
    await speechSettings();
  }

  // Reuse endpoint presets and stored keys. An independent profile never
  // changes which provider receives questions or turns on online replies.
  AiDestination _voicePreset(String id) {
    final saved = online.voiceProfile(id);
    final preset = _modes(_vendorType(id)).firstOrNull;
    return (
      providerId: id,
      title: saved.title,
      root: saved.root.isEmpty ? providers['openai']!.root : saved.root,
      model: saved.model.isNotEmpty
          ? saved.model
          : preset?.id ?? _modelNetworks[id] ?? _modelNetworks['openai']!,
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

  Future<bool> speechSettings() async {
    bool installed = false;
    try {
      installed = await device.invokeMethod<bool>('semanticReady') == true;
    } on Exception {
      /* No additional runtime on this platform. */
    }
    if (!mounted) return false;
    var stored = await savedKey(online.speechDestination.root);
    var busy = false;
    if (!mounted) return false;
    final mode = await serviceSheet<String>(
      (ctx) => StatefulBuilder(
        builder: (ctx, refresh) {
          final target = online.speechDestination;
          final follow = online.speechFollowsAssistant;
          final ready = stored && validModelId(target.model);
          final host = Uri.tryParse(target.root)?.host ?? '';
          final active = ready && online.canCleanSpeech;
          bool current() =>
              mounted && ctx.mounted && ModalRoute.isCurrentOf(ctx) == true;
          Future<void> configure(String action) async {
            if (!current() || busy || target != online.speechDestination) {
              return;
            }
            busy = true;
            try {
              if (action == 'follow') {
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
                final preset = _voicePreset(picked);
                _setVoiceProfile(preset);
                final found = await savedKey(preset.root);
                if (!current()) return;
                if (!found || picked == 'custom') {
                  await _voiceCredentials(found);
                }
              } else if (action == 'key' || action == 'online' && !stored) {
                await _voiceCredentials(stored);
              } else if (action == 'model' || action == 'online' && !ready) {
                await _pickModel(stored, voice: true);
                if (current() &&
                    ctx.mounted &&
                    active &&
                    online.canCleanSpeech &&
                    online.speechDestination != target) {
                  Navigator.pop(ctx, 'changed');
                }
              } else if (action == 'online') {
                if (!await allow(Online.chat) || !current()) return;
                if (!await savedKey(target.root) ||
                    !current() ||
                    !ctx.mounted ||
                    target != online.speechDestination ||
                    !online.enabled(Online.chat)) {
                  return;
                }
                // Explicit consent belongs to exactly the disclosed host and model.
                online.selectVoice(follow ? null : target);
                setPreference('speechCleanup', target.consent);
                Navigator.pop(ctx, 'changed');
              }
            } finally {
              if (current()) {
                stored = await savedKey(online.speechDestination.root);
                if (current()) refresh(() {});
              }
              busy = false;
            }
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              serviceTitle(ctx.uiLabel('语音整理')),
              _ChoiceItem(
                ctx.uiLabel('基础识别'),
                ctx.uiLabel('完全离线'),
                !localSemantics && !active,
                () => Navigator.pop(ctx, 'basic'),
                key: const Key('speech-basic'),
              ),
              _ChoiceItem(
                ctx.uiLabel('端侧模型'),
                ctx.uiLabel(
                  installed
                      ? 'Qwen3 · 本机提取商家和用途'
                      : '下载 Qwen3 · 347 MB · 仅在本机运行',
                ),
                localSemantics,
                () => Navigator.pop(ctx, 'local'),
                key: const Key('speech-local'),
              ),
              _ChoiceItem(
                ctx.uiLabel('在线整理'),
                ready
                    ? ctx.english
                          ? 'Transcript only · $host · ${target.model}'
                          : '仅发转写文字 · $host · ${target.model}'
                    : ctx.english
                    ? 'Set up a service'
                    : '选择服务商和模型',
                active,
                () => configure('online'),
                key: const Key('speech-online'),
              ),
              const SizedBox(height: 8),
              _ServiceRow(
                ctx.english ? 'Use assistant settings' : '跟随助手配置',
                () => configure('follow'),
                key: const Key('speech-follow'),
                on: follow,
                icon: Icons.link_rounded,
              ),
              AnimatedSize(
                duration: Duration(milliseconds: reduce ? 0 : 210),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: follow
                    ? const SizedBox(width: double.infinity)
                    : Column(
                        children: [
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
                            value: ctx.uiLabel(stored ? '已保存' : '未设置'),
                            icon: Icons.key_rounded,
                          ),
                        ],
                      ),
              ),
              if (active || !follow)
                _ServiceRow(
                  '整理模型',
                  () => configure('model'),
                  key: const Key('speech-model'),
                  value: target.model.isEmpty
                      ? ctx.uiLabel('选择')
                      : target.model,
                  icon: Icons.auto_awesome_outlined,
                ),
              if (installed)
                _ServiceRow(
                  '移除端侧模型',
                  () => Navigator.pop(ctx, 'remove'),
                  value: '347 MB',
                  icon: Icons.delete_outline_rounded,
                ),
            ],
          );
        },
      ),
    );
    if (!mounted || mode == null) return false;
    if (mode == 'changed') return true;
    return _localSpeech(mode, installed);
  }

  Future<bool> _localSpeech(String mode, bool installed) async {
    if (mode == 'remove') {
      if (!await confirmAction(
        '移除端侧模型？',
        '基础识别仍可使用。',
        action: '移除',
        danger: true,
      )) {
        return false;
      }
      try {
        if (await device.invokeMethod<bool>('semanticRemove') != true) {
          throw const FormatException();
        }
        if (localSemantics) setPreference('speechCleanup', '');
      } on Exception {
        if (mounted) notice('移除失败');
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
              detail: 'Hugging Face · 建议使用 Wi-Fi',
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
            if (mounted) notice('已复制模型下载链接');
          }
        } on Exception {
          if (mounted) notice('无法复制链接');
        }
        return false;
      }
      final ok = await serviceSheet<bool>(
        (ctx) => _VoiceDownload(file: source == 'file'),
      );
      if (!mounted || ok != true) {
        if (mounted && ok == false) {
          notice(source == 'file' ? '文件不匹配，请使用指定模型' : '下载失败，可从文件导入');
        }
        return false;
      }
    }
    if (!mounted) return false;
    setPreference('speechCleanup', mode == 'local' ? 'local-v1' : '');
    return true;
  }
}

class _VoiceDownload extends StatefulWidget {
  const _VoiceDownload({required this.file});
  final bool file;
  @override
  State<_VoiceDownload> createState() => _VoiceDownloadState();
}

class _VoiceDownloadState extends State<_VoiceDownload> {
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
              child: const Text('取消'),
            ),
          ],
        ),
        LinearProgressIndicator(value: progress / 100),
      ],
    ),
  );
}

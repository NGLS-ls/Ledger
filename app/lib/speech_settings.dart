part of 'main.dart';

extension _SpeechOptions on _OverviewState {
  bool get localSemantics => prefs['speechCleanup'] == 'local-v1';
  String get speechModeLabel => online.canCleanSpeech
      ? '在线'
      : localSemantics
      ? '端侧模型'
      : '基础识别';

  Future<bool> speechSettings({bool fromEntry = false}) async {
    final active =
        online.enabled(Online.chat) &&
        prefs['respondOnline'] == true &&
        validModelId(online.model) &&
        await savedKey(online.root);
    bool installed = false;
    try {
      installed = await device.invokeMethod<bool>('semanticReady') == true;
    } on Exception {
      /* No additional runtime on this platform. */
    }
    if (!mounted) return false;
    final mode = await serviceSheet<String>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          serviceTitle('语音整理'),
          _ChoiceItem(
            '基础识别',
            '完全离线',
            !localSemantics && !online.canCleanSpeech,
            () => Navigator.pop(ctx, 'basic'),
            key: const Key('speech-basic'),
          ),
          _ChoiceItem(
            '端侧模型',
            installed ? 'Qwen3 · 本机提取商家和用途' : '下载 Qwen3 · 347 MB · 仅在本机运行',
            localSemantics,
            () => Navigator.pop(ctx, 'local'),
            key: const Key('speech-local'),
          ),
          _ChoiceItem(
            '在线整理',
            active
                ? '只发转写文字给 ${online.title} · ${online.speechModel}'
                : '先设置在线助手',
            online.canCleanSpeech,
            () => Navigator.pop(ctx, active ? 'online' : 'setup'),
            key: const Key('speech-online'),
          ),
          if (installed)
            _ServiceRow(
              '移除端侧模型',
              () => Navigator.pop(ctx, 'remove'),
              value: '347 MB',
              icon: Icons.delete_outline_rounded,
            ),
        ],
      ),
    );
    if (!mounted || mode == null) return false;
    if (mode == 'setup') {
      if (fromEntry) {
        await assistantSettings();
      } else {
        notice('请先配置服务商并打开在线助手');
      }
      return false;
    }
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
    if (mode == 'online') {
      prefs['speechModel.${online.providerId}'] = online.speechModel;
    }
    setPreference('speechCleanup', switch (mode) {
      'local' => 'local-v1',
      'online' => online.speechScope,
      _ => '',
    });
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

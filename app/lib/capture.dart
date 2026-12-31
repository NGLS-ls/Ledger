part of 'main.dart';

extension _Capture on _OverviewState {
  Future<String?> dictate() async {
    var active = true, stopping = false;
    speechProgress.value = null;
    String? trouble;
    final value = await serviceSheet<String>(
      (ctx) => StatefulBuilder(
        builder: (ctx, rebuild) {
          bool current() => ctx.mounted && ModalRoute.isCurrentOf(ctx) == true;
          if (active) {
            active = false;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (!current()) return;
              try {
                final text = await device.invokeMethod<String>('dictate');
                if (!ctx.mounted || !current()) return;
                if (text != null && text.trim().isNotEmpty) {
                  Navigator.pop(ctx, text);
                  return;
                }
                trouble = '没听清，再说一次';
              } on PlatformException catch (e) {
                trouble = e.message ?? '请改用键盘输入';
              } on MissingPluginException {
                trouble = '请改用键盘输入';
              }
              if (current()) {
                rebuild(() {
                  stopping = false;
                });
              }
            });
          }
          return ValueListenableBuilder(
            valueListenable: speechProgress,
            builder: (context, text, _) {
              final ready = text != null && trouble == null;
              final title =
                  trouble ??
                  (text == null
                      ? '准备离线语音…'
                      : text.isEmpty
                      ? '请说一笔收支'
                      : text);
              return Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          tooltip: '取消',
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                        Text(
                          online.canCleanSpeech ? '本机识别 · 在线整理' : '本机识别',
                          style: type(14, color: ctx.secondary),
                        ),
                        const SizedBox(width: 48),
                      ],
                    ),
                    Icon(Icons.graphic_eq_rounded, size: 42, color: ctx.link),
                    const SizedBox(height: 14),
                    Text(
                      title,
                      style: type(18, weight: strong),
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (trouble == null && (text ?? '').isEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '昨天打车 36 块，用微信',
                        style: type(14, color: ctx.secondary),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: _Button(
                            '键盘输入',
                            () => Navigator.pop(ctx, ''),
                            fill: true,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _Button(
                            trouble != null
                                ? '重试'
                                : stopping
                                ? '识别中'
                                : '说好了',
                            trouble != null
                                ? () {
                                    speechProgress.value = null;
                                    rebuild(() {
                                      active = true;
                                      trouble = null;
                                    });
                                  }
                                : !ready || stopping
                                ? null
                                : () async {
                                    rebuild(() => stopping = true);
                                    try {
                                      await device.invokeMethod<void>(
                                        'finishDictation',
                                      );
                                    } on Exception {
                                      if (ctx.mounted && current()) {
                                        Navigator.pop(ctx);
                                      }
                                    }
                                  },
                            fill: true,
                            primary: true,
                            key: const Key('voice-finish'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
    try {
      await device.invokeMethod<void>('cancelDictation');
    } on Exception {
      /* already stopped */
    }
    if (!mounted) return null;
    speechProgress.value = null;
    if (value == '') {
      return input(
        '一句话记账',
        confirmLabel: '填入草稿',
        hint: '昨天打车 36 块，用微信',
        max: 280,
      );
    }
    return value;
  }

  Future<IntakeDraft?> spokenDraft({String? transcript}) async {
    final original = book;
    final epoch = privacyEpoch.value;
    bool current() =>
        mounted && identical(original, book) && privacyEpoch.value == epoch;
    String? text = transcript ?? await dictate();
    while (current() && text != null && text.trim().isNotEmpty) {
      final phrase = text;
      try {
        final local = IntakeDraft.parse(book, phrase);
        if (!hidden && online.canCleanSpeech) {
          final result = await _cleanSpeech(phrase, local, current);
          if (!current()) return null;
          return result;
        }
        return local;
      } on FormatException catch (error) {
        final correction = await serviceSheet<String>(
          (ctx) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(error.message, style: type(18, weight: strong)),
                const SizedBox(height: 10),
                Text(
                  phrase,
                  style: type(16, color: ctx.secondary),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _Button(
                        '重说',
                        () => Navigator.pop(ctx, 'retry'),
                        fill: true,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Button(
                        '改文字',
                        () => Navigator.pop(ctx, 'edit'),
                        fill: true,
                        primary: true,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
        if (!current() || correction == null) return null;
        text = correction == 'retry'
            ? await dictate()
            : await input(
                '一句话记账',
                confirmLabel: '填入草稿',
                initial: phrase,
                max: 280,
              );
      }
    }
    return null;
  }

  Future<IntakeDraft?> _cleanSpeech(
    String phrase,
    IntakeDraft local,
    bool Function() current,
  ) async {
    var started = false;
    return serviceSheet<IntakeDraft>((ctx) {
      bool visible() => ctx.mounted && ModalRoute.isCurrentOf(ctx) == true;
      if (!started) {
        started = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!visible()) return;
          var result = local;
          try {
            final reply = await online
                .cleanSpeech(
                  phrase,
                  permitted: () => current() && !hidden && visible(),
                )
                .timeout(const Duration(seconds: 8));
            if (current() && visible()) result = local.refined(book, reply);
          } on Exception {
            /* An unavailable service never blocks a local entry. */
          }
          if (ctx.mounted && visible()) Navigator.pop(ctx, result);
        });
      }
      return Row(
        children: [
          const SizedBox(width: 14),
          const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text('正在整理', style: type(16))),
          TextButton(
            onPressed: () => Navigator.pop(ctx, local),
            child: const Text('用原文'),
          ),
        ],
      );
    });
  }

  Future<void> scanReceipt({bool shared = false}) async {
    final source = book;
    var started = false;
    final result = await serviceSheet<IntakeDraft>((ctx) {
      if (!started) {
        started = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!ctx.mounted) return;
          try {
            final text = await device.invokeMethod<String>(
              shared ? 'readReceipt' : 'pickReceipt',
            );
            if (!ctx.mounted || !mounted || !identical(book, source)) return;
            final draft = text == null
                ? null
                : IntakeDraft.paymentImage(book, text);
            Navigator.pop(ctx, draft);
          } on Exception catch (error) {
            if (!ctx.mounted || !mounted) return;
            Navigator.pop(ctx);
            notice(error is FormatException ? error.message : '未能识别，请换一张支付截图');
          }
        });
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 18),
        child: Row(
          children: [
            const SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(strokeWidth: 2.3),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text('本机识别中', style: type(17, weight: semibold)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
          ],
        ),
      );
    });
    if (result != null && mounted && identical(source, book)) {
      await openIntake(result);
    }
  }

  Future<void> quickVoice({String? transcript}) async {
    final draft = await spokenDraft(transcript: transcript);
    if (mounted && draft != null) await openIntake(draft, voice: true);
  }

  Future<void> openIntake(IntakeDraft d, {bool voice = false}) async {
    final preferred = d.account ?? book.options['recent'];
    final card =
        PaymentReceipt.usable(book.card(preferred ?? '')) &&
            book.card(preferred ?? '')?.unit == 'CNY'
        ? preferred as String
        : '';
    final c =
        d.category ??
        _receiptCategories(
          book,
          d.income,
        ).where((c) => c.id == (d.income ? 'cash' : 'misc')).firstOrNull ??
        _receiptCategories(book, d.income).firstOrNull;
    if (c == null) {
      notice('请先添加分类');
      return;
    }
    await edit(
      date: d.day,
      template: Entry(
        d.day,
        d.clock ?? clockTime(),
        d.title,
        d.amount,
        c.icon,
        account: card,
        categoryId: c.id,
        subtype: c.name,
        flow: d.income ? Flow.income : Flow.expense,
      ),
      voice: voice,
      captureTime: d.clock,
    );
  }
}

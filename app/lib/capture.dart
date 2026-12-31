part of 'main.dart';

extension _Capture on _OverviewState {
  Future<String?> dictate() async {
    var active = true;
    String? trouble;
    final value = await serviceSheet<String>(
      (ctx) => StatefulBuilder(
        builder: (ctx, rebuild) {
          if (active) {
            active = false;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (!ctx.mounted) return;
              try {
                final text = await device.invokeMethod<String>('dictate');
                if (!ctx.mounted) return;
                if (text != null && text.trim().isNotEmpty) {
                  Navigator.pop(ctx, text);
                  return;
                }
                trouble = '没听清，再说一次';
              } on PlatformException catch (e) {
                trouble = e.message ?? '设备未提供离线语音';
              } on MissingPluginException {
                trouble = '设备未提供离线语音';
              }
              if (ctx.mounted) rebuild(() {});
            });
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.graphic_eq_rounded, size: 42, color: ctx.link),
                const SizedBox(height: 14),
                Text(
                  trouble ?? '请说一笔收支',
                  style: type(18, weight: strong),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text('昨天打车 36 块，用微信', style: type(14, color: ctx.secondary)),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: _Button(trouble == null ? '取消' : '重试', () {
                        if (trouble == null) {
                          Navigator.pop(ctx);
                          return;
                        }
                        rebuild(() {
                          active = true;
                          trouble = null;
                        });
                      }, fill: true),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Button(
                        '键盘输入',
                        () => Navigator.pop(ctx, ''),
                        fill: true,
                        primary: true,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
    try {
      await device.invokeMethod<void>('cancelDictation');
    } on Exception {
      /* already stopped */
    }
    if (value == '' && mounted)
      return input('一句话记账', hint: '昨天打车 36 块，用微信', max: 180);
    return value;
  }

  Future<IntakeDraft?> spokenDraft() async {
    final original = book;
    String? text = await dictate();
    while (mounted &&
        identical(original, book) &&
        text != null &&
        text.trim().isNotEmpty) {
      try {
        return IntakeDraft.parse(book, text);
      } on FormatException catch (e) {
        text = await input(e.message, initial: text, max: 180);
      }
    }
    return null;
  }

  Future<void> quickVoice() async {
    final draft = await spokenDraft();
    if (mounted && draft != null) await openIntake(draft);
  }

  Future<void> openIntake(IntakeDraft d) async {
    final preferred = d.account ?? book.options['recent'];
    final card = PaymentReceipt.usable(book.card(preferred ?? ''))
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
      captureTime: d.clock,
    );
  }
}

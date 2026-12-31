part of 'main.dart';

Color _chatSurface(BuildContext ctx) =>
    ctx.dark ? const Color(0xff29292f) : ctx.surface;

extension _ClassicChat on _AssistantState {
  Future<void> switchMode(int i) async {
    if (switching || useOnline == (i == 1) || owner.hidden) return;
    final epoch = owner.privacyEpoch.value;
    final original = book;
    final target = owner.online.assistant;
    bool current() =>
        mounted &&
        owner.mounted &&
        !owner.hidden &&
        epoch == owner.privacyEpoch.value &&
        identical(original, book) &&
        ModalRoute.isCurrentOf(context) == true;
    switching = true;
    try {
      if (i == 1) {
        final ready =
            owner.online.enabled(Online.chat) &&
            validModelId(target.model) &&
            await owner._hasServiceKey();
        if (!current() || target != owner.online.assistant) return;
        if (!ready || !owner.online.enabled(Online.chat)) {
          await configureClassic();
          return;
        }
      }
      if (!current()) return;
      owner.tick();
      owner.setPreference('respondOnline', i == 1);
      refreshChatSettings();
    } finally {
      switching = false;
    }
  }

  void newThread() {
    if (switching || owner.hidden) return;
    if (!busy && threadHistory.isEmpty) {
      owner.notice(context.english ? 'Already in a new chat' : '已经是新对话了');
      return;
    }
    selectConversation(_freshId());
  }

  Future<void> conversations() async {
    if (busy || switching || owner.hidden) return;
    final epoch = owner.privacyEpoch.value;
    final titles = <String, String>{};
    for (final row in history) {
      titles.putIfAbsent(
        row['conversation'] as String? ?? '',
        () => row['ask'] as String? ?? '问答',
      );
    }
    final pick = await owner.serviceSheet<String>(
      (ctx) => owner.watchPrivacy((ctx) {
        if (owner.hidden || epoch != owner.privacyEpoch.value) {
          return owner.emptyMessage('金额已隐藏');
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final id in titles.keys.toList().reversed)
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  title: Text(
                    titles[id]!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: thread == id
                      ? Icon(Icons.check_rounded, color: ctx.link)
                      : null,
                  onTap: () => Navigator.pop(ctx, id),
                ),
              ),
            _ServiceRow(
              ctx.english ? 'Clear chats' : '清空对话',
              () => Navigator.pop(ctx, '#clear'),
              icon: Icons.delete_outline_rounded,
            ),
          ],
        );
      }),
    );
    if (!mounted || pick == null || epoch != owner.privacyEpoch.value) return;
    if (pick == '#clear') {
      await clear();
      return;
    }
    selectConversation(pick);
  }

  Future<void> configureClassic() async {
    if (busy || owner.hidden) return;
    await owner.assistantSettings(inside: true);
    if (mounted) refreshChatSettings();
  }

  String classicReply(Answer result) {
    final span = result.span;
    if (span == null) {
      if (practice) return result.text;
      if (result.action == '账单提醒') return '在「设置」→「账单提醒」里调整时间。点这里打开。';
      if (result.action == '数据与备份') return '在「设置」→「数据与备份」里导入或导出账本。点这里打开。';
      return result.text;
    }
    final natural = span == Period.month.at(span.start);
    final start = dateAt(span.start);
    final period = natural
        ? '${start.year == today.year ? '' : '${start.year}年'}${start.month}月'
        : span.label;
    if (result.text.startsWith('${span.label} 已记 ')) {
      return result.text
          .replaceFirst('${span.label} 已记 ', '$period已记 ')
          .replaceFirst('笔，支出', '笔：支出');
    }
    if (result.text.startsWith('${span.label}，预算 ')) {
      return result.text.replaceFirst(
        '${span.label}，预算 ',
        '${span.contains(0) ? (result.action == '每周预算' ? '本周' : '本月') : period}预算 ',
      );
    }
    return result.text;
  }

  Widget classicBubble({
    String? text,
    bool greeting = false,
    bool user = false,
    Json? entry,
    bool waiting = false,
  }) {
    final ink = user ? context.surface : context.text;
    final activity = entry?['action'] as String? ?? '';
    final count = entry?['count'] as int? ?? 0;
    final tap = entry == null
        ? null
        : count > 0
        ? () => evidence(entry)
        : activity.isNotEmpty
        ? () => Navigator.pop(context, activity)
        : null;
    final local = entry?['source'] as String?;
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Semantics(
        button: tap != null,
        label: count > 0
            ? '查看 $count 笔相关流水'
            : activity.isNotEmpty
            ? '打开$activity'
            : null,
        child: GestureDetector(
          onTap: tap,
          onLongPress: activity.isNotEmpty && count > 0
              ? () => Navigator.pop(context, activity)
              : null,
          child: Container(
            key: greeting ? const Key('chat-intro') : null,
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width - 72,
            ),
            padding: const EdgeInsets.fromLTRB(15, 11, 15, 12),
            decoration: BoxDecoration(
              color: user ? context.text : _chatSurface(context),
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(21),
                topRight: const Radius.circular(21),
                bottomLeft: Radius.circular(user ? 21 : 6),
                bottomRight: Radius.circular(user ? 6 : 21),
              ),
              boxShadow: user
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: context.dark ? .15 : .048,
                        ),
                        blurRadius: 13,
                        offset: const Offset(0, 4),
                      ),
                    ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (local != null && local != '本机') ...[
                  Text(
                    local,
                    style: type(
                      11.8,
                      weight: semibold,
                      color: context.secondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
                if (waiting)
                  const _ThinkingDots()
                else if (!user && local != null && local != '本机')
                  _ChatMarkdown(text!)
                else
                  Text(
                    text!,
                    style: type(
                      greeting || user ? 15.4 : 14.7,
                      height: 1.54,
                      color: ink,
                    ),
                  ),
                if (!waiting && entry != null && !owner.hidden) ...[
                  ...chatAttachments(entry),
                ],
                if (greeting &&
                    !practice &&
                    owner.prefs['rememberChat'] == false)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      context.english
                          ? 'Chats disappear when you leave'
                          : '离开助手后不保留对话',
                      style: type(12, color: context.secondary),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget messageGroup(Json item, bool separator) {
    final waiting = identical(item, pendingChat);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (separator)
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 13),
            child: Text(
              "${item['day'] == stamp(today) ? '今天' : item['day']} ${item['time']}",
              textAlign: TextAlign.center,
              style: type(12.5, color: context.secondary),
            ),
          ),
        classicBubble(text: item['ask'], user: true),
        const SizedBox(height: 10),
        AnimatedSwitcher(
          duration: Duration(milliseconds: owner.reduce ? 0 : 185),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (current, old) =>
              Stack(alignment: Alignment.topLeft, children: [...old, ?current]),
          child: KeyedSubtree(
            key: ValueKey(waiting),
            child: classicBubble(
              text: item['reply'],
              entry: item,
              waiting: waiting,
            ),
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }

  Widget classicConversation() {
    final list = <Json>[...threadHistory, ?pendingChat];
    bool separates(int i) {
      if (i == 0) return true;
      final a = list[i - 1], b = list[i];
      if (a['day'] != b['day']) return true;
      final t0 = DateTime.tryParse("${a['day']}T${a['time']}");
      final t1 = DateTime.tryParse("${b['day']}T${b['time']}");
      return t0 == null || t1 == null || t1.difference(t0).inMinutes.abs() >= 5;
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ListView.builder(
        key: ValueKey((useOnline, thread)),
        reverse: true,
        shrinkWrap: true,
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 15, 16, 6),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: list.length + 1,
        itemBuilder: (ctx, i) {
          if (i == list.length) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: classicBubble(
                greeting: true,
                text: practice
                    ? (ctx.english
                          ? 'Ask about the sample book. This chat won’t be saved.'
                          : '试着问问示例账本，退出后对话就会清空。')
                    : ctx.english
                    ? 'Ask about spending, income or budgets.'
                    : '想看看最近的收支，还是查查预算？',
              ),
            );
          }
          final at = list.length - i - 1;
          return messageGroup(list[at], separates(at));
        },
      ),
    );
  }

  Widget classicPromptBar(BuildContext ctx) {
    const prompts = [
      '这个月花了多少？',
      '本月小结',
      '预算还剩多少？',
      '本月支出饼图',
      '近 7 天支出折线图',
      '提醒时间怎么改？',
      '上个月咖啡花了多少？',
      '这周外卖',
      '哪类开销最多？',
      '还有哪些周期账单待扣？',
      '怎么备份？',
    ];
    const english = [
      'Spending this month',
      'Monthly recap',
      'Budget left',
      'Expense pie chart',
      '7-day trend',
      'Change reminder time',
      'Coffee last month',
      'Takeout this week',
      'Top category',
      'Upcoming recurring bills',
      'How do I back up?',
    ];
    final labels = ctx.english ? english : prompts;
    final height = math.max(
      48.0,
      MediaQuery.textScalerOf(ctx).scale(14.7) * 1.4 + 22,
    );
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: ClipRect(
          key: const Key('chat-prompt-viewport'),
          child: ListView.separated(
            padding: EdgeInsets.zero,
            scrollDirection: Axis.horizontal,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemCount: prompts.length,
            itemBuilder: (ctx, i) => Material(
              color: ctx.dark ? const Color(0xff202024) : ctx.surface,
              shape: StadiumBorder(
                side: BorderSide(
                  color: ctx.text.withValues(alpha: ctx.dark ? .16 : .055),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: Key('chat-prompt-$i'),
                onTap: busy
                    ? null
                    : () => ask(labels[i], localQuery: prompts[i]),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    child: Text(labels[i], style: type(14.7, weight: semibold)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool compactComposer(BuildContext ctx) =>
      MediaQuery.sizeOf(ctx).width < 350 ||
      MediaQuery.textScalerOf(ctx).scale(14) > 17;

  Widget effortControl(BuildContext ctx) {
    final id = owner.online.effort!;
    final name = ctx.english
        ? switch (id) {
            'minimal' => 'Min',
            'low' => 'Low',
            'medium' => 'Med',
            'high' => 'High',
            'xhigh' => 'Extra',
            'max' => 'Max',
            'none' => 'Off',
            _ => id,
          }
        : effortNames[id]!;
    final compact = compactComposer(ctx);
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: Tooltip(
        message: ctx.english ? 'Reasoning' : '思考强度',
        child: TextButton(
          key: const Key('chat-effort'),
          onPressed: busy ? null : chooseEffort,
          style: TextButton.styleFrom(
            foregroundColor: ctx.text,
            backgroundColor: ctx.text.withValues(alpha: ctx.dark ? .115 : .06),
            minimumSize: const Size(48, 38),
            padding: const EdgeInsets.only(left: 11, right: 6),
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (compact)
                const Icon(Icons.lightbulb_outline_rounded, size: 16),
              Text(
                compact
                    ? name
                    : ctx.english
                    ? 'Think · $name'
                    : '思考 · $name',
                semanticsLabel: ctx.english ? 'Reasoning $name' : '思考强度 $name',
                style: type(13, weight: semibold, color: ctx.text),
              ),
              const Icon(Icons.expand_more_rounded, size: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget classicMessageField(BuildContext ctx, double room) => Padding(
    padding: room < 160
        ? const EdgeInsets.symmetric(horizontal: 16, vertical: 3)
        : const EdgeInsets.fromLTRB(16, 10, 16, 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Container(
            // Allow the editable to scroll instead of pushing Send under the
            // keyboard. Keep maxLines > 1 so a pasted draft retains newlines.
            constraints: BoxConstraints(
              minHeight: 52,
              maxHeight: math.max(52, room * .38),
            ),
            decoration: BoxDecoration(
              color: _chatSurface(ctx),
              border: ctx.dark
                  ? Border.all(color: const Color(0xff505057))
                  : null,
              borderRadius: BorderRadius.circular(27),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .065),
                  blurRadius: 17,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('assistant-query'),
                    controller: question,
                    textInputAction: TextInputAction.send,
                    onSubmitted: ask,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 500,
                    style: type(16.5, height: 1.32),
                    enableSuggestions: false,
                    autocorrect: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: InputDecoration(
                      hintText: ctx.english
                          ? (useOnline
                                ? 'Ask ${owner.online.title}…'
                                : 'Ask your ledger…')
                          : compactComposer(ctx)
                          ? '输入问题'
                          : useOnline
                          ? '问问 ${owner.online.title}…'
                          : '问问你的账本…',
                      hintMaxLines: 1,
                      hintStyle: type(
                        16,
                        color: ctx.secondary,
                      ).copyWith(overflow: TextOverflow.ellipsis),
                      counterText: '',
                      border: InputBorder.none,
                      contentPadding: room < 200
                          ? const EdgeInsets.fromLTRB(18, 4, 5, 4)
                          : const EdgeInsets.fromLTRB(18, 15, 5, 15),
                    ),
                  ),
                ),
                if (useOnline && owner.online.effort != null)
                  effortControl(ctx),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Semantics(
          button: true,
          enabled: !busy,
          label: ctx.english ? 'Send' : '发送',
          child: Material(
            color: ctx.text,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('chat-send'),
              onTap: busy ? null : () => ask(question.text),
              child: SizedBox.square(
                dimension: 52,
                child: Icon(
                  Icons.arrow_upward_rounded,
                  size: 24,
                  color: ctx.surface,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget classicBody(BuildContext ctx) {
    final hidden = owner.hidden;
    final keyboard = MediaQuery.viewInsetsOf(ctx).bottom;
    final room =
        MediaQuery.sizeOf(ctx).height -
        keyboard -
        MediaQuery.paddingOf(ctx).vertical;
    final compact = room < 350;
    final inputOnly = !hidden && keyboard > 0 && room < 160;
    return Scaffold(
      backgroundColor: ctx.sheet,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              ctx.dark ? const Color(0xff151519) : const Color(0xffe7effa),
              ctx.sheet,
              ctx.sheet,
            ],
            stops: const [0, .56, 1],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              if (!inputOnly)
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: compact ? 2 : 6,
                  ),
                  child: Row(
                    children: [
                      ActionIcon(
                        Icons.arrow_back_rounded,
                        ctx.english ? 'Back' : '返回',
                        () => Navigator.pop(ctx),
                        size: 22,
                      ),
                      if (practice) ...[
                        Expanded(
                          child: Center(
                            child: fitText(
                              ctx.english
                                  ? 'On device · Practice'
                                  : '本机助手 · 练习',
                              type(17, weight: strong, color: ctx.text),
                            ),
                          ),
                        ),
                        const SizedBox(width: 48),
                      ] else ...[
                        if (!hidden && history.isNotEmpty)
                          ActionIcon(
                            Icons.history_rounded,
                            ctx.english ? 'Chats' : '历史对话',
                            conversations,
                            key: const Key('chat-history'),
                            size: 21,
                          )
                        else if (!hidden)
                          const SizedBox(width: 48),
                        Expanded(
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 188),
                              child: KeyedSubtree(
                                key: const Key('chat-mode'),
                                child: _ReceiptToggle(
                                  [ctx.uiLabel('本机'), ctx.uiLabel('在线')],
                                  useOnline ? 1 : 0,
                                  switchMode,
                                  reduce: owner.reduce,
                                ),
                              ),
                            ),
                          ),
                        ),
                        ActionIcon(
                          LucideIcons.sliders_horizontal,
                          ctx.uiLabel('助手设置'),
                          configureClassic,
                          key: const Key('chat-settings'),
                          size: 21,
                        ),
                        if (!hidden)
                          ActionIcon(
                            LucideIcons.square_pen,
                            ctx.english ? 'New chat' : '新对话',
                            newThread,
                            key: const Key('chat-new'),
                            size: 21,
                          ),
                      ],
                    ],
                  ),
                ),
              Expanded(
                child: hidden
                    ? Center(
                        child: owner.emptyMessage(
                          ctx.english ? 'Amounts hidden' : '金额已隐藏',
                        ),
                      )
                    : classicConversation(),
              ),
              if (!hidden) ...[
                if (!compact) classicPromptBar(ctx),
                classicMessageField(ctx, room),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ThinkingDots extends StatefulWidget {
  const _ThinkingDots();
  @override
  State<_ThinkingDots> createState() => _ThinkingDotsState();
}

class _ThinkingDotsState extends State<_ThinkingDots>
    with SingleTickerProviderStateMixin {
  late final controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1050),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        ModalRoute.isCurrentOf(context) != true) {
      controller.stop();
    } else if (!controller.isAnimating) {
      controller.repeat();
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: '正在回答',
    child: SizedBox(
      width: 36,
      height: 23,
      child: AnimatedBuilder(
        animation: controller,
        builder: (ctx, _) => Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            for (int i = 0; i < 3; i++)
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ctx.text.withValues(
                    alpha:
                        .23 +
                        .43 *
                            (.5 +
                                .5 *
                                    math.cos(
                                      (controller.value - i / 3) * 2 * math.pi,
                                    )),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

typedef _ChatMode = ({String key, String title, String id, String detail});
const _deepModes = <_ChatMode>[
  (key: 'flash', title: 'DeepSeek Flash', id: 'deepseek-flash', detail: '日常问答'),
  (key: 'v4', title: 'DeepSeek Pro', id: 'deepseek-v4-pro', detail: '复杂分析'),
];
const _geminiModes = <_ChatMode>[
  (
    key: 'latest',
    title: 'Gemini Flash',
    id: 'gemini-flash-latest',
    detail: '默认 · 自动跟随最新的 Flash',
  ),
  (
    key: 'neon',
    title: 'Gemini 4 Neon',
    id: 'gemini-4-neon',
    detail: '适合较复杂的查账和归纳',
  ),
  (
    key: 'hydrogen',
    title: 'Gemini 4 Hydrogen',
    id: 'gemini-4-hydrogen',
    detail: '快速回答日常问题',
  ),
  (
    key: 'carbon',
    title: 'Gemini 4 Carbon',
    id: 'gemini-4-carbon',
    detail: '复杂推理，费用和等待时间可能更高',
  ),
  (
    key: 'flash38',
    title: 'Gemini 3.8 Flash',
    id: 'gemini-3.8-flash',
    detail: '固定使用 3.8 版本的 Flash',
  ),
  (
    key: 'flash',
    title: 'Gemini 3.6 Flash',
    id: 'gemini-3.6-flash',
    detail: '固定使用 3.6 版本的 Flash',
  ),
];

// Editable examples only. Regional endpoints, plans and available model names
// vary by account. The model list is queried only on explicit request.
const _modelNetworks = {
  'qwen': 'qwen-plus',
  'moonshot': 'kimi-k3.1-pro',
  'glm': 'glm-5.3-flash',
  'silicon': 'Pro/deepseek-ai/DeepSeek-R1',
  'doubao': 'doubao-seed-evolving',
  'openai': 'gpt-4o-mini',
  'router': 'openai/gpt-4o-mini',
};
const _vendorDescriptions = {
  'deepseek': 'Flash · Pro',
  'moonshot': '月之暗面',
  'glm': 'BigModel',
  'qwen': 'Qwen · 阿里云百炼',
  'gemini': 'Google',
  'custom': '兼容接口或中转',
};

extension _ClassicAssistantSetup on _OverviewState {
  String get _vendor => _vendorType(online.providerId);
  String _vendorType(String id) =>
      _vendorDescriptions.containsKey(id) ? id : 'custom';
  List<_ChatMode> _modes(String vendor) => switch (vendor) {
    'gemini' => _geminiModes,
    'deepseek' => _deepModes,
    _ => const [],
  };
  _ChatMode? get _selectedMode =>
      _modes(_vendor).where((v) => v.id == online.model).firstOrNull;

  Future<void> pickEffort() async {
    final service = online;
    final current = service.effort;
    if (current == null) return;
    final name = service.effortPreference;
    final value = await choice<String>('思考强度', [
      for (final e in service.efforts) (e, effortNames[e]!),
    ], current: current);
    if (mounted &&
        value != null &&
        service.effort != null &&
        name == service.effortPreference) {
      setPreference(name, value);
    }
  }

  Future<bool> savedKey(String root) async {
    try {
      return await accessKey<bool>('chat:${fixedRoot(root)}', 'exists') == true;
    } catch (_) {
      return false;
    }
  }

  void _seedDefaults(String id) {
    if (id == 'custom' && (prefs['customRoot'] as String? ?? '').isEmpty) {
      prefs['customRoot'] = providers['openai']!.root;
      prefs['model.custom'] ??= _modelNetworks['openai'];
    }
    if (_modelNetworks.containsKey(id)) {
      prefs['model.$id'] ??= _modelNetworks[id];
    }
    if (id == 'deepseek' || id == 'gemini') {
      final old = prefs['model.$id'];
      if (old == null || old == '') {
        prefs['model.$id'] = id == 'deepseek'
            ? _deepModes.first.id
            : _geminiModes.first.id;
      }
      if (id == 'deepseek' &&
          (old == 'deepseek-chat' || old == 'deepseek-reasoner')) {
        prefs.remove('choice.deepseek');
        prefs['model.deepseek'] = 'deepseek-flash';
      }
    }
  }

  Future<String?> _providerOptions(String selected) => serviceSheet<String>(
    (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        serviceTitle('选择 AI 服务商'),
        for (final p in _vendorDescriptions.entries)
          _ChoiceItem(
            providers[p.key]!.label,
            p.value,
            selected == p.key,
            () => Navigator.pop(ctx, p.key),
            key: Key('provider-${p.key}'),
          ),
      ],
    ),
  );
  Future<void> _chooseAssistantProvider() async {
    final id = await _providerOptions(_vendor);
    if (id == null || !mounted || id == _vendor) return;
    prefs['respondOnline'] = false;
    _seedDefaults(id);
    setPreference('provider', id);
  }

  Future<void> _setModel(String id) async {
    if (!mounted || !validModelId(id)) return;
    final current = online.providerId;
    setPreference('model.$current', id);
  }

  Future<void> _pickModel(bool stored, {bool voice = false}) async {
    AiDestination currentTarget() =>
        voice ? online.speechDestination : online.assistant;
    final target = currentTarget();
    final activeId = target.model, endpoint = target.root;
    final vendor = _vendorType(target.providerId);
    Future<void> apply(String id) async {
      if (!mounted || !validModelId(id) || target != currentTarget()) {
        return;
      }
      if (!voice) return _setModel(id);
      if (id == target.model) return;
      final active = online.canCleanSpeech;
      online.selectVoice((
        providerId: target.providerId,
        root: endpoint,
        title: target.title,
        model: id,
      ));
      if (active) prefs['speechCleanup'] = online.speechScope;
      setPreference('speechProvider', target.providerId);
    }

    final list = _modes(vendor);
    final current = list.where((item) => item.id == activeId).firstOrNull;
    final response = await serviceSheet<String>(
      (ctx) => list.isEmpty
          ? _DirectModel(current: activeId, stored: stored)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                serviceTitle(vendor == 'deepseek' ? '选 DeepSeek 模型' : '选模型'),
                for (final option in list)
                  _ChoiceItem(
                    option.title,
                    option.detail,
                    current == option,
                    () => Navigator.pop(ctx, option.key),
                    key: Key('mode-${option.key}'),
                  ),
                if (stored)
                  _ServiceRow(
                    '获取模型列表',
                    () => Navigator.pop(ctx, 'online'),
                    icon: Icons.refresh_rounded,
                    key: const Key('mode-list'),
                  ),
                _ServiceRow(
                  '手动填写模型 ID',
                  () => Navigator.pop(ctx, 'edit'),
                  icon: Icons.edit_outlined,
                  key: const Key('mode-edit'),
                  detail: activeId.isEmpty ? '以服务商提供的名称为准' : activeId,
                ),
              ],
            ),
    );
    if (!mounted || response == null) return;
    if (response.startsWith('id:')) {
      await apply(response.substring(3));
      return;
    }
    if (response == 'edit') {
      final id = await input(
        '模型 ID',
        initial: activeId,
        hint: '填写模型 ID',
        max: 140,
        note: '${Uri.tryParse(endpoint)?.host ?? ''} · 只填写模型名称，无需密钥。',
        check: (v) => validModelId(v) ? null : '请填写有效的模型 ID',
      );
      if (id != null) await apply(id);
      return;
    }
    if (response == 'online') {
      if (!await allow(Online.chat) || !mounted) return;
      if (target != currentTarget()) return;
      try {
        final values = await online.models(speech: voice);
        if (!mounted || target != currentTarget()) return;
        final picked = await _pickProviderModel(values, activeId);
        if (mounted && picked != null && target == currentTarget()) {
          await apply(picked);
        }
      } catch (e) {
        if (mounted) notice(e is ServiceFailure ? e.message : '暂时无法读取模型列表');
      }
      return;
    }
    final selected = list.where((v) => v.key == response).firstOrNull;
    if (selected != null) await apply(selected.id);
  }

  Future<String?> _pickProviderModel(List<String> ids, String current) =>
      receiptPanel<String>((ctx) {
        var search = '';
        return StatefulBuilder(
          builder: (inner, refresh) {
            final filtered = ids
                .where((id) => id.toLowerCase().contains(search))
                .toList();
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _ReceiptGrip(),
                serviceTitle('选择模型'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    key: const Key('model-filter'),
                    onChanged: (s) =>
                        refresh(() => search = s.trim().toLowerCase()),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: ctx.sheet,
                      prefixIcon: const Icon(Icons.search_rounded),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                      hintText: '搜索模型 ID',
                    ),
                  ),
                ),
                const SizedBox(height: 9),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, i) => _ChoiceItem(
                      filtered[i],
                      '',
                      filtered[i] == current,
                      () => Navigator.pop(ctx, filtered[i]),
                    ),
                  ),
                ),
                if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '没有匹配的模型',
                      style: type(14, color: ctx.secondary),
                    ),
                  ),
              ],
            );
          },
        );
      });

  Future<void> classicAssistantSettings() async {
    prefs['provider'] ??= 'deepseek';
    _seedDefaults(online.providerId);
    bool stored = false, checking = true, busy = false;
    final firstRoot = online.root;
    VoidCallback? redraw;
    unawaited(
      savedKey(firstRoot).then((value) {
        if (!mounted || firstRoot != online.root || !checking) return;
        stored = value;
        checking = false;
        redraw?.call();
      }),
    );
    await preferenceScreen(
      'AI 助手',
      (ctx, refresh) {
        redraw = refresh;
        final vendor = _vendor;
        final name = providers[vendor]!.label;
        final model = _selectedMode;
        final chat = online.enabled(Online.chat);
        final active = chat && prefs['respondOnline'] == true && stored;
        final keep = prefs['rememberChat'] != false;

        Future<void> run(Future<void> Function() action) async {
          if (busy) return;
          busy = true;
          checking = false;
          try {
            await action();
            if (!mounted || !ctx.mounted) return;
            stored = await savedKey(online.root);
          } finally {
            busy = false;
            if (ctx.mounted) refresh();
          }
        }

        Future<void> credentials() async {
          await serviceSheet<void>(
            (inner) => _CredentialSheet(this, stored),
            bottom: 16,
          );
        }

        return [
          _Section([
            _ServiceRow(
              'AI 服务商',
              () => run(_chooseAssistantProvider),
              icon: Icons.dns_outlined,
              value: name,
              key: const Key('assistant-provider'),
            ),
            _ServiceRow(
              'API 密钥',
              () => run(credentials),
              icon: Icons.key_rounded,
              value: stored ? '已保存' : '未设置',
              key: const Key('assistant-key'),
            ),
            _ServiceRow(
              '在线回答',
              () => run(() async {
                if (active) {
                  setPreference('respondOnline', false);
                  return;
                }
                if (!stored) return credentials();
                if (online.model.isEmpty) return _pickModel(stored);
                final scope = online.scope;
                if (!await allow(Online.chat) ||
                    !ctx.mounted ||
                    !mounted ||
                    !online.enabled(Online.chat) ||
                    online.scope != scope) {
                  return;
                }
                setPreference('respondOnline', true);
              }),
              icon: Icons.auto_awesome_outlined,
              on: active,
              detail: !stored
                  ? ctx.uiLabel('请先添加 API 密钥')
                  : online.model.isEmpty
                  ? ctx.uiLabel('请先选择模型')
                  : ctx.english
                  ? 'Questions go to ${Uri.tryParse(online.root)?.host ?? name}. Sharing ledger data requires approval.'
                  : '问题发至 ${Uri.tryParse(online.root)?.host ?? name}，账本另行授权',
              key: const Key('assistant-online'),
            ),
            _ServiceRow(
              '模型',
              () => run(() => _pickModel(stored)),
              icon: Icons.memory_outlined,
              value:
                  model?.title ?? (online.model.isEmpty ? '选择' : online.model),
              key: const Key('assistant-model'),
            ),
            if (online.effort != null)
              _ServiceRow(
                '思考强度',
                () => run(pickEffort),
                icon: Icons.lightbulb_outline_rounded,
                value: effortNames[online.effort]!,
              ),
          ], space: 18),
          _Section([
            _ServiceRow(
              ctx.english ? 'Ledger access' : '账本权限',
              () => run(() async {
                final scope = online.reviewScope;
                if (scope == null) {
                  notice('请先选择服务商和模型');
                  return;
                }
                final next = await choice<bool>(
                  ctx.english ? 'Ledger access' : '账本权限',
                  [
                    (false, ctx.english ? 'Read only' : '只读'),
                    (true, ctx.english ? 'Review changes' : '修改需批准'),
                  ],
                  current: online.canPropose,
                );
                if (next == null || !mounted || scope != online.reviewScope) {
                  return;
                }
                setPreference('chat.review', next ? scope : '');
              }),
              icon: Icons.shield_outlined,
              value: online.canPropose
                  ? (ctx.english ? 'Review changes' : '修改需批准')
                  : (ctx.english ? 'Read only' : '只读'),
              key: const Key('assistant-permission'),
            ),
            _ServiceRow(
              '保留对话',
              () => run(() => _chatRetention.toggle(this, ctx)),
              icon: Icons.forum_outlined,
              on: keep,
              detail: keep
                  ? (ctx.english
                        ? 'Up to 100 replies per mode, on device'
                        : '本机、在线各保留最近 100 轮')
                  : '',
              key: const Key('assistant-keep'),
            ),
          ]),
        ];
      },
      help: const [
        ('本机回答', '在本机查询收支、预算和周期账单，离线可用。'),
        ('在线回答', '先发送问题。需要账本数据时，可先核对日期、字段和明细数量，再决定是否发送。'),
        ('账本权限', '只读时可以查账和画图。允许建议后，新增或修改单笔收支仍需在记账页核对并保存。'),
        ('思考强度', '支持的模型可在输入框内切换。强度越高，通常等待越久，也可能增加费用。'),
      ],
    );
  }
}

class _CredentialSheet extends StatefulWidget {
  const _CredentialSheet(this.owner, this.stored, {this.voice = false});
  final bool voice;
  final _OverviewState owner;
  final bool stored;
  @override
  State<_CredentialSheet> createState() => _CredentialSheetState();
}

class _CredentialSheetState extends State<_CredentialSheet>
    with WidgetsBindingObserver {
  _OverviewState get owner => widget.owner;
  OnlineServices get online => owner.online;
  AiDestination get destination =>
      widget.voice ? online.speechDestination : online.assistant;
  late final initial = destination;
  late final vendor = owner._vendorType(initial.providerId);
  late final label = providers[vendor]!.label;
  late final oldRoot = initial.root;
  bool get compatible => vendor == 'custom';
  bool get gemini => vendor == 'gemini';
  bool get sharesKey =>
      widget.voice && stored && canonical(online.root) == canonical(root.text);
  final secret = TextEditingController();
  late final root = TextEditingController(text: oldRoot);
  late final model = TextEditingController(text: initial.model);
  late final alias = TextEditingController(
    text: compatible && initial.title != label ? initial.title : '',
  );
  late bool advanced = gemini && oldRoot != providers['gemini']!.root;
  bool reveal = false, busy = false, canSave = false;
  String? error, presetLabel;
  int verification = 0;
  late String lastAddress = oldRoot;
  late bool stored = widget.stored;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && reveal && mounted) {
      setState(() => reveal = false);
    }
  }

  @override
  void dispose() {
    verification++;
    WidgetsBinding.instance.removeObserver(this);
    secret.clear();
    secret.dispose();
    root.dispose();
    model.dispose();
    alias.dispose();
    super.dispose();
  }

  String? canonical(String url) {
    try {
      return fixedRoot(url);
    } on ServiceFailure {
      return null;
    }
  }

  Future<void> endpointChanged(String value, {String? preset}) async {
    final id = ++verification;
    final newRoot = canonical(value);
    if (lastAddress != value) {
      // A draft secret must never follow a server switch.
      secret.clear();
      lastAddress = value;
    }
    setState(() {
      reveal = false;
      stored = false;
      presetLabel = preset;
      error = null;
      canSave = false;
    });
    if (newRoot == null) return;
    final present = await owner.savedKey(newRoot);
    if (mounted && id == verification) setState(() => stored = present);
  }

  void chooseEndpoint(String id) {
    if (busy) return;
    final p = providers[id]!;
    owner.tick();
    root.text = p.root;
    model.text = _modelNetworks[id] ?? p.model;
    alias.text = p.label;
    unawaited(endpointChanged(p.root, preset: p.label));
  }

  Future<void> paste() async {
    final id = verification;
    try {
      final incoming = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || id != verification || busy) return;
      final s = incoming?.text?.trim() ?? '';
      if (!validServiceKey(s)) {
        setState(() => error = '剪贴板里没有可用的 API Key');
        return;
      }
      setState(() {
        secret.text = s;
        reveal = false;
        error = null;
      });
    } catch (_) {
      if (mounted) setState(() => error = '无法读取剪贴板');
    }
  }

  Future<void> remove() async {
    final endpoint = canonical(root.text);
    if (busy || endpoint == null || !stored || sharesKey) return;
    if (!await owner.confirmAction(
          '移除 API Key？',
          '删除本机保存的 ${Uri.parse(endpoint).host} 密钥。',
          action: '移除',
          danger: true,
        ) ||
        !mounted) {
      return;
    }
    try {
      if (await accessKey<bool>('chat:$endpoint', 'remove') != true) {
        throw const ServiceFailure('移除失败');
      }
      if (!mounted) return;
      if (canonical(online.speechDestination.root) == endpoint &&
          !owner.localSemantics) {
        owner.setPreference('speechCleanup', '');
      }
      if (canonical(online.root) == endpoint) {
        owner.setPreference('respondOnline', false);
      }
      Navigator.pop(context);
      owner.notice('密钥已移除');
    } on ServiceFailure catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> save({bool test = true}) async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    final endpoint = canonical(root.text);
    final key = secret.text.trim();
    final name = alias.text.trim();
    var id = model.text.trim();
    if (endpoint == null) {
      setState(() => error = '请填写完整的 HTTPS 接口地址');
      return;
    }
    if (!stored && key.isEmpty || key.isNotEmpty && !validServiceKey(key)) {
      setState(() => error = '请填写有效的 API Key');
      return;
    }
    if ((!test || id.isNotEmpty) && !validModelId(id)) {
      setState(() => error = '请填写有效的模型 ID');
      return;
    }
    // Prevent accidental pasting of a key into an ordinary preference.
    if (resemblesApiKey(name) ||
        (key.isNotEmpty &&
            key.length >= 8 &&
            (endpoint.contains(key) ||
                id.contains(key) ||
                name.contains(key)))) {
      setState(() => error = '请只在 API Key 栏填写密钥');
      return;
    }
    if (widget.voice && key.isNotEmpty && canonical(online.root) == endpoint) {
      try {
        final exists = await accessKey<bool>('chat:$endpoint', 'exists');
        if (exists == null) throw const ServiceFailure('设备密钥库不可用');
        if (exists) {
          if (mounted) setState(() => error = '该地址沿用助手密钥，请留空');
          return;
        }
      } on ServiceFailure catch (e) {
        if (mounted) setState(() => error = e.message);
        return;
      }
    }
    if (!mounted ||
        !owner.mounted ||
        busy ||
        initial != destination ||
        canonical(root.text) != endpoint) {
      return;
    }
    setState(() {
      busy = true;
      reveal = false;
      error = null;
    });
    var probing = false;
    try {
      if (test) {
        final host = Uri.parse(endpoint).host;
        if (!online.enabled(Online.chat) || endpoint != oldRoot) {
          final accepted = await owner.confirmAction(
            '连接 $host？',
            widget.voice
                ? '只请求模型列表，不发送语音和账本。'
                : '向 $endpoint 请求模型列表，不发送账本或对话。成功后启用在线回答。',
            action: '连接',
          );
          if (!mounted || !accepted) return;
          if (!online.enabled(Online.chat)) {
            owner._applyNetwork([Online.chat], true);
          }
        }
        probing = true;
        final models = await online.probeModels(
          endpoint,
          candidate: key.isNotEmpty ? key : null,
        );
        if (!mounted) return;
        probing = false;
        // A platform may restrict the default model by region or account.
        final unavailablePreset =
            const {'glm', 'moonshot', 'qwen'}.contains(vendor) &&
            id == _modelNetworks[vendor] &&
            models.isNotEmpty &&
            !models.contains(id);
        if (id.isEmpty || unavailablePreset) {
          final picked = await owner._pickProviderModel(models, '');
          if (!mounted || picked == null) return;
          id = picked;
          model.text = id;
        }
      }
      if (!mounted || !owner.mounted || initial != destination) return;
      if (key.isNotEmpty &&
          await accessKey<bool>('chat:$endpoint', 'write', key) != true) {
        throw const ServiceFailure('密钥保存失败');
      }
      if (!mounted || !owner.mounted || initial != destination) return;
      final prefs = owner.prefs;
      if (widget.voice) {
        online.selectVoice((
          providerId: vendor,
          root: endpoint,
          title: compatible && name.isNotEmpty ? name : label,
          model: id,
        ));
      } else {
        if (compatible) {
          prefs['provider'] = 'custom';
          prefs['customRoot'] = endpoint;
          if (name.isEmpty) {
            prefs.remove('customName');
          } else {
            prefs['customName'] = name;
          }
        } else if (gemini) {
          prefs['geminiRoot'] = endpoint;
        }
        prefs['model.$vendor'] = id;
        prefs['respondOnline'] = test && online.enabled(Online.chat);
      }
      final ok = await owner.persist(settingsOnly: true);
      if (!mounted) return;
      if (!ok) {
        if (!widget.voice) prefs['respondOnline'] = false;
        setState(() => error = '设备设置保存失败，请重试');
        return;
      }
      secret.clear();
      Navigator.pop(context);
      if (!widget.voice) owner.notice(test ? '连接成功，账本按需授权' : '已保存，在线回答保持关闭');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        canSave = probing;
        error = e is ServiceFailure ? e.message : '保存未完成，请重试';
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget input(
    TextEditingController field,
    String hint,
    String id, {
    int max = 140,
    bool masked = false,
    ValueChanged<String>? changed,
  }) {
    return TextField(
      key: Key('service-input-$id'),
      controller: field,
      enabled: !busy,
      keyboardType: masked ? TextInputType.visiblePassword : TextInputType.text,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      maxLength: max,
      textInputAction: TextInputAction.done,
      obscureText: masked && !reveal,
      style: type(15.2, height: 1.4),
      onChanged:
          changed ??
          (_) {
            if (error != null) setState(() => error = null);
          },
      decoration: InputDecoration(
        filled: true,
        fillColor: context.text.withValues(alpha: context.dark ? .085 : .061),
        counterText: '',
        hintText: hint,
        hintStyle: type(15.1, color: context.secondary),
        border: OutlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(16),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 16,
        ),
        suffixIcon: masked
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    onPressed: busy
                        ? null
                        : () => setState(() => reveal = !reveal),
                    tooltip: reveal ? '隐藏密钥' : '显示密钥',
                    icon: Icon(
                      reveal
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 19,
                      color: context.secondary,
                    ),
                  ),
                  IconButton(
                    onPressed: busy ? null : paste,
                    tooltip: '粘贴',
                    icon: Icon(
                      Icons.content_paste_rounded,
                      size: 19,
                      color: context.secondary,
                    ),
                  ),
                ],
              )
            : null,
      ),
    );
  }

  Widget preset(String id) {
    final selected = canonical(root.text) == providers[id]!.root;
    return Semantics(
      selected: selected,
      button: true,
      child: GestureDetector(
        onTap: () => chooseEndpoint(id),
        key: Key('preset-$id'),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 170),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected
                ? context.text
                : context.text.withValues(alpha: context.dark ? .08 : .063),
            borderRadius: BorderRadius.circular(24),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Text(
            providers[id]!.label,
            style: type(
              13.5,
              color: selected ? context.surface : context.text,
              weight: semibold,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detail = widget.voice
        ? context.english
              ? 'Only the transcript is shared. Keys stay on this device.'
              : '只发送转写文字，密钥保存在本机。'
        : compatible
        ? '选择平台即可填入地址和模型，也可以填写兼容接口。密钥保存在本机，只用于当前地址。模型可用性取决于你的账户。'
        : gemini
        ? '在 Google AI Studio（aistudio.google.com）创建 API Key，复制后粘贴到这里。密钥只保存在本机，不随账本导出。'
        : '使用 ${Uri.tryParse(oldRoot)?.host ?? label} 的 API Key。密钥仅保存在本机。';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xff5270dc).withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.auto_awesome_outlined,
                  color: Color(0xff526ce2),
                  size: 23,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: fitText(
                  '接入 ${presetLabel ?? label}',
                  type(20.5, weight: FontWeight.w800),
                  alignment: Alignment.centerLeft,
                ),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Text(
            detail,
            style: type(14.2, color: context.secondary, height: 1.53),
          ),
          if (compatible) ...[
            const SizedBox(height: 13),
            Text(
              '常用平台一键预设',
              style: type(13.3, color: context.secondary, weight: strong),
            ),
            const SizedBox(height: 9),
            Wrap(
              spacing: 6,
              runSpacing: 8,
              children: [for (final id in _modelNetworks.keys) preset(id)],
            ),
          ],
          const SizedBox(height: 15),
          if (sharesKey)
            Text(
              context.english
                  ? 'Using the assistant’s key for this server'
                  : '该地址沿用助手密钥',
            )
          else
            input(
              secret,
              stored
                  ? '已保存，留空沿用'
                  : compatible
                  ? 'sk-…'
                  : 'API key',
              'token',
              max: 4096,
              masked: true,
            ),
          if (gemini)
            GestureDetector(
              key: const Key('gemini-endpoint'),
              behavior: HitTestBehavior.opaque,
              onTap: busy ? null : () => setState(() => advanced = !advanced),
              child: Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 3),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        '接口地址（用中转时才改）',
                        style: type(
                          13.5,
                          color: context.secondary,
                          weight: semibold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Icon(
                      advanced
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 18,
                      color: context.secondary,
                    ),
                  ],
                ),
              ),
            ),
          if (compatible || advanced) ...[
            const SizedBox(height: 10),
            input(
              root,
              'https://example.com/v1',
              'server',
              max: 350,
              changed: endpointChanged,
            ),
          ],
          if (compatible) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(flex: 3, child: input(model, '模型 ID', 'model')),
                const SizedBox(width: 8),
                Expanded(flex: 2, child: input(alias, '别名', 'alias', max: 35)),
              ],
            ),
          ],
          if (presetLabel != null && error == null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.check_circle_outline_rounded,
                    color: Color(0xff19a15b),
                    size: 17,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '已填入「$presetLabel」的地址和模型，可按需修改。',
                      style: type(13, height: 1.45),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 13),
          Text(
            widget.voice
                ? '仅向 ${Uri.tryParse(root.text)?.host ?? '所填地址'} 请求模型列表'
                : '仅向 ${Uri.tryParse(root.text)?.host ?? '所填地址'} 请求模型列表，不发送账本。测试成功后开启在线回答。',
            style: type(12.6, height: 1.5, color: context.secondary),
          ),
          if (error != null) ...[
            const SizedBox(height: 9),
            Text(error!, style: type(13, height: 1.4, color: context.accent)),
          ],
          const SizedBox(height: 13),
          _ServiceButton(
            '保存并测试',
            save,
            busy: busy,
            key: const Key('test-service'),
          ),
          if (canSave || stored && !sharesKey)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                alignment: WrapAlignment.spaceEvenly,
                children: [
                  if (canSave)
                    TextButton(
                      onPressed: busy ? null : () => save(test: false),
                      child: Text(widget.voice ? '只保存' : '只保存，不在线回答'),
                    ),
                  if (stored && !sharesKey)
                    TextButton(
                      onPressed: busy ? null : remove,
                      child: Text(
                        '移除密钥',
                        style: type(14, color: context.accent),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _DirectModel extends StatefulWidget {
  const _DirectModel({required this.current, required this.stored});
  final String current;
  final bool stored;
  @override
  State<_DirectModel> createState() => _DirectModelState();
}

class _DirectModelState extends State<_DirectModel> {
  late final input = TextEditingController(text: widget.current);
  bool invalid = false;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void select() {
    final id = input.text.trim();
    if (!validModelId(id)) {
      setState(() => invalid = true);
      return;
    }
    Navigator.pop(context, 'id:$id');
  }

  @override
  Widget build(BuildContext context) {
    final fill = context.text.withValues(alpha: context.dark ? .09 : .065);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '选模型',
            textAlign: TextAlign.center,
            style: type(17.5, weight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('custom-model-id'),
                  controller: input,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  textInputAction: TextInputAction.done,
                  maxLength: 140,
                  onSubmitted: (_) => select(),
                  onChanged: (_) {
                    if (invalid) {
                      setState(() => invalid = false);
                    }
                  },
                  style: type(15.1, height: 1.33),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: fill,
                    hintText: '模型 ID',
                    counterText: '',
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: context.text,
                borderRadius: BorderRadius.circular(15),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const Key('custom-model-save'),
                  onTap: select,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 14,
                    ),
                    child: Text(
                      '使用',
                      style: type(14.6, color: context.surface, weight: strong),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 10, 1),
            child: Text(
              invalid
                  ? '请填写有效的模型 ID，密钥请填在 API Key 栏。'
                  : widget.stored
                  ? '可填写模型 ID，或从服务商列表中选择。'
                  : '可直接填写模型 ID，保存密钥后也能获取列表。',
              style: type(
                13.1,
                color: invalid ? context.accent : context.secondary,
                height: 1.42,
              ),
            ),
          ),
          if (widget.stored)
            _ServiceRow(
              '获取模型列表',
              () => Navigator.pop(context, 'online'),
              key: const Key('mode-list'),
              icon: Icons.refresh_rounded,
            ),
        ],
      ),
    );
  }
}

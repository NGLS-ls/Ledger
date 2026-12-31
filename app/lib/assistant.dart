part of 'main.dart';

class _Assistant extends StatefulWidget {
  const _Assistant(this.owner, this.initial);
  final _OverviewState owner;
  final String initial;
  @override
  State<_Assistant> createState() => _AssistantState();
}

class _AssistantState extends State<_Assistant> {
  _OverviewState get owner => widget.owner;
  LedgerBook get book => owner.book;
  final question = TextEditingController();
  final scroll = ScrollController();
  late List<Json> history = [
    if (owner.prefs['rememberChat'] != false)
      ...(book.options['questions'] as List? ?? []).cast<Json>(),
  ];
  late String thread = history.lastOrNull?['conversation'] as String? ?? '';
  Iterable<Json> get threadHistory =>
      history.where((e) => (e['conversation'] ?? '') == thread);
  bool switching = false;
  _ChatGrant? _grant;
  void selectConversation(String id) {
    _grant = null;
    setState(() => thread = id);
    followChat();
  }

  int? _pendingEpoch;
  bool get busy => _pendingEpoch == owner.privacyEpoch.value;
  Json? _pendingChat;
  Json? get pendingChat => busy ? _pendingChat : null;
  void refreshChatSettings() {
    if (!mounted) return;
    _grant = null;
    setState(() {
      if (owner.prefs['rememberChat'] == false ||
          !book.options.containsKey('questions')) {
        history.clear();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.initial.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (useOnline) {
          question.text = widget.initial;
        } else {
          ask(widget.initial);
        }
      });
    }
  }

  @override
  void dispose() {
    question.dispose();
    scroll.dispose();
    super.dispose();
  }

  void save() {
    if (history.length > 100) history.removeRange(0, history.length - 100);
    if (owner.prefs['rememberChat'] == false) return;
    book.options['questions'] = List<Json>.of(history);
    unawaited(owner.persist());
  }

  Future<void> chooseEffort() async {
    await owner.pickEffort();
    if (mounted) setState(() {});
  }

  bool get useOnline =>
      owner.online.enabled(Online.chat) && owner.prefs['respondOnline'] == true;
  void followChat() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      if (owner.reduce) {
        scroll.jumpTo(0);
      } else {
        scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 230),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> ask(String value) async {
    final text = value.trim();
    if (!mounted || busy || text.isEmpty || owner.hidden) return;
    if (resemblesApiKey(text)) {
      owner.notice(const SecretInPrompt().message);
      return;
    }
    final initialBook = book, epoch = owner.privacyEpoch.value;
    bool current() =>
        mounted &&
        owner.mounted &&
        identical(book, initialBook) &&
        !owner.hidden &&
        epoch == owner.privacyEpoch.value;
    late final answer = book.answer(text, cached: owner.stats);
    late final local = owner.classic ? classicReply(answer) : answer.text;
    String? response;
    var source = '本机';
    String? audience;
    final original = question.text;
    final request = {'ask': text, 'day': stamp(today), 'time': clockTime()};
    final service = (
      owner.online.providerId,
      owner.online.root,
      owner.online.model,
    );
    final sentThread = thread;
    bool permitted() =>
        current() &&
        useOnline &&
        sentThread == thread &&
        (owner.online.providerId, owner.online.root, owner.online.model) ==
            service;
    setState(() {
      _pendingEpoch = epoch;
      _pendingChat = request;
    });
    if (question.text == original) question.clear();
    followChat();
    try {
      if (useOnline) {
        try {
          final destination = conversationScope(owner.online);
          final plan = await owner.online.planQuestion(
            text,
            book,
            permitted: permitted,
          );
          if (!mounted ||
              !permitted() ||
              ModalRoute.isCurrentOf(context) != true) {
            return;
          }
          if (plan.answer != null) {
            response = plan.answer;
          } else {
            final payload = await owner.approveChatData(
              text,
              plan,
              plan.fields.contains(ChatField.memory)
                  ? conversationTurns(history, sentThread, destination)
                  : const [],
              current: permitted,
              thread: sentThread,
              previous: _grant,
              grant: (g) => _grant = g,
            );
            if (payload == null || !permitted()) {
              if (current() && question.text.isEmpty) question.text = original;
              return;
            }
            if (payload.isNotEmpty) {
              response = await owner.online.answerOnline(
                payload,
                permitted: permitted,
              );
            }
          }
          if (response != null) {
            source = owner.online.title;
            audience = destination;
          }
        } on SecretInPrompt catch (e) {
          if (current()) {
            owner.notice(e.message);
            if (question.text.isEmpty) question.text = original;
          }
          return;
        } on ServiceCancelled {
          return;
        } catch (e) {
          response =
              '${e is ServiceFailure ? e.message : "无法连接服务商"}，已用本机回答。\n$local';
        }
      } else if (owner.classic && !owner.reduce) {
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
      response ??= local;
      if (!current()) return;
      setState(() {
        history.add({
          ...request,
          'conversation': sentThread,
          'audience': ?audience,
          'reply': response,
          'source': source,
          'action': audience == null ? answer.action : '',
          'count': audience == null ? answer.rows.length : 0,
          if (audience == null && answer.rows.length <= 3000)
            'evidence': [
              for (final e in answer.rows) e.planned ? e.occurrenceKey : e.id,
            ],
          if (audience == null && answer.rows.length > 3000) 'long': true,
        });
        save();
      });
      followChat();
    } finally {
      if (mounted && _pendingEpoch == epoch) {
        setState(() {
          _pendingEpoch = null;
          _pendingChat = null;
        });
      }
    }
  }

  Future<void> evidence(Json item) async {
    if (!mounted || owner.hidden) return;
    if (item['long'] == true) {
      await owner.browse('当前匹配', book.answer(item['ask']).rows);
      return;
    }
    final rows = <Entry>[];
    for (final id in (item['evidence'] as List? ?? const []).cast<String>()) {
      if (book.records[id] case final e?) {
        rows.add(e);
        continue;
      }
      final parts = id.split('@');
      if (parts.length != 2) continue;
      final d = parseDate(parts[1]);
      final p = book.plans[parts.first];
      if (d == null || p == null) continue;
      rows.addAll(book.occurrences(p, d, d));
    }
    await owner.browse(
      rows.length == item['count'] ? '相关流水' : '仍在账本中的记录',
      rows,
    );
  }

  Future<void> clear() async {
    if (busy || history.isEmpty) return;
    if (!await owner.confirmAction(
          '清空问答记录？',
          '账本里的记录会保留。',
          action: '清空',
          danger: true,
        ) ||
        !mounted) {
      return;
    }
    setState(() {
      history.clear();
      save();
    });
  }

  Widget bubble(String message, {bool user = false, Json? item}) {
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.fromLTRB(user ? 42 : 0, 0, user ? 0 : 23, 12),
        padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
        decoration: BoxDecoration(
          color: user ? context.text : context.surface,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(22),
            topRight: const Radius.circular(22),
            bottomLeft: Radius.circular(user ? 22 : 6),
            bottomRight: Radius.circular(user ? 6 : 22),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!user && item?['audience'] != null)
              _ChatMarkdown(message)
            else
              Text(
                message,
                style: type(
                  16,
                  height: 1.55,
                  color: user ? context.surface : context.text,
                ),
              ),
            if (item != null &&
                (item['count'] > 0 || item['action'] != '')) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  if (item['count'] > 0)
                    _Button(
                      '查看 ${item['count']} 笔',
                      () => evidence(item),
                      small: true,
                    ),
                  if (item['action'] != '')
                    _Button(
                      item['action'],
                      () => Navigator.pop(context, item['action']),
                      small: true,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (owner.classic) return classicBody(context);
    final hidden = owner.hidden;
    return Scaffold(
      backgroundColor: context.sheet,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              mix(context.sheet, context.accent, context.dark ? .07 : .10),
              context.sheet,
              context.sheet,
            ],
            stops: const [0, .36, 1],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
                child: Row(
                  children: [
                    ActionIcon(
                      Icons.arrow_back_ios_new_rounded,
                      '返回',
                      () => Navigator.pop(context),
                      fill: context.surface,
                      raised: true,
                      size: 19,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('助手', style: type(21, weight: strong)),
                          const SizedBox(height: 1),
                          Text(
                            useOnline
                                ? '${owner.online.title} · 账本按需授权'
                                : '本机问答  ·  不联网',
                            style: type(12.5, color: context.secondary),
                          ),
                        ],
                      ),
                    ),
                    ActionIcon(Icons.tune_rounded, '助手设置', () async {
                      if (busy) return;
                      await owner.assistantSettings(inside: true);
                      refreshChatSettings();
                    }, size: 20),
                    ActionIcon(
                      Icons.delete_outline_rounded,
                      '清空对话',
                      clear,
                      raised: true,
                      fill: context.surface,
                      size: 21,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: hidden
                    ? Center(child: owner.emptyMessage('金额已隐藏，问答记录已收起'))
                    : history.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.fromLTRB(19, 18, 19, 15),
                        children: [
                          bubble('可以问我这月花了多少、哪类开销最大，也可以查账户和预算。'),
                          Text(
                            '对话只存在本机',
                            style: type(12.5, color: context.secondary),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      )
                    : ListView.builder(
                        controller: scroll,
                        reverse: true,
                        itemCount: history.length,
                        padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemBuilder: (ctx, index) {
                          final item = history[history.length - index - 1];
                          return Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                child: Text(
                                  '${item['day'] == stamp(today) ? '今天' : item['day']}  ${item['time']}',
                                  style: type(12, color: ctx.secondary),
                                ),
                              ),
                              bubble(item['ask'], user: true),
                              if (item['source'] != null &&
                                  item['source'] != '本机')
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    item['source'],
                                    style: type(12.5, color: context.secondary),
                                  ),
                                ),
                              bubble(item['reply'], item: item),
                            ],
                          );
                        },
                      ),
              ),
              if (busy && ModalRoute.isCurrentOf(context) == true)
                const LinearProgressIndicator(),
              if (!hidden) ...[
                SizedBox(
                  height: 39,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    children: [
                      for (final prompt in [
                        '这个月花了多少？',
                        '预算还剩多少？',
                        '哪类支出最多？',
                        '还有哪些待扣？',
                        '上个月咖啡花了多少？',
                        '怎么备份？',
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: _Button(
                            prompt,
                            () => ask(prompt),
                            small: true,
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(15, 10, 12, 13),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('assistant-query'),
                          controller: question,
                          textInputAction: TextInputAction.send,
                          maxLength: 500,
                          onSubmitted: ask,
                          minLines: 1,
                          maxLines: 4,
                          style: type(16, height: 1.35),
                          decoration: InputDecoration(
                            hintText: '问问你的账本…',
                            counterText: '',
                            filled: true,
                            fillColor: context.surface,
                            contentPadding: const EdgeInsets.fromLTRB(
                              18,
                              15,
                              16,
                              15,
                            ),
                            border: OutlineInputBorder(
                              borderSide: BorderSide.none,
                              borderRadius: BorderRadius.circular(25),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      ActionIcon(
                        Icons.arrow_upward_rounded,
                        '发送',
                        () => ask(question.text),
                        fg: context.surface,
                        fill: context.text,
                        raised: true,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

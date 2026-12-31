part of 'main.dart';

// Scope grants can cover exact subsets; the wider grant is a separate,
// explicit choice and expires when this chat session ends.
enum _ReadChoice { once, scope, conversation }

class _ChatGrant {
  _ChatGrant(
    this.book,
    this.revision,
    this.epoch,
    this.thread,
    this.destination,
    this.date,
    this.period,
    Set<ChatField> allowed,
    this.details,
    this.limit,
    this.conversation,
  ) : fields = Set.unmodifiable(allowed);
  final LedgerBook book;
  final int revision, epoch;
  final String thread, destination;
  final DateTime date;
  final DaySpan? period;
  final Set<ChatField> fields;
  final ChatDetails? details;
  final int limit;
  final bool conversation;

  bool coversRows(ChatDetails? next) {
    if (next == null) return true;
    final prior = details;
    if (prior == null ||
        (prior.subject != next.subject &&
            (prior.subject.isNotEmpty || prior.rows.length < prior.count)) ||
        prior.count < next.count) {
      return false;
    }
    final seen = prior.rows.toSet();
    if (prior.notes && !next.notes) {
      for (final row in prior.rows) {
        seen.add(row.split(' · 备注：').first);
      }
    }
    return next.rows.every(seen.contains);
  }

  bool covers(_OverviewState owner, String session, ChatRequest request) =>
      identical(book, owner.book) &&
      epoch == owner.privacyEpoch.value &&
      session == thread &&
      destination == conversationScope(owner.online) &&
      (conversation ||
          (revision == book.revision &&
              date == today &&
              fields.containsAll(request.fields) &&
              (request.period == null ||
                  period != null &&
                      period!.contains(request.period!.start) &&
                      period!.contains(request.period!.end))));
}

extension _ChatApproval on _OverviewState {
  bool get alwaysReadChat =>
      online.reviewScope != null &&
      book.options['chat.alwaysRead'] == online.reviewScope;

  Future<void> chooseLedgerAccess(BuildContext ctx) async {
    final scope = online.reviewScope;
    if (scope == null) {
      notice('请先选择服务商和模型');
      return;
    }
    final next = await choice<bool>(ctx.english ? 'Ledger access' : '账本权限', [
      (false, ctx.english ? 'Read only' : '只读'),
      (true, ctx.english ? 'Review changes' : '修改需批准'),
    ], current: online.canPropose);
    if (next == null || !mounted || scope != online.reviewScope) return;
    setPreference('chat.review', next ? scope : '');
  }

  Future<void> toggleAlwaysRead(BuildContext ctx) async {
    final scope = online.reviewScope, target = book;
    if (alwaysReadChat) {
      book.options.remove('chat.alwaysRead');
      await persist();
      return;
    }
    if (scope == null) {
      notice('请先选择服务商和模型');
      return;
    }
    final ok = await confirmAction(
      ctx.english ? 'Always allow access?' : '始终允许读取？',
      ctx.english
          ? '${online.title} can request data from this ledger, including notes and chat history, without asking again. Changes still require approval.'
          : '${online.title} 可按需读取当前账本、备注和本对话记录，不再逐次询问。改账仍需确认。',
      action: ctx.english ? 'Allow' : '允许',
    );
    if (!ok ||
        !mounted ||
        !ctx.mounted ||
        scope != online.reviewScope ||
        !identical(book, target)) {
      return;
    }
    book.options['chat.alwaysRead'] = scope;
    await persist();
  }

  Future<Json?> approveChatData(
    String question,
    ChatRequest request,
    List<String> turns, {
    required bool Function() current,
    required String thread,
    required List<_ChatGrant> previous,
    required ValueChanged<ChatFocus> consulted,
    required String filter,
    required ValueChanged<_ChatGrant?> grant,
  }) async {
    var period = request.period;
    var permission = _ReadChoice.scope;
    final revision = book.revision;
    final service = online.title;
    final destination = conversationScope(online);
    bool valid() =>
        current() &&
        book.revision == revision &&
        destination == conversationScope(online);
    var limit = 100;
    ChatDetails? selection;
    Map<ChatField, Json> read() {
      selection = request.fields.contains(ChatField.details) && period != null
          ? ChatDetails.select(book, filter, stats, period!, limit: limit)
          : null;
      return request.sections(
        book,
        question,
        period,
        stats,
        turns,
        details: selection,
      );
    }

    final grants = previous.reversed.where(
      (g) => g.covers(this, thread, request),
    );
    final broad = grants.where((g) => g.conversation).firstOrNull;
    if (broad != null) limit = broad.limit;
    if (alwaysReadChat) limit = maxChatDetails;
    var sections = read();
    if (sections.isEmpty) return <String, dynamic>{};
    final included = sections.keys.toSet();
    final expanded = <ChatField>{};

    Json payload() {
      final dated = period != null && included.any((field) => field.dated);
      if (dated) consulted(ChatFocus(period!, filter));
      return {
        '问题': question,
        if (dated)
          '期间':
              '${stamp(dateAt(period!.start))} – ${stamp(dateAt(period!.end))}',
        for (final field in included) ...sections[field]!,
      };
    }

    if (!valid()) return null;
    if (alwaysReadChat || broad != null) return payload();
    for (final previous in grants) {
      if (selection != null && limit != previous.limit) {
        limit = previous.limit;
        sections = read();
      }
      if (previous.coversRows(selection)) return payload();
    }
    if (limit != 100) {
      limit = 100;
      sections = read();
    }
    return receiptPanel<Json>(
      (ctx) => watchLedger(
        (ctx) => StatefulBuilder(
          builder: (ctx, refresh) {
            if (!valid()) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: Align(
                  heightFactor: 1,
                  child: _Button(
                    ctx.english ? 'Request cancelled' : '本次请求已取消',
                    () => Navigator.pop(ctx),
                    fill: true,
                  ),
                ),
              );
            }
            Future<void> changePeriod() async {
              final next = await exactRange(period!);
              if (!ctx.mounted || !valid() || next == null) return;
              if (request.fields.contains(ChatField.recurring) &&
                  next.length > 366) {
                notice('周期账单请按一年以内查询');
                return;
              }
              refresh(() {
                period = next;
                sections = read();
              });
            }

            Future<void> chooseLimit(int i) async {
              final number = i < detailLimits.length ? detailLimits[i] : null;
              final value =
                  number ??
                  int.tryParse(
                    await input(
                          ctx.english ? 'Entry limit' : '自定义笔数',
                          initial: limit.toString(),
                          numeric: true,
                          max: 3,
                          hint: '1–$maxChatDetails',
                          check: (v) {
                            final n = int.tryParse(v);
                            return n != null && n >= 1 && n <= maxChatDetails
                                ? null
                                : '1–$maxChatDetails';
                          },
                        ) ??
                        '',
                  );
              if (value == null || !ctx.mounted || !valid()) return;
              refresh(() {
                limit = value;
                sections = read();
              });
            }

            Widget details(Json data) {
              final rows = <Widget>[];
              void pair(String k, String v) {
                rows.add(
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(k, style: type(14, color: ctx.secondary)),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            v,
                            style: type(14, weight: semibold),
                            textAlign: TextAlign.end,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              for (final item in data.entries) {
                final value = item.value;
                if (value is Map) {
                  for (final e in value.entries) {
                    pair(e.key.toString(), e.value.toString());
                  }
                } else if (value is List) {
                  for (final e in value) {
                    rows.add(
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Text(
                          e.toString(),
                          style: type(14, height: 1.42),
                        ),
                      ),
                    );
                  }
                } else {
                  pair(item.key, value.toString());
                }
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (rows.isEmpty)
                      Text('这段时间暂无记录', style: type(14, color: ctx.secondary)),
                    ...rows,
                  ],
                ),
              );
            }

            Widget section(ChatField field) {
              final data = sections[field]!;
              final open = expanded.contains(field);
              final picked = included.contains(field);
              final nested = data.values.firstOrNull;
              final n = nested is List
                  ? nested.length
                  : nested is Map
                  ? nested.length
                  : data.length;
              final unit = switch (field) {
                ChatField.memory => '轮',
                ChatField.details || ChatField.recurring => '笔',
                _ => '项',
              };
              return Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        key: Key('share-${field.name}'),
                        tooltip: '${picked ? '移除' : '包含'}${field.title}',
                        onPressed: () => refresh(() {
                          if (!included.add(field)) included.remove(field);
                          if (permission == _ReadChoice.conversation &&
                              included.length != sections.length) {
                            permission = _ReadChoice.scope;
                          }
                        }),
                        icon: Icon(
                          picked
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked,
                          color: picked ? ctx.link : ctx.secondary,
                          size: 22,
                        ),
                      ),
                      Expanded(
                        child: Semantics(
                          button: true,
                          expanded: open,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            key: Key('preview-${field.name}'),
                            onTap: () => refresh(() {
                              if (!expanded.add(field)) expanded.remove(field);
                            }),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 54),
                              padding: const EdgeInsets.only(right: 12),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: OverflowBar(
                                      alignment: MainAxisAlignment.spaceBetween,
                                      spacing: 8,
                                      overflowSpacing: 3,
                                      overflowAlignment:
                                          OverflowBarAlignment.start,
                                      children: [
                                        Text(
                                          field == ChatField.details &&
                                                  selection?.notes == true
                                              ? '明细与备注'
                                              : field.title,
                                          style: type(16, weight: semibold),
                                        ),
                                        Text(
                                          field == ChatField.details &&
                                                  selection != null
                                              ? selection!.label
                                              : '$n $unit',
                                          style: type(14, color: ctx.secondary),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  AnimatedRotation(
                                    turns: open ? .5 : 0,
                                    duration: reduce
                                        ? Duration.zero
                                        : const Duration(milliseconds: 180),
                                    child: Icon(
                                      Icons.expand_more_rounded,
                                      color: ctx.secondary,
                                      size: 21,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (open) details(data),
                ],
              );
            }

            return SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _ReceiptGrip(dismissible: true),
                  serviceTitle('$service 请求查看'),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 15),
                      child: Column(
                        children: [
                          if (period != null)
                            _ServiceRow(
                              '日期',
                              changePeriod,
                              value: period!.label,
                              key: const Key('preview-period'),
                            ),
                          _Section.preferences([
                            for (final field in sections.keys) section(field),
                          ], space: 5),
                          if (included.contains(ChatField.details) &&
                              selection != null &&
                              selection!.count > 25)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(0, 5, 0, 10),
                              child: _Segments(
                                [
                                  for (final n in detailLimits)
                                    ctx.english ? '$n' : '$n 笔',
                                  if (detailLimits.contains(limit))
                                    ctx.english ? 'Custom' : '自定义'
                                  else
                                    ctx.english ? '$limit' : '$limit 笔',
                                ],
                                detailLimits.contains(limit)
                                    ? detailLimits.indexOf(limit)
                                    : detailLimits.length,
                                chooseLimit,
                                key: const Key('detail-limit'),
                                itemKey: (i) => Key('detail-limit-$i'),
                                reduce: reduce,
                                height: 38,
                                touchHeight: 46,
                              ),
                            ),
                          _Segments(
                            ctx.english
                                ? const ['Once', 'This scope', 'This chat']
                                : const ['仅这次', '当前范围', '本次对话'],
                            permission.index,
                            (i) => refresh(() {
                              permission = _ReadChoice.values[i];
                              if (permission == _ReadChoice.conversation) {
                                included.addAll(sections.keys);
                              }
                            }),
                            itemKey: (i) => Key(
                              const [
                                'share-session',
                                'share-scope',
                                'share-conversation',
                              ][i],
                            ),
                            reduce: reduce,
                            height: 40,
                            touchHeight: 48,
                          ),
                          if (permission == _ReadChoice.conversation)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 5, 4, 0),
                              child: Text(
                                ctx.english
                                    ? 'Read any ledger data needed in this chat.'
                                    : '本次对话可按需读取整个账本',
                                style: type(13, color: ctx.secondary),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: _Button(
                            '本机回答',
                            () {
                              grant(null);
                              Navigator.pop(ctx, <String, dynamic>{});
                            },
                            key: const Key('preview-local'),
                            fill: true,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: _Button(
                            switch (permission) {
                              _ReadChoice.once =>
                                ctx.english ? 'Allow once' : '仅允许一次',
                              _ReadChoice.scope =>
                                ctx.english ? 'Allow scope' : '允许当前范围',
                              _ReadChoice.conversation =>
                                ctx.english ? 'Allow chat' : '允许本次对话',
                            },
                            included.isEmpty
                                ? null
                                : () {
                                    if (!valid()) {
                                      Navigator.pop(ctx);
                                      return;
                                    }
                                    grant(
                                      permission != _ReadChoice.once
                                          ? _ChatGrant(
                                              book,
                                              revision,
                                              privacyEpoch.value,
                                              thread,
                                              conversationScope(online),
                                              today,
                                              period,
                                              included,
                                              included.contains(
                                                    ChatField.details,
                                                  )
                                                  ? selection
                                                  : null,
                                              limit,
                                              permission ==
                                                  _ReadChoice.conversation,
                                            )
                                          : null,
                                    );
                                    Navigator.pop(ctx, payload());
                                  },
                            key: const Key('preview-send'),
                            fill: true,
                            primary: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

part of 'main.dart';

// A session grant is held by the active chat page only. It cannot expand to
// another thread, destination, time period, book revision or new data type.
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
  ) : fields = Set.unmodifiable(allowed);
  final LedgerBook book;
  final int revision, epoch;
  final String thread, destination;
  final DateTime date;
  final DaySpan? period;
  final Set<ChatField> fields;
  final ChatDetails? details;

  bool coversRows(ChatDetails? next) {
    if (next == null) return true;
    final prior = details;
    if (prior == null ||
        prior.subject != next.subject ||
        prior.count < next.count) {
      return false;
    }
    final seen = prior.rows.toSet();
    return next.rows.every(seen.contains);
  }

  bool covers(_OverviewState owner, String conversation, ChatRequest request) =>
      identical(book, owner.book) &&
      revision == book.revision &&
      epoch == owner.privacyEpoch.value &&
      date == today &&
      conversation == thread &&
      destination == conversationScope(owner.online) &&
      fields.containsAll(request.fields) &&
      (request.period == null ||
          period != null &&
              period!.contains(request.period!.start) &&
              period!.contains(request.period!.end));
}

extension _ChatApproval on _OverviewState {
  Future<Json?> approveChatData(
    String question,
    ChatRequest request,
    List<String> turns, {
    required bool Function() current,
    required String thread,
    required _ChatGrant? previous,
    required ValueChanged<_ChatGrant?> grant,
  }) async {
    var period = request.period;
    var remember = true;
    final revision = book.revision;
    final service = online.title;
    final endpoint = Uri.tryParse(online.root)?.host ?? '';
    bool valid() => current() && book.revision == revision;
    var limit = 25;
    ChatDetails? selection;
    Map<ChatField, Json> read() {
      selection = request.fields.contains(ChatField.details) && period != null
          ? ChatDetails.select(book, question, stats, period!, limit: limit)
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

    var sections = read();
    if (sections.isEmpty) return <String, dynamic>{};
    final included = sections.keys.toSet();
    final expanded = <ChatField>{};

    Json payload() => {
      '问题': question,
      if (period != null && included.any((field) => field.dated))
        '期间': '${stamp(dateAt(period!.start))} – ${stamp(dateAt(period!.end))}',
      for (final field in included) ...sections[field]!,
    };
    if (previous != null && previous.covers(this, thread, request) && valid()) {
      final old = previous.details;
      if (old != null && old.rows.length > 25) {
        limit = old.rows.length > 100 ? 300 : 100;
        sections = read();
      }
      if (previous.coversRows(selection)) return payload();
      limit = 25;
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
              refresh(() {
                period = next;
                limit = 25;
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
                ChatField.details => '笔',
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
                                          field.title,
                                          style: type(16, weight: semibold),
                                        ),
                                        Text(
                                          field == ChatField.details &&
                                                  selection != null &&
                                                  n < selection!.count
                                              ? '$n / ${selection!.count} 笔'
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                    child: fitText(
                      '$endpoint · ${online.model}',
                      type(13, color: ctx.secondary),
                    ),
                  ),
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
                          _ServiceRow(
                            '本次对话沿用授权',
                            () => refresh(() => remember = !remember),
                            key: const Key('share-session'),
                            on: remember,
                          ),
                          if (included.contains(ChatField.details) &&
                              selection != null) ...[
                            if (selection!.count > 25)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  12,
                                  2,
                                  12,
                                  8,
                                ),
                                child: _Segments(
                                  [for (final n in detailLimits) '$n 笔'],
                                  detailLimits.indexOf(limit),
                                  (i) => refresh(() {
                                    limit = detailLimits[i];
                                    sections = read();
                                  }),
                                  key: const Key('detail-limit'),
                                  reduce: reduce,
                                  height: 38,
                                ),
                              ),
                            Text(
                              '${selection!.label} · 含商家与金额',
                              style: type(13, color: ctx.secondary),
                            ),
                          ],
                          if (included.contains(ChatField.memory))
                            Text(
                              '历史问答可能包含金额',
                              style: type(13, color: ctx.secondary),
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
                            remember ? '允许本次对话' : '仅允许一次',
                            included.isEmpty
                                ? null
                                : () {
                                    if (!valid()) {
                                      Navigator.pop(ctx);
                                      return;
                                    }
                                    grant(
                                      remember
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

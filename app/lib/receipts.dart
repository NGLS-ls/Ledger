part of 'main.dart';

extension _ClassicReceipts on _OverviewState {
  Future<void> receipt(Entry original) async {
    String current = original.id;
    await surface<void>(
      (context) => StatefulBuilder(
        builder: (ctx, refresh) {
          final e = book.records[current] ?? original;
          final kind = e.transfer
              ? '转账'
              : e.correction
              ? '余额调整'
              : e.income
              ? '收入'
              : '支出';
          final label = book.labelOf(e);
          final date = dateAt(e.day);
          final dateCaption = '${shortDate(date)} ${week(date)} ${e.time}';
          final direction = '${book.nameOf(e.account)} → ${book.nameOf(e.to)}';
          final price = visibleCash(e.raw.abs(), e.unit);
          final foreign = e.unit != book.base;
          final booked = book.postedValue(e);
          final tint = _entryStyle(book, e).$1;
          final meta = e.transfer
              ? direction
              : [
                  label,
                  if (e.account.isNotEmpty) book.nameOf(e.account),
                ].join(' · ');
          final similar = book.all
              .where(
                (v) =>
                    v.flow == e.flow &&
                    // Linked fees, advances and repayments have their own
                    // reversal workflow. Never expose them to direct edits.
                    v.link.isEmpty &&
                    (e.transfer
                        ? (v.account == e.account && v.to == e.to)
                        : (v.title == e.title && !v.correction)),
              )
              .toList();
          String similarTotal() {
            final count = '${similar.length} 笔';
            if (hidden) return count;
            final missing = similar
                .where((row) => book.postedValue(row) == null)
                .length;
            return [
              count,
              if (missing != similar.length)
                book.displayUnits(book.postedTotal(similar)),
              if (missing > 0) '$missing 笔未折合',
              if (similar.any(book.estimatesPosted)) '部分按现价估算',
            ].join(' · ');
          }

          Future<void> update(Future<void> Function() go) async {
            await go();
            if (!mounted || !ctx.mounted) return;
            final after = book.records[current];
            if (after != null && after.advanceId == null) {
              refresh(() {});
            } else {
              Navigator.pop(ctx);
            }
          }

          void changeItem() => update(() => edit(original: e));
          // A booked row survives the details sheet and process death. The
          // action follows its stored occurrence, never the next due date.
          final occurrence = e.occurrence;
          final planned =
              occurrence.isNotEmpty &&
              e.link.isEmpty &&
              book.linked[occurrence] == e.id &&
              book.plans.containsKey(occurrence.split('@').first);
          final action = planned ? '撤销本期' : '删除';
          Future<void> remove() async {
            final source = book;
            final fee = e.transfer ? source.feeOf(e) : null;
            final ok = await showDialog<bool>(
              context: ctx,
              builder: (dialog) => AlertDialog(
                backgroundColor: ctx.dark
                    ? const Color(0xff252529)
                    : ctx.surface,
                title: Text(
                  planned ? '撤销本期入账？' : '删除这笔记录？',
                  style: type(18.5, weight: strong),
                ),
                content: Text(
                  planned
                      ? '计划日期  ${occurrence.split('@').last}\n${fee != null
                            ? '这笔转账和手续费会一起撤回。'
                            : e.transfer
                            ? '转出和到账会一起撤回。'
                            : '只撤回这一笔，其他期次不变。'}'
                      : e.account.isEmpty
                      ? '这笔记录将从账本移除。'
                      : '删除后账户余额会跟着变回去。',
                  style: type(15, color: ctx.secondary, height: 1.5),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: Text('保留', style: type(14.6, color: ctx.link)),
                  ),
                  TextButton(
                    key: const Key('confirm-remove-entry'),
                    onPressed: () => Navigator.pop(dialog, true),
                    child: Text(
                      action,
                      style: type(14.6, color: ctx.accent, weight: strong),
                    ),
                  ),
                ],
              ),
            );
            if (ok != true || !mounted || !ctx.mounted) return;
            if (!identical(source, book) ||
                !identical(source.records[e.id], e) ||
                (e.transfer && !identical(fee, source.feeOf(e))) ||
                (planned && source.linked[occurrence] != e.id)) {
              notice('记录已变化，请重新打开');
              return;
            }
            late Entries removed;
            change(() => removed = source.withdraw(e));
            Navigator.pop(ctx);

            void restore() {
              if (!mounted || !identical(source, book)) return;
              var ok = false;
              change(() => ok = source.reinstate(removed));
              if (!ok) {
                notice('记录已变化，请核对流水');
              } else if (planned) {
                tick();
              }
            }

            if (planned) {
              tick();
              tell('已撤销本期入账', action: restore, label: '恢复');
            } else {
              notice('记录已删除', undo: restore);
            }
          }

          Widget card(String text, String key) {
            final a = book.card(key);
            return _BillLine(
              text,
              book.nameOf(key),
              icon: a == null ? null : _AccountEmblem(a, 19),
            );
          }

          return _BillPage(
            [
              _BillTicket(
                logo: _EntryIcon(book, e, size: 80, large: true),
                title: e.transfer ? kind : e.title,
                subtitle: dateCaption,
                raw: (booked ?? e.raw).abs(),
                code: booked == null ? e.unit : book.base,
                hidden: hidden,
                detail: booked == null
                    ? '未折合'
                    : foreign
                    ? price
                    : e.transfer
                    ? direction
                    : label,
              ),
              _BillStrip(meta, [
                if (!e.correction) ...[
                  (
                    '再记一笔',
                    Icons.repeat_rounded,
                    () => update(() => edit(template: e, date: 0)),
                  ),
                  ('编辑', Icons.edit_outlined, changeItem),
                ],
                (
                  action,
                  planned ? Icons.undo_rounded : Icons.delete_outline_rounded,
                  remove,
                ),
              ]),
              _BillBlock([
                _BillLine('金额', e.correction ? e.amount(hidden) : price),
                _BillLine('类型', kind),
                if (e.counts) _BillLine('分类', label),
                if (e.account.isNotEmpty)
                  card(e.transfer ? '转出' : '账户', e.account),
                if (e.transfer) ...[
                  card('转入', e.to),
                  _BillLine('到账', visibleCash(e.received, e.targetUnit)),
                  if (!hidden && e.unit != e.targetUnit && e.raw != 0)
                    _BillLine(
                      '成交汇率',
                      e.dealRate?.caption ??
                          '1 ${e.unit} ≈ ${(e.received / e.raw * math.pow(10, places(e.unit) - places(e.targetUnit))).toStringAsPrecision(7)} ${e.targetUnit}',
                    ),
                ],
                if (book.feeOf(e) case final fee?)
                  _BillLine('手续费', visibleCash(fee.raw, fee.unit)),
                if (foreign)
                  _BillLine(
                    !hidden && booked != null && book.estimatesPosted(e)
                        ? '按现价估算'
                        : '折合',
                    booked == null
                        ? '未折合'
                        : visibleCash(booked.abs(), book.base),
                  ),
                if (e.billPrice case final price?)
                  _BillLine('账单原价', visibleCash(price.raw, price.unit)),
                _BillLine('时间', '${date.year}年$dateCaption'),
                if (e.note.isNotEmpty) _BillLine('备注', e.note),
                if (e.occurrence.isNotEmpty)
                  _BillLine('计划日期', e.occurrence.split('@').last),
                if (!e.transfer && !e.correction && e.title.trim().isNotEmpty)
                  titleMarkRow(e.title),
              ]),
              if (similar.length > 1) ...[
                _BillHeading(e.transfer ? '同样的转账' : e.title, similarTotal()),
                SizedBox(
                  height: 132,
                  child: ListView.separated(
                    key: ValueKey('similar-$current'),
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    clipBehavior: Clip.none,
                    itemCount: similar.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (ctx, i) {
                      final item = similar[i];
                      final selected = item.id == current;
                      return GestureDetector(
                        onTap: selected
                            ? null
                            : () {
                                tick();
                                refresh(() => current = item.id);
                              },
                        child: PhysicalShape(
                          elevation: 3,
                          shadowColor: Colors.black.withValues(alpha: .11),
                          color: selected ? ctx.sheet : ctx.surface,
                          clipper: const _ReceiptMiniCut(),
                          clipBehavior: Clip.antiAlias,
                          child: SizedBox(
                            width: 103,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: Column(
                                children: [
                                  const SizedBox(height: 15),
                                  fitText(
                                    item.day == 0
                                        ? '今天'
                                        : shortDate(dateAt(item.day)),
                                    type(14, weight: strong),
                                  ),
                                  const SizedBox(height: 4),
                                  fitText(
                                    selected ? '这一笔' : item.time,
                                    type(12, color: ctx.secondary),
                                  ),
                                  const SizedBox(height: 13),
                                  fitText(
                                    visibleCash(item.raw.abs(), item.unit),
                                    type(16.5, weight: strong),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
              if (book.canAdvance(e)) ...[
                const SizedBox(height: 15),
                _Button(
                  '标为垫付',
                  () => update(() => newDebt(advance: e)),
                  fill: true,
                  icon: Icons.receipt_outlined,
                ),
              ],
            ],
            tint: tint,
            edit: e.correction ? null : changeItem,
          );
        },
      ),
      routeName: 'receipt',
    );
  }
}

class _ReceiptMiniCut extends CustomClipper<Path> {
  const _ReceiptMiniCut();
  @override
  Path getClip(Size s) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(20)),
      );
    for (final x in [0.0, s.width]) {
      path.addOval(
        Rect.fromCircle(center: Offset(x, s.height * .43), radius: 7.5),
      );
    }
    return path;
  }

  @override
  bool shouldReclip(_ReceiptMiniCut old) => false;
}

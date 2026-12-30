part of 'main.dart';

/// Budgets are allocated over a calendar month or the configured week.
/// A 14-day selection, for example, never becomes an arbitrary new budget.
extension _StudioAllowance on _StatementPageState {
  Widget monthBreakdown(DaySpan days) {
    final a = dateAt(days.start), b = dateAt(days.end);
    final count = (b.year - a.year) * 12 + b.month - a.month + 1;
    final limit = book.inBase(book.budget);
    SpendingIndex stats() => host.stats.forBook(book);
    Widget period(int i) {
      final month = monthOf(days.start, i);
      final start = math.max(dayOffset(month), days.start);
      final end = math.min(
        dayOffset(DateTime(month.year, month.month + 1, 0)),
        days.end,
      );
      final span = DaySpan(start, end);
      final paid = stats().sum(span, 0);
      final prices = stats().coverage(span, flow: Flow.expense);
      return action(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: fitText(
                      span.label,
                      type(13.5, color: quiet),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: fitText(
                      limit > 0
                          ? '${prices.describe(money(paid))}  /  ${money(limit)}'
                          : prices.describe(money(paid)),
                      type(
                        14.2,
                        weight: semibold,
                        color: limit > 0 && paid > limit
                            ? warning
                            : context.text,
                      ),
                      alignment: Alignment.centerRight,
                    ),
                  ),
                  next(),
                ],
              ),
              if (limit > 0 && prices.missing == 0) ...[
                const SizedBox(height: 7),
                track(paid / limit, paid > limit ? warning : context.link, 5),
              ],
            ],
          ),
        ),
        () => detailSheet(
          '${span.label} · 支出',
          () => host.stats.rows(span, flow: Flow.expense),
        ),
        key: 'g-period-budget-$i',
      );
    }

    void expand() {
      host.tick();
      sheet<void>(
        (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            sheetHead('分月支出', stats().sum(days, 0)),
            Flexible(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 25),
                itemCount: count,
                shrinkWrap: true,
                itemBuilder: (ctx, i) => period(i),
              ),
            ),
          ],
        ),
      );
    }

    return this.paper(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: fitText(
                  '分月支出',
                  type(17, weight: strong, color: context.text),
                  alignment: Alignment.centerLeft,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                flex: 2,
                child: fitText(
                  limit > 0 ? '区间已用 / 月预算' : '区间已用',
                  type(12.7, color: quiet),
                  alignment: Alignment.centerRight,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (int i = 0; i < math.min(count, 3); i++) period(i),
          if (count > 3) more('全部 $count 个月', expand, key: 'g-all-months'),
        ],
      ),
      key: 'g-month-split',
      pad: const EdgeInsets.fromLTRB(17, 15, 15, 9),
    );
  }

  Widget studioBudget() {
    final chosen = window.span;
    final d = chosen.contains(0) ? 0 : chosen.end;
    final crossing = monthOf(chosen.start) != monthOf(chosen.end);
    final weekly =
        window.chosenPeriod == Period.week || report.period == Period.week;
    final month = book.postedBudget(anchor: d);
    final week = book.postedBudget(weekly: true, anchor: d);
    final caps = book.categories
        .where((c) => (book.caps[c.id] ?? 0) > 0)
        .toList();
    final paid = caps.isEmpty || hidden
        ? const <String, int>{}
        : book.allocations(month.span, posted: true);
    final monthStart = dateAt(month.span.start);
    final monthName = monthStart.year == today.year
        ? '${monthStart.month}月'
        : '${monthStart.year}年${monthStart.month}月';

    Widget row(String label, int value, {Color? color, bool big = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Flexible(
                flex: 4,
                child: fitText(
                  label,
                  type(
                    big ? 14 : 13,
                    color: color ?? quiet,
                    weight: big ? strong : semibold,
                  ),
                  alignment: Alignment.centerLeft,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 6,
                child: fitText(
                  money(value),
                  type(
                    big ? 17 : 14,
                    color: color ?? context.text,
                    weight: big ? strong : semibold,
                  ),
                  alignment: Alignment.centerRight,
                ),
              ),
            ],
          ),
        );
    Widget card(BudgetStatus status, bool byWeek) {
      final title = byWeek ? '每周预算' : '$monthName预算';
      final color = status.over ? warning : tone;
      final key = byWeek ? 'g-week-budget' : 'g-month-budget';
      final perDay = status.perDay;
      void edit() => host.budgetPage(weekly: byWeek);
      final prices = host.stats
          .forBook(book)
          .coverage(status.span, flow: Flow.expense);
      final ratio = status.ratio;
      final label = ratio < 10 ? '${(ratio * 100).round()}%' : '>999%';
      return this.paper(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: fitText(
                    title,
                    type(18, weight: strong),
                    alignment: Alignment.centerLeft,
                  ),
                ),
                const SizedBox(width: 8),
                _SoftAction(
                  status.enabled ? '调整' : '设置',
                  edit,
                  key: Key('$key-edit'),
                ),
              ],
            ),
            if (hidden)
              maskedChart()
            else ...[
              Row(
                children: [
                  Expanded(
                    child: fitText(
                      status.span.label,
                      type(13, color: quiet),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  if (!byWeek && book.statementDay != 1)
                    Flexible(
                      child: fitText(
                        '自然月',
                        type(12.5, color: quiet),
                        alignment: Alignment.centerRight,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              if (!prices.exact)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(prices.note, style: type(13, color: quiet)),
                ),
              if (!status.enabled || prices.missing > 0)
                action(
                  Row(
                    children: [
                      Expanded(
                        child: fitText(
                          prices.missing > 0 ? '已折合支出' : '已支出',
                          type(14, color: quiet),
                          alignment: Alignment.centerLeft,
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: fitText(
                          money(status.spent),
                          type(18, color: context.text, weight: strong),
                          alignment: Alignment.centerRight,
                        ),
                      ),
                      const SizedBox(width: 5),
                      next(),
                    ],
                  ),
                  edit,
                )
              else
                action(
                  LayoutBuilder(
                    builder: (ctx, box) {
                      final size = (box.maxWidth * .328).clamp(76.0, 119.0);
                      final reading = SizedBox.square(
                        dimension: size,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: still ? ratio : 0, end: ratio),
                          duration: Duration(milliseconds: still ? 0 : 470),
                          curve: Curves.easeOutQuart,
                          builder: (ctx, t, _) => CustomPaint(
                            painter: _AllowanceArc(color, outline, t),
                            child: Center(
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: size * .14,
                                ),
                                child: fitText(
                                  label,
                                  type(
                                    21,
                                    color: color,
                                    weight: strong,
                                    spacing: -.4,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                      return Row(
                        children: [
                          reading,
                          SizedBox(width: box.maxWidth < 300 ? 12 : 21),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                row('总额', status.limit),
                                row('已用', status.spent),
                                row(
                                  status.over ? '超出' : '剩余',
                                  status.left.abs(),
                                  color: color,
                                  big: true,
                                ),
                                if (perDay != null &&
                                    perDay > 0 &&
                                    status.span.contains(0))
                                  row('每天可用', perDay),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  edit,
                  key: '$key-values',
                ),
            ],
          ],
        ),
        key: key,
        pad: const EdgeInsets.fromLTRB(17, 7, 16, 16),
      );
    }

    Widget category(Category c) {
      final limit = book.inBase(book.caps[c.id]!);
      final used = paid[c.id] ?? 0;
      final over = used > limit;
      return action(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: fitText(
                      c.name,
                      type(14.3, weight: strong),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: fitText(
                      '${money(used)}  /  ${money(limit)}',
                      type(
                        13.5,
                        color: over ? warning : quiet,
                        weight: semibold,
                      ),
                      alignment: Alignment.centerRight,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              track(limit == 0 ? 0 : used / limit, over ? warning : tone, 7),
              if (over)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: fitText(
                    '超出 ${money(used - limit)}',
                    type(12.7, color: warning),
                    alignment: Alignment.centerRight,
                  ),
                ),
            ],
          ),
        ),
        host.classicCategoryBudgets,
        key: 'g-cap-${c.id}',
      );
    }

    return Column(
      children: [
        if (crossing && !hidden) monthBreakdown(chosen),
        card(weekly ? week : month, weekly),
        if (!hidden)
          this.paper(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: fitText(
                        '$monthName分类预算',
                        type(17, color: context.text, weight: strong),
                        alignment: Alignment.centerLeft,
                      ),
                    ),
                    _SoftAction(
                      caps.isEmpty ? '设置' : '调整',
                      host.classicCategoryBudgets,
                      key: const Key('g-cap-edit'),
                    ),
                  ],
                ),
                if (caps.isNotEmpty) ...[
                  row('已分配', book.inBase(book.budget - book.unallocated)),
                  if (book.budget > 0)
                    row(
                      book.unallocated < 0 ? '超分配' : '未分配',
                      book.inBase(book.unallocated.abs()),
                      color: book.unallocated < 0 ? warning : null,
                    ),
                  const SizedBox(height: 10),
                  rule(),
                ],
                for (final c in caps.take(6)) category(c),
                if (caps.length > 6)
                  more('全部 ${caps.length} 项', host.classicCategoryBudgets),
              ],
            ),
            pad: EdgeInsets.fromLTRB(17, 7, 16, caps.isEmpty ? 7 : 12),
            key: 'g-categories-budget',
          ),
        card(weekly ? month : week, !weekly),
      ],
    );
  }
}

class _AllowanceArc extends CustomPainter {
  const _AllowanceArc(this.active, this.background, this.value);
  final Color active, background;
  final double value;
  @override
  void paint(Canvas c, Size size) {
    final center = size.center(Offset.zero), radius = size.shortestSide * .433;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * .222
      ..color = background
      ..strokeCap = StrokeCap.round;
    c.drawCircle(center, radius, pen);
    if (value <= 0) return;
    c.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      unit(value) * math.pi * 2,
      false,
      pen..color = active,
    );
    if (value > 1) {
      c.drawArc(
        Rect.fromCircle(center: center, radius: radius * .78),
        -math.pi / 2,
        unit(value - 1) * math.pi * 2,
        false,
        pen..strokeWidth = radius * .09,
      );
    }
  }

  @override
  bool shouldRepaint(_AllowanceArc old) =>
      value != old.value ||
      active != old.active ||
      background != old.background;
}

part of 'main.dart';

extension _ClassicMetrics on _OverviewState {
  Future<_Indicator?> classicPickMini(
    int side,
    _Indicator selected,
    _Indicator paired,
  ) {
    final accounts = book.position(),
        month = Period.month.at(0),
        week = book.rangeFor(Period.week);
    final upcoming = book.scheduledExpense(0, 29, target: book.base);
    final financials = stats.forBook(book);
    String total(int n) => book.displayUnits(n, compact: true);
    final choices = [
      (
        _Indicator.week,
        '本周支出',
        '这一周每天花了多少',
        total(financials.sum(week, 0)),
        const Color(0xff5a5ed7),
      ),
      (
        _Indicator.net,
        '净资产',
        '余额不够时显示账单缺口',
        cash(accounts.net, book.base),
        const Color(0xff197efa),
      ),
      (
        _Indicator.balance,
        '本月结余',
        '这个月的收入减支出',
        total(financials.net(month)),
        const Color(0xff15864d),
      ),
      (
        _Indicator.due,
        '近期账单',
        '30 天内要扣的周期账单',
        total(upcoming),
        const Color(0xffbc4e2c),
      ),
      (
        _Indicator.debts,
        '还要还',
        '信用卡和欠款一共多少',
        cash(accounts.debts, book.base),
        const Color(0xffd45128),
      ),
    ];
    return receiptPanel<_Indicator>(
      (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(
          children: [
            const _ReceiptGrip(dismissible: true),
            Text(
              '${side == 0 ? '左' : '右'}边这张放什么',
              style: type(18, weight: strong),
            ),
            const SizedBox(height: 12),
            for (final (opt, title, detail, price, tone) in choices)
              Semantics(
                selected: selected == opt,
                button: true,
                child: GestureDetector(
                  key: Key('metric-${opt.name}'),
                  onTap: () {
                    if (ModalRoute.of(ctx)?.isCurrent == true) {
                      Navigator.pop(ctx, opt);
                    }
                  },
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 61),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: selected == opt ? ctx.sheet : null,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        Container(
                          height: 42,
                          width: 42,
                          decoration: BoxDecoration(
                            color: tone.withValues(alpha: ctx.dark ? .22 : .1),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(opt.icon, size: 21, color: tone),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 5,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              fitText(
                                title,
                                type(15.6, weight: strong),
                                alignment: Alignment.centerLeft,
                              ),
                              const SizedBox(height: 2),
                              SizedBox(
                                height: 17,
                                child: fitText(
                                  paired == opt
                                      ? '${side == 0 ? '右' : '左'}边正放着它，选了就对调'
                                      : detail,
                                  type(12.2, color: ctx.secondary),
                                  alignment: Alignment.centerLeft,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          flex: 3,
                          child: fitText(
                            hidden ? '••••' : price,
                            type(14, color: ctx.secondary, weight: semibold),
                            alignment: Alignment.centerRight,
                          ),
                        ),
                        if (selected == opt) ...[
                          const SizedBox(width: 9),
                          Icon(Icons.check_rounded, size: 20, color: ctx.link),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget classicMini(int side, _Indicator id, String label, VoidCallback open) {
    final warning = id == _Indicator.gaps;
    final cards = (warning ? gapCards.keys : book.usable).take(3).toList();
    final ink = warning || id == _Indicator.debts
        ? (context.dark ? const Color(0xffff8856) : const Color(0xffbb400b))
        : id == _Indicator.balance
        ? context.positive
        : context.text;
    final all = book.position();
    final gapFraction = gapCards.isEmpty
        ? 0.0
        : gapTotal() /
              math.max(
                1,
                gapCards.keys.fold<int>(
                  gapTotal(),
                  (n, a) =>
                      n +
                      (book.convert(math.max(0, book.balance(a.id)), a.unit) ??
                          0),
                ),
              );
    final ratio = warning
        ? gapFraction
        : all.assets / (math.max(1, all.assets + all.debts));
    final caption = switch (id) {
      _Indicator.gaps => '${gapCards.length} 张不足',
      _Indicator.net => '${book.usable.length} 个账户',
      _Indicator.due => '30 天内',
      _Indicator.day when weeklyFocus => '本周',
      _Indicator.debts =>
        '${book.obligations.where((a) => a.type.debtLike).length} 笔负债',
      _ => '${today.month}月',
    };
    return GestureDetector(
      key: Key('indicator-$side'),
      onLongPress: () {
        tick();
        pickIndicator(side);
      },
      onTap: open,
      child: Container(
        height: 135,
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
        decoration: BoxDecoration(
          color: context.surface,
          borderRadius: BorderRadius.circular(24),
          boxShadow: classicShadow,
        ),
        child: id == _Indicator.week
            ? _weeklyColumns(label)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (cards.isNotEmpty && (warning || id == _Indicator.net))
                        SizedBox(
                          width: 52,
                          height: 26,
                          child: Stack(
                            children: [
                              for (int i = cards.length - 1; i >= 0; i--)
                                Positioned(
                                  top: 0,
                                  left: i * 10.0,
                                  width: 30,
                                  height: 25,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        colors: [
                                          _plastics[cards[i].style %
                                                  _plastics.length]
                                              .$1,
                                          _plastics[cards[i].style %
                                                  _plastics.length]
                                              .$2,
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(5.5),
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 1.2,
                                      ),
                                      boxShadow: classicShadow,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        )
                      else
                        Icon(id.icon, size: 23, color: ink),
                      const SizedBox(width: 6),
                      Expanded(
                        child: fitText(
                          caption,
                          type(12.4, color: context.secondary),
                          alignment: Alignment.centerRight,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  SizedBox(
                    height: 17,
                    child: fitText(
                      id == _Indicator.due ? '近期账单' : id.title,
                      type(12.4, color: context.secondary),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  SizedBox(
                    height: 30,
                    child: warning
                        ? Amount(
                            book.inBase(gapTotal()),
                            unit: book.base,
                            hidden: hidden,
                            align: Alignment.centerLeft,
                            size: 25,
                            color: ink,
                          )
                        : fitText(
                            label,
                            type(23, color: ink, weight: strong),
                            alignment: Alignment.centerLeft,
                          ),
                  ),
                  const SizedBox(height: 7),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      minHeight: 6,
                      value: hidden ? 0 : unit(ratio),
                      color: ink.withValues(alpha: .79),
                      backgroundColor: context.text.withValues(alpha: .09),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _weeklyColumns(String label) {
    final week = book.rangeFor(Period.week);
    final days = book.trend(week, stats.forBook(book), target: book.base);
    final peak = days.fold<int>(1, (n, e) => math.max(n, e.paid + e.due));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('本周', style: type(12.6, color: context.secondary)),
            const SizedBox(width: 6),
            Expanded(
              child: fitText(
                label,
                type(14, weight: strong),
                alignment: Alignment.centerRight,
              ),
            ),
          ],
        ),
        const SizedBox(height: 9),
        Expanded(
          child: Row(
            children: [
              for (final d in days)
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: SizedBox(
                          width: 9,
                          child: CustomPaint(
                            painter: _DayLevel(
                              hidden ? 0 : d.paid / peak,
                              hidden ? 0 : d.due / peak,
                              context.dark,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        height: 13,
                        child: fitText(
                          d.label,
                          type(
                            11.1,
                            weight: d.range.start == 0
                                ? strong
                                : FontWeight.w500,
                            color: d.range.start == 0
                                ? context.text
                                : context.secondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DayLevel extends CustomPainter {
  const _DayLevel(this.actual, this.plan, this.dark);
  final double actual, plan;
  final bool dark;
  @override
  void paint(Canvas c, Size size) {
    final w = size.width,
        h = size.height,
        blue = dark ? const Color(0xff8387ff) : const Color(0xff585dda);
    final full = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(w / 2),
    );
    c.drawRRect(
      full,
      Paint()..color = dark ? const Color(0xff3b3b41) : const Color(0xfff4f4f6),
    );
    final paid = actual == 0 ? 0.0 : math.min(h, math.max(4.0, h * actual));
    if (plan > 0) {
      c.save();
      final top = math.max(0.0, h - paid - math.max(4.0, plan * h));
      final clip = RRect.fromRectAndRadius(
        Rect.fromLTRB(0, top, w, h - paid),
        Radius.circular(w / 2),
      );
      c.clipRRect(clip);
      final strokes = Paint()
        ..color = dark ? const Color(0xff93b3ff) : const Color(0xff3c80ff)
        ..strokeWidth = 2;
      for (double y = h - paid + w; y >= top; y -= 4) {
        c.drawLine(Offset(0, y), Offset(w, y - w), strokes);
      }
      c.restore();
    }
    if (paid > 0) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(0, h - paid, w, h),
          Radius.circular(w / 2),
        ),
        Paint()..color = blue,
      );
    }
  }

  @override
  bool shouldRepaint(_DayLevel old) =>
      actual != old.actual || plan != old.plan || dark != old.dark;
}

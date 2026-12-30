part of 'main.dart';

/// A receipt and the statement below it have independent dates. The
/// statement delegates to the same range and posted prices as the report.
extension _StudioSummary on _OverviewState {
  Widget studioTotals(DaySpan span, int paid, int income, int balance) {
    final b = book;
    final natural = b.statementDay == 1;
    final monthName = month.year == today.year
        ? '${month.month}月'
        : '${month.year}年${month.month}月';
    final caption = natural ? '$monthName支出' : '${span.label}  支出';
    Widget metric(String name, int n, Flow flow) {
      final net = name == '结余';
      final color = net ? context.text : context.positive;
      return Semantics(
        button: true,
        child: GestureDetector(
          key: Key(net ? 'summary-net' : 'summary-income'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            report(flow);
            if (net) window.net = true;
          },
          child: SizedBox(
            height: 40,
            child: Row(
              children: [
                Text(name, style: type(13, color: context.secondary)),
                const SizedBox(width: 8),
                Expanded(
                  child: fitText(
                    hidden
                        ? '••••'
                        : '${!net && n > 0 ? '+' : ''}${b.displayUnits(n)}',
                    type(15.5, weight: semibold, color: color),
                    alignment: Alignment.centerRight,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final title = Row(
      children: [
        Flexible(
          child: Semantics(
            button: true,
            child: GestureDetector(
              key: const Key('summary-period'),
              behavior: HitTestBehavior.opaque,
              onTap: pickMonth,
              child: SizedBox(
                height: 38,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: fitText(
                        caption,
                        type(14, color: context.secondary, weight: semibold),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.expand_more_rounded,
                      color: context.secondary,
                      size: 17,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: hidden ? '显示全部金额' : '隐藏全部金额',
          child: GestureDetector(
            key: const Key('toggle-amounts'),
            behavior: HitTestBehavior.opaque,
            onTap: () {
              tick();
              change(() => hidden = !hidden);
            },
            child: SizedBox(
              width: 40,
              height: 38,
              child: Icon(
                hidden
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 18,
                color: context.secondary,
              ),
            ),
          ),
        ),
      ],
    );
    final amount = Semantics(
      button: true,
      child: GestureDetector(
        key: const Key('summary-expense'),
        onTap: () => report(Flow.expense),
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: 48,
          child: Amount(
            paid,
            unit: b.base,
            size: 39,
            hidden: hidden,
            align: Alignment.centerLeft,
          ),
        ),
      ),
    );
    final incoming = metric('收入', income, Flow.income);
    final net = metric('结余', balance, Flow.expense);
    final wide =
        MediaQuery.sizeOf(context).width >= 340 &&
        MediaQuery.textScalerOf(context).scale(14) < 18.5 &&
        (natural || MediaQuery.sizeOf(context).width >= 420) &&
        (hidden ||
            [
              paid,
              income,
              balance,
            ].every((v) => b.displayUnits(v).length <= 12));
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(flex: 57, child: Column(children: [title, amount])),
                const SizedBox(width: 14),
                Expanded(flex: 43, child: Column(children: [incoming, net])),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [title, amount, incoming, net],
            ),
    );
  }

  // Budgets have their own calendar boundary, even if the report uses a
  // payday. Show its month so that a shifted statement cannot imply otherwise.
  Widget studioBudgetBand() {
    final period = Period.month.at(dayOffset(month));
    final used = stats.forBook(book).sum(period, 0);
    final limit = book.inBase(book.budget);
    final active = limit > 0, over = limit > 0 && used > limit;
    final prices = stats.forBook(book).coverage(period, flow: Flow.expense);
    final incomplete = prices.missing > 0;
    final fraction = !hidden && active && !incomplete ? used / limit : 0.0;
    final blue = context.link;
    final etched = context.dark
        ? const Color(0xfffaa78e)
        : const Color(0xffb43a22);
    final accent = !hidden && over && !incomplete ? etched : blue;
    final monthLabel =
        '${month.year == today.year ? '' : '${month.year}年'}${month.month}月';
    final left = active
        ? '$monthLabel预算${hidden || incomplete ? '' : '  ${(100 * fraction).round()}%'}'
        : '设置月预算';
    final right = hidden
        ? '••••'
        : !active
        ? ''
        : incomplete
        ? prices.shortNote
        : '${over ? '超出' : '剩余'}  ${prices.describe(book.displayUnits((limit - used).abs()))}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 1, 20, 6),
      child: Semantics(
        button: true,
        child: GestureDetector(
          key: const Key('summary-budget'),
          onTap: budgetPage,
          onLongPress: budget,
          behavior: HitTestBehavior.opaque,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 35,
                child: Row(
                  children: [
                    Expanded(
                      child: fitText(
                        left,
                        type(13, weight: semibold, color: context.secondary),
                        alignment: Alignment.centerLeft,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: fitText(
                        right,
                        type(14, weight: semibold, color: accent),
                        alignment: Alignment.centerRight,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 17,
                      color: context.secondary,
                    ),
                  ],
                ),
              ),
              if (active && !hidden && !incomplete)
                TweenAnimationBuilder<double>(
                  tween: Tween(end: fraction),
                  duration: Duration(milliseconds: reduce ? 0 : 340),
                  curve: Curves.easeOutCubic,
                  builder: (_, progress, _) => CustomPaint(
                    painter: _BudgetLine(progress, context.dark, blue, etched),
                    size: const Size(double.infinity, 8),
                  ),
                ),
              const SizedBox(height: 7),
            ],
          ),
        ),
      ),
    );
  }
}

class _BudgetLine extends CustomPainter {
  const _BudgetLine(this.fraction, this.dark, this.blue, this.red);
  final double fraction;
  final bool dark;
  final Color blue, red;
  @override
  void paint(Canvas c, Size size) {
    final full = Offset.zero & size;
    final radius = Radius.circular(size.height / 2);
    final track = RRect.fromRectAndRadius(full, radius);
    final paint = Paint()
      ..color = dark ? const Color(0xff334052) : const Color(0xffe2e8f0);
    c.drawRRect(track, paint);
    final w = full.width * unit(fraction);
    if (w < .02) return;
    final bar = Rect.fromLTWH(0, 0, w, size.height);
    paint.shader = ui.Gradient.linear(full.centerLeft, full.centerRight, [
      mix(blue, const Color(0xff4f97f0), .46),
      blue,
    ]);
    c.drawRRect(RRect.fromRectAndRadius(bar, radius), paint);
    if (fraction <= 1) return;
    final cut = full.width / fraction;
    c.save();
    c.clipRRect(track);
    paint
      ..shader = null
      ..color = mix(red, Colors.white, .72);
    c.drawRect(Rect.fromLTRB(cut, 0, w, size.height), paint);
    c.clipRect(Rect.fromLTRB(cut, 0, w, size.height));
    paint
      ..color = red
      ..strokeWidth = 1.65;
    for (double x = cut; x < w + size.height; x += 5.0) {
      c.drawLine(Offset(x, 0), Offset(x - size.height, size.height), paint);
    }
    c.restore();
    paint
      ..color = dark ? const Color(0xff151b24) : const Color(0xfffffefc)
      ..strokeWidth = 2;
    c.drawLine(Offset(cut, -1), Offset(cut, size.height + 1), paint);
  }

  @override
  bool shouldRepaint(_BudgetLine old) =>
      fraction != old.fraction ||
      dark != old.dark ||
      blue != old.blue ||
      red != old.red;
}

class _StudioCapital extends StatelessWidget {
  const _StudioCapital({required this.host});
  final _OverviewState host;
  @override
  Widget build(BuildContext context) {
    final book = host.book;
    final sums = book.position();
    final mask = host.hidden;
    final missing = sums.missing;
    final gaps = host.gapCards;
    final noRate = gaps.keys.any((card) => book.rate(card.unit) == null);
    final warm = context.dark
        ? const Color(0xffffaf86)
        : const Color(0xff9c421f);
    Widget field(String label, int value, VoidCallback action) {
      return Semantics(
        button: true,
        child: GestureDetector(
          key: Key('wallet-$label'),
          onTap: action,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            height: 44,
            child: Row(
              children: [
                Text(label, style: type(13, color: context.secondary)),
                const SizedBox(width: 8),
                Expanded(
                  child: fitText(
                    mask ? '••••' : book.displayUnits(value),
                    type(16, weight: semibold, color: context.text),
                    alignment: Alignment.centerLeft,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 1, 22, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (MediaQuery.textScalerOf(context).scale(13) > 17 ||
              book.displayUnits(sums.assets).length > 13 ||
              book.displayUnits(sums.debts).length > 13) ...[
            field('总资产', sums.assets, host.accountsPage),
            field('负债', sums.debts, host.debtPage),
          ] else
            Row(
              children: [
                Expanded(child: field('总资产', sums.assets, host.accountsPage)),
                const SizedBox(width: 12),
                Expanded(child: field('负债', sums.debts, host.debtPage)),
              ],
            ),
          if (missing.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '${missing.join('、')} 未折合',
                style: type(13, color: warm),
              ),
            ),
          if (gaps.isNotEmpty)
            Semantics(
              button: true,
              child: GestureDetector(
                key: const Key('wallet-shortfall'),
                onTap: () => host.cashView(period: 1),
                behavior: HitTestBehavior.opaque,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    color: context.dark
                        ? const Color(0xff382b29)
                        : const Color(0xffffeee2),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 11,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.schedule_rounded, size: 17, color: warm),
                        const SizedBox(width: 8),
                        Expanded(
                          child: fitText(
                            '${gaps.length} 个账户预计不足',
                            type(13, weight: semibold, color: warm),
                            alignment: Alignment.centerLeft,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: fitText(
                            mask
                                ? '••••'
                                : noRate
                                ? '待补报价'
                                : '缺口  ${book.showTotal(host.gapTotal())}',
                            type(14, weight: strong, color: warm),
                            alignment: Alignment.centerRight,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: warm,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

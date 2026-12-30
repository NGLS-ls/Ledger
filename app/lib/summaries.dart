part of 'main.dart';

enum _Indicator {
  week('本周支出', Icons.view_week_outlined),
  net('净资产', Icons.account_balance_wallet_outlined),
  gaps('账单缺口', Icons.credit_card_outlined),
  day('每天可用', Icons.wb_sunny_outlined),
  due('七天待付', Icons.access_time_rounded),
  balance('本月结余', Icons.swap_vert_rounded),
  income('本月收入', Icons.south_west_rounded),
  yearly('今年支出', Icons.calendar_today_outlined),
  debts('还要还', Icons.receipt_long_outlined);

  const _Indicator(this.title, this.icon);
  final String title;
  final IconData icon;
}

extension _Indicators on _OverviewState {
  _Indicator indicatorType(int side) => _Indicator.values.firstWhere(
    (v) => prefs['indicator.$side'] == v.name,
    orElse: () => _Indicator.values[side],
  );

  Future<void> pickIndicator(int side) async {
    final current = indicatorType(side);
    final other = indicatorType(1 - side);
    final selection = classic
        ? await classicPickMini(side, current, other)
        : await panel<_Indicator>(
            side == 0 ? '左边小卡' : '右边小卡',
            (ctx) => _Section([
              for (final opt in _Indicator.values)
                _Option(
                  opt.title,
                  () => Navigator.pop(ctx, opt),
                  icon: opt.icon,
                  value: opt == current
                      ? '已选'
                      : opt == other
                      ? '对调'
                      : '',
                ),
            ]),
          );
    if (selection == null || !mounted || selection == current) return;
    if (other == selection) prefs['indicator.${1 - side}'] = current.name;
    setPreference('indicator.$side', selection.name);
  }

  Widget indicator(int side, BudgetStatus budget) {
    final pref = indicatorType(side);
    final typeId = classic && pref == _Indicator.net && gapCards.isNotEmpty
        ? _Indicator.gaps
        : pref;
    final period = switch (typeId) {
      _Indicator.week => book.rangeFor(Period.week),
      _Indicator.yearly => Period.year.at(0),
      _ => Period.month.at(0),
    };
    bool missing = false;
    String value() {
      if (hidden) return '••••';
      if (typeId == _Indicator.gaps) return book.showTotal(gapTotal());
      if (typeId == _Indicator.debts) {
        return cash(book.position().debts, book.base);
      }
      if (typeId == _Indicator.net) {
        final current = book.position();
        missing = current.missing.isNotEmpty;
        return cash(current.net, book.base);
      }
      if (typeId == _Indicator.day && budget.perDay == null) return '设置预算';
      final amounts = stats.forBook(book);
      final sum = switch (typeId) {
        _Indicator.day =>
          classic ? budget.perDay! : book.inBase(budget.perDay!),
        _Indicator.balance => amounts.net(period),
        _Indicator.income => amounts.sum(period, 1),
        _Indicator.due => book.scheduledExpense(
          0,
          classic ? 29 : 6,
          target: book.base,
        ),
        _ => amounts.sum(period, 0),
      };
      return book.displayUnits(sum);
    }

    final label = value();
    void open() {
      switch (typeId) {
        case _Indicator.day:
          budgetPage(weekly: classic && weeklyFocus);
          return;
        case _Indicator.gaps:
          if (classic && gapCards.isNotEmpty) {
            showAccount(gapCards.keys.first);
            return;
          }
          navigate(4, follow: true);
          return;
        case _Indicator.net:
        case _Indicator.debts:
          navigate(4, follow: true);
          return;
        case _Indicator.due:
          plansPage();
          return;
        default:
          window.reset(
            period.start,
            period.end,
            typeId == _Indicator.income ? Flow.income : Flow.expense,
          );
          navigate(3, follow: true);
      }
    }

    if (classic) {
      return classicMini(
        side,
        typeId,
        label,
        typeId == _Indicator.week ? () => navigate(1, follow: true) : open,
      );
    }
    return GestureDetector(
      key: Key('indicator-$side'),
      onLongPress: () {
        tick();
        pickIndicator(side);
      },
      onTap: open,
      child: Container(
        padding: const EdgeInsets.fromLTRB(13, 12, 12, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: context.surface,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(typeId.icon, size: 16, color: context.secondary),
                const SizedBox(width: 6),
                Expanded(
                  child: fitText(
                    typeId.title,
                    type(13, color: context.secondary),
                    alignment: Alignment.centerLeft,
                  ),
                ),
                if (missing)
                  Icon(
                    Icons.info_outline_rounded,
                    size: 14,
                    color: context.accent,
                  )
                else
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 14,
                    color: context.secondary.withValues(alpha: .63),
                  ),
              ],
            ),
            const SizedBox(height: 7),
            SizedBox(
              height: 25,
              child: fitText(
                label,
                type(20, spacing: -.4, weight: strong),
                alignment: Alignment.centerLeft,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget indicators() {
    final span = Period.month.at(0);
    final b = BudgetStatus(book.budget, stats.sum(span, 0), span);
    final tint = b.over ? context.accent : context.positive;
    return Padding(
      padding: const EdgeInsets.fromLTRB(17, 13, 17, 15),
      child: Column(
        children: [
          if (b.enabled) ...[
            GestureDetector(
              onTap: budgetPage,
              onLongPress: budget,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: hidden ? 0.0 : unit(b.ratio)),
                duration: Duration(milliseconds: reduce || hidden ? 0 : 455),
                curve: Curves.easeOutQuart,
                builder: (ctx, t, child) => CustomPaint(
                  painter: _AllowancePaint(
                    value: hidden ? 0 : t,
                    excess: !hidden && b.over,
                    base: context.surface,
                    tint: hidden ? context.secondary : tint,
                  ),
                  child: child,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 13,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: fitText(
                          hidden ? '本月预算' : '本月已用 ${(b.ratio * 100).round()}%',
                          type(13.5, weight: semibold),
                          alignment: Alignment.centerLeft,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: fitText(
                          hidden
                              ? '••••'
                              : '${b.over ? '超出' : '剩余'} ${book.showTotal(b.left.abs())}',
                          type(
                            14.5,
                            weight: strong,
                            color: hidden ? context.text : tint,
                          ),
                          alignment: Alignment.centerRight,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(child: indicator(0, b)),
              const SizedBox(width: 10),
              Expanded(child: indicator(1, b)),
            ],
          ),
        ],
      ),
    );
  }
}

class _AllowancePaint extends CustomPainter {
  _AllowancePaint({
    required this.value,
    required this.excess,
    required this.base,
    required this.tint,
  });
  final double value;
  final bool excess;
  final Color base, tint;
  @override
  void paint(Canvas c, Size size) {
    final rect = Offset.zero & size;
    final edge = Path()
      ..fillType = PathFillType.evenOdd
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(12)))
      ..addOval(Rect.fromCircle(center: rect.centerLeft, radius: 5))
      ..addOval(Rect.fromCircle(center: rect.centerRight, radius: 5));
    c.save();
    c.clipRRect(RRect.fromRectAndRadius(rect, const Radius.circular(12)));
    c.clipPath(edge);
    c.drawColor(base, BlendMode.srcOver);
    final filled = Rect.fromLTWH(0, 0, value * size.width, size.height);
    c.drawRect(
      filled,
      Paint()
        ..shader = LinearGradient(
          colors: [tint.withValues(alpha: .09), tint.withValues(alpha: .19)],
        ).createShader(rect),
    );
    if (excess) {
      final line = Paint()
        ..color = tint.withValues(alpha: .19)
        ..strokeWidth = 1.6;
      c.clipRect(
        Rect.fromLTWH(size.width * .7, 0, size.width * .3, size.height),
      );
      for (double x = size.width * .7 - size.height; x < size.width; x += 6) {
        c.drawLine(Offset(x, size.height), Offset(x + size.height, 0), line);
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_AllowancePaint old) =>
      old.value != value ||
      old.excess != excess ||
      old.base != base ||
      old.tint != tint;
}

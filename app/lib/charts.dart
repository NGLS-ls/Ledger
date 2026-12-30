part of 'main.dart';

extension _Charts on _OverviewState {
  Widget reportPage() {
    final w = window, span = w.span;
    final all = stats.rows(span);
    final rows = w.net ? all : all.where((e) => e.flow == w.flow).toList();
    final totals = [for (int i = 0; i < 3; i++) stats.sum(span, i)];
    final total = totals[w.view];
    final previous = stats.sum(span.previous, w.view);
    final delta = total - previous;
    final groups = <String, Entries>{};
    if (!w.net) {
      for (final e in rows) {
        final key = switch (w.dimension) {
          0 => book.rootLabel(e),
          1 => e.title,
          _ => book.nameOf(e.account),
        };
        (groups[key] ??= []).add(e);
      }
    }
    final sums = {for (final g in groups.keys) g: groups[g]!.sum(w.flow)};
    final keys = groups.keys.toList()
      ..sort((a, b) => sums[b]!.compareTo(sums[a]!));
    final selected = keys.contains(w.selected) ? w.selected : null;
    final amount = sums[selected] ?? total;
    const names = ['支出', '收入', '结余'];
    final label = selected ?? '总${names[w.view]}';
    final colors = [
      for (int i = 0; i < keys.length; i++)
        if (w.dimension == 0)
          groups[keys[i]]!.first.kind.tone
        else
          _hues[i % _hues.length],
    ];
    void select(String k) {
      tick();
      change(() => w.selected = w.selected == k ? null : k);
    }

    String money(int n) => hidden ? '••••' : book.showTotal(n);
    String ratio(int v) =>
        total <= 0 ? '' : '${(v * 100 / total).toStringAsFixed(1)}%';
    void switchView(int i) {
      tick();
      change(() {
        w.net = i == 2;
        if (!w.net) w.flow = i == 0 ? Flow.expense : Flow.income;
        w.selected = null;
      });
    }

    final prior = span.previous;
    final biggest = rows.fold<Entry?>(
      null,
      (p, e) => p == null || p.fen < e.fen ? e : p,
    );
    final days = rows.map((e) => e.day).toSet().length;
    return page(
      '报告',
      [
        ActionIcon(
          Icons.replay_rounded,
          '恢复区间',
          () => change(() => w.select(w.initial)),
          size: 21,
        ),
        eye(),
      ],
      [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 17),
          child: Row(
            children: [
              for (int i = 0; i < 3; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => switchView(i),
                    key: Key('measure-$i'),
                    child: AnimatedContainer(
                      duration: Duration(milliseconds: reduce ? 0 : 190),
                      padding: const EdgeInsets.symmetric(
                        vertical: 11,
                        horizontal: 8,
                      ),
                      decoration: BoxDecoration(
                        color: i == w.view
                            ? context.surface
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (i == w.view)
                                Padding(
                                  padding: const EdgeInsets.only(right: 5),
                                  child: Icon(
                                    Icons.circle,
                                    size: 6,
                                    color: i == 1
                                        ? context.positive
                                        : context.accent,
                                  ),
                                ),
                              Flexible(
                                child: fitText(
                                  names[i],
                                  type(
                                    13,
                                    color: i == w.view
                                        ? context.text
                                        : context.secondary,
                                    weight: semibold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          SizedBox(
                            height: 25,
                            child: Amount(
                              book.inBase(totals[i]),
                              unit: book.base,
                              size: 20,
                              sign: totals[i] < 0 ? '−' : '',
                              hidden: hidden,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        reportDates(),
        const SizedBox(height: 10),
        if (!w.net) ...[
          group(
            ['分类构成', '商户排名', '账户分布'][w.dimension],
            w.pie ? '圆环图' : '饼图',
            () => change(() => w.pie = !w.pie),
          ),
          if (hidden)
            emptyMessage('金额已隐藏')
          else if (total == 0)
            emptyMessage('这段时间没有${names[w.view]}')
          else ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Expanded(
                    flex: 57,
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: LayoutBuilder(
                        builder: (ctx, box) {
                          final r = box.maxWidth / 2;
                          return GestureDetector(
                            key: const Key('distribution'),
                            behavior: HitTestBehavior.opaque,
                            onTapUp: (e) {
                              final p = e.localPosition - Offset(r, r);
                              if (p.distance > r ||
                                  (!w.pie && p.distance < r * .67)) {
                                change(() => w.selected = null);
                                return;
                              }
                              double value =
                                  ((p.direction + math.pi / 2) /
                                      (2 * math.pi)) %
                                  1 *
                                  total;
                              for (final k in keys) {
                                value -= sums[k]!;
                                if (value <= 0) {
                                  select(k);
                                  break;
                                }
                              }
                            },
                            child: TweenAnimationBuilder<double>(
                              duration: Duration(
                                milliseconds: reduce ? 0 : 320,
                              ),
                              curve: Curves.easeInOutCubicEmphasized,
                              tween: Tween(end: w.pie ? 1.0 : 0.0),
                              builder: (_, v, c) => CustomPaint(
                                painter: _Distribution(
                                  [for (final k in keys) sums[k]! / total],
                                  colors,
                                  keys.indexOf(selected ?? ''),
                                  v,
                                  context.sheet,
                                ),
                                child: Opacity(
                                  opacity: unit(1 - 3 * v),
                                  child: c,
                                ),
                              ),
                              child: Center(
                                child: SizedBox(
                                  width: r * 1.23,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        height: r * .18,
                                        child: fitText(
                                          label,
                                          type(
                                            12,
                                            color: context.secondary,
                                            weight: semibold,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      SizedBox(
                                        height: r * .31,
                                        child: Amount(
                                          book.inBase(amount),
                                          unit: book.base,
                                          size: 23,
                                        ),
                                      ),
                                      if (selected != null)
                                        SizedBox(
                                          height: 17,
                                          child: fitText(
                                            ratio(amount),
                                            type(12, weight: semibold),
                                          ),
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
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 40,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (w.pie) ...[
                          fitText(
                            label,
                            type(
                              13,
                              color: context.secondary,
                              weight: semibold,
                            ),
                          ),
                          fitText(money(amount), type(18, weight: strong)),
                          const SizedBox(height: 8),
                        ],
                        for (
                          int i = 0;
                          i < math.min(keys.length, w.pie ? 3 : 5);
                          i++
                        )
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => select(keys[i]),
                            child: SizedBox(
                              height: 31,
                              child: Row(
                                children: [
                                  Container(
                                    width: 9,
                                    height: 9,
                                    decoration: BoxDecoration(
                                      color: colors[i],
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      keys[i],
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: type(
                                        13,
                                        color:
                                            selected == null ||
                                                selected == keys[i]
                                            ? context.text
                                            : context.secondary,
                                        weight: semibold,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  SizedBox(
                                    width: 45,
                                    child: fitText(
                                      ratio(sums[keys[i]]!),
                                      type(
                                        12.5,
                                        weight: semibold,
                                        color: context.secondary,
                                      ),
                                      alignment: Alignment.centerRight,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 17),
            sections(
              ['分类', '商户', '账户'],
              w.dimension,
              (i) => change(() {
                w.dimension = i;
                w.selected = null;
              }),
            ),
            const SizedBox(height: 11),
            panelPaper(
              Column(
                children: [
                  for (int i = 0; i < math.min(8, keys.length); i++) ...[
                    if (i > 0) _rule(context, indent: 12),
                    _ShareLine(
                      name: keys[i],
                      ratio: sums[keys[i]]! / total,
                      amount: money(sums[keys[i]]!),
                      count: groups[keys[i]]!.length,
                      color: colors[i],
                      selected: selected == keys[i],
                      select: () => select(keys[i]),
                      open: () => browse(keys[i], groups[keys[i]]!),
                    ),
                  ],
                  if (keys.length > 8)
                    Padding(
                      padding: const EdgeInsets.all(9),
                      child: _Button(
                        '查看全部 ${keys.length} 项',
                        () => panel(
                          '全部排名',
                          (ctx) => Column(
                            children: [
                              for (int i = 0; i < keys.length; i++)
                                _ShareLine(
                                  name: keys[i],
                                  ratio: sums[keys[i]]! / total,
                                  amount: money(sums[keys[i]]!),
                                  count: groups[keys[i]]!.length,
                                  color: colors[i],
                                  selected: selected == keys[i],
                                  select: () {
                                    Navigator.pop(ctx);
                                    select(keys[i]);
                                  },
                                  open: () => browse(keys[i], groups[keys[i]]!),
                                ),
                            ],
                          ),
                        ),
                        small: true,
                      ),
                    ),
                ],
              ),
              pad: 6,
            ),
          ],
        ],
        if (!hidden) ...[
          const SizedBox(height: 17),
          group('区间对比', '${rows.length} 笔', () => browse(span.label, rows)),
          panelPaper(
            Column(
              children: [
                for (final item in [(span, total), (prior, previous)])
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => browse(
                      item.$1.label,
                      stats.rows(item.$1, flow: w.net ? null : w.flow),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: fitText(
                              item.$1.label,
                              type(14, color: context.secondary),
                              alignment: Alignment.centerLeft,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 2,
                            child: fitText(
                              money(item.$2),
                              type(16, weight: semibold),
                              alignment: Alignment.centerRight,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 5),
                _rule(context),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: fitText(
                        '${delta == 0
                            ? "与上期持平"
                            : delta > 0
                            ? "比上期多"
                            : "比上期少"}${delta == 0 ? "" : "  ${book.showTotal(delta.abs())}"}',
                        type(15, weight: strong),
                        alignment: Alignment.centerLeft,
                      ),
                    ),
                    if (previous > 0 && delta != 0)
                      fitText(
                        '${delta > 0 ? "+" : ""}${(delta * 100 / previous).toStringAsFixed(1)}%',
                        type(13, weight: semibold),
                      ),
                  ],
                ),
              ],
            ),
          ),
          ...reportDetails(span, rows),
          if (biggest != null) ...[
            const SizedBox(height: 16),
            group('最大一笔', '$days 天有记录', () => browse('区间流水', rows)),
            row(biggest, () => detail(biggest)),
          ],
        ],
      ],
    );
  }
}

const _hues = [
  Color(0xffdc6851),
  Color(0xff389584),
  Color(0xff5678b9),
  Color(0xffde9e48),
  Color(0xffa17abf),
  Color(0xffce6286),
  Color(0xff4f98b1),
  Color(0xff76855a),
];

class _ShareLine extends StatelessWidget {
  const _ShareLine({
    required this.name,
    required this.ratio,
    required this.amount,
    required this.count,
    required this.color,
    required this.selected,
    required this.select,
    required this.open,
  });
  final String name, amount;
  final double ratio;
  final int count;
  final Color color;
  final bool selected;
  final VoidCallback select, open;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      ActionIcon(
        selected ? Icons.check_circle_rounded : Icons.circle,
        '选中$name',
        select,
        fg: color,
        size: selected ? 22 : 13,
      ),
      Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: open,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 12, 9, 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(15, weight: semibold),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: fitText(
                        amount,
                        type(16, weight: strong),
                        alignment: Alignment.centerRight,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 17,
                      color: context.secondary,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        alignment: Alignment.centerLeft,
                        height: 5,
                        decoration: BoxDecoration(
                          color: context.text.withValues(alpha: .06),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: FractionallySizedBox(
                          widthFactor: ratio,
                          child: Container(
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: fitText(
                        '$count 笔   ·   ${(ratio * 100).toStringAsFixed(1)}%',
                        type(12, color: context.secondary),
                        alignment: Alignment.centerRight,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

class _Distribution extends CustomPainter {
  _Distribution(this.shares, this.colors, this.selected, this.t, this.base);
  final List<double> shares;
  final List<Color> colors;
  final int selected;
  final double t;
  final Color base;
  @override
  void paint(Canvas c, Size size) {
    final r = size.shortestSide * .46, center = size.center(Offset.zero);
    double a = -math.pi / 2;
    for (int i = 0; i < shares.length; i++) {
      final sweep = 2 * math.pi * shares[i];
      final gap = shares.length == 1 ? 0.0 : math.min(.027, sweep * .11);
      final color = selected < 0 || i == selected
          ? colors[i]
          : mix(colors[i], base, .65);
      final off = i == selected
          ? Offset.fromDirection(a + sweep / 2, r * .065)
          : Offset.zero;
      final thickness = r * (.284 + .716 * t);
      final rect = Rect.fromCircle(
        center: center + off,
        radius: r - thickness / 2,
      );
      c.drawArc(
        rect,
        a + gap / 2,
        sweep - gap,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = thickness
          ..color = color,
      );
      a += sweep;
    }
  }

  @override
  bool shouldRepaint(_Distribution old) => true;
}

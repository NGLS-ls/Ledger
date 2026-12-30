part of 'main.dart';

extension _StudioCompare on _StatementPageState {
  StudioSeries get series {
    final snapshot = report;
    final old = _analysis;
    if (old == null ||
        old.days != snapshot.span ||
        old.view != window.view ||
        !identical(old.book, book)) {
      return _analysis = StudioSeries(
        book,
        host.stats,
        snapshot.span,
        window.view,
      );
    }
    return old;
  }

  String get direction => _flowNames[window.view];
  Color get tone => window.view == 1 ? context.positive : context.link;
  Color get warning =>
      night ? const Color(0xffffa483) : const Color(0xffb24828);
  String comparisonTitle(int i) => i == 0
      ? '前 ${window.span.length} 天'
      : i == 1
      ? '上月同期'
      : '去年同期';
  String differenceLabel(int n) =>
      hidden ? '••••' : '${n > 0 ? '+' : ''}${book.displayUnits(n)}';
  String changeRate(int delta, int base) {
    if (hidden || base <= 0 || window.net) return '';
    final rate = delta.abs() / base * 100;
    if (rate > 9999) return delta < 0 ? '低于 −9999%' : '超过 9999%';
    if (rate == 0) return '持平';
    if (rate < .1) return '<0.1%';
    return '${delta > 0 ? '+' : '−'}${rate.toStringAsFixed(1)}%';
  }

  String omission(int miss, int estimate) {
    if (hidden) return '';
    return [
      if (miss > 0) '$miss 笔缺价，未计入',
      if (estimate > 0) '$estimate 笔按当前汇率估算',
    ].join(' · ');
  }

  Widget studioCompareLink() {
    if (hidden) {
      return action(
        Center(child: fitText('金额已隐藏', type(13.5, color: quiet))),
        () => host.change(() => host.hidden = false),
        key: 'g-compare-private',
      );
    }
    final r = series, base = r.comparison(window.comparison);
    final delta = base.difference;
    final missing = omission(r.missing, r.estimates);
    final title = missing.isNotEmpty
        ? missing
        : base.previous == null
        ? '无可比区间'
        : '较${comparisonTitle(window.comparison)}';
    final percent = changeRate(delta, base.value);
    final label = base.previous == null || missing.isNotEmpty
        ? '查看详情'
        : base.missing > 0
        ? '上期有缺价'
        : differenceLabel(delta);
    return action(
      Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.only(left: 8, right: 4),
        child: Row(
          children: [
            Expanded(
              child: fitText(
                title,
                type(
                  13,
                  color: missing.isEmpty ? quiet : warning,
                  weight: semibold,
                ),
                alignment: Alignment.centerLeft,
              ),
            ),
            const SizedBox(width: 9),
            Flexible(
              flex: 2,
              child: Align(
                alignment: Alignment.centerRight,
                child: fitText(
                  percent.isNotEmpty && missing.isEmpty && base.missing == 0
                      ? '$label   $percent'
                      : label,
                  type(13.3, color: context.text, weight: semibold),
                  alignment: Alignment.centerRight,
                ),
              ),
            ),
            const SizedBox(width: 3),
            Icon(Icons.chevron_right_rounded, color: quiet, size: 17),
          ],
        ),
      ),
      studioComparison,
      key: 'g-compare',
    );
  }

  Future<void> studioComparison() async {
    host.press();
    await sheet<void>(
      (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final mode = window.comparison,
              s = series,
              base = s.comparison(mode),
              prior = base.previous;
          void show(DaySpan period) {
            detailSheet(
              '${period.label} · $direction',
              () => host.stats.rows(period, flow: s.flow),
              net: window.net,
            );
          }

          Widget row(DaySpan d, int n, int count, String label, String note) =>
              action(
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 6,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            fitText(
                              label,
                              type(15, weight: strong),
                              alignment: Alignment.centerLeft,
                            ),
                            const SizedBox(height: 5),
                            fitText(
                              '${d.label} · ${d.length}天',
                              type(12.8, color: quiet),
                              alignment: Alignment.centerLeft,
                            ),
                            if (!hidden && note.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  note,
                                  style: type(13, color: warning),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        flex: 4,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            fitText(
                              money(n),
                              type(16, weight: strong, color: context.text),
                              alignment: Alignment.centerRight,
                            ),
                            const SizedBox(height: 5),
                            fitText(
                              hidden
                                  ? '••••'
                                  : count == 0
                                  ? '无记录'
                                  : '$count 笔',
                              type(12.5, color: quiet),
                              alignment: Alignment.centerRight,
                            ),
                          ],
                        ),
                      ),
                      if (!hidden) ...[const SizedBox(width: 4), next()],
                    ],
                  ),
                ),
                hidden ? null : () => show(d),
                key: d == s.days ? 'g-compare-current' : 'g-compare-previous',
              );
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 25),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                fitText(
                  '$direction对比',
                  type(22, weight: strong),
                  alignment: Alignment.centerLeft,
                ),
                const SizedBox(height: 15),
                _Segments(
                  const ['上一段', '上月同期', '去年同期'],
                  mode,
                  (i) {
                    if (i == mode) return;
                    configure(() => window.comparison = i);
                    update(() {});
                  },
                  reduce: still,
                  key: const Key('g-compare-modes'),
                ),
                const SizedBox(height: 12),
                row(
                  s.days,
                  s.total,
                  s.rows.length,
                  '本期',
                  omission(s.missing, s.estimates),
                ),
                rule(),
                if (prior != null) ...[
                  row(
                    prior,
                    base.value,
                    base.count,
                    comparisonTitle(mode),
                    omission(base.missing, base.estimates),
                  ),
                  rule(),
                  const SizedBox(height: 16),
                  if (base.missing + s.missing == 0)
                    Row(
                      children: [
                        Text(
                          '差额',
                          style: type(15, color: quiet, weight: semibold),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: fitText(
                            differenceLabel(base.difference),
                            type(22, weight: strong, color: tone),
                            alignment: Alignment.centerRight,
                          ),
                        ),
                      ],
                    )
                  else if (!hidden)
                    Text('区间内缺少报价，暂不比较差额。', style: type(14, color: warning)),
                ] else
                  Padding(
                    padding: const EdgeInsets.only(top: 17),
                    child: Text(
                      '日期重叠或超出范围，换一个对比区间。',
                      style: type(14, color: quiet),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

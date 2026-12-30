part of 'main.dart';

Color _seriesTone(bool night, int index, {bool other = false}) {
  const light = [
    0xff226aca,
    0xff258572,
    0xffd38a36,
    0xff835cb6,
    0xffc85d61,
    0xff507d96,
  ];
  const dark = [
    0xff78b5ff,
    0xff5fd3b9,
    0xffffbb67,
    0xffc8a5f5,
    0xffff9292,
    0xff8abdd5,
  ];
  if (other) return night ? const Color(0xff91a3bc) : const Color(0xff8599b5);
  final palette = night ? dark : light;
  return Color(palette[index % palette.length]);
}

extension _StudioGroups on _StatementPageState {
  Widget quietReport(
    String message, {
    String? command,
    VoidCallback? tap,
    IconData? icon,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 30, 6, 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 28, color: quiet),
            const SizedBox(height: 13),
          ],
          Text(
            message,
            style: type(14.5, color: quiet, height: 1.45),
            textAlign: TextAlign.center,
          ),
          if (command != null && tap != null) ...[
            const SizedBox(height: 12),
            _SoftAction(command, tap),
          ],
        ],
      ),
    );
  }

  Widget maskedChart() => quietReport(
    '金额已隐藏',
    command: '显示金额',
    icon: Icons.visibility_off_outlined,
    tap: () => host.change(() => host.hidden = false),
  );
  void selectGroup(StudioGroup? group, {bool toggle = true}) {
    if (hidden) return;
    final clear = toggle && window.selected == group?.id;
    if (!toggle && window.selected == group?.id) return;
    configure(() {
      window.selected = clear ? null : group?.id;
      window.selectionLabel = clear ? null : group?.name;
    }, save: false);
  }

  String ratioLabel(int value, int total) {
    if (hidden || total <= 0) return '—';
    if (value <= 0) return '0%';
    final r = (100 * value / total).clamp(0.0, 100.0);
    return r < .1
        ? '<0.1%'
        : '${r.toStringAsFixed((r - r.round()).abs() < .05 ? 0 : 1)}%';
  }

  Future<void> openGroup(StudioGroup? group) async {
    if (hidden) return;
    final dimension = window.dimension;
    if (group != null) {
      if (group.aggregate) {
        await remainingGroups();
        return;
      }
      selectGroup(group, toggle: false);
    } else {
      host.tick();
    }
    final label = group?.name ?? direction;
    await detailSheet('$label · ${window.span.label}', () {
      final fresh = series;
      if (group == null) return fresh.rows;
      return fresh
              .groups(dimension)
              .where((g) => g.id == group.id)
              .firstOrNull
              ?.rows ??
          <Entry>[];
    });
  }

  Future<void> remainingGroups({bool all = false}) async {
    final d = window.dimension;
    host.tick();
    await sheet<void>((ctx) {
      if (hidden) return maskedChart();
      final every = series.groups(d);
      final others = visibleStudioGroups(
        book,
        every,
        window.selected,
      ).where((g) => g.aggregate).firstOrNull;
      final groups = all ? every : others?.more ?? <StudioGroup>[];
      final title = ['分类', '商户', '账户'][d];
      final total = series.total;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          sheetHead(
            all ? '全部$title' : '其他$title',
            all ? total : others?.value ?? 0,
            count: all ? series.rows.length : others?.rows.length ?? 0,
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 25),
              itemCount: groups.length,
              itemBuilder: (ctx, i) =>
                  rankRow(groups[i], i, groups.first.value, sub: true),
            ),
          ),
        ],
      );
    });
  }

  Widget rankRow(StudioGroup g, int i, int maxValue, {bool sub = false}) {
    final on = g.id == window.selected;
    final height = MediaQuery.textScalerOf(context).scale(14) / 14;
    final color = on ? tone : _seriesTone(night, i);
    return action(
      Container(
        padding: const EdgeInsets.fromLTRB(7, 11, 6, 10),
        decoration: BoxDecoration(
          color: on
              ? tone.withValues(alpha: night ? .12 : .065)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 24,
                  height: 22,
                  child: fitText(
                    '${i + 1}',
                    type(13, color: quiet, weight: semibold),
                    alignment: Alignment.centerLeft,
                  ),
                ),
                Expanded(
                  flex: 6,
                  child: fitText(
                    g.name,
                    type(15.2, weight: strong),
                    alignment: Alignment.centerLeft,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  flex: 4,
                  child: fitText(
                    money(g.value),
                    type(15.5, weight: strong),
                    alignment: Alignment.centerRight,
                  ),
                ),
                const SizedBox(width: 3),
                next(),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                const SizedBox(width: 24),
                Expanded(
                  child: track(
                    maxValue <= 0 ? 0 : g.value / maxValue,
                    color,
                    6,
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: height > 1.35 ? 94 : 83,
                  child: fitText(
                    '${g.rows.length} 笔  ${ratioLabel(g.value, series.total)}',
                    type(12, color: quiet),
                    alignment: Alignment.centerRight,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      () => openGroup(g),
      hold: () => selectGroup(g),
      key: sub ? 'g-other-$i' : 'g-rank-$i',
    );
  }

  Widget groupSelector() {
    return _Segments(
      const ['分类', '商户', '账户'],
      window.dimension,
      (i) {
        if (window.dimension == i) return;
        configure(() {
          window.dimension = i;
          window.selected = window.selectionLabel = null;
        });
      },
      reduce: still,
      height: 37,
      key: const Key('g-by'),
    );
  }

  Widget groupTitle(bool ranking) {
    final title = '$direction${ranking ? '排名' : '构成'}';
    return Row(
      children: [
        Expanded(
          child: fitText(
            title,
            type(18.3, color: context.text, weight: strong),
            alignment: Alignment.centerLeft,
          ),
        ),
        if (!ranking && !hidden && !window.net)
          action(
            Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    window.pie
                        ? Icons.donut_large_rounded
                        : Icons.pie_chart_outline_rounded,
                    color: context.link,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 46,
                    child: fitText(
                      window.pie ? '圆环图' : '饼图',
                      type(13.3, color: context.link, weight: semibold),
                    ),
                  ),
                ],
              ),
            ),
            () => configure(() => window.pie = !window.pie),
            key: 'g-pie',
            label: window.pie ? '切换为圆环图' : '切换为饼图',
          ),
        if (ranking && !hidden && !window.net)
          _SoftAction(
            '全部',
            () => remainingGroups(all: true),
            key: const Key('g-rank-more'),
          ),
      ],
    );
  }

  Widget studioComposition({required bool ranking}) {
    final result = series;
    final groups = hidden || window.net
        ? <StudioGroup>[]
        : result.groups(window.dimension);
    final selected = window.selected;
    final visible = visibleStudioGroups(book, groups, selected);
    final isMissing = selected != null && !visible.any((g) => g.id == selected);
    return this.paper(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          groupTitle(ranking),
          if (hidden)
            maskedChart()
          else if (window.net)
            quietReport(
              '结余是收入与支出的差额。',
              command: '查看收支趋势',
              tap: () => configure(() => window.section = 0),
            )
          else ...[
            const SizedBox(height: 6),
            groupSelector(),
            if (isMissing) ...[
              const SizedBox(height: 10),
              action(
                Row(
                  children: [
                    Expanded(
                      child: fitText(
                        '这段时间没有「${window.selectionLabel ?? '所选项'}」',
                        type(13.5, color: quiet),
                        alignment: Alignment.centerLeft,
                      ),
                    ),
                    Icon(Icons.close_rounded, size: 19, color: quiet),
                  ],
                ),
                () => selectGroup(null),
                key: 'g-clear-group',
              ),
            ],
            if (result.rows.isEmpty)
              quietReport('这段时间没有$direction')
            else if (result.total <= 0)
              quietReport(
                result.missing > 0 ? '缺少报价，暂时无法计算占比。' : '合计不足最小显示单位。',
                command: '查看流水',
                tap: () => openGroup(null),
              )
            else if (ranking) ...[
              const SizedBox(height: 9),
              for (int i = 0; i < math.min(8, groups.length); i++)
                rankRow(groups[i], i, groups.first.value),
              if (groups.length > 8)
                Center(
                  child: _SoftAction('全部排名', () => remainingGroups(all: true)),
                ),
            ] else ...[
              const SizedBox(height: 11),
              compositionBody(visible),
              if (visible.any((g) => g.aggregate)) ...[
                const SizedBox(height: 4),
                rule(),
                more(
                  '全部${['分类', '商户', '账户'][window.dimension]}  ·  ${groups.length} 项',
                  () => remainingGroups(all: true),
                  key: 'g-all-groups',
                ),
              ],
            ],
            if (result.missing + result.estimates > 0)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  omission(result.missing, result.estimates),
                  style: type(12.7, color: warning),
                ),
              ),
          ],
        ],
      ),
      pad: const EdgeInsets.fromLTRB(16, 9, 16, 13),
      key: 'g-composition',
    );
  }

  Widget compositionBody(List<StudioGroup> groups) {
    final index = groups.indexWhere((g) => g.id == window.selected);
    final chosen = index < 0 ? null : groups[index];
    final shown = chosen?.value ?? series.total;
    final active = chosen?.name ?? direction;
    final represented = groups.fold<int>(0, (a, g) => a + g.value);
    final share = chosen == null
        ? '${series.rows.length} 笔'
        : ratioLabel(shown, series.total);
    final palette = [
      for (int i = 0; i < groups.length; i++)
        _seriesTone(night, i, other: groups[i].aggregate),
    ];
    Widget legend(int i, {required bool wide}) {
      final group = groups[i], on = i == index;
      final fill = palette[i];
      final percent = ratioLabel(group.value, series.total);
      final style = type(
        13.8,
        color: on ? context.link : context.text,
        weight: strong,
      );
      return Semantics(
        selected: on,
        child: action(
          AnimatedContainer(
            duration: Duration(milliseconds: still ? 0 : 145),
            padding: const EdgeInsets.fromLTRB(7, 6, 5, 6),
            decoration: BoxDecoration(
              color: on
                  ? fill.withValues(alpha: night ? .16 : .095)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: fill,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Text(
                              group.name,
                              style: style,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 5),
                          if (wide)
                            Expanded(
                              flex: 2,
                              child: fitText(
                                '${group.rows.length} 笔',
                                type(12.5, color: quiet),
                                alignment: Alignment.centerRight,
                              ),
                            ),
                          if (wide) const SizedBox(width: 8),
                          Flexible(
                            flex: 2,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: fitText(
                                percent,
                                type(13.1, color: quiet, weight: semibold),
                                alignment: Alignment.centerRight,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: fitText(
                              money(group.value),
                              type(
                                12.9,
                                color: on ? context.text : quiet,
                                weight: semibold,
                              ),
                              alignment: Alignment.centerLeft,
                            ),
                          ),
                          if (!wide) ...[
                            const SizedBox(width: 7),
                            Flexible(
                              flex: 2,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: fitText(
                                  '${group.rows.length} 笔',
                                  type(12, color: quiet),
                                  alignment: Alignment.centerRight,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right_rounded, size: 15, color: quiet),
              ],
            ),
          ),
          () => openGroup(group),
          key: 'g-group-$i',
          hold: () => selectGroup(group),
        ),
      );
    }

    Widget caption() => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        fitText(active, type(13, color: quiet, weight: semibold)),
        const SizedBox(height: 4),
        fitText(
          money(shown),
          type(18.7, spacing: -.5, color: context.text, weight: strong),
        ),
        const SizedBox(height: 4),
        fitText(
          share,
          type(13, color: index < 0 ? quiet : palette[index], weight: strong),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (ctx, box) {
        final large = MediaQuery.textScalerOf(ctx).scale(14) > 19.5;
        final column = box.maxWidth < 298 || large;
        final diameter = column
            ? math.min(199.0, box.maxWidth * .79)
            : math.min(186.0, box.maxWidth * .467);
        final dial = SizedBox.square(
          dimension: diameter,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: window.pie ? 0.0 : 1.0),
            duration: Duration(milliseconds: still ? 0 : 290),
            curve: Curves.easeOutCubic,
            builder: (ctx, ring, _) {
              return TweenAnimationBuilder<double>(
                key: ValueKey((window.selected, window.dimension)),
                tween: Tween(begin: 0, end: 1),
                duration: Duration(milliseconds: still ? 0 : 210),
                curve: Curves.easeOutCubic,
                builder: (ctx, u, _) {
                  final painter = _StudioDisk(
                    groups,
                    palette,
                    index,
                    represented,
                    ring,
                    u,
                  );
                  return Semantics(
                    label: '$active，${money(shown)}，$share',
                    button: true,
                    onTap: () => openGroup(chosen),
                    child: GestureDetector(
                      key: const Key('g-wheel'),
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTapUp: (d) {
                        final at = painter.indexAt(d.localPosition, diameter);
                        if (at == -2) {
                          openGroup(chosen);
                        } else if (at >= 0) {
                          selectGroup(groups[at]);
                        }
                      },
                      child: CustomPaint(
                        painter: painter,
                        child: Center(
                          child: ring < .64
                              ? null
                              : ExcludeSemantics(
                                  child: Opacity(
                                    opacity: unit((ring - .64) / .36),
                                    child: SizedBox(
                                      width: diameter * .552,
                                      height: diameter * .51,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: SizedBox(
                                          width: diameter * .552,
                                          child: caption(),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        );
        final wheel = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            dial,
            if (window.pie) ...[
              const SizedBox(height: 7),
              SizedBox(
                width: diameter,
                child: fitText(
                  '$active  ${money(shown)}  $share',
                  type(13, weight: semibold, color: context.text),
                ),
              ),
            ],
          ],
        );
        final list = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < groups.length; i++) legend(i, wide: column),
          ],
        );
        return column
            ? Column(children: [wheel, const SizedBox(height: 9), list])
            : Row(
                children: [
                  wheel,
                  const SizedBox(width: 9),
                  Expanded(child: list),
                ],
              );
      },
    );
  }
}

class _StudioDisk extends CustomPainter {
  const _StudioDisk(
    this.groups,
    this.colors,
    this.selected,
    this.total,
    this.ring,
    this.pop,
  );
  final List<StudioGroup> groups;
  final List<Color> colors;
  final int selected, total;
  final double ring, pop;
  double angle(int i) => total <= 0 ? 0 : math.pi * 2 * groups[i].value / total;
  int indexAt(Offset p, double size) {
    final distance = p - Offset(size / 2, size / 2);
    if (distance.distance > size * .505) return -1;
    if (distance.distance < size * .302 * ring) return -2;
    final theta =
        (math.atan2(distance.dy, distance.dx) + math.pi * .5) % (2 * math.pi);
    var end = 0.0;
    for (int i = 0; i < groups.length; i++) {
      end += angle(i);
      if (theta < end) return i;
    }
    return -1;
  }

  @override
  void paint(Canvas c, Size size) {
    final center = size.center(Offset.zero), width = size.shortestSide;
    final radius = width * .462;
    double a = -math.pi * .5;
    final count = groups.where((g) => g.value > 0).length;
    final paint = Paint();
    for (int i = 0; i < groups.length; i++) {
      final sweep = angle(i);
      if (sweep <= 0) continue;
      final on = i == selected;
      final delta = on ? pop : 0.0;
      final gap = count <= 1 ? 0.0 : math.min(.0165, sweep * .14);
      final eps = math.min(sweep * .17, gap * 1.43);
      final outer = radius + delta * 1.45,
          inner = (width * .32 - delta * 1.7) * ring;
      final t = a + sweep * .5;
      final offset =
          center +
          Offset(math.cos(t), math.sin(t)) * (delta * (count > 1 ? 2.8 : 0.0));
      final path = Path()
        ..arcTo(
          Rect.fromCircle(center: offset, radius: outer),
          a + gap,
          sweep - 2 * gap,
          true,
        );
      if (inner > .02) {
        path.arcTo(
          Rect.fromCircle(center: offset, radius: inner),
          a + sweep - eps,
          -sweep + 2 * eps,
          false,
        );
      } else {
        path.lineTo(offset.dx, offset.dy);
      }
      path.close();
      c.drawPath(
        path,
        paint
          ..color = colors[i].withValues(
            alpha: selected < 0 || on ? 1 : 1 - .53 * pop,
          ),
      );
      a += sweep;
    }
  }

  @override
  bool shouldRepaint(_StudioDisk old) => true;
}

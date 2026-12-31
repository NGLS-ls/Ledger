part of 'main.dart';

extension _GuidedDemo on _OverviewState {
  Future<void> startTour() async {
    if (_tourOpen || !mounted) return;
    _tourOpen = true;
    _dismissTourOffer();
    try {
      await surface<void>(
        (_) => _PracticePage(reduced: reduce, haptics: haptics),
        routeName: 'practice',
      );
    } finally {
      _tourOpen = false;
    }
  }
}

// First run only. The user can go straight to the cashbook or dismiss
// this invitation. It never blocks the first swipe or the dock.
class _TourOffer extends StatelessWidget {
  const _TourOffer({required this.dismiss, required this.open});
  final VoidCallback dismiss, open;
  @override
  Widget build(BuildContext context) {
    final dark = context.dark;
    return Positioned(
      bottom: MediaQuery.paddingOf(context).bottom + 85,
      left: 18,
      right: 18,
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          curve: Curves.easeOutCubic,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 270),
          builder: (_, fraction, child) => Opacity(
            opacity: fraction,
            child: Transform.translate(
              offset: Offset(0, (1 - fraction) * 12),
              child: child,
            ),
          ),
          child: Material(
            elevation: 7,
            shadowColor: const Color(0x55000000),
            color: dark ? const Color(0xfff3f5fb) : const Color(0xff202630),
            borderRadius: BorderRadius.circular(28),
            clipBehavior: Clip.antiAlias,
            child: IconTheme(
              data: IconThemeData(color: dark ? charcoal : Colors.white),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: InkWell(
                      key: const Key('try-tour'),
                      onTap: open,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(17, 13, 6, 13),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.touch_app_outlined, size: 20),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                context.english
                                    ? 'Try a sample entry'
                                    : '用示例账本练一遍',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: type(
                                  15,
                                  weight: strong,
                                  color: dark ? charcoal : Colors.white,
                                ),
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded, size: 20),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('skip-offer'),
                    tooltip: context.english ? 'Dismiss' : '关闭',
                    onPressed: dismiss,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _Lesson {
  ticket(0, 'deck'),
  ruler(0, 'ruler'),
  voice(0, 'tab-2'),
  calendar(1, 'calendar-atlas'),
  graph(3, 'report-trace'),
  wallet(4, 'bank-0'),
  assistant(0, null);

  const _Lesson(this.tab, this.anchor);
  final int tab;
  final String? anchor;
}

// The real pages are mounted over an isolated in-memory book. Forward only
// the gesture being taught. A long press must never reach the microphone,
// and the assistant button must never open a configured provider.
class _PracticePage extends StatefulWidget {
  const _PracticePage({required this.reduced, required this.haptics});
  final bool reduced, haptics;
  @override
  State<_PracticePage> createState() => _PracticePageState();
}

class _PracticePageState extends State<_PracticePage> {
  final home = GlobalKey<_OverviewState>();
  late final book = _example();
  bool posted = false;
  LedgerBook _example() {
    final sample = LedgerBook.showcase();
    // A personal book may use a different clock than the dated showcase.
    // Keep its date axis intact and ensure the gestures have recent data.
    if (dayOffset(sampleDay) != 0) {
      for (var i = 0; i < 9; i++) {
        sample.add(
          Entry(
            -i,
            '08:10',
            '早餐',
            900 + 100 * (i % 4),
            Kind.food,
            account: '微信',
            categoryId: 'food',
          ),
        );
      }
    }
    return sample;
  }

  late final page = ExcludeFocus(
    child: ExcludeSemantics(
      child: IgnorePointer(
        child: Overview(
          key: home,
          classic: true,
          mode: ThemeMode.system,
          restart: () {},
          changeMode: (_) {},
          memoryBook: book,
          memoryPrefs: {'haptics': widget.haptics, 'reduced': widget.reduced},
          transport: (_, _, _) async => throw StateError('Offline practice'),
        ),
      ),
    ),
  );
  _Lesson lesson = _Lesson.ticket;
  Rect? target;
  Element? anchor;
  Timer? recheck;
  bool listening = false, corrected = false;
  IntakeDraft? draft;
  String? answer;
  bool get en => context.english;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.of(context);
    measure();
  }

  @override
  void dispose() {
    recheck?.cancel();
    super.dispose();
  }

  // Resolve once after switching pages or changing the display metrics.
  // Never walk the element tree in a gesture update or animation tick.
  void measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || home.currentContext == null) return;
      Element? match;
      void visit(Element e) {
        final w = e.widget;
        if (match != null || w is Offstage && w.offstage) return;
        if (lesson.anchor == null
            ? w is ActionIcon && w.label == '问助手'
            : w.key == Key(lesson.anchor!)) {
          match = e;
          return;
        }
        e.visitChildren(visit);
      }

      home.currentContext!.visitChildElements(visit);
      final node = match?.findRenderObject();
      final parent = context.findRenderObject();
      Rect? next;
      if (node is RenderBox &&
          node.attached &&
          node.hasSize &&
          parent is RenderBox) {
        final offset = node.localToGlobal(Offset.zero, ancestor: parent);
        var raw = offset & node.size;
        if (lesson == _Lesson.ticket) {
          // The deck hit area extends above the paper under the date.
          // Highlight the visible sheet while retaining room for its fan.
          void sheet(Element e) {
            if (e.widget is! _RollingTicket) {
              e.visitChildren(sheet);
              return;
            }
            final face = e.findRenderObject();
            if (face is RenderBox && face.hasSize) {
              final top = face.localToGlobal(Offset.zero, ancestor: parent).dy;
              raw = Rect.fromLTRB(raw.left, top, raw.right, raw.bottom);
            }
          }

          match?.visitChildren(sheet);
        }
        next = lesson == _Lesson.wallet
            ? Rect.fromLTWH(
                raw.left,
                raw.top,
                raw.width,
                math.min(raw.height, 56),
              )
            : raw;
      }
      if (next != target || anchor != match) {
        setState(() {
          target = next;
          anchor = match;
        });
      }
    });
  }

  void resizeAfterMotion() {
    recheck?.cancel();
    recheck = Timer(const Duration(milliseconds: 410), () {
      if (mounted) {
        measure();
        WidgetsBinding.instance.scheduleFrame();
      }
    });
  }

  void close() {
    if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context);
  }

  void step(int direction) {
    final i = lesson.index + direction;
    if (i >= _Lesson.values.length) return close();
    final owner = home.currentState;
    if (i < 0 || owner == null) return;
    if (lesson == _Lesson.voice && draft != null && direction > 0 && !posted) {
      final d = draft!;
      owner.change(
        () => book.add(
          Entry(
            0,
            '12:15',
            d.title,
            corrected ? 1800 : d.amount,
            d.category?.icon ?? Kind.food,
            categoryId: d.category?.id ?? 'food',
            account: '微信',
          ),
        ),
      );
      posted = true;
    }
    final next = _Lesson.values[i];
    if (owner.tab != next.tab) owner.navigate(next.tab);
    if (next == _Lesson.voice || next == _Lesson.assistant) owner.settle(0);
    setState(() {
      target = null;
      anchor = null;
      listening = false;
      lesson = next;
    });
    measure();
  }

  void hold(bool release) {
    if (lesson != _Lesson.voice || posted) return;
    home.currentState?.press();
    setState(() {
      listening = !release;
      if (release) {
        draft = IntakeDraft.parse(book, '午餐十六元', review: true);
        corrected = false;
      }
    });
  }

  void ask() {
    home.currentState?.tick();
    setState(() {
      answer = en
          ? 'Today · ${book.displayUnits(book.on(0).sum(Flow.expense))}'
          : book.answer('今天花了多少').text;
    });
  }

  Widget action() {
    final e = anchor;
    if (e == null || !e.mounted) return const SizedBox.shrink();
    final w = e.widget;
    if (w is GestureDetector && lesson != _Lesson.voice) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: w.dragStartBehavior,
        onTapUp: lesson == _Lesson.ticket ? null : w.onTapUp,
        onHorizontalDragStart: w.onHorizontalDragStart,
        onHorizontalDragUpdate: w.onHorizontalDragUpdate,
        onHorizontalDragEnd: w.onHorizontalDragEnd,
        onHorizontalDragCancel: w.onHorizontalDragCancel,
      );
    }
    if (w is _StudioLens && e is StatefulElement) {
      final state = e.state as _StudioLensState;
      return RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: <Type, GestureRecognizerFactory>{
          _DatePinch: GestureRecognizerFactoryWithHandlers<_DatePinch>(
            _DatePinch.new,
            (g) {
              g.gestureSettings = const DeviceGestureSettings(touchSlop: 4);
              g.dragStartBehavior = DragStartBehavior.down;
              g.onStart = (event) {
                if (!g.multi) state.slide(event);
              };
              g.onUpdate = (event) {
                if (!g.multi) state.pan(event);
              };
              g.onEnd = (event) {
                if (!g.multi) {
                  state.finishSlide(event.velocity.pixelsPerSecond.dx);
                  resizeAfterMotion();
                }
              };
              g.onCancel = () => state.finishSlide(0, cancel: true);
              g.begin = state.startPinch;
              g.change = state.scale;
              g.finish = (cancel) {
                state.endPinch(cancel);
                resizeAfterMotion();
              };
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            w.show(w.day, w.level == 1 ? 0 : 1);
            resizeAfterMotion();
          },
        ),
      );
    }
    if (lesson == _Lesson.voice) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPressStart: (_) => hold(false),
        onLongPressEnd: (_) => hold(true),
        onLongPressCancel: () {
          if (mounted && listening) setState(() => listening = false);
        },
        onTap: () => hold(true),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: lesson == _Lesson.assistant
          ? ask
          : () {
              final owner = home.currentState;
              if (owner != null) owner.toggleAccount(book.usable.first.id);
              resizeAfterMotion();
            },
    );
  }

  (String, String) get copy => switch (lesson) {
    _Lesson.ticket =>
      en
          ? ('One receipt a day', 'Swipe right to see the previous receipt.')
          : ('一天一张小票', '在票面向右滑，翻到上一张'),
    _Lesson.ruler =>
      en
          ? ('Jump back in time', 'Drag the dates to move several days.')
          : ('一次翻好几天', '拖动日期尺，看看前几天的开销'),
    _Lesson.voice when posted =>
      en ? ('Lunch', 'Saved in the example only') : ('午餐', '已记入练习账本'),
    _Lesson.voice when listening =>
      en
          ? ('Release to review', '“Lunch, sixteen yuan”')
          : ('松开核对', '“午餐，十六元”'),
    _Lesson.voice when draft != null =>
      en
          ? (
              'Lunch · ${cash(corrected ? 1800 : draft!.amount, "CNY")}',
              corrected
                  ? 'Corrected · Sample only'
                  : 'Tap to correct the amount.',
            )
          : (
              '午餐 · ${cash(corrected ? 1800 : draft!.amount, "CNY")}',
              corrected ? '已更正，仅供练习' : '金额听错了？试着改成 18 元',
            ),
    _Lesson.voice =>
      en
          ? ('Hold + to speak', 'Try it now. No microphone needed.')
          : ('按住加号说话', '松手后核对金额。这次练习不录音'),
    _Lesson.calendar =>
      en
          ? ('From year to day', 'Pinch the calendar to zoom. Tap to try.')
          : ('从一年看到一天', '双指缩放日历，也可以点一下试试'),
    _Lesson.graph =>
      en
          ? ('Where did it change?', 'Slide along the graph to compare dates.')
          : ('这期花了多少', '沿曲线左右拖，比较两期累计支出'),
    _Lesson.wallet =>
      en
          ? ('Pick a card', 'Tap the card. Tap again to put it back.')
          : ('抽出一张卡', '轻点卡片，再点一次放回'),
    _Lesson.assistant =>
      en
          ? (
              'Ask on device',
              answer ?? 'Tap the assistant to ask about today’s spending.',
            )
          : ('问问本机助手', answer ?? '点一下助手，问“今天花了多少？”'),
  };
  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final raw =
        target ??
        Rect.fromLTWH(
          viewport.width * .25,
          viewport.height * .2,
          viewport.width * .5,
          50,
        );
    final focus = lesson == _Lesson.ticket
        ? Rect.fromCenter(
            center: raw.center,
            width: math.min(raw.width * .78, 248),
            height: raw.height,
          )
        : raw;
    final pad = focus
        .inflate(4)
        .intersect(
          Rect.fromLTWH(5, 5, viewport.width - 10, viewport.height - 10),
        );
    final above = pad.top - safe.top;
    final below = viewport.height - pad.bottom - safe.bottom;
    final onTop = above > below;
    final room = math.max(above, below);
    final gap = math.min(48.0, room * .19);
    final height = math.max(72.0, room - gap - 12);
    final still = widget.reduced || MediaQuery.disableAnimationsOf(context);
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: Material(
        child: Stack(
          fit: StackFit.expand,
          children: [
            page,
            if (target != null) ...[
              IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(lesson),
                  tween: Tween(begin: 0, end: 1),
                  duration: Duration(milliseconds: still ? 0 : 340),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, _) =>
                      CustomPaint(painter: _PracticeFocus(pad, onTop, gap, v)),
                ),
              ),
              Positioned.fromRect(
                rect: raw,
                child: KeyedSubtree(
                  key: Key('try-${lesson.name}'),
                  child: action(),
                ),
              ),
            ] else
              const ColoredBox(color: Color(0x44000000)),
            Positioned(
              left: 12,
              right: 12,
              top: onTop ? null : pad.bottom + gap,
              bottom: onTop ? viewport.height - pad.top + gap : null,
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 334, maxHeight: height),
                  child: Material(
                    key: const Key('practice-bubble'),
                    color: context.dark
                        ? const Color(0xff24262c)
                        : Colors.white,
                    shadowColor: const Color(0x55000000),
                    elevation: 8,
                    clipBehavior: Clip.antiAlias,
                    borderRadius: BorderRadius.circular(23),
                    child: SingleChildScrollView(
                      key: ValueKey(lesson),
                      child: instructions(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget instructions() {
    final (title, tip) = copy;
    final save = lesson == _Lesson.voice && draft != null && !posted;
    final last = lesson == _Lesson.assistant;
    final proceed = last
        ? (en ? 'Done' : '完成')
        : save
        ? (en ? 'Save sample' : '记入示例')
        : (en ? 'Next' : '下一步');
    return Padding(
      padding: const EdgeInsets.fromLTRB(17, 2, 9, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.school_outlined, size: 18, color: context.link),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${en ? "Practice" : "练习"}  ${lesson.index + 1} / ${_Lesson.values.length}',
                  style: type(13, weight: strong, color: context.link),
                ),
              ),
              IconButton(
                key: const Key('guide-close'),
                tooltip: en ? 'Exit practice' : '退出练习',
                onPressed: close,
                icon: Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: context.secondary,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: type(20, weight: strong, color: context.text),
                  ),
                  const SizedBox(height: 5),
                  Text(tip, style: type(15, color: context.text, height: 1.35)),
                  if (last)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        en
                            ? 'API · Settings → AI assistant'
                            : '配置 API  ·  设置 → AI 助手',
                        style: type(13, color: context.secondary, height: 1.3),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              if (lesson != _Lesson.ticket)
                IconButton(
                  key: const Key('guide-prev'),
                  tooltip: en ? 'Previous' : '上一步',
                  icon: Icon(
                    Icons.arrow_back_rounded,
                    color: context.secondary,
                    size: 21,
                  ),
                  onPressed: () => step(-1),
                ),
              if (save)
                Flexible(
                  child: TextButton(
                    key: const Key('guide-correct'),
                    onPressed: () => setState(() => corrected = !corrected),
                    child: Text(
                      corrected ? (en ? 'Undo' : '还原') : (en ? 'Edit' : '改金额'),
                      style: type(14, color: context.link, weight: strong),
                    ),
                  ),
                ),
              const Spacer(),
              Flexible(
                flex: 3,
                child: InkWell(
                  key: const Key('guide-next'),
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => step(1),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: 48,
                      minWidth: 72,
                    ),
                    child: Ink(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        color: context.link.withValues(
                          alpha: context.dark ? .19 : .1,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Text(
                              proceed,
                              style: type(
                                15,
                                color: context.link,
                                weight: strong,
                              ),
                            ),
                          ),
                          if (!save)
                            Icon(
                              last
                                  ? Icons.check_rounded
                                  : Icons.chevron_right_rounded,
                              size: 18,
                              color: context.link,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PracticeFocus extends CustomPainter {
  const _PracticeFocus(this.focus, this.above, this.gap, this.t);
  final Rect focus;
  final bool above;
  final double gap, t;
  @override
  void paint(Canvas c, Size size) {
    final ring = RRect.fromRectAndRadius(focus, const Radius.circular(19));
    c.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRRect(ring),
      Paint()..color = Colors.black.withValues(alpha: .52 * t),
    );
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.white.withValues(alpha: .9 * t)
      ..strokeCap = StrokeCap.round;
    c.drawRRect(ring, ink);
    final dir = above ? -1.0 : 1.0;
    final end = Offset(
      focus.center.dx,
      (above ? focus.top : focus.bottom) + dir * 6,
    );
    final dx = end.dx > size.width * .65 ? -1.0 : 1.0;
    final arc = Path()
      ..moveTo(end.dx + dx * gap * .85, end.dy + dir * (gap - 14))
      ..quadraticBezierTo(
        end.dx - dx * gap * .25,
        end.dy + dir * gap * .56,
        end.dx,
        end.dy,
      );
    final metric = arc.computeMetrics().first;
    c.drawPath(metric.extractPath(0, metric.length * t), ink);
    if (t > .85) {
      c.drawPath(
        Path()
          ..moveTo(end.dx - dx * 8, end.dy + dir * 7)
          ..lineTo(end.dx, end.dy)
          ..lineTo(end.dx + dx * 5, end.dy + dir * 10),
        ink,
      );
    }
  }

  @override
  bool shouldRepaint(_PracticeFocus old) =>
      old.t != t || old.focus != focus || old.above != above || old.gap != gap;
}

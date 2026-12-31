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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void close() {
    if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (popped, _) {
      if (!popped) close();
    },
    child: Stack(
      fit: StackFit.expand,
      children: [
        page,
        if (home.currentState case final host?)
          _PracticeTour(owner: host, close: close),
      ],
    ),
  );
}

// First launch uses this overlay directly above the visible demo. The same
// controls run in the detached demo when launched from personal settings.
class _PracticeTour extends StatefulWidget {
  const _PracticeTour({required this.owner, required this.close});
  final _OverviewState owner;
  final VoidCallback close;

  @override
  State<_PracticeTour> createState() => _PracticeTourState();
}

class _PracticeTourState extends State<_PracticeTour> {
  _OverviewState get owner => widget.owner;
  LedgerBook get book => owner.book;
  _Lesson lesson = _Lesson.ticket;
  Rect? target;
  bool ready = false;
  Element? anchor;
  Timer? playback;
  Animation<Offset> arrival = const AlwaysStoppedAnimation(Offset.zero);
  final transcript = ValueNotifier<String?>(null);
  final meter = ValueNotifier<double>(0);
  final tried = <_Lesson>{};
  bool listening = false, corrected = false;
  _VoiceAction intent = _VoiceAction.draft;
  Offset origin = Offset.zero;
  IntakeDraft? draft;
  late final spoken = IntakeDraft.parse(book, '早餐八块五', review: true);
  bool get still => owner.reduced || MediaQuery.disableAnimationsOf(context);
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
    playback?.cancel();
    transcript.dispose();
    meter.dispose();
    super.dispose();
  }

  // Resolve once after switching pages or changing the display metrics.
  // Never walk the element tree in a gesture update or animation tick.
  void measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !owner.mounted) return;
      Element? match;
      void visit(Element e) {
        final w = e.widget;
        if (match != null ||
            w is _PracticeTour ||
            w is Offstage && w.offstage) {
          return;
        }
        if (lesson.anchor == null
            ? w is ActionIcon && w.label == '问助手'
            : w.key == Key(lesson.anchor!)) {
          match = e;
          return;
        }
        e.visitChildren(visit);
      }

      owner.context.visitChildElements(visit);
      // Tab contents and the coach both fill the same stack. Resolve the
      // anchor in the resting tab's coordinates, and let its own animation
      // move the hit surface. The dock is outside the sliding page.
      final motion =
          match?.findAncestorStateOfType<_ClassicPagesState>()?.arrival ??
          const AlwaysStoppedAnimation<Offset>(Offset.zero);
      final node = match?.findRenderObject();
      final parent = context.findRenderObject();
      Rect? next;
      if (node is RenderBox &&
          node.attached &&
          node.hasSize &&
          parent is RenderBox) {
        final offset = parent.globalToLocal(node.localToGlobal(Offset.zero));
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
              final top = parent
                  .globalToLocal(face.localToGlobal(Offset.zero))
                  .dy;
              raw = Rect.fromLTRB(raw.left, top, raw.right, raw.bottom);
            }
          }

          match?.visitChildren(sheet);
        }
        final displacement = motion.value.scale(
          parent.size.width,
          parent.size.height,
        );
        next = raw.shift(-displacement);
      }
      if (!ready || next != target || anchor != match || motion != arrival) {
        setState(() {
          ready = true;
          arrival = motion;
          target = next;
          anchor = match;
        });
        if (match case final e? when _moving(e)) {
          resizeAfterMotion();
        }
      }
    });
  }

  bool _moving(Element e) {
    final lens = e is StatefulElement ? e.state : null;
    if (lens is _StudioLensState) {
      return lens.phase.isAnimating ||
          lens.shift.isAnimating ||
          lens.travel.isAnimating;
    }
    final packet = e.findAncestorStateOfType<_StackedAccountsState>();
    return packet != null && packet.controller.isAnimating;
  }

  // Read geometry only after the actual zoom or fold settles. An
  // interrupted tab change invalidates this callback immediately.
  void resizeAfterMotion() {
    final e = anchor;
    if (e == null) return;
    void settled(Duration _) {
      if (!mounted || anchor != e) return;
      if (e.mounted && _moving(e)) {
        WidgetsBinding.instance.addPostFrameCallback(settled);
        return;
      }
      measure();
      WidgetsBinding.instance.scheduleFrame();
    }

    WidgetsBinding.instance.addPostFrameCallback(settled);
  }

  void close() => widget.close();

  void step(int direction) {
    final i = lesson.index + direction;
    if (i >= _Lesson.values.length) return close();
    if (i < 0 || !owner.mounted) return;
    playback?.cancel();
    final next = _Lesson.values[i];
    if (owner.tab != next.tab) owner.navigate(next.tab);
    if (next == _Lesson.voice || next == _Lesson.assistant) owner.settle(0);
    setState(() {
      anchor = null;
      listening = false;
      lesson = next;
    });
    measure();
  }

  void completeGesture() {
    if (mounted && !tried.contains(lesson)) {
      setState(() => tried.add(lesson));
    }
  }

  // A short example drives the real listening strip. It does not use the
  // recorder, assistant or device channel. The envelope stops at silence,
  // even if someone keeps holding the button.
  void play({bool tapped = false, Offset from = Offset.zero}) {
    if (lesson != _Lesson.voice || !mounted) return;
    playback?.cancel();
    owner.press();
    setState(() {
      listening = true;
      origin = from;
      intent = _VoiceAction.draft;
      corrected = false;
      draft = null;
      tried.remove(lesson);
    });
    const energy = [.09, .82, .23, .57, .14, .77, .91, .21, .62, .43, 0.0];
    final words = en
        ? const [
            'Breakfast',
            'Breakfast, eight',
            'Breakfast, eighty',
            'Breakfast, eighty-five',
          ]
        : const ['早餐', '早餐八', '早餐八十', '早餐八十五'];
    meter.value = still ? .35 : 0;
    transcript.value = still ? words.last : words.first;
    if (still) {
      if (tapped) review();
      return;
    }
    playback = Timer.periodic(const Duration(milliseconds: 115), (timer) {
      final i = timer.tick - 1;
      meter.value = energy[i];
      transcript.value = words[i * words.length ~/ energy.length];
      if (i == energy.length - 1) {
        timer.cancel();
        if (tapped) review();
      }
    });
  }

  void move(Offset point) {
    if (!listening || !mounted) return;
    final next = _voiceActionFor(
      point,
      origin,
      MediaQuery.sizeOf(context).width,
      intent,
      false,
    );
    if (next == intent) return;
    owner.tick();
    setState(() => intent = next);
  }

  void review({bool cancel = false}) {
    if (!listening || !mounted || lesson != _Lesson.voice) return;
    playback?.cancel();
    owner.tick();
    setState(() {
      listening = false;
      if (!cancel && intent != _VoiceAction.cancel) {
        draft = IntakeDraft.parse(book, '早餐八十五元', review: true);
      }
      intent = _VoiceAction.draft;
    });
  }

  void ask() {
    completeGesture();
    owner.tick();
    setState(() {
      answer = owner.hidden
          ? (en ? 'Amounts hidden' : '金额已隐藏')
          : en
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
        onTapUp: (event) {
          if (lesson == _Lesson.ticket) {
            owner.settle(owner.stepTicket(-1), byTicket: true, tactile: true);
          } else {
            w.onTapUp?.call(event);
          }
          completeGesture();
        },
        onHorizontalDragStart: w.onHorizontalDragStart,
        onHorizontalDragUpdate: w.onHorizontalDragUpdate,
        onHorizontalDragEnd: (event) {
          w.onHorizontalDragEnd?.call(event);
          completeGesture();
        },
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
                  completeGesture();
                  resizeAfterMotion();
                }
              };
              g.onCancel = () => state.finishSlide(0, cancel: true);
              g.begin = state.startPinch;
              g.change = state.scale;
              g.finish = (cancel) {
                state.endPinch(cancel);
                if (!cancel) completeGesture();
                resizeAfterMotion();
              };
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            w.show(w.day, w.level == 1 ? 0 : 1);
            completeGesture();
            resizeAfterMotion();
          },
        ),
      );
    }
    if (lesson == _Lesson.voice) {
      return Semantics(
        label: en ? 'Try a sample voice entry' : '模拟语音记账',
        button: true,
        child: Listener(
          onPointerCancel: (_) => review(cancel: true),
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: {
              LongPressGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer
                  >(
                    () => LongPressGestureRecognizer(
                      duration: const Duration(milliseconds: 340),
                    ),
                    (r) {
                      r.onLongPressStart = (e) => play(from: e.globalPosition);
                      r.onLongPressMoveUpdate = (e) => move(e.globalPosition);
                      r.onLongPressEnd = (e) {
                        move(e.globalPosition);
                        review();
                      };
                      r.onLongPressCancel = () => review(cancel: true);
                    },
                  ),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => play(tapped: true),
            ),
          ),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: lesson == _Lesson.assistant
          ? ask
          : () {
              owner.toggleAccount(book.usable.first.id);
              setState(() => tried.add(lesson));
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
    _Lesson.voice when listening =>
      en
          ? ('Sample transcript', '“Breakfast, eight fifty”')
          : ('模拟转写', '原话「早餐八块五」'),
    _Lesson.voice when draft != null =>
      en
          ? (
              '“Breakfast, eight fifty”',
              corrected
                  ? 'Corrected · No entry saved'
                  : 'It heard “eighty-five”. Pick the right amount.',
            )
          : ('原话「早餐八块五」', corrected ? '已更正，练习不入账' : '转写漏了「块」，选出正确金额'),
    _Lesson.voice =>
      en
          ? ('Hold + to speak', 'Try “Breakfast, eight fifty”. No recording.')
          : ('按住加号说话', '试试「早餐八块五」，练习时不录音'),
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
          : owner.account == null
          ? ('抽出一张卡', '轻点卡叠，查看第一张卡')
          : ('放回卡片', '再点一次，回到卡叠'),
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
    if (!ready) return const AbsorbPointer();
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
    final duration = still ? Duration.zero : const Duration(milliseconds: 330);
    // Both edges stay finite when a bubble crosses its target. Reversing a
    // step re-targets the in-flight tween instead of jumping to an endpoint.
    final reserve = math.min(200.0, (viewport.height - safe.vertical) * .46);
    final air = room < reserve + gap ? 12.0 : gap;
    final slot = math.max(reserve, room - air);
    final top = onTop ? safe.top + 8 : viewport.height - slot - safe.bottom;
    final bottom = onTop ? viewport.height - slot - safe.top : safe.bottom + 8;
    final mark = (rect: pad, offset: air * (onTop ? -1.0 : 1.0));
    final bubble = SingleChildScrollView(
      key: ValueKey(lesson),
      child: instructions(),
    );
    return BlockSemantics(
      child: Listener(
        behavior: HitTestBehavior.opaque,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(
                child: RepaintBoundary(
                  child: TweenAnimationBuilder<_PracticeMark>(
                    duration: duration,
                    curve: Curves.easeInOutCubic,
                    tween: _PracticeMarkTween(mark),
                    builder: (_, spot, _) => TweenAnimationBuilder<double>(
                      key: ValueKey(lesson),
                      duration: still
                          ? Duration.zero
                          : const Duration(milliseconds: 460),
                      tween: Tween(begin: 0, end: 1),
                      curve: Curves.easeInOutCubic,
                      builder: (_, v, _) => CustomPaint(
                        key: const Key('guide-focus'),
                        painter: _PracticeFocus(
                          spot.rect,
                          spot.offset < 0,
                          spot.offset.abs(),
                          v,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (anchor != null && target != null)
                widgets.Flow(
                  delegate: _TourTouchTarget(raw, arrival),
                  children: [
                    KeyedSubtree(
                      key: Key('try-${lesson.name}'),
                      child: action(),
                    ),
                  ],
                ),
              AnimatedPositioned(
                duration: duration,
                curve: Curves.easeInOutCubic,
                top: top,
                bottom: bottom,
                left: 12,
                right: 12,
                child: AnimatedAlign(
                  duration: duration,
                  curve: Curves.easeInOutCubic,
                  alignment: onTop
                      ? Alignment.bottomCenter
                      : Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 334),
                    child: Material(
                      key: const Key('practice-bubble'),
                      color: context.dark
                          ? const Color(0xff24262c)
                          : Colors.white,
                      shadowColor: const Color(0x55000000),
                      elevation: 8,
                      clipBehavior: Clip.antiAlias,
                      borderRadius: BorderRadius.circular(23),
                      child: still
                          ? bubble
                          : AnimatedSize(
                              duration: const Duration(milliseconds: 175),
                              curve: Curves.easeOutCubic,
                              child: bubble,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget amountChoice(IntakeDraft choice, {required bool right}) {
    final selected = right && corrected;
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          key: Key(right ? 'guide-correct' : 'guide-review-original'),
          borderRadius: BorderRadius.circular(15),
          onTap: () {
            owner.tick();
            setState(() {
              corrected = right;
              if (right) {
                tried.add(lesson);
              } else {
                tried.remove(lesson);
              }
            });
          },
          child: AnimatedContainer(
            duration: still ? Duration.zero : const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              color: selected
                  ? context.link.withValues(alpha: .15)
                  : context.text.withValues(alpha: .06),
            ),
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (selected)
                  Icon(Icons.check_rounded, size: 18, color: context.link),
                Flexible(
                  child: fitText(
                    cash(choice.amount, 'CNY'),
                    type(
                      17,
                      weight: strong,
                      color: selected ? context.link : context.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget instructions() {
    final (title, tip) = copy;
    final last = lesson == _Lesson.assistant;
    final done = tried.contains(lesson);
    final pace = still ? Duration.zero : const Duration(milliseconds: 190);
    return Padding(
      padding: const EdgeInsets.fromLTRB(17, 2, 9, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AnimatedSwitcher(
                duration: pace,
                child: Icon(
                  done ? Icons.check_circle_rounded : Icons.touch_app_outlined,
                  key: Key(done ? 'guide-checked' : 'guide-untried'),
                  size: 18,
                  color: context.link,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${en ? "Practice" : "练习"}  ${lesson.index + 1} / ${_Lesson.values.length}',
                  style: type(13, weight: strong, color: context.link),
                ),
              ),
              TextButton(
                key: const Key('guide-close'),
                onPressed: close,
                child: Text(
                  en ? 'Skip' : '跳过',
                  style: type(14, color: context.secondary),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 9),
            child: Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TweenAnimationBuilder<double>(
                    key: ValueKey((lesson, title, tip)),
                    tween: Tween(begin: 0, end: 1),
                    duration: pace,
                    curve: Curves.easeOut,
                    builder: (_, v, child) => Opacity(
                      opacity: v,
                      child: Transform.translate(
                        offset: Offset(0, 8 * (1 - v)),
                        child: child,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: type(20, weight: strong, color: context.text),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          tip,
                          style: type(15, color: context.text, height: 1.35),
                        ),
                      ],
                    ),
                  ),
                  if (lesson == _Lesson.voice && listening)
                    Padding(
                      padding: const EdgeInsets.only(top: 9),
                      child: _ListeningStrip(
                        transcript: transcript,
                        meter: meter,
                        finalText: null,
                        action: intent,
                        down: true,
                        hidden: false,
                        online: false,
                        reduce: still,
                      ),
                    )
                  else if (lesson == _Lesson.voice && draft != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 11),
                      child: Row(
                        children: [
                          amountChoice(draft!, right: false),
                          const SizedBox(width: 8),
                          amountChoice(spoken, right: true),
                        ],
                      ),
                    ),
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
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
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
                                last
                                    ? (en ? 'Done' : '完成')
                                    : (en ? 'Next' : '下一步'),
                                style: type(
                                  15,
                                  color: context.link,
                                  weight: strong,
                                ),
                              ),
                            ),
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
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// Flow applies the same translation to painting and hit testing. A new tab
// can reverse the shared controller during build, so follow it at paint time
// without scheduling a rebuild in a sibling subtree.
class _TourTouchTarget extends FlowDelegate {
  _TourTouchTarget(this.rect, this.arrival) : super(repaint: arrival);
  final Rect rect;
  final Animation<Offset> arrival;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tight(rect.size);
  @override
  void paintChildren(FlowPaintingContext context) {
    final shift = arrival.value.scale(context.size.width, context.size.height);
    context.paintChild(
      0,
      transform: Matrix4.translationValues(
        rect.left + shift.dx,
        rect.top + shift.dy,
        0,
      ),
    );
  }

  @override
  bool shouldRelayout(_TourTouchTarget old) => rect.size != old.rect.size;
  @override
  bool shouldRepaint(_TourTouchTarget old) =>
      rect != old.rect || arrival != old.arrival;
}

typedef _PracticeMark = ({Rect rect, double offset});

class _PracticeMarkTween extends Tween<_PracticeMark> {
  _PracticeMarkTween(_PracticeMark target) : super(begin: target, end: target);
  @override
  _PracticeMark lerp(double t) => (
    rect: Rect.lerp(begin!.rect, end!.rect, t)!,
    offset: ui.lerpDouble(begin!.offset, end!.offset, t)!,
  );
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
      Paint()..color = Colors.black.withValues(alpha: .51),
    );
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.white.withValues(alpha: .68 + t * .22)
      ..strokeCap = StrokeCap.round;
    c.drawRRect(ring, ink);
    if (gap < 18) return;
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

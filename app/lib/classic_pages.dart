part of 'main.dart';

/// A tab owns its scroll position and rendered content. Moving between tabs
/// keeps that work alive. Offstage tabs never receive input or tickers.
class _ClassicPages extends StatefulWidget {
  const _ClassicPages(this.host, this.index, this.reduced);
  final _OverviewState host;
  final int index;
  final bool reduced;

  @override
  State<_ClassicPages> createState() => _ClassicPagesState();
}

class _ClassicPagesState extends State<_ClassicPages>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  _OverviewState get owner => widget.host;
  late final progress = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 218),
    value: 1,
  )..addStatusListener(endSwitch);

  final cache = <int, ({Object stamp, Widget child})>{};
  int? outgoing;
  Animation<Offset> arrival = const AlwaysStoppedAnimation(Offset.zero);
  // Only prime the first viewport of a tab. Never run a whole series of
  // layouts on launch or schedule a prime pass while the user is swiping.
  // Use the installed scheduling path for the isolated device benchmark.
  bool get primeEnabled =>
      owner.widget.library != null ||
      const bool.fromEnvironment('LEDGER_PROBE');
  int? warming;
  bool trimmed = false;
  final prepared = <int>{};
  Timer? idle;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !primeEnabled) return;
      schedulePrime();
    });
  }

  bool get canPrime =>
      mounted &&
      !trimmed &&
      widget.index == 0 &&
      outgoing == null &&
      !owner.position.isAnimating &&
      !owner.interacting &&
      !(owner.scroll.hasClients &&
          owner.scroll.position.isScrollingNotifier.value) &&
      ModalRoute.isCurrentOf(context) != false &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  void schedulePrime() {
    if (!primeEnabled ||
        trimmed ||
        widget.index != 0 ||
        warming != null ||
        idle != null) {
      return;
    }
    final i = const [
      1,
      3,
      4,
    ].where((i) => !prepared.contains(i) && !cache.containsKey(i)).firstOrNull;
    if (i == null) return;
    idle = Timer(const Duration(milliseconds: 155), () {
      idle = null;
      if (!canPrime || cache.containsKey(i)) {
        // A first-touch scroll may outlast the idle timeout. Retry only once
        // the next rendered frame finds the home page idle.
        if (mounted && widget.index == 0 && !trimmed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                widget.index == 0 &&
                !trimmed &&
                !owner.interrupted) {
              schedulePrime();
            }
          });
        }
        return;
      }
      prepared.add(i);
      setState(() {
        cache[i] = makePage(i);
        warming = i;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || warming != i) return;
        setState(() => warming = null);
        schedulePrime();
      });
    });
  }

  @override
  void didHaveMemoryPressure() {
    if (!mounted) return;
    setState(() {
      idle?.cancel();
      idle = null;
      trimmed = true;
      warming = null;
      outgoing = null;
      progress.value = 1;
      cache.removeWhere((key, _) => key != widget.index);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    idle?.cancel();
    progress.dispose();
    super.dispose();
  }

  void endSwitch(AnimationStatus status) {
    if (status != AnimationStatus.completed || outgoing == null || !mounted) {
      return;
    }
    setState(() => outgoing = null);
    schedulePrime();
  }

  @override
  void didUpdateWidget(_ClassicPages oldWidget) {
    super.didUpdateWidget(oldWidget);
    warming = null;
    if (oldWidget.index != widget.index) {
      idle?.cancel();
      idle = null;
      if (!widget.reduced && cache.containsKey(oldWidget.index)) {
        outgoing = oldWidget.index;
        final side = (widget.index - oldWidget.index).sign;
        arrival = Tween<Offset>(
          begin: Offset(.055 * side, .006),
          end: Offset.zero,
        ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(progress);
        progress.forward(from: 0);
      } else {
        outgoing = null;
        progress.value = 1;
      }
    } else {
      // A state change at the active page may include a sheet selection,
      // text size, theme or inline edit. Let Flutter update that subtree.
      cache.remove(widget.index);
      if (widget.reduced) {
        outgoing = null;
        progress.value = 1;
      }
    }
  }

  Object stamp(int index) {
    final window = owner.window;
    return (
      owner.book,
      owner.book.revision,
      owner.hidden,
      owner.prefs['insights'],
      owner.reduced,
      index == 0 ? owner.widget.stock : null,
      owner.widget.mode,
      owner.viewEpoch,
      switch (index) {
        0 => (owner.month, Object.hashAll(owner.unveiled)),
        1 => owner.calendarTarget,
        3 => (window.revision, window.flow, window.net, window.dimension),
        _ => (owner.account, Object.hashAll(owner.unveiled)),
      },
    );
  }

  ({Object stamp, Widget child}) makePage(int i) {
    final content = LayoutBuilder(
      builder: (ctx, box) {
        if (i == 1) {
          return KeyedSubtree(
            key: ValueKey(owner.calendarTarget),
            child: owner.classicCalendar(progress),
          );
        }
        if (i == 3) return owner.classicReport();
        if (i == 4) return owner.classicWallet();
        owner.faces.clear();
        final padding = MediaQuery.paddingOf(ctx);
        return owner.classicOverview(
          box,
          padding.top,
          padding.bottom,
          owner.studio ? const <Entry>[] : owner.stats.rows(owner.summarySpan),
        );
      },
    );
    return (stamp: stamp(i), child: RepaintBoundary(child: content));
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.index;
    if (_revealAdvice[owner] == true) cache.remove(3);
    cache.removeWhere((i, page) => page.stamp != stamp(i));
    cache.putIfAbsent(current, () => makePage(current));
    final prime =
        warming != null &&
        current == 0 &&
        cache.containsKey(warming) &&
        outgoing == null;
    // Only the new viewport needs to reach the GPU. Keep the dock and
    // the amount animations independent of the short paper-tone fade.
    return Stack(
      fit: StackFit.expand,
      children: [
        if (outgoing != null) ColoredBox(color: context.sheet),
        for (final i in [
          ...cache.keys.where((i) => i != current),
          current,
        ]) ...[
          if (prime && i == current) ColoredBox(color: context.sheet),
          Offstage(
            key: ValueKey('classic-tab-$i'),
            offstage: i != current && !(prime && i == warming),
            child: TickerMode(
              enabled: i == current,
              child: ExcludeFocus(
                excluding: i != current,
                child: ExcludeSemantics(
                  excluding: i != current,
                  child: IgnorePointer(
                    ignoring: i != current,
                    child: SlideTransition(
                      position: i == current
                          ? arrival
                          : const AlwaysStoppedAnimation(Offset.zero),
                      child: cache[i]!.child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (outgoing != null)
          IgnorePointer(
            child: CustomPaint(painter: _PageTint(progress, context.dark)),
          ),
      ],
    );
  }
}

// Blending two screen-sized saveLayers exceeds the frame budget even on
// high-end GPUs. A direct alpha draw gives the same short settling cue and
// keeps only the current page in the scene, including during rapid taps.
class _PageTint extends CustomPainter {
  _PageTint(this.progress, this.dark) : super(repaint: progress);
  final Animation<double> progress;
  final bool dark;
  @override
  void paint(Canvas c, Size size) {
    final alpha = 1 - Curves.easeOutCubic.transform(progress.value);
    if (alpha < .02) return;
    final shade = dark ? const Color(0xff141518) : const Color(0xfff0f0f4);
    c.drawRect(
      Offset.zero & size,
      Paint()..color = shade.withValues(alpha: .065 * alpha),
    );
  }

  @override
  bool shouldRepaint(_PageTint old) =>
      old.progress != progress || old.dark != dark;
}

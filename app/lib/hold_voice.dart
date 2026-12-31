part of 'main.dart';

/// Own the gesture until pointer up, even if the recognizer finishes first.
/// The overlay is paint only. It never takes focus or pushes a route.
class _PressToSpeak extends StatefulWidget {
  const _PressToSpeak({
    required this.owner,
    required this.child,
    required this.onText,
    this.onAccessible,
  });
  final _OverviewState owner;
  final Widget child;
  final ValueChanged<String> onText;
  final VoidCallback? onAccessible;
  @override
  State<_PressToSpeak> createState() => _PressToSpeakState();
}

class _PressToSpeakState extends State<_PressToSpeak> {
  final portal = OverlayPortalController();
  final meter = ValueNotifier<double>(0);
  _OverviewState get owner => widget.owner;
  int generation = 0;
  bool down = false, discard = false;
  String? text;
  double anchor = 0;
  late int epoch;
  late LedgerBook source;
  Timer? timeout;
  bool get active => owner.heldVoice == this;

  void level(double value) {
    if (mounted && down && active) meter.value = value;
  }

  void begin(LongPressStartDetails event) {
    if (owner.heldVoice != null || ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final ticket = ++generation;
    owner.heldVoice = this;
    epoch = owner.privacyEpoch.value;
    source = owner.book;
    owner.speechProgress.value = null;
    meter.value = 0;
    anchor = event.globalPosition.dy;
    down = true;
    discard = false;
    text = null;
    owner.press();
    portal.show();
    unawaited(listen(ticket));
  }

  Future<void> listen(int ticket) async {
    try {
      final result = await device.invokeMethod<String>('holdDictation');
      if (!mounted || ticket != generation || !active) return;
      if (result == null) {
        clear();
        return;
      }
      text = result.trim();
      if (!down) {
        deliver();
      } else {
        setState(() {});
      }
    } on PlatformException catch (e) {
      if (!mounted || ticket != generation || !active) return;
      clear();
      if (e.code != 'permission') owner.notice(e.message ?? '语音暂不可用');
    } on MissingPluginException {
      if (mounted && ticket == generation && active) {
        clear();
        owner.notice('语音暂不可用');
      }
    }
  }

  void move(double dy) {
    if (!down || !active) return;
    // A small dead band avoids repeated haptics near the cancel threshold.
    final cancel = dy < (discard ? -48 : -64);
    if (cancel == discard) return;
    owner.tick();
    setState(() => discard = cancel);
  }

  void end(LongPressEndDetails event) {
    if (!active || !down) return;
    move(event.globalPosition.dy - anchor);
    if (discard) {
      abort();
      return;
    }
    setState(() => down = false);
    owner.tick();
    if (text != null) {
      deliver();
      return;
    }
    timeout = Timer(const Duration(seconds: 10), () {
      if (!mounted || !active) return;
      abort();
      owner.notice('没听清，请再说一次');
    });
    unawaited(signal('finishDictation'));
  }

  Future<void> signal(String name) async {
    try {
      await device.invokeMethod<void>(name);
    } on Exception {
      // A cancelled platform call may already have closed its recorder.
    }
  }

  void deliver() {
    final valid =
        owner.mounted &&
        identical(source, owner.book) &&
        owner.privacyEpoch.value == epoch &&
        ModalRoute.isCurrentOf(context) == true;
    final value = text;
    clear();
    if (!valid || value == null) return;
    if (value.isEmpty) {
      owner.notice('没听清，请再说一次');
      return;
    }
    widget.onText(value);
  }

  void clear({bool disposing = false}) {
    ++generation;
    timeout?.cancel();
    text = null;
    down = false;
    if (!active) return;
    owner.heldVoice = null;
    if (!disposing) {
      portal.hide();
      owner.speechProgress.value = null;
    }
  }

  void abort({bool disposing = false}) {
    if (!active) return;
    clear(disposing: disposing);
    unawaited(signal('cancelDictation'));
  }

  @override
  void dispose() {
    abort(disposing: true);
    meter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OverlayPortal(
    controller: portal,
    overlayChildBuilder: (ctx) {
      final media = MediaQuery.of(ctx);
      final top = media.padding.top + 8;
      final below =
          media.size.height -
          media.viewInsets.bottom -
          media.padding.bottom -
          92;
      final y = (anchor - 138 < top ? anchor + 50 : anchor - 138).clamp(
        top,
        math.max(top, below),
      );
      return Positioned(
        left: 12,
        right: 12,
        top: y.toDouble(),
        child: IgnorePointer(
          child: Center(
            child: RepaintBoundary(
              child: _ListeningStrip(
                transcript: owner.speechProgress,
                meter: meter,
                finalText: text,
                discard: discard,
                down: down,
                hidden: owner.hidden,
                online: owner.online.canCleanSpeech && !owner.hidden,
                reduce: owner.reduce,
              ),
            ),
          ),
        ),
      );
    },
    child: Semantics(
      onLongPress: widget.onAccessible,
      hint: context.uiLabel('按住说话'),
      child: Listener(
        onPointerCancel: (_) => abort(),
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          gestures: {
            LongPressGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer
                >(
                  () => LongPressGestureRecognizer(
                    duration: const Duration(milliseconds: 340),
                  ),
                  (recognizer) {
                    recognizer
                      ..onLongPressStart = begin
                      ..onLongPressMoveUpdate = (e) {
                        move(e.offsetFromOrigin.dy);
                      }
                      ..onLongPressEnd = end
                      ..onLongPressCancel = () {
                        if (down) abort();
                      };
                  },
                ),
          },
          child: TooltipVisibility(visible: false, child: widget.child),
        ),
      ),
    ),
  );
}

class _ListeningStrip extends StatelessWidget {
  const _ListeningStrip({
    required this.transcript,
    required this.meter,
    required this.finalText,
    required this.discard,
    required this.down,
    required this.hidden,
    required this.online,
    required this.reduce,
  });
  final ValueNotifier<String?> transcript;
  final ValueNotifier<double> meter;
  final String? finalText;
  final bool discard, down, hidden, online, reduce;

  @override
  Widget build(BuildContext context) {
    final ink = discard ? const Color(0xffffc6c0) : Colors.white;
    final speed = reduce ? Duration.zero : const Duration(milliseconds: 125);
    return AnimatedContainer(
      key: const Key('hold-voice'),
      duration: speed,
      curve: Curves.easeOut,
      constraints: const BoxConstraints(maxWidth: 350),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      decoration: BoxDecoration(
        color: discard ? const Color(0xff8f3034) : const Color(0xff192536),
        borderRadius: BorderRadius.circular(23),
        boxShadow: const [
          BoxShadow(
            color: Color(0x24000000),
            offset: Offset(0, 5),
            blurRadius: 15,
          ),
        ],
      ),
      child: Row(
        children: [
          SizedBox(
            width: 38,
            height: 32,
            child: discard || !down || finalText != null
                ? Icon(
                    discard ? Icons.close_rounded : Icons.graphic_eq_rounded,
                    color: ink,
                  )
                : ValueListenableBuilder(
                    valueListenable: meter,
                    builder: (ctx, v, child) => Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (final h in const [
                          .35,
                          .62,
                          .94,
                          .54,
                          1.0,
                          .68,
                          .35,
                        ])
                          AnimatedContainer(
                            duration: speed,
                            curve: Curves.easeOut,
                            width: 3.5,
                            height: 5 + h * (4 + 22 * math.sqrt(v)),
                            decoration: BoxDecoration(
                              color: const Color(0xff85c7ff),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: transcript,
              builder: (ctx, partial, _) {
                final words = hidden ? '' : finalText ?? partial ?? '';
                final title = discard
                    ? '松开取消'
                    : words.isNotEmpty
                    ? words
                    : !down
                    ? '正在识别'
                    : partial == null
                    ? '正在开启麦克风'
                    : '请说一笔收支';
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(16, weight: semibold, color: ink),
                    ),
                    if (down) ...[
                      const SizedBox(height: 3),
                      Text(
                        discard
                            ? '移回继续'
                            : finalText != null
                            ? '松开查看草稿'
                            : online
                            ? '松开在线整理 · 上滑取消'
                            : '松开结束 · 上滑取消',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(13, color: ink.withValues(alpha: .75)),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

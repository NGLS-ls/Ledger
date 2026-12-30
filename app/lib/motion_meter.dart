part of 'main.dart';

/// Timing data for one kind of interaction, pooled across its short bursts.
class MotionStats {
  MotionStats._(this.action);

  final String action;
  final _build = <int>[], _raster = <int>[];
  int _attempts = 0, _over = 0, _rated = 0;
  double _low = 0, _high = 0;
  int get attempts => _attempts;
  int get frames => _build.length;
  int get overBudget => _over;
  int get rated => _rated;
  double get lowHz => _low;
  double get highHz => _high;

  (int, int) _summary(List<int> values) {
    if (values.isEmpty) return (0, 0);
    final sorted = values.toList()..sort();
    return (sorted[(values.length * 95 - 1) ~/ 100], sorted.last);
  }

  /// Nearest-rank P95 and maximum in microseconds.
  (int, int) get build => _summary(_build);
  (int, int) get raster => _summary(_raster);

  void _add(ui.FrameTiming timing, double rate) {
    final a = timing.buildDuration.inMicroseconds;
    final b = timing.rasterDuration.inMicroseconds;
    if (a < 0 || b < 0) return;
    _build.add(a);
    _raster.add(b);
    if (!rate.isFinite || rate <= 0) return;
    _low = _rated == 0 ? rate : math.min(_low, rate);
    _high = math.max(_high, rate);
    _rated++;
    // These stages can overlap on separate threads. Count either exceeding
    // its budget once, not their sum and not one event per thread.
    if (math.max(a, b) * rate > Duration.microsecondsPerSecond) _over++;
  }

  void _log() {
    final (ui95, uiMax) = build;
    final (r95, rMax) = raster;
    debugPrint(
      'LEDGER_FRAME action=$action n=$frames '
      'ui_p95_ms=${_ms(ui95)} ui_max_ms=${_ms(uiMax)} '
      'raster_p95_ms=${_ms(r95)} raster_max_ms=${_ms(rMax)} '
      'over_budget=$overBudget budget_frames=$rated '
      'hz_lo=${lowHz.toStringAsFixed(2)} hz_hi=${highHz.toStringAsFixed(2)}',
    );
  }

  static String _ms(int us) => (us / 1000).toStringAsFixed(2);
}

/// No observer, clock, or logging until explicitly started. Frame IDs are
/// monotonic, never used as an elapsed-time clock or assumed to be dense.
class MotionMeter extends ChangeNotifier {
  MotionMeter({int Function()? frameNumber, double Function()? refreshRate})
    : _frame = frameNumber ?? _platformFrame,
      _rate = refreshRate ?? _displayRate;

  static int _platformFrame() =>
      ui.PlatformDispatcher.instance.frameData.frameNumber;
  static double _displayRate() =>
      ui.PlatformDispatcher.instance.implicitView?.display.refreshRate ?? 0;

  static const _names = {
    '翻票',
    '拖日期尺',
    '切到日历',
    '切到报告',
    '切到钱包',
    '切到概览',
    '切换账户',
    '日历翻月',
    '翻预算牌',
    '展开汇总',
    '查看日票',
  };
  static const _logging = bool.fromEnvironment('LEDGER_FRAME_LOG');
  final int Function() _frame;
  final double Function() _rate;
  final _groups = <String, MotionStats>{};
  final _pending = <int, (MotionStats, double)>{};
  MotionStats? _active;
  int _after = -1;
  Timer? _deadline, _window, _tail;
  bool _listening = false, _queued = false, _disposed = false;
  bool _started = false;
  bool get started => _started;
  bool get running => _deadline != null;
  bool get finishing => _tail != null;
  Iterable<MotionStats> get results => _groups.values;

  void start() {
    if (_disposed) return;
    _reset();
    _started = true;
    // A gesture can arrive during the frame that first displays its result.
    // Keep a session watermark, not a new exclusion on every mark.
    _after = _frame();
    _deadline = Timer(const Duration(seconds: 60), stop);
    WidgetsBinding.instance.addTimingsCallback(_accept);
    _listening = true;
    notifyListeners();
  }

  void mark(String action) {
    if (!running || !_names.contains(action)) return;
    _active = _groups.putIfAbsent(action, () => MotionStats._(action));
    _active!._attempts++;
    _window?.cancel();
    _window = Timer(const Duration(milliseconds: 1400), _closeWindow);
    _observeNext();
  }

  // Release builds send FrameTiming in batches, often after another page
  // has opened. Stamp only naturally drawn frames while an action is active.
  // A post-frame callback, unlike a ticker, never requests another frame.
  void _observeNext() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      final group = _active;
      if (group == null) return;
      final n = _frame();
      if (n > _after && n >= 0) {
        _pending[n] = (group, _rate());
        _after = n;
      }
      _observeNext();
    });
  }

  void _accept(List<ui.FrameTiming> batch) {
    if (!_listening) return;
    var added = false;
    final changed = _logging ? <MotionStats>{} : null;
    for (final timing in batch) {
      final slot = _pending.remove(timing.frameNumber);
      if (slot == null) continue;
      final (group, rate) = slot;
      group._add(timing, rate);
      added = true;
      changed?.add(group);
    }
    if (_logging) {
      for (final group in changed!) {
        group._log();
      }
    }
    if (finishing && _pending.isEmpty) {
      _finish();
    } else if (added && hasListeners) {
      notifyListeners();
    }
  }

  void _closeWindow() {
    _window?.cancel();
    _window = null;
    _active = null;
  }

  void stop() {
    if (!running) return;
    _deadline!.cancel();
    _deadline = null;
    _closeWindow();
    if (_pending.isEmpty) {
      _finish();
      return;
    }
    // Keep listening for the engine's last batch, never for new frames.
    // Some framework frames have no raster job. Never wait indefinitely.
    _tail = Timer(const Duration(milliseconds: 1600), _finish);
    notifyListeners();
  }

  void _finish() {
    _detach();
    notifyListeners();
  }

  void _detach() {
    _tail?.cancel();
    _tail = null;
    _pending.clear();
    if (_listening) {
      WidgetsBinding.instance.removeTimingsCallback(_accept);
      _listening = false;
    }
  }

  void _reset() {
    _deadline?.cancel();
    _deadline = null;
    _closeWindow();
    _detach();
    _started = false;
    _groups.clear();
  }

  void clear() {
    if (_disposed) return;
    _reset();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reset();
    super.dispose();
  }
}

extension _FrameDiagnostics on _OverviewState {
  Future<void> motionPage() => preferenceScreen(
    '帧耗时',
    (ctx, _) => [
      ListenableBuilder(
        listenable: meter,
        builder: (context, _) => MotionPanel(meter),
      ),
    ],
  );
}

class MotionPanel extends StatelessWidget {
  const MotionPanel(this.meter, {super.key});
  final MotionMeter meter;

  @override
  Widget build(BuildContext context) {
    final running = meter.running;
    final pending = meter.finishing;
    final status = running
        ? '正在采集'
        : pending
        ? '等待最后一批帧'
        : meter.started
        ? '已停止'
        : '本机诊断';
    final tip = running
        ? '返回后翻票、拖动日期尺或切换页面。开始 60 秒后自动停止。'
        : pending
        ? '已停止采集，正在汇总。'
        : meter.started
        ? meter.results.isEmpty
              ? '这次没有记录到操作。'
              : '重新开始会替换这次结果。'
        : '只统计画面耗时，60 秒后自动停止。结果仅保存在内存中。';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section([
          Padding(
            padding: const EdgeInsets.all(17),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  status,
                  style: type(18, weight: strong, color: context.text),
                ),
                const SizedBox(height: 6),
                Text(
                  tip,
                  style: type(14, color: context.secondary, height: 1.4),
                ),
                const SizedBox(height: 14),
                _Button(
                  running
                      ? '停止采集'
                      : meter.started
                      ? '重新开始'
                      : '开始采集',
                  pending
                      ? null
                      : running
                      ? meter.stop
                      : meter.start,
                  primary: true,
                  fill: true,
                  key: Key(running ? 'motion-stop' : 'motion-start'),
                ),
                if (meter.started && !running) ...[
                  const SizedBox(height: 9),
                  _Button(
                    '清除结果',
                    meter.clear,
                    fill: true,
                    key: const Key('motion-clear'),
                  ),
                ],
              ],
            ),
          ),
        ]),
        for (final group in meter.results) _MotionCard(group),
        Padding(
          padding: const EdgeInsets.fromLTRB(7, 0, 7, 12),
          child: Text(
            '每次操作最多统计 1.4 秒，新动作开始就切换分组。'
            'P95 表示 95% 的帧耗时不超过这个值。\n\n'
            '构建或栅格耗时超过当时屏幕的单帧预算，按一帧计。超预算帧数不等于实际掉帧数。',
            style: type(13, color: context.secondary, height: 1.45),
          ),
        ),
      ],
    );
  }
}

class _MotionCard extends StatelessWidget {
  const _MotionCard(this.data);
  final MotionStats data;

  String _hz(double value) =>
      value.toStringAsFixed((value - value.round()).abs() < .01 ? 0 : 2);

  String get budget {
    if (data.rated == 0) return '未取得刷新率，无法判断预算。';
    final lo = data.lowHz, hi = data.highHz;
    String ms(double hz) => (1000 / hz).toStringAsFixed(2);
    final refresh = hi == lo ? _hz(hi) : '${_hz(lo)}–${_hz(hi)}';
    final cost = hi == lo ? ms(hi) : '${ms(hi)}–${ms(lo)}';
    final skip = data.frames - data.rated;
    return '$refresh Hz · 每帧 $cost 毫秒${skip > 0 ? '，另有 $skip 帧刷新率未知' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final secondary = context.secondary;
    final (ui95, uiMax) = data.build;
    final (r95, rMax) = data.raster;
    final ms = MotionStats._ms;
    Widget row(
      String heading,
      String typical,
      String worst, {
      bool title = false,
    }) {
      final style = type(
        title ? 13 : 15.5,
        color: title ? secondary : context.text,
        weight: title ? FontWeight.w500 : semibold,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: fitText(heading, style, alignment: Alignment.centerLeft),
            ),
            for (final number in [typical, worst])
              Expanded(
                child: fitText(number, style, alignment: Alignment.centerRight),
              ),
          ],
        ),
      );
    }

    return _Section([
      Padding(
        key: Key('motion-result-${data.action}'),
        padding: const EdgeInsets.fromLTRB(17, 15, 17, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              data.action,
              style: type(17, color: context.text, weight: strong),
            ),
            const SizedBox(height: 5),
            Text(
              '${data.attempts} 次操作 · ${data.frames} 帧',
              style: type(13.5, color: secondary),
            ),
            const SizedBox(height: 9),
            if (data.frames == 0)
              Text('尚无匹配的帧数据', style: type(14, color: secondary))
            else ...[
              row('毫秒', 'P95', '最慢', title: true),
              row('UI 构建', ms(ui95), ms(uiMax)),
              row('栅格', ms(r95), ms(rMax)),
              const SizedBox(height: 9),
              if (data.rated > 0)
                Text(
                  '超预算 ${data.overBudget} / ${data.rated} 帧',
                  style: type(
                    14.5,
                    color: data.overBudget == 0
                        ? context.positive
                        : context.accent,
                    weight: semibold,
                  ),
                ),
              const SizedBox(height: 4),
              Text(budget, style: type(13, color: secondary, height: 1.4)),
            ],
          ],
        ),
      ),
    ]);
  }
}

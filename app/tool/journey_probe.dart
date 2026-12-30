// Standalone mobile checks. A fresh Ledger without a Library is always the
// in-memory synthetic showcase. No OS gesture injection or window inspection.
import 'dart:developer' as dev;

import 'package:flutter/foundation.dart' show debugPrintSynchronously;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:ledger/book.dart' hide Flow;
import 'package:ledger/main.dart' as app;
import 'package:ledger/storage.dart';

final binding = WidgetsFlutterBinding.ensureInitialized();
int pointer = 801, checks = 0;
bool interrupted = false;

void note(String row) => debugPrintSynchronously('LedgerJourney $row');

void active() {
  if (interrupted || binding.lifecycleState != AppLifecycleState.resumed) {
    throw StateError('not-active');
  }
}

Future<void> wait(int ms) async {
  await Future<void>.delayed(Duration(milliseconds: ms));
  active();
}

void verify(bool ok, String label) {
  if (!ok) throw StateError(label);
  checks++;
}

List<Element> matches(bool Function(Widget w) accept) {
  final nodes = <Element>[];
  void walk(Element e) {
    final w = e.widget;
    if (w is Offstage && w.offstage) return;
    if (accept(w)) nodes.add(e);
    e.visitChildren(walk);
  }

  walk(binding.rootElement!);
  return nodes;
}

bool keyOn(String key) => matches((w) => w.key == ValueKey(key)).isNotEmpty;
bool reads(String text) => matches(
  (w) =>
      w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').contains(text),
).isNotEmpty;

Rect boxFor(bool Function(Widget) predicate, String hint) {
  active();
  final view = binding.platformDispatcher.views.first;
  final screen = Offset.zero & (view.physicalSize / view.devicePixelRatio);
  for (final e in matches(predicate).reversed) {
    final r = e.findRenderObject();
    if (r is! RenderBox || !r.attached || !r.hasSize) continue;
    final rect = MatrixUtils.transformRect(
      r.getTransformTo(null),
      Offset.zero & r.size,
    );
    if (!rect.isEmpty && screen.contains(rect.center)) return rect;
  }
  throw StateError('missing-$hint');
}

Rect item(String key) => boxFor((w) => w.key == ValueKey(key), key);
Rect word(String text) => boxFor((w) => w is Text && w.data == text, text);
Duration stamp() => Duration(microseconds: dev.Timeline.now);
Future<void> touch(Offset point, {int hold = 28}) async {
  active();
  final id = pointer++;
  binding.handlePointerEvent(
    PointerDownEvent(pointer: id, position: point, timeStamp: stamp()),
  );
  await wait(hold);
  binding.handlePointerEvent(
    PointerUpEvent(pointer: id, position: point, timeStamp: stamp()),
  );
}

Future<void> tap(String key, [int settle = 495]) async {
  await touch(item(key).center);
  await wait(settle);
}

Future<void> pull(Offset a, Offset z, int ms, {int settle = 685}) async {
  active();
  final start = stamp();
  var previous = a;
  final id = pointer++;
  binding.handlePointerEvent(
    PointerDownEvent(pointer: id, position: a, timeStamp: start),
  );
  while (true) {
    await wait(9);
    final now = stamp();
    final x = ((now - start).inMicroseconds / (ms * 1000)).clamp(0.0, 1.0);
    final p = Offset.lerp(a, z, x)!;
    binding.handlePointerEvent(
      PointerMoveEvent(
        pointer: id,
        position: p,
        delta: p - previous,
        timeStamp: now,
      ),
    );
    previous = p;
    if (x >= 1) break;
  }
  binding.handlePointerEvent(
    PointerUpEvent(pointer: id, position: z, timeStamp: stamp()),
  );
  await wait(settle);
}

dynamic get owner =>
    (matches((w) => w is app.Overview).single as StatefulElement).state;
LedgerBook get book => owner.book as LedgerBook;
Future<void> charge() async {
  final b = book, plan = b.plans.values.singleWhere((p) => p.title == 'X 订阅');
  final first = b.nextDue(plan)!;
  final initial = (b.records.length, b.balance(plan.account));
  final deck = item('deck');
  for (int i = 0; i < 2; i++) {
    await pull(
      deck.center + const Offset(49, 0),
      deck.center - const Offset(49, 0),
      505,
    );
    verify(owner.day == (i == 0 ? 3 : 6), 'wrong-slot-$i');
  }
  await tap('deck');
  verify(reads('标记已扣') && reads('下次扣款 1月4日'), 'before');
  await tap('confirm-due');
  verify(reads('撤销已扣') && reads('1月4日  周一') && reads('下次扣款 2月4日'), 'pinned');
  verify(
    (b.records.length, b.balance(plan.account)) ==
        (initial.$1 + 1, initial.$2 - 1940),
    'debit-once',
  );
  final next = b.nextDue(plan)!;
  final copy = Library.preview(Library.export(b));
  verify(
    copy.nextDue(copy.plans[plan.id]!)!.day == next.day &&
        copy.balance(plan.account) == initial.$2 - 1940,
    'posted-reload',
  );
  await wait(5200);
  verify(!reads('标记已扣') && reads('撤销已扣'), 'late');
  await tap('confirm-due');
  verify(
    !b.linked.containsKey(first.occurrenceKey) &&
        !b.linked.containsKey(next.occurrenceKey) &&
        b.nextDue(plan)!.day == first.day,
    'period-restored',
  );
  verify(reads('标记已扣') && reads('下次扣款 1月4日'), 'undo-label');
  verify(
    (b.records.length, b.balance(plan.account)) == initial,
    'undo-balance',
  );
  final restored = Library.preview(Library.export(b));
  verify(
    restored.balance(plan.account) == initial.$2 &&
        restored.autoHolds.contains(first.occurrenceKey),
    'undo-reload',
  );
}

Future<void> quick() async {
  final b = book,
      q = b.templates.firstWhere((q) => q.entry.title == '咖啡').entry;
  final initial = (b.records.length, b.balance(q.account));
  await tap('drawer-grip', 730);
  final button = item('quick-${q.id}').center;
  await touch(button);
  await wait(45);
  await touch(button);
  await wait(380);
  verify(
    b.records.length == initial.$1 + 1 &&
        b.balance(q.account) == initial.$2 - 1590,
    'double-charge',
  );
  await touch(word('撤销').center);
  await wait(440);
  verify((b.records.length, b.balance(q.account)) == initial, 'double-undo');
}

Future<void> calendar() async {
  await tap('tab-1');
  await tap('date-1');
  verify(keyOn('calendar-no-due'), 'empty-day');
  final table = item('calendar-swipe');
  await pull(
    table.center + Offset(table.width * .37, 0),
    table.center - Offset(table.width * .37, 0),
    455,
    settle: 350,
  );
  final due = book.plans.values.firstWhere((p) => p.title == 'X 订阅');
  final pager =
      matches((w) => w.key == const Key('calendar-swipe')).single.widget
          as PageView;
  final page = pager.controller!;
  final int start = owner.calendar.day;
  final point = item('date-6').center;
  note(
    'month start=$start stable=${!page.position.isScrollingNotifier.value} screen=${table.width.round()} hit=${point.dx.round()},${point.dy.round()}',
  );
  verify(keyOn('date-6') && reads('1月') && start == 3, 'month');
  await tap('date-6');
  final int current = owner.calendar.day;
  note(
    'day selected=$current header=${reads("1月4日 周一")} ticket=${keyOn("calendar-day-${due.id}-6")} title=${reads("X 订阅")}',
  );
  verify(current == 6 && reads('1月4日 周一'), 'selection');
  verify(
    keyOn('calendar-day-${due.id}-6') && reads('X 订阅'),
    'show-january-charge',
  );
  await tap('calendar-day-${due.id}-6');
  verify(reads('标记已扣') && reads('下次扣款 1月4日'), 'calendar-ticket');
  await touch(
    boxFor(
      (w) =>
          (w is Semantics && w.properties.label == '返回') ||
          (w is app.ActionIcon && w.label == '返回'),
      'back-button',
    ).center,
  );
  await wait(480);
  verify(keyOn('date-6') && reads('X 订阅'), 'calendar-return');
}

Future<void> wallet() async {
  await tap('tab-4', 800);
  final b = book, a = b.usable.elementAt(2);
  await touch(item('bank-2').topLeft + const Offset(52, 24));
  await wait(770);
  final card = item('bank-2'), ear = item('peel-${a.id}').center;
  verify(!owner.unveiled.contains(a.id), 'starts-covered');
  await pull(ear, ear - Offset(card.width * .505, 70), 645);
  verify(!owner.unveiled.contains(a.id), 'diagonal-return');
  await pull(ear, ear - Offset(card.width * .76, -55), 660);
  verify(owner.unveiled.contains(a.id), 'diagonal-open');
}

Future<void> report() async {
  await tap('tab-3', 680);
  verify(reads('12月支出'), 'report-month');
  await touch(word('周').center);
  await wait(590);
  verify(reads('本周支出') && reads('1月3日'), 'week');
  await tap('classic-prev');
  verify(reads('12月21日'), 'prior-week');
  await tap('classic-next');
  verify(reads('本周支出'), 'return-week');
}

class _Guard extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) interrupted = true;
  }
}

Future<void> main() async {
  if (!const bool.fromEnvironment('IN_MEMORY_ONLY')) return;
  WidgetsFlutterBinding.ensureInitialized();
  setBookDay(sampleDay);
  final guard = _Guard();
  int ok = 0;
  final groups = <String, Future<void> Function()>{
    'postUndo': charge,
    'quick': quick,
    'calendarDay': calendar,
    'walletFilm': wallet,
    'reportPeriod': report,
  };
  final failures = <String>[];
  final old = FlutterError.onError;
  int errors = 0;
  FlutterError.onError = (details) {
    errors++;
    note('framework-error ${details.exception.runtimeType}');
  };
  try {
    for (final e in groups.entries) {
      runApp(app.Ledger(key: UniqueKey()));
      await wait(ok == 0 && failures.isEmpty ? 1360 : 485);
      if (ok == 0 && failures.isEmpty) binding.addObserver(guard);
      verify(book.demo, 'sample-required');
      final before = errors;
      try {
        await e.value();
        verify(before == errors, 'framework');
        note('ok ${e.key}');
        ok++;
      } catch (ex) {
        if (interrupted) rethrow;
        failures.add(e.key);
        note('fail ${e.key} ${ex is StateError ? ex.message : ex.runtimeType}');
      }
    }
    note(
      'complete passed=$ok total=${groups.length} checks=$checks errors=$errors',
    );
  } catch (ex) {
    note('stopped ${ex is StateError ? ex.message : ex.runtimeType}');
  } finally {
    FlutterError.onError = old;
    binding.removeObserver(guard);
    if (!interrupted && binding.lifecycleState == AppLifecycleState.resumed) {
      await SystemNavigator.pop();
    }
  }
}

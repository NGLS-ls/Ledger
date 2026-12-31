part of 'main.dart';

extension _Posting on _OverviewState {
  int get postingDay => switch (tab) {
    0 => day,
    1 => calendar.day,
    3 when window.start == window.end => window.start,
    _ => 0,
  };

  Future<void> edit({
    Entry? original,
    Entry? template,
    bool makePlan = false,
    bool makeTemplate = false,
    Flow? startFlow,
    String? source,
    String? destination,
    int? date,
    bool resume = false,
    bool voice = false,
    String? captureTime,
    IntakeDraft? recognition,
  }) async {
    if (original?.correction == true) {
      notice('余额校正请在账户内重新调整');
      return;
    }
    final dest = date ?? original?.day ?? postingDay;
    if (studio) dismissMessage();
    final priorFee = original == null ? null : book.feeOf(original);
    final value = await showModalBottomSheet<Entry>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      useSafeArea: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: .28),
      constraints: const BoxConstraints(maxWidth: 660),
      sheetAnimationStyle: reduce
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 340),
              reverseDuration: Duration(milliseconds: 245),
            ),
      builder: (ctx) => watchPrivacy(
        (_) => _Composer(
          owner: this,
          voice: voice,
          captureTime: captureTime,
          recognition: recognition,
          original: original,
          template: template,
          day: dest,
          flow: startFlow,
          source:
              source ??
              (tab == 4 && destination == null && template == null
                  ? account
                  : null),
          destination: destination,
          plan: makePlan,
          asTemplate: makeTemplate,
          resume: resume,
        ),
      ),
    );
    if (!mounted) return;
    if (value != null) {
      tick();
      if (makeTemplate) {
        notice('已保存到随手记');
        return;
      }
      undoAdd(value, original, priorFee);
    } else if (original == null && !makeTemplate && book.draft != null) {
      change(() {});
    }
  }

  void undoAdd(Entry e, Entry? original, [Entry? fee]) {
    final kind = e.transfer
        ? '转账'
        : e.income
        ? '收入'
        : '支出';
    notice(
      classic && !e.planned
          ? '${original == null ? "已记一笔" : "已修改"} · $kind ${visibleCash(e.raw, e.unit)}'
          : original != null
          ? '已修改'
          : e.planned
          ? '已保存计划'
          : e.transfer
          ? '已转账'
          : '已记一笔',
      undo: () {
        if (!mounted) return;
        if ((book.records[e.id] ?? book.plans[e.id]) != e) return;
        change(() {
          final removed = book.withdraw(e);
          if (original != null && !book.reinstate([original, ?fee])) {
            book.reinstate(removed);
          }
        });
      },
    );
  }

  Future<String?> accountPicker(
    String selected, {
    String? exclude,
    bool mandatory = false,
    String title = '选择账户',
  }) async {
    final cards = book.accounts
        .where(
          (a) =>
              a.id != exclude &&
              (a.id == selected || !a.archived && !a.type.receivableOrDebt),
        )
        .toList();
    if (classic) return classicAccounts(selected, cards, title, mandatory);
    return panel<String>(
      title,
      (ctx) => Column(
        children: [
          _Section([
            if (!mandatory)
              _Option(
                '不绑定账户',
                () => Navigator.pop(ctx, ''),
                icon: Icons.remove_circle_outline,
              ),
            for (final a in cards)
              _Option(
                a.name,
                () => Navigator.pop(ctx, a.id),
                value: hidden || !a.track
                    ? a.unit
                    : cash(book.balance(a.id), a.unit),
                icon: selected == a.id
                    ? Icons.check_circle_rounded
                    : Icons.credit_card_rounded,
              ),
          ]),
          _Button(
            '添加账户',
            () async {
              final card = await editAccount();
              if (ctx.mounted && card != null) Navigator.pop(ctx, card.id);
            },
            fill: true,
            icon: Icons.add_rounded,
          ),
        ],
      ),
    );
  }
}

class _Composer extends StatefulWidget {
  final bool voice;
  final String? captureTime;
  final IntakeDraft? recognition;
  const _Composer({
    this.voice = false,
    this.captureTime,
    this.recognition,
    required this.owner,
    required this.day,
    required this.original,
    required this.template,
    required this.flow,
    required this.source,
    required this.destination,
    required this.plan,
    required this.asTemplate,
    required this.resume,
  });
  final _OverviewState owner;
  final int day;
  final Entry? original, template;
  final String? source, destination;
  final bool plan, asTemplate, resume;
  final Flow? flow;
  @override
  State<_Composer> createState() => _ComposerState();
}

enum _InputField { amount, note }

class _ComposerState extends State<_Composer> with WidgetsBindingObserver {
  _OverviewState get owner => widget.owner;
  LedgerBook get book => owner.book;
  late int day;
  late String time, title, note, amount, source, target, received;
  final _noteFocus = FocusNode();
  final _inputChanges = ValueNotifier<int>(0);
  late final TextEditingController _noteInput;
  late Flow flow;
  late Category cat;
  late bool plan, auto, remind;
  bool excludeBudget = false;
  String? expandedCategory, pickedShop;
  final childPanel = GlobalKey();
  late int limit, lead, everyDays;
  String get cycleCaption => everyDays > 1 ? '每 $everyDays 天' : cycle.label;
  int fee = 0;
  // A fee is specific to the account being debited. Remember the other
  // direction only while this exact pair is open in the editor.
  int _reverseFee = 0;
  bool _transferDetails = false;
  DealRate? _dealRate;
  bool _fixedReceipt = false;

  int? arrival(int n) {
    if (received.isNotEmpty) return parseUnits(received, places(into));
    final price = _dealRate;
    return price == null ? book.convert(n, unit, into) : price.convert(n, unit);
  }

  late bool spoken = widget.voice;
  late IntakeDraft? recognition = widget.recognition;
  IntakeDraft? suggestion;
  int speechGeneration = 0;
  bool refining = false;
  String? refinementError;
  bool replaceAmount = false;
  // A visible draft may be open when privacy is enabled. Keep its actual
  // value for a note-only edit, and never append digits to an unseen number.
  bool _restoredAmount = true, _storedPair = false;
  bool get masked => owner.hidden && _restoredAmount && amount.isNotEmpty;
  late Repeat cycle;
  String? error, success;
  Timer? saveDraft;
  Json? _lastDraft;
  bool _draftChanged = false, _retryDraft = false;
  Future<bool>? _draftWrite;
  bool touched = false, done = false, busy = false;
  Entry? get base => widget.original ?? widget.template;
  bool get transfer => flow == Flow.transfer;
  String get storedTitle {
    final origin = base;
    final value = title.trim();
    // Keep explicit titles on a named plan. A reused account pair follows
    // the new direction, even after the form was closed and resumed.
    if (transfer &&
        origin != null &&
        origin.transfer &&
        value == '${book.nameOf(origin.account)} → ${book.nameOf(origin.to)}') {
      return '';
    }
    return value;
  }

  // A payment can carry its own currency without a linked wallet.
  late String unboundUnit;
  String get unit => book.card(source)?.unit ?? unboundUnit;
  String get sourceName =>
      book.card(source)?.name ?? (unit == 'CNY' ? '无账户' : '无账户 · $unit');
  String get into => book.card(target)?.unit ?? 'CNY';
  bool get exchange =>
      transfer && unit != into && source.isNotEmpty && target.isNotEmpty;
  int? get units => calculate(amount, digits: places(unit));
  bool get draftable => widget.original == null && !widget.asTemplate;
  List<Category> get options => book.categories
      .where(
        (c) =>
            c.income == (flow == Flow.income) && !c.hidden && c.parent.isEmpty,
      )
      .toList();
  Category? get suggestedCategory {
    if (!owner.classic) return options.firstOrNull;
    final income = flow == Flow.income;
    final recent =
        book.options[income ? 'recentIncomeCat' : 'recentExpenseCat'];
    final selected = recent is String ? book.category(recent) : null;
    if (selected != null &&
        selected.income == income &&
        !selected.hidden &&
        book.category(selected.parent)?.hidden != true) {
      return selected;
    }
    if (book.demo && !income) {
      final train = book.category('train');
      if (train != null && !train.hidden) return train;
    }
    return _receiptCategories(book, income).firstOrNull;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final draft = widget.resume ? book.draft : null;
    final e = base;
    final savedUnit = draft?['unit'];
    unboundUnit = savedUnit is String && currencies.containsKey(savedUnit)
        ? savedUnit
        : e?.unit ?? 'CNY';
    day = parseDate(draft?['date'] ?? '') ?? widget.day;
    time =
        draft?['time'] ??
        widget.original?.time ??
        widget.captureTime ??
        clockTime();
    flow = Flow.values.firstWhere(
      (x) => x.name == draft?['flow'],
      orElse: () => widget.flow ?? e?.intent ?? Flow.expense,
    );
    title = draft?['title'] ?? e?.title ?? '';
    note = draft?['note'] ?? e?.note ?? '';
    _noteInput = TextEditingController(text: note);
    final available = book.usable;
    // A shortage action fixes the recipient, even when it was the last
    // payer. Leave a missing payer empty instead of reversing the transfer.
    final funding =
        transfer && draft == null && e == null && widget.destination != null;
    target = draft?['target'] ?? widget.destination ?? e?.to ?? '';
    if (book.card(target) == null) target = '';
    String other(String id) =>
        available.where((a) => a.id != id).firstOrNull?.id ?? '';
    if (funding) {
      final desired = widget.source;
      source = available.any((a) => a.id == desired && desired != target)
          ? desired!
          : other(target);
    } else {
      source =
          draft?['source'] ??
          widget.original?.account ??
          widget.source ??
          e?.account ??
          available
              .where((a) => a.id == book.options['recent'])
              .firstOrNull
              ?.id ??
          available.where((a) => a.id == '微信钱包').firstOrNull?.id ??
          available.firstOrNull?.id ??
          '';
      if (book.card(source) == null ||
          (draft == null &&
              e == null &&
              !available.any((a) => a.id == source))) {
        source = '';
      }
      if (target == source) target = '';
      if (transfer && target.isEmpty) target = other(source);
    }
    plan =
        draft?['plan'] ??
        (widget.plan ||
            e?.planned == true ||
            day > 0 &&
                (e == null ||
                    owner.studio &&
                        widget.original == null &&
                        !widget.asTemplate));
    excludeBudget = draft?['excludeBudget'] ?? e?.excludeBudget ?? false;
    auto = draft?['auto'] ?? e?.auto ?? false;
    remind =
        draft?['remind'] ??
        widget.original?.remind ??
        owner.defaultPlanReminder;
    lead = draft?['lead'] ?? widget.original?.reminderLead ?? owner.defaultLead;
    cycle = Repeat.values.firstWhere(
      (v) => v.name == draft?['cycle'],
      orElse: () => e?.repeat ?? (widget.plan ? Repeat.monthly : Repeat.once),
    );
    final interval = draft?['everyDays'] ?? e?.everyDays;
    everyDays =
        cycle == Repeat.daily &&
            interval is int &&
            interval > 0 &&
            interval <= 9999
        ? interval
        : 0;
    limit = draft?['limit'] ?? e?.limit ?? 0;
    cat =
        book.category(draft?['category'] ?? e?.categoryId ?? '') ??
        book.category(e?.kind.name ?? '') ??
        suggestedCategory ??
        book.categories.first;
    amount =
        draft?['amount'] ?? (e == null ? '' : rawUnits(e.raw, places(e.unit)));
    if (recognition?.incomplete == true) amount = '';
    if (spoken) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !touched) refineEntry();
      });
    }
    replaceAmount = draft == null
        ? e != null && e.raw != 0
        : owner.hidden && amount.isNotEmpty;
    fee =
        draft?['fee'] ??
        (widget.original == null
            ? 0
            : (book.feeOf(widget.original!)?.raw ?? 0));
    received =
        draft?['received'] ??
        (e?.intoAmount == null
            ? ''
            : rawUnits(e!.received, places(e.targetUnit)));
    final savedPrice = draft?['dealRate'];
    final proposed = savedPrice != null
        ? DealRate.read(savedPrice)
        : e?.dealRate;
    if (proposed != null && proposed.covers(unit, into)) _dealRate = proposed;
    _fixedReceipt =
        owner.studio && draft?['fixedReceipt'] == true && received.isNotEmpty;
    _storedPair = received.isNotEmpty || _dealRate != null;
  }

  @override
  void dispose() {
    speechGeneration++;
    _inputChanges.dispose();
    _noteFocus.dispose();
    _noteInput.dispose();
    WidgetsBinding.instance.removeObserver(this);
    saveDraft?.cancel();
    if (!done && touched && draftable) {
      final host = owner;
      stash();
      final saved = host.book.draft;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!host.mounted || !identical(saved, host.book.draft)) return;
        host.change(() {});
        if (host.classic && saved != null) {
          host.tell(
            '刚填的还没存',
            symbol: Icons.receipt_long_outlined,
            label: '接着填',
            action: () {
              if (host.mounted && identical(saved, host.book.draft)) {
                host.edit(resume: true);
              }
            },
          );
        }
      });
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && !done && touched && draftable) {
      stash();
    }
  }

  void stash() {
    saveDraft?.cancel();
    if (!owner.mounted || !draftable || done) return;
    // A single background transition emits inactive, hidden and paused.
    // Keep the first synchronous snapshot. Retry after failure and never
    // suppress a new edit or a draft that was replaced elsewhere.
    if (!_draftChanged && identical(_lastDraft, book.draft)) {
      if (_draftWrite != null) {
        _retryDraft = true;
        return;
      }
      if (!owner.diskIssue) return;
    }
    book.draft =
        storedTitle.isEmpty &&
            note.isEmpty &&
            amount.isEmpty &&
            (!transfer || (received.isEmpty && fee == 0 && _dealRate == null))
        ? null
        : {
            'date': stamp(dateAt(day)),
            'time': time,
            'title': storedTitle,
            'note': note,
            'amount': amount,
            if (unit != 'CNY') 'unit': unit,
            'flow': flow.name,
            'source': source,
            'target': target,
            'received': received,
            if (_dealRate != null) 'dealRate': _dealRate!.json,
            if (_fixedReceipt) 'fixedReceipt': true,
            'fee': fee,
            'category': cat.id,
            'plan': plan,
            'cycle': cycle.name,
            if (everyDays > 0) 'everyDays': everyDays,
            'limit': limit,
            'auto': auto,
            'remind': remind,
            'excludeBudget': excludeBudget,
            'lead': lead,
          };
    final host = owner, ledger = book;
    final snapshot = _lastDraft = ledger.draft;
    _draftChanged = _retryDraft = false;
    final writing = _draftWrite = host.persist();
    unawaited(
      writing.then((ok) {
        if (!identical(writing, _draftWrite)) return;
        _draftWrite = null;
        // A close/background request may have joined the pending write.
        // Honour it if that write failed, even after this sheet was removed.
        if (!ok &&
            _retryDraft &&
            !_draftChanged &&
            host.mounted &&
            host.diskIssue &&
            identical(ledger, host.book) &&
            identical(snapshot, ledger.draft)) {
          unawaited(host.persist());
        }
      }),
    );
  }

  void toggleTransferDetails() {
    if (!mounted || busy || done || !transfer) return;
    owner.tick();
    setState(() => _transferDetails = !_transferDetails);
  }

  void refresh(VoidCallback edit, {_InputField? field}) {
    if (!mounted || busy || done) return;
    void apply() {
      if (recognition != null) {
        speechGeneration++;
        refining = false;
        suggestion = null;
        refinementError = null;
      }
      touched = true;
      error = success = null;
      edit();
    }

    if (field == null || !owner.classic) {
      setState(apply);
    } else {
      // The note has its own controller. Only amount-dependent text, or
      // a validation message being cleared, needs a rebuild on each key.
      final display =
          field == _InputField.amount || error != null || success != null;
      apply();
      if (display) _inputChanges.value++;
    }
    if (draftable) {
      _draftChanged = true;
      saveDraft?.cancel();
      saveDraft = Timer(const Duration(milliseconds: 510), stash);
    }
  }

  void pickFlow(int i) {
    owner.tick();
    refresh(() {
      flow = [Flow.expense, Flow.income, Flow.transfer][i];
      expandedCategory = pickedShop = null;
      cat = suggestedCategory ?? cat;
      if (transfer && (target.isEmpty || target == source)) {
        target = book.usable.where((c) => c.id != source).firstOrNull?.id ?? '';
      }
      title = '';
    });
  }

  Future<void> pickAccount(bool dest) async {
    final id = await owner.accountPicker(
      dest ? target : source,
      // With two selected accounts the classic picker keeps their order.
      // Either side can be changed first. A temporary same-card pair stays
      // a draft and submit() will not post it. With one account still
      // missing, offer only valid destinations or “添加账户”.
      exclude: transfer && (!owner.classic || source.isEmpty || target.isEmpty)
          ? (dest ? source : target)
          : null,
      mandatory: transfer,
      title: transfer ? (dest ? '转入账户' : '转出账户') : '选择账户',
    );
    if (id == null || id == (dest ? target : source)) return;
    refresh(() {
      final outgoing = unit, incoming = into;
      _reverseFee = 0;
      if (dest) {
        target = id;
      } else {
        if (id.isEmpty) unboundUnit = outgoing;
        source = id;
        if (unit != outgoing) fee = 0;
      }
      // Reselecting a wallet is not a new currency conversion.
      if (unit != outgoing || into != incoming) {
        received = '';
        _dealRate = null;
        _fixedReceipt = false;
        _storedPair = false;
      }
    });
  }

  Future<void> editTime() async {
    final result = await owner.chooseDay(day, time);
    if (result == null) return;
    refresh(() {
      if (!widget.plan &&
          cycle == Repeat.once &&
          widget.original == null &&
          day != result.$1) {
        plan = result.$1 > 0;
      }
      day = result.$1;
      time = result.$2;
    });
  }

  void displayIntake(VoidCallback action) => setState(action);

  Future<void> dictateEntry({String? transcript}) async {
    final draft = await owner.spokenDraft(transcript: transcript);
    if (!mounted || draft == null || busy) return;
    applyIntake(draft, voice: true);
    refineEntry();
  }

  Future<void> photoEntry() async {
    final result = await owner.receiptDraft();
    if (mounted && result != null && !busy) applyIntake(result, voice: false);
  }

  void applyIntake(IntakeDraft draft, {required bool voice}) {
    final c =
        draft.category ??
        (draft.income == cat.income
            ? cat
            : _receiptCategories(book, draft.income).firstOrNull);
    if (c == null) return;
    refresh(() {
      cat = c;
      expandedCategory = pickedShop = null;
      flow = draft.income ? Flow.income : Flow.expense;
      title = draft.title;
      day = draft.day;
      time = draft.clock ?? clockTime();
      source = draft.account ?? source;
      if (!PaymentReceipt.usable(book.card(source)) ||
          book.card(source)?.unit != 'CNY') {
        source = '';
      }
      spoken = voice;
      recognition = draft;
      unboundUnit = 'CNY';
      enterAmount(draft.incomplete ? '' : rawUnits(draft.amount, 2));
      replaceAmount = !draft.incomplete;
    });
  }

  Future<void> merchant() async {
    final result = await owner.merchantPicker(title, cat);
    if (result == null) return;
    refresh(() {
      pickedShop = expandedCategory = null;
      title = result;
      final matching = book.suggestMerchant(title, income: flow == Flow.income);
      if (matching != null &&
          !matching.hidden &&
          book.category(matching.parent)?.hidden != true &&
          matching.income == (flow == Flow.income)) {
        cat = matching;
      }
    });
  }

  Future<void> configure() async {
    await owner.panel(
      '日期与周期',
      (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          void apply(VoidCallback fn) {
            refresh(fn);
            if (ctx.mounted) update(() {});
          }

          return Column(
            children: [
              _Section([
                _Option(
                  '发生时间',
                  () async {
                    await editTime();
                    if (ctx.mounted) update(() {});
                  },
                  value: '${shortDate(dateAt(day))} $time',
                  icon: Icons.schedule_rounded,
                ),
                _Option(
                  '记为计划',
                  () => apply(() => plan = !plan),
                  flag: plan,
                  icon: Icons.event_repeat_rounded,
                ),
              ]),
              if (plan)
                _Section(
                  [
                    _Option('重复', () async {
                      final c = await owner.choice<String>('重复周期', [
                        for (final r in Repeat.values) (r.name, r.label),
                        ('customDays', '按天重复'),
                      ], current: everyDays > 0 ? 'customDays' : cycle.name);
                      if (c == null || !ctx.mounted) return;
                      if (c == 'customDays') {
                        final initial = everyDays > 0
                            ? everyDays
                            : cycle == Repeat.daily
                            ? 1
                            : 30;
                        final days = await owner._billInterval(initial, day);
                        if (days == null || !ctx.mounted) return;
                        apply(() {
                          cycle = days == 30
                              ? Repeat.every30Days
                              : Repeat.daily;
                          everyDays = days == 1 || days == 30 ? 0 : days;
                        });
                      } else {
                        apply(() {
                          cycle = Repeat.values.byName(c);
                          everyDays = 0;
                        });
                      }
                    }, value: cycleCaption),
                    if (cycle != Repeat.once)
                      _Option('期数', () async {
                        final text = await owner.input(
                          '期数',
                          initial: limit == 0 ? '' : '$limit',
                          hint: '留空表示持续',
                          numeric: true,
                          max: 4,
                          check: (s) => s.isEmpty || (int.tryParse(s) ?? 0) > 0
                              ? null
                              : '请输入正整数',
                        );
                        if (text != null) {
                          apply(() => limit = int.tryParse(text) ?? 0);
                        }
                      }, value: limit == 0 ? '持续' : '$limit 期'),
                    _Option(
                      '到期自动记账',
                      () => apply(() => auto = !auto),
                      flag: auto,
                    ),
                    _Option(
                      '提醒',
                      () => apply(() => remind = !remind),
                      flag: remind,
                    ),
                    if (remind)
                      _Option('提前', () async {
                        final n = await owner.choice('提前提醒', [
                          for (int i in [0, 1, 3, 7])
                            (i, i == 0 ? '当天' : '$i 天'),
                        ], current: lead);
                        if (n != null) apply(() => lead = n);
                      }, value: lead == 0 ? '当天' : '$lead 天'),
                    if (remind && !owner.remindersEnabled)
                      _Option(
                        '账单提醒',
                        () async {
                          await owner.reminderPage();
                          if (ctx.mounted) apply(() {});
                        },
                        value: '未开启',
                        icon: Icons.notifications_none_rounded,
                      ),
                  ],
                  note: auto && book.options['postDue'] != true
                      ? '还需在计划设置中启用自动记账。'
                      : null,
                ),
              _Button(
                '完成',
                () => Navigator.pop(ctx),
                fill: true,
                primary: true,
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> selectCat(Category c) async {
    owner.tick();
    final children = book.categories.where(
      (e) => e.parent == c.id && !e.hidden,
    );
    if (children.isNotEmpty) {
      final result = await owner.panel<Category>(
        '选择分类',
        (ctx) => _CategoryTiles(
          [c, ...children],
          cat.id,
          (item) => Navigator.pop(ctx, item),
          prefix: 'composer-class',
        ),
      );
      if (result == null) return;
      c = result;
    }
    refresh(() => cat = c);
  }

  void key(String k) {
    owner.tick();
    refresh(() {
      final clear = masked || replaceAmount && !['+', '−', '⌫'].contains(k);
      enterAmount(enterKey(clear ? '' : amount, k, places(unit)));
    }, field: _InputField.amount);
  }

  void enterAmount(String value) {
    if (!_fixedReceipt &&
        received.isNotEmpty &&
        value != amount &&
        calculate(value, digits: places(unit)) != units) {
      received = '';
    }
    amount = value;
    _restoredAmount = false;
    replaceAmount = false;
  }

  void fail(String message) {
    if (mounted) {
      setState(() {
        error = message;
        busy = false;
      });
    }
  }

  Future<void> submit(bool more) async {
    if (busy || done || more && success != null && amount.isEmpty) return;
    final n = units;
    if (n == null || n <= 0) {
      fail(amount.isEmpty && recognition != null ? '请输入金额' : '请输入正数，检查小数位和算式');
      return;
    }
    if (transfer && (target.isEmpty || source.isEmpty || target == source)) {
      fail('请选择不同的转出和转入账户');
      return;
    }
    // A posted fee is its own linked expense. Plans have no fee field.
    // A change of date or type must not silently withdraw that expense.
    if (transfer && plan && fee > 0) {
      fail('计划不含手续费，请先取消费用或改为入账');
      return;
    }
    final original = widget.original;
    final booked =
        original != null && original.raw == n && original.unit == unit
        ? original
        : null;
    final converted = booked?.fen ?? book.convert(n, unit);
    if (converted == null && !transfer) {
      fail('请先在钱包设置 $unit 报价');
      return;
    }
    final arrived = exchange ? arrival(n) : n;
    if (transfer && (arrived == null || arrived <= 0)) {
      fail('请填写实际到账金额');
      return;
    }
    final name = storedTitle;
    final text = transfer
        ? (name.isNotEmpty
              ? name
              : '${book.nameOf(source)} → ${book.nameOf(target)}')
        : (name.isEmpty ? cat.name : name);
    final entry = Entry(
      day,
      time,
      text,
      converted ?? 0,
      transfer ? Kind.train : cat.icon,
      flow: plan ? Flow.planned : flow,
      plannedFlow: flow,
      account: source,
      to: transfer ? target : '',
      nativeAmount: n,
      unit: unit,
      quoted: booked?.quoted,
      targetUnit: transfer ? into : 'CNY',
      intoAmount: transfer ? arrived : null,
      dealRate: exchange ? _dealRate : null,
      billPrice: !plan && flow == Flow.expense && unit == 'CNY'
          ? original?.billPrice
          : null,
      categoryId: transfer ? '' : cat.id,
      subtype: transfer ? '' : cat.name,
      note: note.trim(),
      excludeBudget: flow == Flow.expense && excludeBudget,
      repeat: plan ? cycle : Repeat.once,
      everyDays: plan && cycle == Repeat.daily ? everyDays : 0,
      paused: plan && original?.paused == true,
      limit: !plan || cycle == Repeat.once ? 0 : limit,
      auto: plan && auto,
      remind: plan && remind,
      reminderLead: lead,
      occurrence: original?.occurrence ?? '',
      link: original?.link ?? '',
    );
    setState(() => busy = true);
    saveDraft?.cancel();
    if (original == null && !widget.asTemplate && entry.counts && !more) {
      final match = ReceiptMatch.find(book, entry);
      if (match != null &&
          (name.isNotEmpty ||
              match.entry.isRefund ||
              book.imported(match.entry) ||
              match.entry.occurrence.isNotEmpty)) {
        final rev = book.revision;
        final keep = await owner.reviewMatch(entry, match);
        if (!mounted) return;
        if (keep != true || book.revision != rev) {
          if (keep == false && book.revision == rev) {
            done = true;
            if (draftable) owner.mutate(() => book.draft = null);
            Navigator.pop(context);
          } else {
            fail(keep == null ? '' : '账本已更新，请重新核对');
          }
          return;
        }
      }
    }
    late Entry stored;
    try {
      owner.change(() {
        if (widget.asTemplate) {
          if (transfer || plan) throw const FormatException('模板仅支持支出或收入');
          final id = widget.template?.id ?? book.newId('t');
          stored = entry.copy(id: id);
          final existing = book.templates
              .where((t) => t.entry.id == id)
              .firstOrNull;
          if (existing == null) {
            book.templates.add(QuickItem(stored));
          } else {
            existing.entry = stored;
            if (stored.account.isNotEmpty) existing.askAccount = false;
          }
          book.touch();
        } else {
          stored = book.postEntry(
            entry,
            previous: original,
            fee: transfer && !plan ? fee : 0,
          );
        }
        if (draftable && (widget.resume || touched)) book.draft = null;
        if (name.isNotEmpty && !transfer && !widget.asTemplate && !plan) {
          book.rememberMerchant(name, cat);
        }
        if (source.isNotEmpty) book.options['recent'] = source;
        if (owner.classic && !transfer && !widget.asTemplate) {
          book.options[flow == Flow.income
                  ? 'recentIncomeCat'
                  : 'recentExpenseCat'] =
              cat.id;
        }
      });
    } on FormatException catch (e) {
      fail(e.message);
      return;
    }
    touched = false;
    if (!mounted) return;
    if (!more) {
      done = true;
      Navigator.pop(context, stored);
    } else {
      owner.tick();
      setState(() {
        fee = _reverseFee = 0;
        _transferDetails = false;
        _dealRate = null;
        _fixedReceipt = false;
        _restoredAmount = _storedPair = false;
        replaceAmount = false;
        spoken = false;
        recognition = suggestion = null;
        speechGeneration++;
        excludeBudget = false;
        pickedShop = expandedCategory = null;
        amount = title = note = received = '';
        _noteInput.clear();
        time = clockTime();
        busy = false;
        success = '已记入 $text';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (owner.classic) return classicEntry(context);
    final tone = transfer ? const Color(0xff3f69ac) : _catColor(cat);

    final label = transfer
        ? '转账'
        : title.isEmpty
        ? cat.name
        : '${cat.name}  ·  $title';
    final expression =
        amount.contains('+') ||
        amount.contains('−') ||
        amount.endsWith('.') ||
        amount.endsWith('0') && amount.contains('.');
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final top = MediaQuery.paddingOf(owner.context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: LayoutBuilder(
        builder: (ctx, box) {
          final h = box.maxHeight - top - bottom;
          final mini = h < 620;
          final head = (h * .326).clamp(176.0, 260.0);
          final keys = (h * .315).clamp(182.0, 271.0);
          final icon = mini ? 37.0 : (head * .237).clamp(44.0, 62.0);
          return Material(
            color: context.sheet,
            child: SingleChildScrollView(
              child: SizedBox(
                height: math.max(box.maxHeight, top + bottom + 548),
                child: Column(
                  children: [
                    ClipPath(
                      clipper: const _Serif(),
                      child: AnimatedContainer(
                        duration: Duration(
                          milliseconds: owner.reduce ? 0 : 330,
                        ),
                        curve: Curves.easeOutCubic,
                        height: top + head,
                        padding: EdgeInsets.fromLTRB(13, top + 3, 13, 10),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              mix(const Color(0xff181924), tone, .12),
                              mix(const Color(0xff25324a), tone, .7),
                              mix(const Color(0xff16141e), tone, .95),
                            ],
                          ),
                        ),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                ActionIcon(
                                  Icons.close_rounded,
                                  '关闭',
                                  () => Navigator.pop(context),
                                  fg: Colors.white,
                                  fill: Colors.white.withValues(alpha: .105),
                                  size: 20,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Theme(
                                    data: Theme.of(context)
                                        .copyWith(brightness: Brightness.dark),
                                    child: _Segments(
                                      widget.asTemplate
                                          ? ['支出', '收入']
                                          : ['支出', '收入', '转账'],
                                      transfer
                                          ? 2
                                          : flow == Flow.income
                                          ? 1
                                          : 0,
                                      pickFlow,
                                      reduce: owner.reduce,
                                      height: 42,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 7),
                                if (!widget.asTemplate)
                                  ActionIcon(
                                    Icons.event_repeat_rounded,
                                    '周期与计划',
                                    configure,
                                    fg: plan ? ink : Colors.white,
                                    fill: plan
                                        ? paper
                                        : Colors.white.withValues(alpha: .105),
                                    size: 19,
                                  )
                                else
                                  const SizedBox(width: 48),
                              ],
                            ),
                            const Spacer(),
                            GestureDetector(
                              key: const Key('merchant'),
                              onTap: transfer ? null : merchant,
                              behavior: HitTestBehavior.opaque,
                              child: Column(
                                children: [
                                  AnimatedSwitcher(
                                    duration: Duration(
                                      milliseconds: owner.reduce ? 0 : 245,
                                    ),
                                    child: transfer
                                        ? Icon(
                                            Icons.swap_horiz_rounded,
                                            size: icon,
                                            color: Colors.white,
                                          )
                                        : _Badge(
                                            cat,
                                            size: icon,
                                            key: ValueKey(cat.id),
                                            solid: true,
                                          ),
                                  ),
                                  SizedBox(height: mini ? 3 : 6),
                                  SizedBox(
                                    height: 20,
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Flexible(
                                          child: fitText(
                                            widget.asTemplate
                                                ? '随手记 · $label'
                                                : label,
                                            type(
                                              15.5,
                                              weight: semibold,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                        if (!transfer)
                                          const Icon(
                                            Icons.expand_more_rounded,
                                            color: Colors.white70,
                                            size: 17,
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            SizedBox(
                              height: mini ? 35 : head * .22,
                              child: GestureDetector(
                                onLongPress: amountEditor,
                                child: fitText(
                                  masked ? '••••' : cash(previewValue, unit),
                                  type(
                                    44,
                                    color: Colors.white,
                                    weight: strong,
                                    spacing: -1.1,
                                  ),
                                ),
                              ),
                            ),
                            const Spacer(),
                            SizedBox(
                              height: 18,
                              child: fitText(
                                error ??
                                    success ??
                                    (!masked && expression
                                        ? amount
                                        : plan
                                        ? '计划  ·  $cycleCaption'
                                        : widget.asTemplate
                                        ? '保存为模板'
                                        : widget.original != null
                                        ? '编辑账目'
                                        : book.demo
                                        ? '示例账本'
                                        : ''),
                                type(
                                  12.5,
                                  color: error == null
                                      ? Colors.white.withValues(alpha: .84)
                                      : const Color(0xffffe2bc),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                          ],
                        ),
                      ),
                    ),
                    Expanded(child: transfer ? transfers() : categories()),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 5),
                      child: Row(
                        children: [
                          if (!transfer) ...[
                            Expanded(
                              flex: 9,
                              child: _Button(
                                sourceName,
                                () => pickAccount(false),
                                small: true,
                                icon: Icons.wallet_outlined,
                                fill: true,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (!widget.asTemplate) ...[
                            Expanded(
                              flex: 12,
                              child: _Button(
                                '${dayName(day)} $time',
                                editTime,
                                icon: Icons.calendar_today_rounded,
                                small: true,
                                fill: true,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            flex: 8,
                            child: _Button(
                              note.isEmpty ? '备注' : note,
                              () async {
                                final text = await owner.input(
                                  '备注',
                                  initial: note,
                                  max: 500,
                                );
                                if (text != null) refresh(() => note = text);
                              },
                              small: true,
                              fill: true,
                              fg: note.isEmpty ? ctx.secondary : ctx.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(10, 4, 10, bottom + 6),
                      child: _MoneyKeys(
                        height: keys,
                        press: key,
                        reduce: owner.reduce,
                        again:
                            widget.original == null &&
                                !widget.asTemplate &&
                                !plan
                            ? () => submit(true)
                            : null,
                        accept: busy ? null : () => submit(false),
                        label: widget.asTemplate
                            ? '保存'
                            : plan
                            ? '保存计划'
                            : widget.original != null
                            ? '保存'
                            : '完成',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget categories() {
    final list = options;
    final slots = MediaQuery.sizeOf(context).width < 346 ? 4 : 5;
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
      key: ValueKey(flow),
      itemCount: list.length + 1,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: slots,
        mainAxisExtent: 75,
      ),
      itemBuilder: (ctx, i) {
        final c = list.elementAtOrNull(i);
        final active = c != null && (c.id == cat.id || cat.parent == c.id);
        return Semantics(
          selected: active,
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            key: ValueKey('cat-${c?.id ?? "manage"}'),
            onTap: () async {
              if (c != null) {
                await selectCat(c);
              } else {
                await owner.manageCategories();
                if (mounted) setState(() {});
              }
            },
            onLongPress: c == null
                ? null
                : () async {
                    await owner.changeCategory(c);
                    if (mounted) setState(() {});
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (c != null)
                    _Badge(c, size: 43, solid: active)
                  else
                    Container(
                      width: 43,
                      height: 43,
                      decoration: BoxDecoration(
                        color: ctx.surface,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Icon(
                        Icons.tune_rounded,
                        color: ctx.secondary,
                        size: 21,
                      ),
                    ),
                  const SizedBox(height: 5),
                  SizedBox(
                    height: 16,
                    child: fitText(
                      c == null
                          ? '管理'
                          : active
                          ? cat.name
                          : c.name,
                      type(
                        12.5,
                        color: active ? ctx.text : ctx.secondary,
                        weight: active ? strong : FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget transfers() {
    Widget cell(bool dest) {
      final id = dest ? target : source;
      final a = book.card(id);
      return Expanded(
        child: GestureDetector(
          key: Key(dest ? 'into' : 'from'),
          onTap: () => pickAccount(dest),
          child: Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: context.surface,
              borderRadius: BorderRadius.circular(19),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dest ? '转入' : '转出',
                  style: type(12, color: context.secondary),
                ),
                const SizedBox(height: 7),
                SizedBox(
                  height: 24,
                  child: fitText(a?.name ?? '选择账户', type(18, weight: strong)),
                ),
                const SizedBox(height: 5),
                SizedBox(
                  height: 18,
                  child: fitText(
                    a == null
                        ? ''
                        : owner.hidden || !a.track
                        ? a.unit
                        : cash(book.balance(id), a.unit),
                    type(13, color: context.secondary),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(15, 13, 15, 9),
      child: Column(
        children: [
          Row(
            children: [
              cell(false),
              ActionIcon(Icons.swap_horiz_rounded, '交换账户', swapAccounts),
              cell(true),
            ],
          ),
          if (exchange || !plan || fee > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _Section([
                if (!plan || fee > 0)
                  _Option(
                    '转账手续费',
                    transferFee,
                    value: fee > 0 ? owner.visibleCash(fee, unit) : '无',
                  ),
                if (exchange)
                  _Option('实际到账', receiptValue, value: arrivedLabel),
              ], space: 0),
            ),
        ],
      ),
    );
  }
}

class _Serif extends CustomClipper<Path> {
  const _Serif();
  @override
  Path getClip(Size size) {
    final n = (size.width / 14).round();
    final p = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height - 6);
    for (int i = n - 1; i >= 0; i--) {
      p.lineTo((i + .5) * size.width / n, size.height);
      p.lineTo(i * size.width / n, size.height - 6);
    }
    return p..close();
  }

  @override
  bool shouldReclip(_Serif old) => false;
}

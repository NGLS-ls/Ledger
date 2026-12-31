part of 'main.dart';

class _CardDraft {
  _CardDraft(this.old, AccountType? preset, String code, LedgerBook book)
    : name = old?.name ?? '',
      tail = old?.tail ?? '',
      note = old?.note ?? '',
      type = old?.type ?? preset ?? AccountType.bank,
      currency = old?.unit ?? code,
      style = old?.style ?? 4,
      icon = old?.icon ?? 33,
      emblem = old?.emblem ?? '',
      cardImage = old?.cardImage ?? '',
      network = old?.network ?? CardNetwork.none,
      track = old?.track ?? true,
      included = old?.included ?? true,
      limit = old?.limit ?? 0,
      due = old?.dueDay ?? 0,
      balance = old == null
          ? 0
          : old.opening + (book.computeChanges()[old.id] ?? 0) {
    if (old != null && icon < 16) {
      final known = _issuerMatch(name);
      if (known >= 16) icon = known;
    }
  }
  final Account? old;
  String name, tail, note, currency, emblem, cardImage;
  CardNetwork network;
  AccountType type;
  int style, icon, balance, limit, due;
  bool track, included;
  bool changed = false, manual = false, adjusted = false, leaving = false;
  bool get debit => type.debtLike;
  Account describe(String id, {int? opening}) => Account(
    id,
    name.trim(),
    opening ?? balance,
    exactOpening: old?.unit == currency && old?.opening == (opening ?? balance)
        ? old?.exactOpening
        : null,
    tail: tail.trim(),
    style: style,
    unit: currency,
    icon: icon,
    emblem: emblem,
    cardImage: cardImage,
    network: network,
    track: track,
    included: included,
    type: type,
    limit: debit ? limit : 0,
    dueDay: debit ? due : 0,
    note: note,
    archived: old?.archived ?? false,
    origin: old?.origin ?? '',
    principal: old?.principal ?? 0,
  );
}

extension _IssueCard on _OverviewState {
  Future<Account?> createPass({
    Account? old,
    AccountType? preset,
    String initialCurrency = 'CNY',
    _CardDraft? resume,
  }) async {
    if (old != null && old.type.receivableOrDebt) {
      return editLoanRecord(old);
    }
    final draft = resume ?? _CardDraft(old, preset, initialCurrency, book);
    if (draft.old != null && !book.accounts.contains(draft.old)) {
      notice('账户已更新，请重新打开');
      return null;
    }
    final result = await surface<Account>(
      (ctx) => _AccountEditor(this, draft),
      routeName: 'edit-card',
    );
    if (!mounted) return null;
    if (result == null && draft.changed && !draft.leaving) {
      tell(
        '刚填的还没存',
        symbol: Icons.receipt_long_outlined,
        label: '接着填',
        action: () {
          if (mounted) createPass(resume: draft);
        },
      );
    }
    return result;
  }

  Future<String?> selectCardMoney(String current) {
    String filter = '';
    return receiptPanel<String>(
      (context) => StatefulBuilder(
        builder: (ctx, update) {
          final codes = currencies.entries
              .where(
                (c) => '${c.key} ${c.value} ${symbolOf(c.key)}'
                    .toLowerCase()
                    .contains(filter),
              )
              .toList();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _ReceiptGrip(),
              Text('选择币种', style: type(18, weight: strong)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                child: TextField(
                  onChanged: (s) =>
                      update(() => filter = s.trim().toLowerCase()),
                  key: const Key('bank-currency-search'),
                  decoration: InputDecoration(
                    hintText: '名称或代码',
                    filled: true,
                    fillColor: ctx.sheet,
                    prefixIcon: const Icon(Icons.search_rounded),
                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 17),
                  itemCount: codes.length,
                  itemBuilder: (context, i) {
                    final code = codes[i].key;
                    final rate = book.rate(code);
                    return _ChoiceItem(
                      '${codes[i].value}  $code',
                      code == current
                          ? '现在用的'
                          : rate == null
                          ? '没有报价，可稍后设置'
                          : '1 $code ≈ ¥${rawUnits(rate, 6)}',
                      code == current,
                      () => Navigator.pop(context, code),
                      mark: SizedBox.square(
                        dimension: 33,
                        child: fitText(
                          symbolOf(code),
                          type(19, weight: strong),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> closeCard(Account a, BuildContext ctx) async {
    final linked = book.hasLinks(a.id);
    if (linked &&
        book.plans.values.any(
          (e) => e.involves(a.id) && !e.paused && book.nextDue(e) != null,
        )) {
      notice('请先暂停或更换用这张卡的账单');
      return;
    }
    final verb = linked ? '归档' : '删除';
    final ok = await archiveConfirm(
      '$verb这个账户？',
      linked ? '保留流水和净资产设置，不再用于新账。' : '${a.name} 没有关联流水。移除后，余额也会从净资产扣除。',
      verb,
      caution: true,
    );
    if (!ok || !mounted || !ctx.mounted) return;
    final index = book.accounts.indexOf(a);
    if (index < 0 || book.hasLinks(a.id) != linked) {
      notice('账户已有变动，请重试');
      return;
    }
    final oldTemplateIds = book.templates
        .where((q) => q.active && q.entry.involves(a.id))
        .map((t) => t.entry.id)
        .toSet();
    mutate(() {
      if (linked) {
        a.archived = true;
        for (final q in book.templates) {
          if (oldTemplateIds.contains(q.entry.id)) q.active = false;
        }
      } else {
        book.accounts.remove(a);
      }
      unveiled.remove(a.id);
      if (account == a.id) account = null;
    });
    Navigator.pop(ctx);
    notice(
      '已$verb${a.name}',
      undo: () {
        if (!mounted || !linked && book.accounts.any((c) => c.name == a.name)) {
          return;
        }
        mutate(() {
          if (linked) {
            a.archived = false;
            for (final q in book.templates) {
              if (oldTemplateIds.contains(q.entry.id)) q.active = true;
            }
          } else {
            book.accounts.insert(index.clamp(0, book.accounts.length), a);
          }
        });
      },
    );
  }
}

class _AccountEditor extends StatefulWidget {
  const _AccountEditor(this.host, this.draft);
  final _OverviewState host;
  final _CardDraft draft;
  @override
  State<_AccountEditor> createState() => _AccountEditorState();
}

class _AccountEditorState extends State<_AccountEditor> {
  _OverviewState get host => widget.host;
  LedgerBook get book => host.book;
  _CardDraft get d => widget.draft;
  bool get linked => d.old != null && book.hasLinks(d.old!.id);
  final pane = PageController();
  bool preview = false, busy = false;
  String? error;
  static const styles = [4, 0, 2, 1, 3, 5, 6, 7, 8, 9];
  static const options = [
    AccountType.bank,
    AccountType.credit,
    AccountType.payLater,
    AccountType.debit,
    AccountType.virtual,
    AccountType.store,
    AccountType.pocket,
    AccountType.other,
  ];
  static const iconShelf = [
    33,
    16,
    17,
    18,
    19,
    20,
    21,
    22,
    34,
    35,
    23,
    24,
    25,
    26,
    27,
    28,
    29,
    30,
    31,
    32,
    36,
    37,
    38,
    39,
    40,
    41,
    42,
    46,
    47,
    48,
    49,
    43,
    44,
    45,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final i = iconShelf.indexOf(d.icon);
      if (pane.hasClients && i >= 10) pane.jumpToPage(i ~/ 10);
    });
  }

  @override
  void dispose() {
    pane.dispose();
    super.dispose();
  }

  void update(VoidCallback action) {
    if (mounted) {
      setState(() {
        d.changed = true;
        error = null;
        action();
      });
    }
  }

  void warn(String message) {
    if (mounted) {
      setState(() => error = message);
      host.notice(message);
    }
  }

  void hideKeys() => FocusScope.of(context).unfocus();
  Future<void> balance() async {
    hideKeys();
    final code = d.currency;
    final label = d.debit ? '当前欠款' : '当前余额';
    final n = await host._billAmount(
      code,
      d.debit ? -d.balance : d.balance,
      signed: true,
      label: label,
      zero: true,
    );
    if (n != null) {
      update(() {
        d.balance = d.debit ? -n : n;
        d.adjusted = true;
      });
    }
  }

  Future<void> pickPhoto({Brand? brand}) async {
    if (busy) return;
    hideKeys();
    setState(() => busy = true);
    try {
      final String? result;
      if (brand != null) {
        var data = host.brandStore?.slot(brand).value;
        if (data == null) {
          if (!await host.allow(Online.icons) || !mounted) return;
          final job = MarkSearch(host.online);
          try {
            final bytes = await job.brandBytes(brand);
            data = (await prepareMark(
              bytes,
              brand: true,
              keepOriginal: false,
            )).preferred;
          } finally {
            job.cancel();
          }
        }
        result = base64Encode(data);
      } else {
        result = await host.getMark(query: d.name, reset: d.emblem.isNotEmpty);
      }
      if (!mounted || result == null) return;
      final confirmed = result;
      book.validateEmblem(confirmed, replacing: d.old);
      update(() {
        d.emblem = confirmed;
        d.manual = true;
      });
    } on FormatException catch (e) {
      warn(e.message);
    } on PlatformException catch (e) {
      warn(e.message ?? '无法打开这张图');
    } catch (_) {
      warn('未能载入图片');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pickCardImage() async {
    if (busy) return;
    hideKeys();
    setState(() => busy = true);
    try {
      final photo = await device.invokeMethod<String>('pickCardImage');
      if (photo == null || photo.isEmpty || !mounted || !host.mounted) return;
      book.validateCardImage(photo, replacing: d.old);
      update(() => d.cardImage = photo);
    } on FormatException catch (e) {
      warn(e.message);
    } on PlatformException catch (e) {
      warn(e.message ?? '无法打开这张图');
    } catch (_) {
      warn('未能载入图片');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pickNetwork() async {
    hideKeys();
    final picked = await host.serviceSheet<CardNetwork>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          host.serviceTitle(ctx.uiLabel('卡组织')),
          for (final network in CardNetwork.values)
            _ChoiceItem(
              ctx.uiLabel(network.label),
              '',
              d.network == network,
              () => Navigator.pop(ctx, network),
            ),
        ],
      ),
    );
    if (picked != null && picked != d.network) update(() => d.network = picked);
  }

  void chooseIcon(int id) {
    update(() {
      d.emblem = '';
      d.icon = id;
      d.manual = true;
    });
    final i = iconShelf.indexOf(id);
    if (pane.hasClients && i >= 0) {
      pane.animateToPage(
        i ~/ 10,
        duration: Duration(milliseconds: host.reduce ? 1 : 265),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void chooseCurrency(String code) {
    if (d.currency == code) return;
    if (linked) {
      warn('已有流水或账单，不能更改币种');
      return;
    }
    int nextBalance, nextLimit;
    try {
      final converted = book.convert(d.balance, d.currency, code);
      final limit = book.convert(d.limit, d.currency, code);
      if (converted == null || limit == null) {
        warn('当前金额无法折算，请先设置汇率或清零');
        return;
      }
      nextBalance = converted;
      nextLimit = limit;
      if (nextBalance.abs() > maxUnits || nextLimit > maxUnits) {
        throw const FormatException('折算后金额超出范围');
      }
    } on FormatException catch (e) {
      warn(e.message);
      return;
    }
    update(() {
      d.balance = nextBalance;
      d.limit = nextLimit;
      d.currency = code;
      d.adjusted = true;
    });
  }

  void save() {
    if (busy || !mounted || !host.mounted) return;
    hideKeys();
    final name = d.name.trim();
    final prior = d.old;
    if (name.isEmpty ||
        name.length > 48 ||
        book.accounts.any((a) => a.id != prior?.id && a.name == name)) {
      warn('请填写不重复的账户名');
      return;
    }
    if (d.tail.isNotEmpty && !RegExp(r'^\d{4}$').hasMatch(d.tail)) {
      warn('尾号填四位数字或留空');
      return;
    }
    if (prior == null && book.accounts.length >= 500) {
      warn('账户已满');
      return;
    }
    if (prior != null && !book.accounts.contains(prior)) {
      warn('账户刚刚有变动，请重新打开');
      return;
    }
    if (prior != null && linked && d.currency != prior.unit) {
      warn('已有流水或账单，不能更改币种');
      return;
    }
    if (d.balance.abs() > maxUnits || d.limit > maxUnits) {
      warn('金额超出范围');
      return;
    }
    try {
      book.validateEmblem(d.emblem, replacing: prior);
      book.validateCardImage(d.cardImage, replacing: prior);
      final position = prior == null ? -1 : book.accounts.indexOf(prior);
      final original = prior?.opening ?? d.balance;
      final next = d.describe(
        prior?.id ?? book.newId('a'),
        opening: linked ? original : d.balance,
      );
      final adjust = linked && d.adjusted && d.track;
      if (!host._validBalance(
        next,
        prior,
        balance: adjust ? d.balance : null,
      )) {
        warn('账户余额超出可折算范围');
        return;
      }
      if (adjust) {
        final oldBalance = original + (book.computeChanges()[next.id] ?? 0);
        final delta = d.balance - oldBalance;
        if (delta.abs() > maxUnits ||
            ((book.convert(delta, d.currency) ?? 0).abs() > maxUnits * 100)) {
          warn('调整后的金额超出范围');
          return;
        }
      }
      host.mutate(() {
        if (position < 0) {
          book.accounts.add(next);
        } else {
          book.accounts[position] = next;
          try {
            if (adjust) {
              book.touch();
              book.correct(next.id, d.balance);
            }
          } catch (_) {
            book.accounts[position] = prior!;
            book.touch();
            rethrow;
          }
        }
        host.unveiled.remove(next.id);
      });
      d.leaving = true;
      Navigator.pop(context, next);
    } on FormatException catch (e) {
      warn(e.message);
    }
  }

  Widget badge(
    String title,
    IconData icon,
    VoidCallback tap, {
    bool filled = false,
    Key? key,
  }) => GestureDetector(
    key: key,
    behavior: HitTestBehavior.opaque,
    onTap: tap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        color: filled ? context.text : context.sheet,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 16,
            color: filled ? context.surface : context.secondary,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              title,
              style: type(
                13,
                color: filled ? context.surface : context.secondary,
              ),
            ),
          ),
        ],
      ),
    ),
  );
  Widget marker(String title) => Text(
    title,
    style: type(13.4, color: context.secondary, weight: semibold),
  );
  Widget pill(String label, bool active, VoidCallback tap, {Key? key}) =>
      GestureDetector(
        key: key,
        onTap: tap,
        child: AnimatedContainer(
          duration: Duration(milliseconds: host.reduce ? 0 : 160),
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            color: active ? context.text : context.sheet,
          ),
          child: Text(
            label,
            style: type(
              14.6,
              color: active ? context.surface : context.text,
              weight: semibold,
            ),
          ),
        ),
      );
  Widget field(String label, String value, VoidCallback press, {Key? key}) =>
      GestureDetector(
        key: key,
        onTap: press,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(
            color: context.sheet,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Flexible(
                child: Text(label, style: type(14.5, color: context.secondary)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: fitText(
                  value,
                  type(
                    15.5,
                    weight: strong,
                    color: value == '不填' ? context.secondary : context.text,
                  ),
                  alignment: Alignment.centerRight,
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 17,
                color: context.secondary,
              ),
            ],
          ),
        ),
      );
  Widget inputBox(
    String initial,
    String hint,
    ValueChanged<String> edit, {
    bool number = false,
  }) => TextFormField(
    initialValue: initial,
    maxLength: number ? 4 : 48,
    key: Key(number ? 'bank-tail' : 'bank-name'),
    inputFormatters: number ? [FilteringTextInputFormatter.digitsOnly] : null,
    keyboardType: number ? TextInputType.number : TextInputType.text,
    textInputAction: number ? TextInputAction.done : TextInputAction.next,
    onChanged: edit,
    style: type(15.3),
    decoration: InputDecoration(
      counterText: '',
      hintText: hint,
      hintStyle: type(14.6, color: context.secondary),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 19),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      filled: true,
      fillColor: context.sheet,
    ),
  );

  Widget switches(String label, String hint, bool on, VoidCallback tap) =>
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: type(14.5, weight: semibold)),
                    const SizedBox(height: 3),
                    Text(
                      hint,
                      style: type(12.4, color: context.secondary, height: 1.46),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 13),
              _Toggle(on),
            ],
          ),
        ),
      );
  Widget previewPass() {
    final index = d.style % _plastics.length;
    final bottom = _plastics[index].$2;
    final photo = d.cardImage.isNotEmpty && !host.hidden;
    final pale = !photo && _palePlastic(index);
    final ink = pale ? const Color(0xff24354b) : Colors.white;
    final card = d.describe('');
    final valid = card.name.isNotEmpty;
    final caption = d.debit ? '欠款' : '余额';
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: AspectRatio(
          key: const Key('pass-preview'),
          aspectRatio: 1 / _passHeight,
          child: LayoutBuilder(
            builder: (context, c) => Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(_passRadius(c.maxWidth)),
                boxShadow: [
                  BoxShadow(
                    color: bottom.withValues(alpha: .33),
                    blurRadius: 23,
                    offset: const Offset(0, 11),
                  ),
                ],
                gradient: _plasticGradient(index),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  if (photo) Positioned.fill(child: _PassPhoto(d, d.cardImage)),
                  if (preview)
                    Positioned.fill(
                      child: CustomPaint(painter: _Laminate(null, null, pale)),
                    ),
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(19, 17, 19, 19),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _AccountEmblem(card, 34),
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 3,
                                child: fitText(
                                  valid ? card.name : '账户名称',
                                  type(17.5, color: ink, weight: strong),
                                  alignment: Alignment.centerLeft,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                child: fitText(
                                  _accountSubtitle(card),
                                  type(12, color: ink.withValues(alpha: .85)),
                                  alignment: Alignment.centerRight,
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                          SizedBox(
                            height: 22,
                            child: Row(
                              children: [
                                Flexible(
                                  child: fitText(
                                    d.track ? caption : '不跟踪余额',
                                    type(13, color: ink.withValues(alpha: .8)),
                                    alignment: Alignment.centerLeft,
                                  ),
                                ),
                                if (d.network != CardNetwork.none) ...[
                                  const SizedBox(width: 8),
                                  Expanded(child: _NetworkName(d.network, ink)),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 34,
                            child: d.track
                                ? Amount(
                                    d.balance.abs(),
                                    sign:
                                        d.balance != 0 &&
                                            (d.balance < 0) != d.debit
                                        ? '−'
                                        : '',
                                    unit: d.currency,
                                    hidden: host.hidden || preview,
                                    size: 31,
                                    color: ink,
                                    align: Alignment.centerLeft,
                                  )
                                : Text('—', style: type(26, color: ink)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget bankIcons() {
    final picks = [...iconShelf];
    if (!picks.contains(d.icon)) picks.insert(0, d.icon);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            marker('图标'),
            badge(context.uiLabel('选择图标'), LucideIcons.image_plus, pickPhoto),
            badge(context.uiLabel('内置图标'), Icons.search_rounded, () async {
              hideKeys();
              final id = await host.marks(d.icon);
              if (!mounted) return;
              if (id is int) chooseIcon(id);
              if (id is Brand) await pickPhoto(brand: id);
            }),
          ],
        ),
        if (d.emblem.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: context.sheet,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    key: const Key('photo-mark'),
                    onTap: pickPhoto,
                    child: _IconBorder(
                      picked: true,
                      child: _Mark(33, 34, photo: d.emblem),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.uiLabel('我的图标'),
                      style: type(14, color: context.text),
                    ),
                  ),
                  TextButton(
                    onPressed: () => update(() {
                      d.emblem = '';
                      d.manual = false;
                    }),
                    child: Text(context.uiLabel('恢复默认')),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 13),
        SizedBox(
          height: 116,
          child: PageView.builder(
            controller: pane,
            itemCount: (picks.length / 10).ceil(),
            itemBuilder: (context, p) {
              final ids = picks.skip(p * 10).take(10);
              return LayoutBuilder(
                builder: (context, c) => Wrap(
                  runSpacing: 5,
                  children: [
                    for (final id in ids)
                      Semantics(
                        selected: d.emblem.isEmpty && d.icon == id,
                        button: true,
                        label: id >= 16 && id < 16 + _issuers.length
                            ? _issuers[id - 16].$1
                            : '图标 ${id + 1}',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          key: Key('symbol-$id'),
                          onTap: () => chooseIcon(id),
                          child: SizedBox(
                            width: c.maxWidth / 5,
                            height: 52,
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: _IconBorder(
                                  picked: d.emblem.isEmpty && id == d.icon,
                                  child: _Mark(id, 42),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget finishes() {
    const names = [
      '莓红',
      '松绿',
      '天蓝',
      '石墨',
      '靛蓝',
      '琥珀',
      '珍珠白',
      '桃雾',
      '深海蓝',
      '黑曜',
    ];
    final custom = d.cardImage.isNotEmpty;
    final note = custom ? context.uiLabel('自定') : names[d.style % names.length];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                marker(context.uiLabel('卡面')),
                Text(note, style: type(12, color: context.secondary)),
              ],
            ),
            badge(
              context.uiLabel(preview ? '收起预览' : '预览贴膜'),
              Icons.sticky_note_2_outlined,
              () => setState(() => preview = !preview),
              filled: preview,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            badge(
              context.uiLabel(custom ? '更换卡面' : '相册卡面'),
              LucideIcons.image_plus,
              pickCardImage,
              key: const Key('card-photo'),
            ),
            if (custom)
              TextButton(
                key: const Key('card-photo-reset'),
                onPressed: () => update(() => d.cardImage = ''),
                child: Text(context.uiLabel('恢复预设')),
              ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, c) {
            final count = c.maxWidth >= 272 ? 5 : 4;
            final width = (c.maxWidth - (count - 1) * 8) / count;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final i in styles)
                  Semantics(
                    button: true,
                    selected: !custom && d.style == i,
                    label: names[i],
                    child: GestureDetector(
                      key: Key('card-style-$i'),
                      onTap: () => update(() {
                        d.style = i;
                        d.cardImage = '';
                      }),
                      child: Container(
                        width: width,
                        height: 48,
                        decoration: BoxDecoration(
                          gradient: _plasticGradient(i),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: !custom && d.style == i
                            ? Icon(
                                Icons.check_rounded,
                                size: 21,
                                color: _palePlastic(i)
                                    ? const Color(0xff24354b)
                                    : Colors.white,
                              )
                            : null,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final credit = d.debit;
    final choices = {'CNY', 'USD', 'TRY', d.currency};
    final money = host.visibleCash(d.balance * (credit ? -1 : 1), d.currency);
    return _BillPage(
      [
        previewPass(),
        const SizedBox(height: 18),
        _BillBlock(
          [
            LayoutBuilder(
              builder: (context, box) {
                final wide =
                    box.maxWidth >= 272 &&
                    MediaQuery.textScalerOf(context).scale(15) <= 17;
                final name = inputBox(
                  d.name,
                  wide
                      ? '账户名称'
                      : credit
                      ? '信用卡名称'
                      : '账户名称',
                  (v) => update(() {
                    d.name = v;
                    if (!d.manual && d.old == null && d.emblem.isEmpty) {
                      final matched = _issuerMatch(v);
                      d.icon = matched < 0 ? 33 : matched;
                    }
                  }),
                );
                if (!{
                      AccountType.bank,
                      AccountType.credit,
                      AccountType.debit,
                      AccountType.virtual,
                    }.contains(d.type) &&
                    d.tail.isEmpty) {
                  return name;
                }
                final tail = inputBox(
                  d.tail,
                  wide ? '尾号选填' : '尾号（选填）',
                  (v) => update(() => d.tail = v),
                  number: true,
                );
                return wide
                    ? Row(
                        children: [
                          Expanded(child: name),
                          const SizedBox(width: 10),
                          SizedBox(width: 104, child: tail),
                        ],
                      )
                    : Column(
                        children: [name, const SizedBox(height: 10), tail],
                      );
              },
            ),
            const SizedBox(height: 18),
            marker('类型'),
            const SizedBox(height: 11),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final opt in {...options, d.type})
                  pill(_accountTypeLabel(opt), d.type == opt, () {
                    if (linked && opt.debtLike != credit) {
                      warn('已有流水，无法更改欠款类型');
                      return;
                    }
                    update(() {
                      if (opt.debtLike != credit) d.balance = -d.balance;
                      d.type = opt;
                    });
                  }, key: Key('account-kind-${opt.name}')),
              ],
            ),
            const SizedBox(height: 18),
            marker('币种'),
            const SizedBox(height: 11),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final code in choices)
                  pill(
                    '${symbolOf(code)} ${currencies[code] ?? code}',
                    code == d.currency,
                    () => chooseCurrency(code),
                    key: Key('bank-money-$code'),
                  ),
                pill('更多币种', false, () async {
                  hideKeys();
                  final code = await host.selectCardMoney(d.currency);
                  if (mounted && code != null) chooseCurrency(code);
                }),
              ],
            ),
            const SizedBox(height: 18),
            marker(credit ? '欠款与额度' : '余额'),
            const SizedBox(height: 7),
            switches(
              credit ? '跟踪欠款' : '跟踪余额',
              credit ? '刷卡增加欠款，还款时扣减' : '随收支更新，预估账单缺口',
              d.track,
              () => update(() => d.track = !d.track),
            ),
            if (d.track) ...[
              field(
                credit ? '当前欠款' : '当前余额',
                money,
                balance,
                key: const Key('card-balance'),
              ),
              const SizedBox(height: 6),
              switches(
                '算进净资产',
                credit ? '从总资产中扣除欠款' : '代管的资金可关闭',
                d.included,
                () => update(() => d.included = !d.included),
              ),
              if (credit) ...[
                const SizedBox(height: 9),
                field(
                  '信用额度',
                  d.limit == 0 ? '不填' : host.visibleCash(d.limit, d.currency),
                  () async {
                    hideKeys();
                    final n = await host._billAmount(
                      d.currency,
                      d.limit,
                      label: '信用额度',
                      zero: true,
                    );
                    if (n != null) update(() => d.limit = n);
                  },
                ),
                const SizedBox(height: 8),
                field('还款日', d.due == 0 ? '不填' : '每月 ${d.due} 日', () async {
                  hideKeys();
                  final n = await host.serviceSheet<int>(
                    (ctx) => Column(
                      children: [
                        host.serviceTitle('还款日'),
                        const SizedBox(height: 12),
                        LayoutBuilder(
                          builder: (ctx, c) => Wrap(
                            spacing: 7,
                            runSpacing: 7,
                            children: [
                              for (int i = 1; i <= 31; i++)
                                GestureDetector(
                                  onTap: () => Navigator.pop(ctx, i),
                                  child: Container(
                                    height: 42,
                                    width: (c.maxWidth - 42) / 7,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: d.due == i ? ctx.text : ctx.sheet,
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                    child: Text(
                                      '$i',
                                      style: type(
                                        15.5,
                                        color: d.due == i
                                            ? ctx.surface
                                            : ctx.text,
                                        weight: semibold,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        _Button('不填', () => Navigator.pop(ctx, 0), fill: true),
                      ],
                    ),
                  );
                  if (n != null) update(() => d.due = n);
                }),
              ],
            ],
            const SizedBox(height: 16),
            bankIcons(),
            if (d.network != CardNetwork.none ||
                const {
                  AccountType.bank,
                  AccountType.debit,
                  AccountType.virtual,
                  AccountType.credit,
                }.contains(d.type)) ...[
              const SizedBox(height: 12),
              field(
                context.uiLabel('卡组织'),
                context.uiLabel(d.network.label),
                pickNetwork,
                key: const Key('card-network'),
              ),
            ],
            const SizedBox(height: 13),
            finishes(),
          ],
          rules: false,
          padding: const EdgeInsets.all(16),
        ),
        const SizedBox(height: 19),
        if (d.old != null && !d.old!.archived)
          TextButton(
            onPressed: () async {
              d.leaving = true;
              await host.closeCard(d.old!, context);
              if (context.mounted &&
                  mounted &&
                  ModalRoute.of(context)?.isCurrent == true) {
                d.leaving = false;
              }
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  linked
                      ? Icons.archive_outlined
                      : Icons.delete_outline_rounded,
                  color: context.accent,
                  size: 17,
                ),
                const SizedBox(width: 5),
                Text(
                  linked ? '归档账户' : '删除账户',
                  style: type(14, color: context.accent),
                ),
              ],
            ),
          ),
      ],
      title: d.old == null ? '添加账户' : '编辑账户',
      save: save,
      saveKey: const Key('card-save'),
      error: error,
    );
  }
}

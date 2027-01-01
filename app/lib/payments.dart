part of 'main.dart';

class _Payments extends ChangeNotifier {
  bool granted = false,
      notificationConnected = false,
      screenGranted = false,
      canReadPictures = false,
      configured = false,
      open = false,
      busy = false,
      again = false,
      waiting = false,
      full = false;
  List<PaymentReceipt> rows = [];
  String message = '';
  final cards = <String, String>{};
  final edits = <String, PaymentReceipt>{};
  final conflicts = <String>{};
  final possibleTransfers = <String>{};
  PaymentReceipt selected(PaymentReceipt row) =>
      (edits[row.id] ?? row).forAccount(cards[row.id]);
  final choices = <String, Category>{};
  void update() => notifyListeners();
  static String nonce() {
    final rng = math.Random.secure();
    return List.generate(
      16,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }
}

extension _PaymentActions on _OverviewState {
  bool get _hasPaymentSource =>
      book.options['payment.wx'] == true || book.options['payment.ali'] == true;
  // Before 1.1.3 the only capture method was notification access.
  bool get _paymentNotifications =>
      book.options['payment.notifications'] == true ||
      (book.options['payment.notifications'] == null && _hasPaymentSource);
  bool get _paymentScreen => book.options['payment.screen'] == true;
  // A connection change affects live status only. A previously captured
  // notification still follows the authorization and review rules below.
  bool get _notificationWaiting =>
      _paymentNotifications &&
      payments.granted &&
      !payments.notificationConnected;
  bool get _waitingForCapture =>
      _notificationWaiting && !(_paymentScreen && payments.screenGranted);
  bool get _authorizedPaymentChannel =>
      (_paymentNotifications && payments.granted) ||
      (_paymentScreen && payments.screenGranted);
  bool get _hasPaymentAccount => const ['wx', 'ali'].any(
    (id) =>
        book.options['payment.$id'] == true &&
        book.activeAccounts.any(
          (a) =>
              a.id == book.options['payment.$id.account'] &&
              PaymentReceipt.usable(a),
        ),
  );
  String paymentStatus(BuildContext ctx) {
    final p = payments;
    if (!_paymentsAllowed) return ctx.english ? 'Demo' : '示例账本';
    if (p.rows.isNotEmpty) return '${ctx.uiLabel('待确认')} ${p.rows.length}';
    if (!_hasPaymentSource || (!_paymentNotifications && !_paymentScreen)) {
      return ctx.uiLabel('关闭');
    }
    if (!p.configured) return ctx.english ? 'Rebind' : '待绑定';
    if (_waitingForCapture) return ctx.english ? 'Connecting' : '等待连接';
    if (!_authorizedPaymentChannel) return ctx.english ? 'Needs access' : '待授权';
    return _paymentMode(ctx);
  }

  String _paymentMode(BuildContext ctx) =>
      _hasPaymentAccount && book.options['payment.auto'] == true
      ? (ctx.english ? 'Automatic' : '自动入账')
      : (ctx.english ? 'Review first' : '先核对');

  String get _paymentScope => book.options['payment.scope'] as String? ?? '';
  bool get _paymentsAllowed =>
      !book.demo &&
      widget.library != null &&
      identical(widget.library?.book, book);

  Future<void> refreshPayments({bool force = false}) async {
    // A native callback may arrive while the payment app is still visible.
    // Leave it queued until resume so feedback and review stay accessible.
    final background = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.inactive ||
      AppLifecycleState.hidden ||
      AppLifecycleState.paused => true,
      _ => false,
    };
    if (!mounted ||
        !_paymentsAllowed ||
        (!force && (_paymentScope.isEmpty || background))) {
      return;
    }
    final state = payments;
    if (state.busy) {
      state.again = true;
      return;
    }
    state.busy = true;
    final original = book;
    final scope = _paymentScope;
    try {
      final data = await device.invokeMapMethod<String, dynamic>(
        'paymentRead',
        scope,
      );
      if (!mounted ||
          data == null ||
          !identical(book, original) ||
          !_paymentsAllowed ||
          scope != _paymentScope) {
        return;
      }
      state.granted = data['granted'] == true;
      // Older platform bridges only reported the system permission.
      state.notificationConnected =
          data['notificationConnected'] as bool? ?? state.granted;
      state.screenGranted = data['screenGranted'] == true;
      state.canReadPictures = data['canReadPictures'] == true;
      state.configured =
          data['configured'] == true &&
          (data['grant'] == null ||
              data['grant'] == book.options['payment.grant']);
      state.full = data['full'] == true;
      final wasWaiting = state.waiting;
      state.waiting = data['waiting'] == true;
      final raw = jsonDecode(data['rows'] as String) as List;
      final incoming = raw
          .map(PaymentReceipt.read)
          .whereType<PaymentReceipt>()
          .toList();
      final amounts = <String, Set<int>>{};
      final transfers = incoming.where((r) => r.outgoing).toList();
      final transferOrders = {
        for (final transfer in transfers)
          if (transfer.orderId.isNotEmpty)
            (transfer.source, transfer.orderId, transfer.fen),
      };
      state.possibleTransfers.clear();
      for (final row in incoming) {
        if (row.orderId.isNotEmpty) {
          (amounts['${row.source}:${row.orderId}'] ??= <int>{}).add(row.fen);
        }
        if (row.held(book) || transfers.any(row.nearOutgoing)) {
          state.possibleTransfers.add(row.id);
        }
      }
      state.conflicts.clear();
      int added = 0;
      for (final row in incoming) {
        if ((amounts['${row.source}:${row.orderId}']?.length ?? 0) > 1) {
          state.conflicts.add(row.id);
          continue;
        }
        if (!row.processed(book) &&
            !transferOrders.contains((row.source, row.orderId, row.fen)) &&
            !state.possibleTransfers.contains(row.id) &&
            (row.screen ? state.screenGranted : state.granted) &&
            state.configured &&
            !diskIssue &&
            !state.cards.containsKey(row.id) &&
            !state.edits.containsKey(row.id) &&
            !state.choices.containsKey(row.id) &&
            row.canPost(book)) {
          try {
            row.post(book);
            added++;
          } on FormatException {
            state.message = '有记录需确认';
          }
        }
      }
      final consumed = <String>{};
      final pending = <PaymentReceipt>[];
      final queued = <String>{};
      final presented = <(String, String, int)>{};
      for (final row in incoming) {
        if (row.processed(book)) {
          consumed.add(row.id);
        } else if (queued.add(row.id)) {
          final order = (row.source, row.orderId, row.fen);
          if (row.orderId.isNotEmpty) {
            // Present a single review for an identical order. The transfer
            // interpretation always wins over an apparent merchant payment.
            if (transferOrders.contains(order) && !row.outgoing) continue;
            if (!presented.add(order)) continue;
          }
          pending.add(row);
        }
      }
      final oldIds = state.rows.map((r) => r.id).toSet();
      state.rows = pending;
      final ids = pending.map((p) => p.id).toSet();
      state.choices.removeWhere((k, _) => !ids.contains(k));
      state.cards.removeWhere((k, _) => !ids.contains(k));
      state.edits.removeWhere((k, _) => !ids.contains(k));
      if (added > 0) {
        ledgerRevision.value = book.revision;
        change(() {}, local: true);
      }
      if (consumed.isNotEmpty) {
        if (!await _saveReceipts(original, scope, consumed.toList())) return;
      }
      if (!mounted || !identical(book, original)) return;
      if (added > 0) state.message = '已记入 $added 笔';
      if (!state.open && !hidden && !force) {
        if (ids.difference(oldIds).isNotEmpty) {
          tell(
            pending.length == 1 && pending.single.outgoing
                ? '转出待核对'
                : '支付 · ${pending.length} 笔待确认',
            action: _openPaymentInbox,
            label: '核对',
          );
        } else if (added > 0) {
          notice('已记入 $added 笔');
        } else if (state.waiting && !wasWaiting) {
          notice('转账待对方收款，暂未入账');
        }
      }
    } on Exception {
      state.message = '暂时无法读取支付记录';
    } finally {
      state.busy = false;
      if (mounted) {
        state.update();
        if (state.again) {
          state.again = false;
          unawaited(refreshPayments(force: state.open));
        }
      }
    }
  }

  Future<void> _accessSettings(bool screen) async {
    try {
      if (await device.invokeMethod<bool>(
            screen ? 'paymentScreenSettings' : 'paymentSettings',
          ) ==
          true) {
        return;
      }
    } on PlatformException {
      // Some Android distributions don't expose a dedicated settings activity.
    }
    if (mounted) {
      notice(screen ? '请在系统无障碍设置中开启 Ledger · 支付成功页' : '请在系统设置中开启通知使用权');
    }
  }

  Future<void> _paymentSetting(String key, dynamic value) async {
    if (payments.busy || !_paymentsAllowed) return;
    final original = book;
    final opts = book.options;
    final en = context.english;
    final screen = key == 'payment.screen';
    final channel = screen || key == 'payment.notifications';
    if (value == true && (channel || key == 'payment.pictures')) {
      final approved = await archiveConfirm(
        switch (key) {
          'payment.screen' => en ? 'Read payment results?' : '识别成功页？',
          'payment.pictures' => en ? 'Use image fallback?' : '图片补识别？',
          _ => en ? 'Read payment notifications?' : '识别支付通知？',
        },
        switch (key) {
          'payment.screen' when en => 'Accessibility can read screen content. Ledger only checks supported payment results from selected apps. It extracts the merchant, amount and order digest locally and never controls the screen. Some banks may warn you. Enable Ledger · Payment results in system settings.',
          'payment.pictures' when en => 'If a confirmed result has no readable amount, capture that window for on-device recognition. Images are discarded. Review each result before posting.',
          _ when en => 'Android grants access to all notifications. Ledger processes selected payment alerts locally and keeps the time, merchant and amount. Original messages are discarded.',
          'payment.screen' => '无障碍服务可读取屏幕内容。Ledger 仅识别所选应用支持的付款结果，提取商家、金额和订单摘要。转出须核对，不保存收款人。本机处理，不操作屏幕。请在系统中开启「Ledger · 支付成功页」。部分银行可能提示风险。',
          'payment.pictures' => '仅当付款成功页缺少可读金额时，截取该结果窗口，在本机识别。原图不保存，结果须核对。',
          _ => '系统授权可读取所有通知。Ledger 只在本机处理所选应用的支付回执，保留时间、商家和金额，不保存通知原文。',
        },
        en ? 'Agree and enable' : '同意并开启',
      );
      if (!approved ||
          !mounted ||
          !identical(original, book) ||
          payments.busy ||
          !_paymentsAllowed) {
        return;
      }
    }
    if (key == 'payment.auto' && value == true) {
      if (!_authorizedPaymentChannel ||
          !payments.configured ||
          !_hasPaymentSource) {
        return;
      }
      final approved = await archiveConfirm(
        en ? 'Post expenses automatically?' : '自动入账？',
        en
            ? 'Eligible CNY payments use your chosen account. Review missing details and possible duplicates.'
            : '回到账本时，明确的人民币消费会记到绑定账户。转账、信息不全、未绑定或疑似重复的付款仍需核对。',
        en ? 'Enable' : '开启',
      );
      if (!approved ||
          !mounted ||
          !identical(original, book) ||
          payments.busy ||
          !_paymentsAllowed) {
        return;
      }
    }
    payments.busy = true;
    payments.update();
    try {
      opts['payment.scope'] ??= _Payments.nonce();
      opts['payment.grant'] = _Payments.nonce();
      opts['payment.notifications'] ??= _paymentNotifications;
      opts[key] = value;
      if (screen && value == false) opts['payment.pictures'] = false;
      if (key != 'payment.auto') opts['payment.auto'] = false;
      final config = {
        'scope': _paymentScope,
        'grant': opts['payment.grant'],
        'wx': opts['payment.wx'] == true,
        'ali': opts['payment.ali'] == true,
        'notifications': _paymentNotifications,
        'screen': _paymentScreen,
        'pictures': opts['payment.pictures'] == true,
      };
      // Disable an input before attempting a disk write. Never enable it
      // until the new settings and consent nonce have been saved.
      if (value == false) {
        await device.invokeMethod<void>('paymentConfig', config);
      }
      final ok = await persist();
      if (!mounted || !identical(original, book)) return;
      if (!ok) {
        payments.message = '设置未保存，请重试';
        return;
      }
      if (value != false) {
        await device.invokeMethod<void>('paymentConfig', config);
      }
      payments.message = '';
      if (mounted &&
          channel &&
          value == true &&
          !(screen ? payments.screenGranted : payments.granted)) {
        await _accessSettings(screen);
      }
    } on Exception {
      payments.message = '请重新绑定本机';
    } finally {
      payments.busy = false;
      if (mounted) await refreshPayments(force: true);
    }
  }

  // Never acknowledge a notification until the matching entry (or ignore
  // marker) is on disk. A later read retries acknowledgement by id.
  Future<bool> _saveReceipts(
    LedgerBook origin,
    String scope,
    List<String> ids,
  ) async {
    final ok = await persist();
    if (!mounted || !identical(book, origin) || _paymentScope != scope) {
      return false;
    }
    if (!ok) {
      payments.message = '未保存，请重试';
      return false;
    }
    await device.invokeMethod<void>('paymentConsume', {
      'scope': scope,
      'ids': ids,
    });
    return true;
  }

  Future<void> reviewPayment(PaymentReceipt row, bool accept) async {
    if (payments.busy || !_paymentsAllowed || hidden || diskIssue) return;
    final original = book;
    final version = book.revision;
    final selected = payments.selected(row);
    final category = payments.choices[row.id];
    if (accept && selected.outgoing && category == null) {
      notice('请选择这笔转出的支出分类');
      return;
    }
    final similar = selected.match(book);
    if (accept && similar != null) {
      final keep = await reviewMatch(selected.candidate(book), similar);
      if (keep == null) return;
      accept = keep;
    } else if (accept &&
        (selected.orderConflict(book) || payments.conflicts.contains(row.id)) &&
        !await archiveConfirm('同一订单的金额不同', '请核对实付金额，确认这是另一笔支出？', '仍然记入')) {
      return;
    } else if (accept &&
        selected.pendingBill(book) != null &&
        !await archiveConfirm('可能是本期扣款', '确认这是另一笔支出？', '仍然记入')) {
      return;
    }
    if (!mounted || !identical(original, book) || hidden) return;
    if (accept &&
        (selected.outgoing || payments.possibleTransfers.contains(row.id)) &&
        !await archiveConfirm(
          context.english ? 'Record an expense?' : '记为支出？',
          context.english
              ? 'Record ${cash(selected.fen, 'CNY')} only for a purchase. Ignore repayments, transfers between your accounts and duplicates.'
              : '转出 ${cash(selected.fen, 'CNY')}。本人账户互转、还款或已记过的交易请取消并忽略。',
          context.english ? 'Record expense' : '记为支出',
        )) {
      return;
    }
    if (book.revision != version) {
      if (mounted) notice('账本已更新，请重新核对');
      return;
    }
    if (!mounted ||
        !identical(original, book) ||
        payments.busy ||
        hidden ||
        row.processed(book) ||
        !payments.rows.any((item) => item.id == row.id) ||
        !_paymentsAllowed) {
      return;
    }
    payments.busy = true;
    payments.update();
    try {
      if (accept) {
        selected.post(
          book,
          selected: category,
          asExpense: selected.outgoing,
          observedFen: row.fen,
        );
        ledgerRevision.value = book.revision;
        change(() {}, local: true);
      } else {
        row.mark(book);
      }
      // A second delivery without an order number is not reliable enough to
      // discard. Keep it manual even after the transfer leaves the queue.
      if (row.outgoing) {
        for (final other in payments.rows) {
          if (other.nearOutgoing(row)) other.keepForReview(book);
        }
      }
      if (await _saveReceipts(original, _paymentScope, [row.id])) {
        payments.message = accept ? '已记入' : '已忽略';
      }
    } on FormatException catch (e) {
      payments.message = e.message;
      if (mounted && !hidden) notice(e.message);
    } on PlatformException {
      payments.message = '已保存，待刷新';
    } finally {
      payments.busy = false;
      if (mounted) await refreshPayments(force: true);
    }
  }

  String _paymentStateText(BuildContext ctx) {
    final p = payments;
    final en = ctx.english;
    if (!_hasPaymentSource) {
      return en ? 'Choose WeChat Pay or Alipay first.' : '请先开启微信支付或支付宝';
    }
    if (!p.configured && !p.busy) {
      return en ? 'Reconnect this device to your ledger.' : '识别未连接，请重新绑定本机';
    }
    if (!_paymentScreen && !_paymentNotifications) {
      if (p.screenGranted) {
        return en
            ? 'Accessibility connected. Turn on Payment result below.'
            : '无障碍已连接，请在下方开启「支付成功页」';
      }
      return en ? 'Turn on a capture method below.' : '尚未识别，请开启支付通知或支付成功页';
    }
    final enabled = <String>[
      if (_paymentNotifications && p.granted && p.notificationConnected)
        en ? 'Notifications' : '支付通知',
      if (_paymentScreen && p.screenGranted) en ? 'Payment result' : '支付成功页',
    ];
    return [
      if (enabled.isNotEmpty)
        en
            ? 'Active · ${enabled.join(' / ')} · ${_paymentMode(ctx)}'
            : '识别中 · ${enabled.join('、')} · ${_paymentMode(ctx)}',
      if (_notificationWaiting)
        en
            ? 'Notification access granted. Waiting for connection.'
            : '支付通知已授权，等待连接',
      if (_paymentNotifications && !p.granted)
        en ? 'Allow notification access.' : '支付通知尚未授权',
      if (_paymentScreen && !p.screenGranted)
        en ? 'Connect the accessibility service.' : '支付成功页需连接无障碍服务',
      if (!_paymentScreen && p.screenGranted)
        en
            ? 'Accessibility connected. Payment result is off.'
            : '无障碍已连接，支付成功页未开启',
    ].join('\n');
  }

  Future<void> paymentPage() async {
    payments.open = true;
    unawaited(refreshPayments(force: true));
    try {
      await surface<void>(
        (_) => ListenableBuilder(
          listenable: payments,
          builder: (ctx, _) => watchPrivacy(paymentBody),
        ),
        routeName: 'notifications',
      );
    } finally {
      payments.open = false;
    }
  }

  Widget paymentBody(BuildContext ctx) {
    final p = payments;
    final warning = ctx.dark
        ? const Color(0xffffce85)
        : const Color(0xff78420b);
    final on = _hasPaymentSource;
    final authorized = on && p.configured && _authorizedPaymentChannel;
    final hasCard = _hasPaymentAccount;
    final accounts = book.activeAccounts.where(PaymentReceipt.usable).toList();
    Future<void> choose(String source) async {
      final value = await settlementCard(
        book.options['payment.$source.account'] as String? ?? '',
        allowNew: true,
      );
      if (mounted && value != null) {
        await _paymentSetting('payment.$source.account', value);
      }
    }

    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 12),
      child: Text(text, style: type(14, height: 1.5, color: ctx.secondary)),
    );
    Widget source(String id, String name) {
      final key = 'payment.$id';
      final enabled = book.options[key] == true;
      final account = book.options['$key.account'] as String? ?? '';
      return _Section.preferences([
        _ServiceRow(
          name,
          p.busy ? null : () => _paymentSetting(key, !enabled),
          key: Key('notice-$id'),
          icon: id == 'wx'
              ? Icons.chat_bubble_outline_rounded
              : Icons.account_balance_wallet_outlined,
          on: enabled,
        ),
        if (enabled)
          _ServiceRow(
            ctx.english ? 'Default account' : '默认付款账户',
            p.busy ? null : () => choose(id),
            key: Key('payment-account-$id'),
            value: account.isEmpty
                ? '未绑定'
                : accounts.where((a) => a.id == account).firstOrNull?.name ??
                      '请重选',
          ),
      ]);
    }

    return Scaffold(
      backgroundColor: ctx.sheet,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
              child: Row(
                children: [
                  ActionIcon(
                    Icons.arrow_back_rounded,
                    '返回',
                    () => Navigator.pop(ctx),
                    fill: ctx.surface,
                    raised: true,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      ctx.uiLabel(SettingPage.payments.title),
                      style: type(21, weight: strong, color: ctx.text),
                    ),
                  ),
                  if (_paymentsAllowed)
                    ActionIcon(
                      Icons.refresh_rounded,
                      '刷新',
                      () => refreshPayments(force: true),
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                children: [
                  Container(
                    key: const Key('payment-beta'),
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: ctx.dark
                          ? const Color(0xff382c1e)
                          : const Color(0xfffff2dc),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 19,
                          color: warning,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            ctx.english
                                ? 'Beta · Some payments may be missed. Check your bills.'
                                : '测试中 · 可能漏记，请核对账单',
                            style: type(
                              14,
                              height: 1.4,
                              color: warning,
                              weight: strong,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_paymentsAllowed) ...[
                    note(
                      ctx.english
                          ? 'Switch to your ledger to capture payments.'
                          : '示例账本不接收付款记录',
                    ),
                    _Section([
                      _ServiceRow(
                        '使用个人账本',
                        () => switchBook(
                          afterSwitch: (home) => home.paymentPage(),
                        ),
                        key: const Key('payment-personal'),
                        icon: Icons.person_outline_rounded,
                      ),
                    ]),
                  ] else ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 3, 8, 12),
                      child: Text(
                        _paymentStateText(ctx),
                        key: const Key('payment-status'),
                        style: type(
                          15,
                          height: 1.4,
                          weight: semibold,
                          color: ctx.text,
                        ),
                      ),
                    ),
                    if (!hidden && p.waiting)
                      note(
                        ctx.english
                            ? 'Transfer awaiting collection. Nothing posted.'
                            : '转账待对方收款，暂未入账',
                      ),
                    if (p.message.isNotEmpty) note(p.message),
                    if (p.full) note('待确认已满，请核对最近的账单'),
                    if (!hidden && p.rows.isNotEmpty)
                      _Section([
                        _ServiceRow(
                          '待确认支付',
                          _openPaymentInbox,
                          key: const Key('payment-inbox'),
                          icon: Icons.inbox_outlined,
                          value: '${p.rows.length}',
                        ),
                      ]),
                    source('wx', '微信支付'),
                    source('ali', '支付宝'),
                    _Section.preferences(
                      [
                        ..._paymentMethod(ctx, screen: false),
                        ..._paymentMethod(ctx, screen: true),
                        if (_paymentScreen &&
                            (p.screenGranted ||
                                book.options['payment.pictures'] == true) &&
                            p.canReadPictures)
                          _ServiceRow(
                            ctx.english ? 'Image fallback' : '图片补识别',
                            p.busy
                                ? null
                                : () => _paymentSetting(
                                    'payment.pictures',
                                    book.options['payment.pictures'] != true,
                                  ),
                            key: const Key('payment-pictures'),
                            icon: Icons.image_outlined,
                            on: book.options['payment.pictures'] == true,
                          ),
                      ],
                      title: ctx.english ? 'Capture' : '识别方式',
                      note: ctx.english
                          ? 'Only supported payment results and alerts are recognized. Outgoing transfers need review. Chat messages and transfers awaiting collection are not posted.'
                          : '仅识别支持的付款结果和通知。转出须核对，待对方收款时不入账。仅显示在聊天中或系统未提供内容时，需手动记账。',
                    ),
                    if (on && !p.configured && !p.busy)
                      _ServiceRow(
                        '重新绑定本机',
                        p.busy
                            ? null
                            : () => _paymentSetting('payment.auto', false),
                      ),
                    if (on)
                      _Section(
                        [
                          _ServiceRow(
                            '自动入账',
                            !p.busy &&
                                    ((authorized && hasCard) ||
                                        book.options['payment.auto'] == true)
                                ? () => _paymentSetting(
                                    'payment.auto',
                                    book.options['payment.auto'] != true,
                                  )
                                : null,
                            key: const Key('payment-auto'),
                            on: book.options['payment.auto'] == true,
                          ),
                        ],
                        note: !hasCard
                            ? (ctx.english
                                  ? 'Assign a payment account to enable automation.'
                                  : '绑定默认付款账户后可开启')
                            : _waitingForCapture && p.configured
                            ? (ctx.english
                                  ? 'Applies once connected.'
                                  : '服务连接后生效')
                            : !authorized
                            ? (_paymentNotifications || _paymentScreen
                                  ? (ctx.english
                                        ? 'Allow access to start.'
                                        : '授权后可开启')
                                  : null)
                            : book.options['payment.auto'] == true
                            ? (ctx.english
                                  ? 'Posts when you return. Check unclear payments.'
                                  : '回到账本时入账，存疑的付款待确认')
                            : null,
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _paymentMethod(BuildContext ctx, {required bool screen}) {
    final p = payments;
    final enabled = screen ? _paymentScreen : _paymentNotifications;
    final granted = screen ? p.screenGranted : p.granted;
    final waiting = !screen && _notificationWaiting;
    final key = screen ? 'payment.screen' : 'payment.notifications';
    final access = screen
        ? (ctx.english ? 'Accessibility' : '无障碍服务')
        : (ctx.english ? 'Notification access' : '通知使用权');
    return [
      _ServiceRow(
        screen
            ? (ctx.english ? 'Payment result' : '支付成功页')
            : (ctx.english ? 'Notifications' : '支付通知'),
        p.busy || (!_hasPaymentSource && !enabled)
            ? null
            : () => _paymentSetting(key, !enabled),
        key: Key(key),
        icon: screen
            ? Icons.fact_check_outlined
            : Icons.notifications_none_rounded,
        on: enabled,
      ),
      if (enabled != granted || waiting)
        _ServiceRow(
          access,
          () => _accessSettings(screen),
          key: Key('$key.access'),
          icon: Icons.admin_panel_settings_outlined,
          value: waiting
              ? (ctx.english ? 'System settings' : '系统设置')
              : granted
              ? (ctx.english ? 'Revoke' : '可撤销')
              : (ctx.english ? 'Allow' : '去授权'),
        ),
    ];
  }

  Future<void> _openPaymentInbox() {
    return surface<void>(
      (_) => ListenableBuilder(
        listenable: payments,
        builder: (ctx, _) => watchPrivacy((ctx) {
          final rows = payments.rows;
          return Scaffold(
            backgroundColor: ctx.sheet,
            body: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: Row(
                      children: [
                        ActionIcon(
                          Icons.arrow_back_rounded,
                          '返回',
                          () => Navigator.pop(ctx),
                          fill: ctx.surface,
                          raised: true,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            ctx.uiLabel('待确认支付'),
                            style: type(21, weight: strong, color: ctx.text),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hidden || rows.isEmpty)
                    Expanded(
                      child: Center(
                        child: Text(
                          hidden
                              ? ctx.uiLabel('金额已隐藏')
                              : (ctx.english ? 'All caught up' : '已全部处理'),
                          style: type(16, color: ctx.secondary),
                        ),
                      ),
                    )
                  else
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        itemCount: rows.length,
                        itemBuilder: (_, i) => _paymentReviewCard(ctx, rows[i]),
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
      ),
      routeName: 'payment-inbox',
    );
  }

  Widget _paymentReviewCard(BuildContext ctx, PaymentReceipt row) {
    final p = payments;
    final value = p.selected(row);
    final id = row.id;
    final reason = !value.validAccount(book)
        ? '请重选付款账户'
        : p.conflicts.contains(id)
        ? '同一订单的金额不同'
        : p.possibleTransfers.contains(id)
        ? '可能是同一笔转出，请核对两次识别结果'
        : value.reviewReason(book);
    bool current() =>
        mounted &&
        ctx.mounted &&
        !hidden &&
        !p.busy &&
        p.rows.any((item) => item.id == id);
    Future<void> correct({required bool amount}) async {
      final fen = amount
          ? await amountPanel(
              value.outgoing ? '转出金额' : '实付金额',
              initial: value.fen,
            )
          : value.fen;
      if (fen == null || fen <= 0 || !current()) return;
      final name = amount
          ? value.name
          : await input('商家', initial: value.name, max: 40);
      if (name == null || !current()) return;
      p.edits[id] = value.edited(name: name, fen: fen);
      p.update();
    }

    return KeyedSubtree(
      key: Key('review-$id'),
      child: _Section([
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          child: Text(
            '${value.label} · ${value.screen ? "支付成功页" : "支付通知"}  ${stamp(value.time)} ${value.clock}',
            style: type(13, color: ctx.secondary),
          ),
        ),
        _ServiceRow(
          value.outgoing ? '转出金额' : '实付金额',
          p.busy ? null : () => correct(amount: true),
          key: Key('amount-$id'),
          value: cash(value.fen, 'CNY'),
        ),
        if (!value.outgoing)
          _ServiceRow(
            '商家',
            p.busy ? null : () => correct(amount: false),
            key: Key('merchant-$id'),
            value: value.name.isEmpty
                ? (ctx.english ? 'Add merchant' : '补充商家')
                : value.name,
          ),
        _ServiceRow(
          p.cards.containsKey(id) ? '账户 · 仅本次' : '付款账户',
          p.busy
              ? null
              : () async {
                  final chosen = await settlementCard(
                    value.account(book),
                    allowNew: true,
                  );
                  if (chosen == null || !current()) return;
                  if (chosen == row.account(book)) {
                    p.cards.remove(id);
                  } else {
                    p.cards[id] = chosen;
                  }
                  p.update();
                },
          key: Key('once-$id'),
          value: value.account(book).isEmpty
              ? '未绑定'
              : book.nameOf(value.account(book)),
        ),
        _ServiceRow(
          '支出分类',
          p.busy
              ? null
              : () async {
                  final cat = await pickPostingCategory(
                    (p.choices[id] ?? value.category(book))?.id ?? '',
                  );
                  final item = cat == null ? null : book.category(cat);
                  if (!current() || item == null) return;
                  p.choices[id] = item;
                  p.update();
                },
          value: (p.choices[id] ?? value.category(book))?.name ?? '请选择',
          key: Key('category-$id'),
        ),
        if (value.outgoing)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              ctx.english
                  ? 'Choose a category only for an expense. Ignore repayments and transfers between your accounts.'
                  : '消费请选分类，互转或还款请忽略。',
              style: type(14, color: ctx.secondary, height: 1.4),
            ),
          ),
        if (reason != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              reason,
              style: type(
                14,
                weight: semibold,
                color: ctx.dark
                    ? const Color(0xffffce85)
                    : const Color(0xff78420b),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 10,
            runSpacing: 6,
            children: [
              _Button(
                '忽略',
                p.busy || diskIssue ? null : () => reviewPayment(row, false),
                key: Key('ignore-$id'),
              ),
              _Button(
                value.outgoing ? '记为支出' : '确认记入',
                p.busy ||
                        diskIssue ||
                        (value.outgoing && !p.choices.containsKey(id))
                    ? null
                    : () => reviewPayment(row, true),
                primary: true,
                key: Key('confirm-$id'),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

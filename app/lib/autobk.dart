part of 'main.dart';

class _Autobk extends ChangeNotifier {
  bool enabled = false,
      wx = true,
      ali = true,
      wxTrusted = false,
      aliTrusted = false,
      connected = false,
      nodes = true,
      notify = true,
      ocr = false,
      ocrSupported = false,
      walletCompat = false,
      walletSession = false,
      usage = false,
      popup = true,
      duplicate = true,
      log = false,
      a11y = false,
      overlay = false,
      listener = false,
      post = false,
      power = false,
      ready = false,
      loaded = false,
      open = false,
      busy = false,
      draining = false,
      again = false;
  String wxVersion = '', aliVersion = '', wxAccount = '', aliAccount = '';
  int seconds = 10, rules = 0, pending = 0, approved = 0;
  String message = '';

  void apply(Map<String, dynamic> m) {
    enabled = m['enabled'] == true;
    wx = m['wx'] == true;
    ali = m['ali'] == true;
    wxTrusted = m['wxTrusted'] == true;
    aliTrusted = m['aliTrusted'] == true;
    wxVersion = (m['wxVersion'] as String?) ?? '';
    aliVersion = (m['aliVersion'] as String?) ?? '';
    wxAccount = (m['wxAccount'] as String?) ?? '';
    aliAccount = (m['aliAccount'] as String?) ?? '';
    connected = m['connected'] == true;
    nodes = m['nodes'] == true;
    notify = m['notify'] == true;
    ocr = m['ocr'] == true;
    ocrSupported = m['ocrSupported'] == true;
    walletCompat = m['walletCompat'] == true;
    walletSession = m['walletSession'] == true;
    usage = m['usage'] == true;
    popup = m['popup'] == true;
    duplicate = m['duplicate'] == true;
    seconds = (m['seconds'] as num?)?.toInt() ?? 10;
    log = m['log'] == true;
    a11y = m['a11y'] == true;
    overlay = m['overlay'] == true;
    listener = m['listener'] == true;
    post = m['post'] == true;
    power = m['power'] == true;
    rules = (m['rules'] as num?)?.toInt() ?? 0;
    pending = (m['pending'] as num?)?.toInt() ?? 0;
    approved = (m['approved'] as num?)?.toInt() ?? 0;
    ready = m['ready'] == true;
    loaded = true;
    notifyListeners();
  }

  void update() => notifyListeners();
}

final _autobkTradeNoRe = RegExp(r'单号[:：]\s*([A-Za-z0-9_-]{8,64})');

extension _AutobkActions on _OverviewState {
  bool get _autobkAllowed =>
      !book.demo &&
      widget.library != null &&
      identical(widget.library?.book, book);

  String get autobkStatusLabel {
    if (autobk.pending > 0) return '待确认 ${autobk.pending}';
    if (!autobk.enabled) return '关闭';
    return autobk.popup ? '确认后入账' : '直接入账';
  }

  bool _autobkSeen(LedgerBook b, String id) =>
      (b.options['autobk.seen'] as List?)?.contains(id) == true;

  void _autobkMarkSeen(LedgerBook b, String id) {
    final ids = [...(b.options['autobk.seen'] as List? ?? const []), id];
    b.options['autobk.seen'] = ids.length > 800
        ? ids.sublist(ids.length - 800)
        : ids;
  }

  Future<void> syncAutobkCatalog() async {
    if (!mounted || widget.library == null) return;
    final allowed = _autobkAllowed;
    final accounts = allowed
        ? [
            for (final a in book.activeAccounts.where(PaymentReceipt.usable))
              {'id': a.id, 'name': a.name, 'type': a.type.name},
          ]
        : const <Json>[];
    final categories = allowed
        ? [
            for (final c in book.categories)
              if (!c.hidden &&
                  (c.parent.isEmpty ||
                      book.category(c.parent)?.hidden == false))
                {'id': c.id, 'name': c.name, 'income': c.income},
          ]
        : const <Json>[];
    final recent = <Json>[];
    if (allowed) {
      for (final e in book.all) {
        if (e.planned || e.correction || e.day < -7 || e.day > 1) continue;
        if (e.unit != 'CNY' || e.raw <= 0) continue;
        final parts = e.time.split(':');
        final h = parts.isNotEmpty ? int.tryParse(parts[0]) ?? 12 : 12;
        final m = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
        final d = dateAt(e.day);
        final ts = DateTime(d.year, d.month, d.day, h, m);
        final tradeMatch = _autobkTradeNoRe.firstMatch(e.note);
        recent.add({
          'type': e.transfer
              ? 'transfer'
              : e.income
              ? 'income'
              : 'expense',
          'fen': e.raw,
          'title': e.title,
          'timeMs': ts.millisecondsSinceEpoch,
          if (tradeMatch != null) 'tradeNo': tradeMatch.group(1)!,
        });
        if (recent.length >= 80) break;
      }
    }
    try {
      await device.invokeMethod<void>(
        'autobkSyncCatalog',
        jsonEncode({
          'personalReady': allowed,
          'hidden': hidden,
          'accounts': accounts,
          'categories': categories,
          'recent': recent,
        }),
      );
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  Future<void> refreshAutobkState() async {
    if (!mounted || widget.library == null) return;
    try {
      final data = await device.invokeMapMethod<String, dynamic>('autobkState');
      if (mounted && data != null) autobk.apply(data);
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }

  Category? _autobkCategory(LedgerBook b, String requested, bool income) {
    bool usable(Category c) =>
        !c.hidden &&
        c.income == income &&
        (c.parent.isEmpty || b.category(c.parent)?.hidden == false);
    if (requested.isNotEmpty) {
      final exact = b.category(requested);
      if (exact != null && usable(exact)) return exact;
    }
    final defaults = income
        ? const ['cash', 'pay', 'refund']
        : const ['misc', 'daily', 'market'];
    for (final id in defaults) {
      final c = b.category(id);
      if (c != null && usable(c)) return c;
    }
    return b.categories.where(usable).firstOrNull;
  }

  Entry _autobkBuildEntry(LedgerBook b, Json row) {
    final type = (row['type'] as String?) ?? 'expense';
    final fen = (row['amountFen'] as num?)?.toInt() ?? 0;
    if (fen <= 0 || fen > maxUnits) {
      throw const FormatException('金额超出范围');
    }
    final ms = (row['timestampMs'] as num?)?.toInt() ?? 0;
    final ts = ms > 0
        ? DateTime.fromMillisecondsSinceEpoch(ms)
        : DateTime.now();
    final day = dayOffset(ts).clamp(firstDay, lastDay);
    final clock = '${two(ts.hour)}:${two(ts.minute)}';
    final sourceName = (row['sourceName'] as String?) ?? '';
    final rawTitle = ((row['title'] as String?) ?? '').trim();
    final fallbackTitle = sourceName.isNotEmpty
        ? sourceName
        : type == 'income'
        ? '自动收入'
        : type == 'transfer'
        ? '账户转账'
        : '自动支出';
    final title = (rawTitle.isEmpty ? fallbackTitle : rawTitle);
    final safeTitle = title.length > 140 ? title.substring(0, 140) : title;

    final tradeNo = ((row['tradeNo'] as String?) ?? '').trim();
    var note = ((row['note'] as String?) ?? '').trim();
    if (tradeNo.isNotEmpty && !note.contains(tradeNo)) {
      note = note.isEmpty ? '单号:$tradeNo' : '$note · 单号:$tradeNo';
    }
    if (note.length > 1024) note = note.substring(0, 1024);

    final reqAccount = ((row['accountId'] as String?) ?? '').trim();
    final reqTo = ((row['toAccountId'] as String?) ?? '').trim();
    final reqCat = ((row['category'] as String?) ?? '').trim();
    final fromValid =
        reqAccount.isNotEmpty && PaymentReceipt.usable(b.card(reqAccount));
    final toValid = reqTo.isNotEmpty && PaymentReceipt.usable(b.card(reqTo));

    if (type == 'transfer') {
      if (fromValid && toValid && reqAccount != reqTo) {
        return Entry(
          day,
          clock,
          safeTitle,
          fen,
          Kind.market,
          flow: Flow.transfer,
          account: reqAccount,
          to: reqTo,
          intoAmount: fen,
          targetUnit: 'CNY',
          note: note,
        );
      }
      final cat = _autobkCategory(b, 'misc', false);
      if (cat == null) throw const FormatException('缺少可用分类');
      return Entry(
        day,
        clock,
        safeTitle,
        fen,
        cat.icon,
        flow: Flow.expense,
        categoryId: cat.id,
        subtype: reqCat == 'repay' ? '还款' : '转账',
        excludeBudget: true,
        account: fromValid ? reqAccount : '',
        note: note,
      );
    }

    final isIncome = type == 'income';
    final cat = _autobkCategory(b, reqCat, isIncome);
    if (cat == null) throw const FormatException('缺少可用分类');
    return Entry(
      day,
      clock,
      safeTitle,
      fen,
      cat.icon,
      flow: isIncome ? Flow.income : Flow.expense,
      categoryId: cat.id,
      subtype: cat.name,
      account: fromValid ? reqAccount : '',
      note: note,
    );
  }

  Future<void> flushAutobk({bool quiet = false}) async {
    if (!mounted || widget.library == null) return;
    if (autobk.draining) {
      autobk.again = true;
      return;
    }
    autobk.draining = true;
    final original = book;
    try {
      await syncAutobkCatalog();
      if (!mounted || !identical(book, original)) return;
      if (!_autobkAllowed || diskIssue) {
        await refreshAutobkState();
        return;
      }
      final raw = await device.invokeMethod<String>('autobkDrainApproved');
      if (!mounted || !identical(book, original) || !_autobkAllowed) return;
      final list = raw == null || raw.isEmpty
          ? const <dynamic>[]
          : (jsonDecode(raw) as List);
      if (list.isEmpty) {
        await refreshAutobkState();
        return;
      }
      final savedIds = <String>[];
      final failedIds = <String>[];
      var added = 0;
      for (final item in list) {
        if (item is! Map) continue;
        final row = Map<String, dynamic>.from(item);
        final id = (row['id'] as String?) ?? '';
        if (id.isEmpty) continue;
        if (_autobkSeen(book, id)) {
          savedIds.add(id);
          continue;
        }
        try {
          final entry = _autobkBuildEntry(book, row);
          book.postEntry(entry);
          _autobkMarkSeen(book, id);
          savedIds.add(id);
          added++;
        } on FormatException {
          failedIds.add(id);
        }
      }
      if (added > 0) {
        ledgerRevision.value = book.revision;
        change(() {}, local: true);
      }
      if (savedIds.isNotEmpty) {
        final ok = await persist();
        if (!mounted || !identical(book, original)) return;
        if (!ok) {
          autobk.message = '账本保存失败，稍后重试';
          return;
        }
      }
      if (savedIds.isNotEmpty || failedIds.isNotEmpty) {
        await device.invokeMethod<void>('autobkAck', {
          'saved': savedIds,
          'failed': failedIds,
        });
      }
      await syncAutobkCatalog();
      await refreshAutobkState();
      if (!mounted || !identical(book, original)) return;
      if (added > 0) {
        autobk.message = '已记入 $added 笔';
        if (!quiet && !hidden && !autobk.open) {
          notice('自动记账 · 已记入 $added 笔');
        }
      }
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    } on FormatException {
      return;
    } finally {
      autobk.draining = false;
      if (mounted) {
        autobk.update();
        if (autobk.again) {
          autobk.again = false;
          unawaited(flushAutobk(quiet: quiet));
        }
      }
    }
  }

  Future<void> _autobkToggle(String key, bool value) async {
    if (autobk.busy || widget.library == null) return;
    if (key == 'enabled' && value && book.demo) {
      await switchBook();
      return;
    }
    if (key == 'ocr' && value) {
      if (!autobk.ocrSupported) {
        notice('需要 Android 11 及以上系统');
        return;
      }
      if (!await archiveConfirm(
        '开启离线 OCR？',
        '仅在微信或支付宝账单界面且无障碍节点不足时触发本机截屏，使用内置离线模型识别并立即释放图像，不联网、不留存原图。',
        '开启',
      )) {
        return;
      }
    } else if (key == 'walletCompat' && value) {
      if (!await archiveConfirm(
        '开启微信账单兼容模式？',
        '部分微信版本在打开账单详情时不向无障碍暴露页面类名。开启后结合系统“使用情况访问”判断账单详情页并辅助识别。',
        '开启',
      )) {
        return;
      }
    } else if (key == 'popup' && !value) {
      if (!await archiveConfirm(
        '改为直接入账？',
        '仅对经过交易结果校验的高置信记录自动记入个人账本，疑似重复和不确定交易仍会弹出确认卡片。',
        '直接入账',
        caution: true,
      )) {
        return;
      }
    }
    if (!mounted) return;
    autobk.busy = true;
    autobk.update();
    try {
      final data = await device.invokeMapMethod<String, dynamic>('autobkSet', {
        'key': key,
        'value': value,
      });
      if (mounted && data != null) autobk.apply(data);
    } on Exception {
      autobk.message = '设置未生效，请重试';
    } finally {
      autobk.busy = false;
      if (mounted) autobk.update();
    }
  }

  Future<void> _autobkToggleSource(String source) async {
    if (autobk.busy || widget.library == null) return;
    final isWx = source == 'wx';
    final name = isWx ? '微信支付' : '支付宝';
    final currentlyOn = isWx ? autobk.wx : autobk.ali;
    final trusted = isWx ? autobk.wxTrusted : autobk.aliTrusted;
    final version = isWx ? autobk.wxVersion : autobk.aliVersion;
    if (currentlyOn && trusted) {
      await _autobkToggle(source, false);
      return;
    }
    if (version.isEmpty) {
      notice('本机未安装$name');
      return;
    }
    if (!trusted) {
      final ok = await archiveConfirm(
        '绑定当前安装的$name？',
        '版本 $version。自动记账将校验该应用的本机签名指纹；若应用更新或重装，需重新确认后才会继续识别。',
        '确认绑定',
      );
      if (!ok || !mounted) return;
      autobk.busy = true;
      autobk.update();
      try {
        final approved = await device.invokeMethod<bool>(
          'autobkApproveSource',
          source,
        );
        if (approved != true && mounted) {
          notice('无法校验$name安装信息');
        }
        await refreshAutobkState();
      } on Exception {
        if (mounted) notice('绑定失败，请重试');
      } finally {
        autobk.busy = false;
        if (mounted) autobk.update();
      }
      return;
    }
    await _autobkToggle(source, true);
  }

  Future<void> _autobkChooseAccount(String source) async {
    if (!_autobkAllowed) return;
    final current = source == 'wx' ? autobk.wxAccount : autobk.aliAccount;
    final picked = await settlementCard(current);
    if (!mounted || picked == null) return;
    try {
      await device.invokeMethod<void>('autobkSetAccount', {
        'source': source,
        'accountId': picked,
      });
      await refreshAutobkState();
    } on Exception {
      if (mounted) notice('保存默认账户失败');
    }
  }

  Future<void> _autobkEditSeconds() async {
    final text = await input(
      '重复检测时间（秒）',
      initial: '${autobk.seconds}',
      hint: '3 - 60',
      numeric: true,
      max: 2,
      note: '同一金额和商户在设定秒数内重复触发时合并去重。推荐 10 秒。',
      check: (raw) {
        final n = int.tryParse(raw.trim());
        if (n == null || n < 3 || n > 60) return '请输入 3 到 60 之间的整数';
        return null;
      },
    );
    if (!mounted || text == null) return;
    final n = int.tryParse(text.trim());
    if (n == null) return;
    try {
      await device.invokeMethod<int>('autobkSetSeconds', n);
      await refreshAutobkState();
    } on Exception {
      if (mounted) notice('保存失败');
    }
  }

  Future<void> _autobkPermission(String key) async {
    try {
      await device.invokeMethod<bool>('autobkPermission', key);
    } on Exception {
      if (mounted) notice('请从系统设置手动开启权限');
    }
  }

  Future<void> autobkPage() async {
    autobk.open = true;
    unawaited(flushAutobk(quiet: true));
    try {
      await surface<void>(
        (_) => ListenableBuilder(
          listenable: autobk,
          builder: (ctx, _) => watchPrivacy(_autobkBody),
        ),
        routeName: 'preferences',
      );
    } finally {
      autobk.open = false;
    }
  }

  Widget _autobkBody(BuildContext ctx) {
    final a = autobk;
    final usableAccounts = book.activeAccounts
        .where(PaymentReceipt.usable)
        .toList();
    String accountName(String id) {
      if (id.isEmpty) return '未绑定';
      return usableAccounts.where((x) => x.id == id).firstOrNull?.name ?? '请重选';
    }

    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
      child: Text(text, style: type(13.5, height: 1.48, color: ctx.secondary)),
    );

    final wxActive = a.wx && a.wxTrusted;
    final aliActive = a.ali && a.aliTrusted;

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
                      ctx.uiLabel('自动记账'),
                      style: type(21, weight: strong, color: ctx.text),
                    ),
                  ),
                  ActionIcon(
                    Icons.refresh_rounded,
                    '刷新',
                    () => flushAutobk(quiet: true),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 36),
                children: [
                  if (!_autobkAllowed) ...[
                    _Section.preferences([
                      _ServiceRow(
                        '切换到个人账本',
                        switchBook,
                        icon: LucideIcons.book_open,
                        detail: '示例账本不接收自动记账。切到个人账本后即可开启，随时可切回。',
                      ),
                    ]),
                  ],
                  if (a.message.isNotEmpty) note(a.message),
                  _Section.preferences([
                    _ServiceRow(
                      '开启自动记账',
                      a.busy ? null : () => _autobkToggle('enabled', !a.enabled),
                      key: const Key('autobk-enabled'),
                      icon: LucideIcons.zap,
                      on: a.enabled,
                      detail: '纯离线识别微信、支付宝支付结果、通知与账单详情，全程不联网。',
                    ),
                  ]),
                  _Section.preferences([
                    _ServiceRow(
                      '识别记录',
                      autobkHistoryPage,
                      key: const Key('autobk-history'),
                      icon: LucideIcons.clipboard_list,
                      value: a.pending > 0 ? '待确认 ${a.pending}' : '查看',
                    ),
                    _ServiceRow(
                      '商户记忆',
                      autobkRulesPage,
                      key: const Key('autobk-rules'),
                      icon: LucideIcons.store,
                      value: ctx.itemCount(a.rules),
                    ),
                    _ServiceRow(
                      '账单截图补记',
                      scanReceipt,
                      key: const Key('autobk-screenshot'),
                      icon: LucideIcons.image,
                      detail: '直接调用图片识别解析任意微信/支付宝账单截图',
                    ),
                  ], title: '记录与工具'),
                  _Section.preferences([
                    _ServiceRow(
                      '微信支付',
                      a.busy ? null : () => _autobkToggleSource('wx'),
                      key: const Key('autobk-wx'),
                      on: wxActive,
                      detail: a.wxVersion.isEmpty
                          ? '未安装'
                          : a.wxTrusted
                          ? '已校验签名 · v${a.wxVersion}'
                          : 'v${a.wxVersion} · 点击校验签名后启用',
                    ),
                    if (wxActive && _autobkAllowed)
                      _ServiceRow(
                        '微信默认账户',
                        () => _autobkChooseAccount('wx'),
                        icon: LucideIcons.credit_card,
                        value: accountName(a.wxAccount),
                      ),
                    _ServiceRow(
                      '支付宝',
                      a.busy ? null : () => _autobkToggleSource('ali'),
                      key: const Key('autobk-ali'),
                      on: aliActive,
                      detail: a.aliVersion.isEmpty
                          ? '未安装'
                          : a.aliTrusted
                          ? '已校验签名 · v${a.aliVersion}'
                          : 'v${a.aliVersion} · 点击校验签名后启用',
                    ),
                    if (aliActive && _autobkAllowed)
                      _ServiceRow(
                        '支付宝默认账户',
                        () => _autobkChooseAccount('ali'),
                        icon: LucideIcons.credit_card,
                        value: accountName(a.aliAccount),
                      ),
                  ], title: '支付来源'),
                  _Section.preferences([
                    _ServiceRow(
                      '支付页面识别',
                      a.busy ? null : () => _autobkToggle('nodes', !a.nodes),
                      on: a.nodes,
                      detail: '通过无障碍读取支付成功页和账单详情页文字节点',
                    ),
                    _ServiceRow(
                      '支付通知识别',
                      a.busy ? null : () => _autobkToggle('notify', !a.notify),
                      on: a.notify,
                      detail: a.listener
                          ? (a.connected ? '通知服务已连接' : '已授权，等待系统连接')
                          : '开启后配合通知使用权实时捕获支付通知',
                    ),
                    _ServiceRow(
                      '离线 OCR 兜底',
                      a.busy ? null : () => _autobkToggle('ocr', !a.ocr),
                      on: a.ocr,
                      detail: a.ocrSupported
                          ? '复用内置离线 OCR 模型，仅在页面节点不足时识别并立即释放图像'
                          : '需要 Android 11 及以上系统',
                    ),
                    _ServiceRow(
                      '微信账单兼容模式',
                      a.busy
                          ? null
                          : () => _autobkToggle('walletCompat', !a.walletCompat),
                      on: a.walletCompat,
                      detail: '适配隐藏账单页面类名的微信版本，可配合“使用情况访问”识别账单详情',
                    ),
                    if (a.walletCompat) ...[
                      _ServiceRow(
                        '连续核账会话',
                        a.busy
                            ? null
                            : () => _autobkToggle(
                                'walletSession',
                                !a.walletSession,
                              ),
                        on: a.walletSession,
                        detail: '从账单列表连续进入多笔详情时持续自动识别，退出账单自动关闭',
                      ),
                      _ServiceRow(
                        '使用情况访问',
                        () => _autobkPermission('usage'),
                        value: a.usage ? '已开启' : '去设置',
                      ),
                    ],
                  ], title: '识别渠道'),
                  _Section.preferences([
                    _ServiceRow(
                      '确认后入账',
                      a.busy ? null : () => _autobkToggle('popup', !a.popup),
                      on: a.popup,
                      detail: a.popup
                          ? '弹出确认卡片修改分类、账户或备注后记入账本'
                          : '高置信交易自动入账，疑似重复仍弹出确认',
                    ),
                    _ServiceRow(
                      '重复账单二次确认',
                      a.busy
                          ? null
                          : () => _autobkToggle('duplicate', !a.duplicate),
                      on: a.duplicate,
                      detail: '检测到近期已有同金额同商户流水时提醒核对',
                    ),
                    _ServiceRow(
                      '重复检测时间',
                      _autobkEditSeconds,
                      icon: LucideIcons.clock,
                      value: '${a.seconds} 秒',
                    ),
                  ], title: '入账与去重'),
                  _Section.preferences([
                    _ServiceRow(
                      '无障碍服务',
                      () => _autobkPermission('a11y'),
                      value: a.a11y ? '已开启' : '去设置',
                    ),
                    _ServiceRow(
                      '通知使用权',
                      () => _autobkPermission('listener'),
                      value: a.listener ? '已开启' : '去设置',
                    ),
                    _ServiceRow(
                      '发送通知',
                      () => _autobkPermission('post'),
                      value: a.post ? '已开启' : '去设置',
                    ),
                    _ServiceRow(
                      '悬浮窗权限',
                      () => _autobkPermission('overlay'),
                      value: a.overlay ? '已开启' : '去设置',
                      detail: '允许在支付页上方直接展示轻量确认卡片',
                    ),
                    _ServiceRow(
                      '电池优化豁免',
                      () => _autobkPermission('power'),
                      value: a.power ? '已开启' : '去设置',
                      detail: '减少后台无障碍与通知监听被系统休眠中断',
                    ),
                  ], title: '系统权限'),
                  _Section.preferences([
                    _ServiceRow(
                      '识别自检',
                      autobkSelfTestPage,
                      icon: LucideIcons.shield_check,
                      detail: '离线测试文本解析与端侧 OCR，不写入账本',
                    ),
                    _ServiceRow(
                      '本机诊断日志',
                      autobkLogsPage,
                      icon: LucideIcons.info,
                      value: a.log ? '已开启' : '关闭',
                    ),
                  ], title: '诊断'),
                  note(
                    '快捷瓷贴：可在系统下拉控制中心添加“识别账单”瓷贴，一键识别微信账单详情或唤起截图补记。本机仅保存去敏状态与解析结果，不保存原文或截图。',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> autobkHistoryPage() async {
    var rows = <Json>[];
    var loading = true;
    Future<void> reload(VoidCallback refresh) async {
      loading = true;
      refresh();
      try {
        final raw = await device.invokeMethod<String>('autobkHistory');
        if (raw != null && raw.isNotEmpty) {
          rows = (jsonDecode(raw) as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        } else {
          rows = [];
        }
      } on Exception {
        rows = [];
      }
      loading = false;
      if (mounted) refresh();
    }

    await preferenceScreen('识别记录', (ctx, refresh) {
      if (loading && rows.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && ctx.mounted && loading) unawaited(reload(refresh));
        });
      }
      String statusText(String s) => switch (s) {
        'pending' => '待确认',
        'approved' => '待同步',
        'saved' => '已入账',
        'ignored' => '已忽略',
        'failed' => '需重试',
        _ => s,
      };
      return [
        _Section.preferences([
          _ServiceRow(
            '同步已确认记录',
            () async {
              await flushAutobk(quiet: true);
              await reload(refresh);
            },
            icon: LucideIcons.refresh_cw,
          ),
          if (rows.isNotEmpty)
            _ServiceRow(
              '清空识别记录',
              () async {
                if (!await confirmAction(
                  '清空识别记录？',
                  '不会删除已经记入账本的流水。',
                  action: '清空',
                  danger: true,
                )) {
                  return;
                }
                await device.invokeMethod<void>('autobkClear', {
                  'kind': 'history',
                });
                await refreshAutobkState();
                await reload(refresh);
              },
              icon: LucideIcons.archive,
            ),
        ]),
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
          )
        else if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 24, 12, 12),
            child: Text(
              '暂无自动记账识别记录。开启自动记账并完成一笔微信或支付宝交易后，记录会显示在这里。',
              style: type(14, height: 1.5, color: ctx.secondary),
            ),
          )
        else
          for (final r in rows)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ctx.surface,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          ((r['title'] as String?) ?? '').isEmpty
                              ? ((r['source'] as String?) ?? '交易')
                              : (r['title'] as String),
                          style: type(16, weight: strong, color: ctx.text),
                        ),
                      ),
                      Text(
                        hidden
                            ? '••••'
                            : cash(
                                (r['amountFen'] as num?)?.toInt() ?? 0,
                                'CNY',
                              ),
                        style: type(
                          16,
                          weight: strong,
                          color: r['type'] == 'income'
                              ? ctx.positive
                              : ctx.text,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${r['source'] ?? ''} · ${r['categoryLabel'] ?? ''} · ${r['channel'] ?? ''} · ${statusText((r['status'] as String?) ?? '')}',
                    style: type(13, height: 1.4, color: ctx.secondary),
                  ),
                  if (r['dup'] == true)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        '可能与近期账单重复，请核对',
                        style: type(12.5, color: ctx.accent, weight: semibold),
                      ),
                    ),
                  if (r['status'] == 'pending' || r['status'] == 'failed') ...[
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () async {
                            await device.invokeMethod<bool>(
                              'autobkIgnore',
                              r['id'],
                            );
                            await refreshAutobkState();
                            await reload(refresh);
                          },
                          child: const Text('忽略'),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          onPressed: () async {
                            await device.invokeMethod<bool>(
                              'autobkReview',
                              r['id'],
                            );
                          },
                          child: const Text('核对并记入'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
      ];
    });
    if (mounted) unawaited(flushAutobk(quiet: true));
  }

  Future<void> autobkRulesPage() async {
    var rules = <Json>[];
    var loaded = false;
    Future<void> reload(VoidCallback refresh) async {
      try {
        final raw = await device.invokeMethod<String>('autobkRules');
        rules = raw == null || raw.isEmpty
            ? []
            : (jsonDecode(raw) as List)
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList();
      } on Exception {
        rules = [];
      }
      loaded = true;
      if (mounted) refresh();
    }

    await preferenceScreen('商户记忆', (ctx, refresh) {
      if (!loaded) {
        loaded = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && ctx.mounted) unawaited(reload(refresh));
        });
      }
      return [
        if (rules.isNotEmpty)
          _Section.preferences([
            _ServiceRow(
              '清空全部记忆',
              () async {
                if (!await confirmAction(
                  '清空全部商户记忆？',
                  '清空后下次识别相同商户将重新按规则匹配默认分类。',
                  action: '清空',
                  danger: true,
                )) {
                  return;
                }
                await device.invokeMethod<void>('autobkClear', {
                  'kind': 'rules',
                });
                await refreshAutobkState();
                await reload(refresh);
              },
              icon: LucideIcons.archive,
            ),
          ]),
        if (rules.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 20, 12, 12),
            child: Text(
              '在确认弹窗中修改分类、账户或商户简称并保存后，会自动记住该商户的偏好。',
              style: type(14, height: 1.5, color: ctx.secondary),
            ),
          )
        else
          _Section.preferences([
            for (final r in rules)
              _ServiceRow(
                (r['title'] as String?) ?? '',
                () async {
                  if (!await confirmAction(
                    '删除该商户记忆？',
                    '${r['scope'] ?? ''} · ${r['title'] ?? ''}',
                    action: '删除',
                    danger: true,
                  )) {
                    return;
                  }
                  await device.invokeMethod<void>('autobkClear', {
                    'kind': 'rule',
                    'key': r['key'] ?? '',
                  });
                  await refreshAutobkState();
                  await reload(refresh);
                },
                value: [
                  if (((r['category'] as String?) ?? '').isNotEmpty)
                    r['category'] as String,
                  if (((r['account'] as String?) ?? '').isNotEmpty)
                    r['account'] as String,
                ].join(' · '),
                detail: '${r['scope'] ?? ''} · 点击删除',
              ),
          ]),
      ];
    });
  }

  Future<void> autobkSelfTestPage() async {
    var sample = '支付成功\n瑞幸咖啡\n¥18.50\n交易单号：420000248820261224001';
    var alipay = false;
    var info = '';
    var label = '';
    var previewId = '';
    var running = false;

    await preferenceScreen('识别自检', (ctx, refresh) {
      Future<void> runText() async {
        running = true;
        refresh();
        try {
          final res = await device.invokeMapMethod<String, dynamic>(
            'autobkTestText',
            {'text': sample, 'alipay': alipay},
          );
          info = (res?['info'] as String?) ?? '';
          label = (res?['label'] as String?) ?? '';
          previewId = (res?['id'] as String?) ?? '';
        } on Exception {
          label = '文本自检失败';
          previewId = '';
        } finally {
          running = false;
          if (mounted && ctx.mounted) refresh();
        }
      }

      Future<void> runOcr() async {
        running = true;
        refresh();
        try {
          final res = await device.invokeMapMethod<String, dynamic>(
            'autobkTestOcr',
          );
          info = (res?['info'] as String?) ?? '';
          label = (res?['label'] as String?) ?? '';
          previewId = (res?['id'] as String?) ?? '';
        } on Exception {
          label = '离线 OCR 自检失败';
          previewId = '';
        } finally {
          running = false;
          if (mounted && ctx.mounted) refresh();
        }
      }

      return [
        _Section.preferences([
          _ServiceRow(
            '模拟来源',
            () {
              alipay = !alipay;
              refresh();
            },
            value: alipay ? '支付宝' : '微信支付',
          ),
          _ServiceRow(
            '编辑测试文本',
            () async {
              final next = await input(
                '输入支付文本',
                initial: sample,
                max: 400,
                confirmLabel: '确定',
              );
              if (next != null && next.trim().isNotEmpty) {
                sample = next;
                refresh();
              }
            },
            detail: sample.replaceAll('\n', ' / '),
          ),
          _ServiceRow(
            '运行文本解析自检',
            running ? null : runText,
            busy: running,
            icon: LucideIcons.sliders_horizontal,
          ),
          _ServiceRow(
            '运行离线 OCR 自检',
            running ? null : runOcr,
            busy: running,
            icon: LucideIcons.image,
            detail: '使用内置 PP-OCRv6 tiny 识别合成支付回执图像',
          ),
        ]),
        if (label.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: ctx.surface,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(label, style: type(15.5, weight: strong, color: ctx.text)),
                if (info.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    info,
                    style: type(13, height: 1.45, color: ctx.secondary),
                  ),
                ],
                if (previewId.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: () =>
                          device.invokeMethod<bool>('autobkReview', previewId),
                      child: const Text('预览确认卡片'),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ];
    });
  }

  Future<void> autobkLogsPage() async {
    var content = '';
    var loaded = false;
    Future<void> reload(VoidCallback refresh) async {
      try {
        content = await device.invokeMethod<String>('autobkLogs') ?? '';
      } on Exception {
        content = '';
      }
      loaded = true;
      if (mounted) refresh();
    }

    await preferenceScreen('本机诊断日志', (ctx, refresh) {
      if (!loaded) {
        loaded = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && ctx.mounted) unawaited(reload(refresh));
        });
      }
      return [
        _Section.preferences([
          _ServiceRow(
            '记录去敏诊断日志',
            autobk.busy
                ? null
                : () async {
                    await _autobkToggle('log', !autobk.log);
                    await reload(refresh);
                  },
            on: autobk.log,
            detail: '仅记录脱敏状态标签与耗时，不记录金额、商户或原始文本',
          ),
          _ServiceRow(
            '刷新日志',
            () => reload(refresh),
            icon: LucideIcons.refresh_cw,
          ),
          _ServiceRow(
            '清空日志',
            () async {
              await device.invokeMethod<void>('autobkClear', {'kind': 'logs'});
              await reload(refresh);
            },
            icon: LucideIcons.archive,
          ),
        ]),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: ctx.surface,
            borderRadius: BorderRadius.circular(18),
          ),
          child: SelectableText(
            content.trim().isEmpty ? '暂无诊断日志' : content,
            style: type(12.5, height: 1.5, color: ctx.secondary),
          ),
        ),
      ];
    });
  }
}

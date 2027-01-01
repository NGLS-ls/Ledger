part of 'book.dart';

class PaymentReceipt {
  const PaymentReceipt(
    this.id,
    this.source,
    this.time,
    this.name,
    this.fen,
    this.strict,
    this.grant, {
    this.once,
    this.screen = false,
    this.orderId = '',
  });
  final String? once;
  PaymentReceipt forAccount(String? id) => PaymentReceipt(
    this.id,
    source,
    time,
    name,
    fen,
    strict,
    grant,
    once: id,
    screen: screen,
    orderId: orderId,
  );
  PaymentReceipt edited({required String name, required int fen}) =>
      PaymentReceipt(
        id,
        source,
        time,
        name.trim(),
        fen,
        false,
        grant,
        once: once,
        screen: screen,
        orderId: orderId,
      );
  final String id, source, name, grant, orderId;
  final DateTime time;
  final int fen;
  final bool strict, screen;
  String get label => source == 'wx' ? '微信支付' : '支付宝';
  int get day => dayOffset(time);
  String get clock => '${two(time.hour)}:${two(time.minute)}';

  static final _digest = RegExp(r'^[a-f0-9]{32}$');

  static PaymentReceipt? read(dynamic row) {
    if (row is! Json) return null;
    final id = row['id'],
        source = row['source'],
        ms = row['time'],
        name = row['name'],
        fen = row['fen'],
        grant = row['grant'],
        screen = row['screen'] ?? false,
        order = row['orderId'] ?? '';
    if (id is! String ||
        !_digest.hasMatch(id) ||
        source is! String ||
        !const {'wx', 'ali'}.contains(source) ||
        screen is! bool ||
        order is! String ||
        order.isNotEmpty && !_digest.hasMatch(order) ||
        ms is! int ||
        ms <= 0 ||
        ms > 7258118400000 ||
        name is! String ||
        name.length > 40 ||
        fen is! int ||
        fen <= 0 ||
        fen > maxUnits ||
        grant is! String) {
      return null;
    }
    return PaymentReceipt(
      id,
      source,
      DateTime.fromMillisecondsSinceEpoch(ms),
      name.trim(),
      fen,
      row['strict'] == true,
      grant,
      screen: screen,
      orderId: order,
    );
  }

  Entry candidate(LedgerBook b) => Entry(
    day,
    clock,
    name.isEmpty ? label : name,
    fen,
    Kind.market,
    account: account(b),
  );
  ReceiptMatch? match(LedgerBook b) =>
      ReceiptMatch.find(b, candidate(b), cautious: true, payment: this);

  Entry? pendingBill(LedgerBook book) =>
      ReceiptMatch.pendingBill(book, candidate(book));

  bool possibleDuplicate(LedgerBook book) =>
      _knownAmounts(book).isNotEmpty ||
      match(book) != null ||
      pendingBill(book) != null;

  String get accountKey => 'payment.$source.account';
  String account(LedgerBook book) =>
      once ?? book.options[accountKey] as String? ?? '';
  static bool usable(Account? a) =>
      a != null && !a.archived && a.unit == 'CNY' && !a.type.receivableOrDebt;
  bool validAccount(LedgerBook b) =>
      account(b).isEmpty || usable(b.card(account(b)));
  bool orderConflict(LedgerBook b) {
    final known = _knownAmounts(b);
    return known.isNotEmpty && !known.contains(fen);
  }

  String? reviewReason(LedgerBook b) {
    if (orderConflict(b)) return '同一订单的金额不同';
    final similar = match(b);
    if (similar != null) return '可能已记过 · ${similar.reason}';
    if (pendingBill(b) != null) return '可能是本期扣款';
    if (name.trim().isEmpty || name == label) return '请核对商家';
    if (!strict || fen <= 0 || fen > maxUnits) return '请核对商家和金额';
    if (day > 0 || day < -7) return '请核对支付日期';
    if (account(b).isEmpty) return '未绑定付款账户';
    if (!validAccount(b)) return '请重选付款账户';
    if (category(b) == null) return '请确认支出分类';
    return null;
  }

  bool canPost(LedgerBook b) =>
      once == null &&
      !b.demo &&
      b.options['payment.auto'] == true &&
      b.options['payment.$source'] == true &&
      (screen
          ? b.options['payment.screen'] == true
          : b.options['payment.notifications'] != false) &&
      grant.isNotEmpty &&
      b.options['payment.grant'] == grant &&
      !processed(b) &&
      reviewReason(b) == null;

  // The queue identifies deliveries. Only the platform order digest can
  // identify one payment across notifications and result screens.
  // Local options are bounded and excluded from shared book exports.
  String get _order => '$source:$orderId';
  List _knownAmounts(LedgerBook b) => orderId.isEmpty
      ? const []
      : (b.options['payment.orders'] as Map?)?[_order] as List? ?? const [];
  bool processed(LedgerBook b) =>
      (b.options['payment.seen'] as List?)?.contains(id) == true ||
      _knownAmounts(b).contains(fen);

  static String? _postedOrder(LedgerBook b, Entry e) =>
      (b.options['payment.posted'] as Map?)?[e.id] as String?;
  static bool posted(LedgerBook b, Entry e) => _postedOrder(b, e) != null;
  bool _distinctOrder(LedgerBook b, Entry e) {
    if (orderId.isEmpty) return false;
    final earlier = _postedOrder(b, e);
    return earlier != null &&
        earlier.startsWith('$source:') &&
        earlier != '$source:' &&
        earlier != _order;
  }

  static const _limit = 800;
  void _remember(LedgerBook b, String key, String ref, Object value) {
    final items = Map<String, dynamic>.from(b.options[key] as Map? ?? const {});
    items.remove(ref);
    items[ref] = value;
    if (items.length > _limit) items.remove(items.keys.first);
    b.options[key] = items;
  }

  void mark(LedgerBook b) {
    final ids = [...(b.options['payment.seen'] as List? ?? const [])];
    if (ids.contains(id)) return;
    ids.add(id);
    b.options['payment.seen'] = ids.length > _limit
        ? ids.sublist(ids.length - _limit)
        : ids;
    if (orderId.isNotEmpty) {
      // Resolving a conflicting amount must not forget the earlier one.
      final amounts = {..._knownAmounts(b), fen}.toList();
      _remember(b, 'payment.orders', _order, amounts);
    }
  }

  Category? category(LedgerBook b) {
    bool usable(Category c) =>
        !c.hidden &&
        !c.income &&
        (c.parent.isEmpty || b.category(c.parent)?.hidden == false);
    final known = b.suggestMerchant(name);
    if (known != null) return known;
    for (final k in ['misc', 'other', 'market']) {
      final c = b.category(k);
      if (c != null && usable(c)) return c;
    }
    return b.categories.where(usable).firstOrNull;
  }

  Entry post(LedgerBook b, {Category? selected}) {
    if (b.demo || processed(b) || !validAccount(b)) {
      throw const FormatException('请重新核对账户和记录');
    }
    final cat = selected ?? category(b);
    if (cat == null ||
        cat.hidden ||
        cat.income ||
        (cat.parent.isNotEmpty && b.category(cat.parent)?.hidden != false) ||
        !identical(b.category(cat.id), cat)) {
      throw const FormatException('请确认支出分类');
    }
    final e = b.postEntry(
      Entry(
        day,
        clock,
        name.isEmpty ? label : name,
        fen,
        cat.icon,
        categoryId: cat.id,
        subtype: cat.name,
        account: account(b),
      ),
    );
    if (selected != null) b.rememberMerchant(name, cat);
    _remember(b, 'payment.posted', e.id, _order);
    mark(b);
    return e;
  }
}

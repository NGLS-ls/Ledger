part of 'book.dart';

/// Interprets one user-supplied sentence. No disk writes, posting or network.
class IntakeDraft {
  const IntakeDraft({
    required this.amount,
    required this.day,
    required this.title,
    required this.account,
    required this.category,
    required this.income,
    this.clock,
  });
  final int amount, day;
  final String title;
  final String? account, clock;
  final Category? category;
  final bool income;

  /// OCR never supplies posting instructions. Require a payment cue or a
  /// uniquely labelled amount and ignore order IDs, card numbers and totals.
  static IntakeDraft paymentImage(LedgerBook book, String raw) {
    final lines = raw
        .split(RegExp(r'[\r\n]+'))
        .map(
          (v) => v
              .replaceAll(RegExp(r'[ \t]'), '')
              .replaceAll('：', ':')
              .replaceAll('。', '.')
              .replaceAll('￥', '¥'),
        )
        .where((s) => s.isNotEmpty)
        .toList();
    final text = lines.join('\n');
    if (RegExp(
      '退款|退回|转账|还款|已撤销|失败|待支付|待付款|支付中|付款中|未支付|收款成功|已收款|美元|日元|港币|USD|HKD|JPY|EUR|\\x24',
      caseSensitive: false,
    ).hasMatch(text)) {
      throw const FormatException('请手动确认交易类型');
    }
    final explicit = RegExp(
      r'(?:实际支付|实付金额|实付|支付金额|付款金额|扣款金额|实际付款)[:\s]*[-¥]*\s*(\d{1,8}(?:,\d{3})*(?:\.\d{1,2})?)(?![\d.])',
    );
    final currency = RegExp(r'(?:¥|-)\s*(\d{1,8}(?:,\d{3})*\.\d{2})(?![\d.])');
    final plain = RegExp(r'^(\d{1,8}\.\d{2})元?$', multiLine: true);
    final found = explicit.hasMatch(text)
        ? explicit
        : currency.hasMatch(text)
        ? currency
        : plain;
    final amounts = found
        .allMatches(text)
        .map((m) => parseAmount(m[1]!.replaceAll(',', '')))
        .toSet();
    if (amounts.length != 1 ||
        amounts.single == null ||
        amounts.single! <= 0 ||
        (found != explicit &&
            !RegExp('支付成功|付款成功|交易成功|已支付|支付方式|交易时间|付款方式|已付款').hasMatch(text))) {
      throw const FormatException('没找到唯一实付金额');
    }
    final stamp = RegExp(
      r'(20\d\d)[年\-./](\d{1,2})[月\-./](\d{1,2})日?(?:\s*([01]?\d|2[0-3]):([0-5]\d))?',
    ).firstMatch(text);
    int day = 0;
    String? clock;
    if (stamp != null) {
      final date = parseDate(
        '${stamp[1]}-${stamp[2]!.padLeft(2, '0')}-${stamp[3]!.padLeft(2, '0')}',
      );
      if (date == null || date > 0) throw const FormatException('请核对截图日期');
      day = date;
      if (stamp[4] != null) clock = '${stamp[4]!.padLeft(2, '0')}:${stamp[5]}';
    }
    var merchant =
        RegExp(r'(?:商户全称|商户名称|商家名称|收款方|商家|商户)[:\s]*([^\n]{2,40})')
            .firstMatch(text)?[1] ??
        '';
    if (merchant.isEmpty) {
      for (final s in {
        ...book.merchantRules.keys,
        ...book.merchants.keys,
        ...book.shops.names,
        ...starterShopCategories.keys,
      }) {
        if (s.length > merchant.length && text.contains(s)) merchant = s;
      }
    }
    if (RegExp(r'\d{6,}|[¥:]|红包|支付方式|订单|交易时间').hasMatch(merchant)) {
      merchant = '';
    }
    final matches = book.usable
        .where(
          (c) =>
              PaymentReceipt.usable(c) &&
              c.name.isNotEmpty &&
              text.contains(c.name),
        )
        .toList();
    return IntakeDraft(
      amount: amounts.single!,
      day: day,
      title: merchant,
      category: book.suggestMerchant(merchant),
      account: matches.length == 1 ? matches.single.id : '',
      clock: clock,
      income: false,
    );
  }

  static const _digits = '零一二三四五六七八九';
  static String _spoken(String raw) {
    final text = raw.replaceAll('两', '二').replaceAll('〇', '零');
    if (!RegExp('[十百千万]').hasMatch(text)) {
      return text.split('').map((c) => _digits.indexOf(c)).join();
    }
    int result = 0, current = 0, digit = 0;
    const multipliers = {'十': 10, '百': 100, '千': 1000, '万': 10000};
    for (final c in text.split('')) {
      final m = multipliers[c];
      if (m == null) {
        digit = _digits.indexOf(c);
      } else if (m == 10000) {
        result += (current + digit) * m;
        current = 0;
        digit = 0;
      } else {
        current += (digit == 0 ? 1 : digit) * m;
        digit = 0;
      }
    }
    return (result + current + digit).toString();
  }

  /// An assistant may shorten the description, never change a payment.
  IntakeDraft refined(LedgerBook book, String sentence) {
    final other = IntakeDraft.parse(book, sentence);
    if (other.amount != amount ||
        other.income != income ||
        other.account != account ||
        other.day != day ||
        other.title.isEmpty ||
        other.title.length > title.length) {
      return this;
    }
    return IntakeDraft(
      amount: amount,
      day: day,
      title: other.title,
      account: account,
      category: category ?? other.category,
      income: income,
      clock: clock,
    );
  }

  static const hints = <String, String>{
    '早餐': 'food',
    '早饭': 'food',
    '午饭': 'food',
    '午餐': 'food',
    '晚餐': 'food',
    '晚饭': 'food',
    '外卖': 'food',
    '吃饭': 'food',
    '咖啡': 'coffee',
    '奶茶': 'coffee',
    '骑车': 'train',
    '打车': 'train',
    '地铁': 'train',
    '公交': 'train',
    '交通': 'train',
    '出租车': 'train',
    '超市': 'market',
    '购物': 'market',
    '房租': 'home',
    '话费': 'phone',
    '电影': 'music',
    '工资': 'pay',
    '奖金': 'bonus',
  };
  static IntakeDraft parse(LedgerBook book, String input) {
    var text = input.trim().replaceAll(RegExp(r'\s+'), '').replaceAll('，', ',');
    if (text.isEmpty || text.length > 280) {
      throw const FormatException('请说一笔收支');
    }
    if (RegExp(
      '退款|退回|退了|报销|借出|借款|垫付|还款|还信用卡|转账|转给|美元|港币|日元|欧元|美金|英镑|美刀|明天|后天|上周|上个|[0-9]月|[0-9]号|[0-9]日',
    ).hasMatch(text)) {
      throw const FormatException('这笔请手动填写');
    }
    text = text
        .replaceAll('我今天在', '今天在')
        .replaceAll(
          RegExp(r'嗯+|呃+|然后|就是说|帮我记(?:一笔|一下|个账)?|帮忙记一下|记一下|刚刚|刚才'),
          '',
        );
    final days = RegExp('前天|昨天|今天').allMatches(text).toList();
    if (days.length > 1) throw const FormatException('请确认日期');
    final day = text.contains('前天')
        ? -2
        : text.contains('昨天')
        ? -1
        : 0;
    text = text.replaceAll(RegExp('前天|昨天|今天'), '');
    text = text.replaceAll(
      RegExp(r'帮我|记一笔|一共|一杯|一份|一顿|一趟|一盒|一碗|一下|花掉了|花了'),
      '',
    );
    final income = RegExp('工资|收入|奖金|挣了|收到|到账|赚了').hasMatch(text);
    final cards = book.usable
        .where((a) => a.unit == 'CNY' && !a.type.receivableOrDebt)
        .toList();
    const aliases = {
      '招行': '招商银行',
      '工行': '工商银行',
      '建行': '建设银行',
      '农行': '农业银行',
      '中行': '中国银行',
      '交行': '交通银行',
    };
    final hits = <String>{};
    for (final a in cards) {
      final words = {
        a.name,
        if (a.name.contains('微信')) '微信',
        if (a.name.contains('支付宝')) '支付宝',
        for (final x in aliases.entries)
          if (a.name.contains(x.value) || a.name.contains(x.key)) x.key,
      };
      for (final word in words) {
        if (word.isNotEmpty && text.contains(word)) hits.add(word);
      }
    }
    final ordered = hits.toList()..sort((a, b) => b.length.compareTo(a.length));
    String? card;
    if (ordered.isNotEmpty) {
      final key = ordered.first;
      final matches = cards
          .where(
            (a) => a.name.contains(key) || a.name.contains(aliases[key] ?? key),
          )
          .toList();
      card = matches.length == 1 ? matches.single.id : '';
      text = text.replaceAll(
        RegExp('(?:使用|用)?${RegExp.escape(key)}(?:支付|付款|卡)?'),
        '',
      );
      if (ordered.any((w) => text.contains(w))) {
        throw const FormatException('请只说一个付款账户');
      }
    } else if (RegExp('银行卡|银行|信用卡|招行|工行|农行|建行|微信|支付宝|现金|储蓄卡').hasMatch(text)) {
      card = '';
      text = text.replaceAll(
        RegExp('用?(微信|支付宝|现金|招行|工行|建行|农行|信用卡|银行卡|储蓄卡)(支付|付款|卡)?'),
        '',
      );
    }
    final names = {
      ...book.merchantRules.keys,
      ...book.merchants.keys,
      ...book.shops.names,
      ...starterShopCategories.keys,
    };
    String shop = '';
    final lowerText = text.toLowerCase();
    for (final n in names) {
      if (n.length > shop.length && lowerText.contains(n.toLowerCase())) {
        shop = n;
      }
    }
    if (shop.isNotEmpty) {
      text = text.replaceFirst(
        RegExp(RegExp.escape(shop), caseSensitive: false),
        '',
      );
    }
    final original = text;
    text = text
        .replaceAllMapped(RegExp('[零〇一二两三四五六七八九十百千万]+'), (m) => _spoken(m[0]!))
        .replaceAllMapped(
          RegExp(r'(\d+)(?:块钱?|元|点)(\d{1,2})(?:角|毛)?(?!\d)'),
          (m) => '${m[1]}.${m[2]}',
        )
        .replaceAllMapped(
          RegExp(r'(\d+)毛(\d)?'),
          (m) => '0.${m[1]}${m[2] ?? ""}',
        );
    final explicit = RegExp(
      r'(?:实付|实际支付|实际付款|实际花了|合计支付|合计)[:：¥￥]*(\d+(?:\.\d+)?)',
    ).allMatches(text).toList();
    final amounts = RegExp(r'\d+(?:\.\d+)?').allMatches(text).toList();
    final number = explicit.length == 1
        ? explicit.single[1]
        : amounts.length == 1
        ? amounts.single[0]
        : null;
    final price = number == null ? null : parseAmount(number);
    if (price == null || price <= 0 || price > maxUnits) {
      throw const FormatException('请确认一笔实付金额');
    }
    final label = text
        .replaceAll(
          RegExp(
            r'\d+(?:\.\d+)?|[。,.，、¥￥:：]|帮我|记一笔|花费|消费|买了杯|买了|花了|支付|实际付款|实付|原价|优惠|块钱?|元|收到了?|付款|收入|支出|付了|在',
          ),
          '',
        )
        .trim();
    final suggested = shop.isNotEmpty ? shop : label;
    if (suggested.length > 60) throw const FormatException('请精简商家名称');
    Category? category = book.suggestMerchant(suggested, income: income);
    if (category == null && !book.merchantRules.containsKey(suggested)) {
      for (final c in book.categories) {
        if (c.income == income &&
            !c.hidden &&
            c.name.length > 1 &&
            original.contains(c.name) &&
            book.category(c.parent)?.hidden != true) {
          category = c;
          break;
        }
      }
      for (final word in hints.entries) {
        if (category != null) break;
        if (original.contains(word.key) || suggested.contains(word.key)) {
          final c = book.category(word.value);
          if (c != null && !c.hidden && c.income == income) category = c;
        }
      }
    }
    return IntakeDraft(
      amount: price,
      day: day,
      title: suggested,
      account: card,
      category: category,
      income: income,
    );
  }
}

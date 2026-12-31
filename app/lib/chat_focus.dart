part of 'services.dart';

/// Resolve follow-ups on the phone. Never hand unapproved prior messages,
/// merchants, amounts or record IDs to the planning request.
class ChatFocus {
  const ChatFocus(this.period, this.query);
  final DaySpan period;
  final String query;

  static final _date = RegExp(
    r'今天|今日|昨天|昨日|前天|明天|后天|今[早晚]|昨[早晚]|[本这上下](?:个)?(?:月|周|星期|季|年度)|[今去明]年|(?:最近|近|过去)\s*\d+\s*天|\d+月|\d{4}[-./]\d|today|yesterday|this (?:month|week|year)|last (?:week|month|year)',
    caseSensitive: false,
  );
  static final _detail = RegExp(
    r'买了?(?:啥|什么|哪些)|吃了?(?:啥|什么|哪些)|花在哪|都花|花了些|哪几笔|哪一笔|每一笔|查明细|列出明细|具体消费|账单明细|交易明细|收支明细|消费记录|哪家|哪儿买|备注|what did i (?:buy|eat)',
    caseSensitive: false,
  );
  static final _meal = RegExp(r'早[饭餐]|午[饭餐]|晚[饭餐]|夜宵');
  static final _repeat = RegExp(
    r'周期账单|代扣|待扣|已扣|自动扣款|有哪些订阅|订阅.*(多少钱|哪些|到期|扣)|recurring bills',
    caseSensitive: false,
  );
  static final _guide = RegExp('怎么设置|怎么添加|怎么删除|如何|入口|教程|在哪里|在哪儿|开启|关闭|能不能');
  static final _pointer = RegExp(
    r'这[个些笔]|那[个些笔]|上[一面]笔|刚才|同一|其中|上一条|它的|还有呢|具体呢|详细点|^(?:那|还有|再看|只看)|呢[？?]?$',
  );

  static bool follows(String q) =>
      !_date.hasMatch(q) &&
      (_pointer.hasMatch(q) ||
          _meal.hasMatch(q) ||
          _detail.hasMatch(q) ||
          RegExp(r'几点|哪个账户|什么时间|买的啥|支付方式|付给谁|什么店').hasMatch(q));

  /// A short follow-up like 几点 can reuse a previous subject locally. Never
  /// forward the old question itself or carry over note/account flags.
  static String filter(String text, ChatFocus? previous, LedgerBook book) {
    if (previous == null ||
        !follows(text) ||
        _meal.hasMatch(text) ||
        !RegExp('几点|哪个账户|哪张卡|支付方式|哪家|那笔|这笔|备注|什么店|什么时间|具体呢|付给谁|哪儿买')
            .hasMatch(text)) {
      return text;
    }
    final (account, category) = book.questionTargets(text);
    if (account != null ||
        category != null ||
        book.questionMerchant(text, account, category).isNotEmpty) {
      return text;
    }
    final old = previous.query;
    final (card, cat) = book.questionTargets(old);
    final shop = book.questionMerchant(old, card, cat);
    final subject =
        _meal.firstMatch(old)?[0] ?? (shop.isNotEmpty ? shop : cat?.name);
    return [if (card != null) card.name, ?subject, text].join(' ');
  }

  /// Only a date already sent to this destination may disambiguate a new
  /// question. If the user changed the dates in the sheet, those win.
  static DaySpan? explicitDay(String q, LedgerBook book) {
    final text = q
        .replaceAll('昨日', '昨天')
        .replaceAll('今日', '今天')
        .replaceAll('昨晚', '昨天晚上')
        .replaceAll('昨早', '昨天早上')
        .replaceAll('今晚', '今天晚上')
        .replaceAll('今早', '今天早上');
    final days = RegExp('今天|昨天|前天|明天|后天').allMatches(text);
    if (days.length == 1 &&
        !RegExp(r'本月|上月|这周|上周|今年|\d+月|\d{4}[-./]').hasMatch(text)) {
      return book.questionPeriodIfValid(text);
    }
    if (RegExp(r'\d+月\d+[日号]|\d{4}[-./]\d+[-./]\d+').hasMatch(text)) {
      return book.questionPeriodIfValid(text) ??
          (throw const ServiceFailure('请核对查询日期'));
    }
    return null;
  }

  static ChatRequest resolve(
    ChatRequest plan,
    LedgerBook book,
    String q,
    ChatFocus? previous,
  ) {
    if (plan.chart != null ||
        plan.help != null ||
        plan.proposal != null ||
        asksToPost(q) ||
        _guide.hasMatch(q)) {
      return plan;
    }
    final follow = previous != null && follows(q);
    final recurring = _repeat.hasMatch(q) && !RegExp('退订|怎么|设置').hasMatch(q);
    final detail =
        _detail.hasMatch(q) ||
        _meal.hasMatch(q) ||
        follow && RegExp('几点|什么时间|哪家|哪个账户|哪张卡|支付方式|什么店|付给谁|详细|具体').hasMatch(q);
    if (plan.answer != null && !recurring && !detail) return plan;
    final next = {...plan.fields};
    if (recurring) {
      next.add(ChatField.recurring);
      if (!RegExp('明细|所有收支|所有消费').hasMatch(q)) next.remove(ChatField.details);
    } else if (detail) {
      next.add(ChatField.details);
      if (!RegExp('总额|汇总|一共|合计|总计|总共|分类占比').hasMatch(q)) {
        next.removeAll([ChatField.categories, ChatField.summary]);
      }
    }
    if ((recurring || detail) && !_pointer.hasMatch(q)) {
      next.remove(ChatField.memory);
    }
    if (next.isEmpty || !next.any((e) => e.dated)) return plan;
    final span =
        explicitDay(q, book) ??
        (follow ? previous.period : null) ??
        plan.period ??
        book.questionPeriodIfValid(q);
    if (span == null ||
        span.length > 3660 ||
        span.start < firstDay ||
        span.end > lastDay) {
      throw const ServiceFailure('请核对查询日期');
    }
    return ChatRequest._(Set.unmodifiable(next), span, null);
  }
}

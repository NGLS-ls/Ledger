part of 'services.dart';

// The planner receives exactly one user question. The model can request
// known fields but never supply a query, execute a command or grant consent.
const _scopeInstruction = '''你是记账助手。你只收到了用户当前的问题，没有任何历史或账本。只输出一个 JSON 对象。
若不需要账本，直接用中文简短回答或追问，格式 {"answer":"回答"}。不要编造金额，不能改账。
若需要数据，选最少的字段，格式 {"period":"this_month","fields":["summary","categories"]}。
字段可选 summary（期间收支总额）、categories（分类支出）、budget（预算限额和计入预算的支出）、assets（当前资产负债汇总）、details（按问题中的商家、分类或账户在本机筛选，问特定商家或具体交易时需要，笔数由用户授权）、memory（最近对话，仅用于追问）。
时间可选 today、yesterday、this_week、last_week、this_month、last_month、this_quarter、last_quarter、this_year、last_year、last_7_days、last_30_days、last_90_days。指定日期用 {"start":"YYYY-MM-DD","end":"YYYY-MM-DD"} 作为 period 的值。没有指定时间默认本月。仅请求当前资产或历史时无需时间。不要返回额外字段。''';

enum ChatField {
  summary('期间收支'),
  categories('分类支出'),
  budget('预算'),
  assets('资产与负债'),
  details('收支明细'),
  memory('历史问答');

  const ChatField(this.title);
  final String title;
  bool get dated => this != assets && this != memory;
}

class ChatRequest {
  const ChatRequest._(this.fields, this.period, this.answer);
  final Set<ChatField> fields;
  final DaySpan? period;
  final String? answer;

  static ChatRequest parse(String reply, LedgerBook book) {
    const failure = ServiceFailure('未能确认查询范围');
    final clean = reply
        .trim()
        .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
        .replaceFirst(RegExp(r'\s*```$'), '');
    final dynamic data;
    try {
      data = jsonDecode(clean);
    } on FormatException {
      throw failure;
    }
    if (data is! Json) throw failure;
    if (data.length == 1 && data['answer'] is String) {
      final answer = (data['answer'] as String).trim();
      if (answer.isEmpty) throw failure;
      return ChatRequest._(const {}, null, answer);
    }
    final raw = data['fields'];
    if (data.keys.any((k) => k != 'fields' && k != 'period') ||
        raw is! List ||
        raw.isEmpty ||
        raw.length > ChatField.values.length) {
      throw failure;
    }
    final fields = {
      for (final item in ChatField.values)
        if (raw.contains(item.name)) item,
    };
    if (fields.length != raw.length) throw failure;
    DaySpan? period;
    if (fields.any((f) => f.dated)) {
      period = switch (data['period']) {
        'today' => const DaySpan(0, 0),
        'yesterday' => const DaySpan(-1, -1),
        'this_week' => book.rangeFor(Period.week),
        'last_week' => book.rangeFor(Period.week, shift: -1),
        'this_month' =>
          fields.contains(ChatField.budget)
              ? BudgetCycle.month.span(book, 0)
              : book.statement(0),
        'last_month' =>
          fields.contains(ChatField.budget)
              ? Period.month.at(0, shift: -1)
              : book.statement(0, shift: -1),
        'this_quarter' => Period.quarter.at(0),
        'last_quarter' => Period.quarter.at(0, shift: -1),
        'this_year' => Period.year.at(0),
        'last_year' => Period.year.at(0, shift: -1),
        'last_7_days' => Period.seven.at(0),
        'last_30_days' => Period.thirty.at(0),
        'last_90_days' => Period.ninety.at(0),
        {'start': final String start, 'end': final String end}
            when (data['period'] as Map).length == 2 =>
          checkedDates(start, end),
        _ => null,
      };
      if (period == null ||
          period.length > 3660 ||
          period.start < firstDay ||
          period.end > lastDay) {
        throw failure;
      }
    }
    return ChatRequest._(Set.unmodifiable(fields), period, null);
  }

  static DaySpan? checkedDates(String start, String end) {
    final a = parseDate(start), b = parseDate(end);
    if (a == null || b == null || a > b) return null;
    return DaySpan(a, b);
  }

  // Each field owns everything it can disclose, including the date range.
  Map<ChatField, Json> sections(
    LedgerBook book,
    String text,
    DaySpan? span,
    SpendingIndex stats,
    List<String> history, {
    ChatDetails? details,
  }) {
    final result = <ChatField, Json>{};
    for (final field in fields) {
      if (field == ChatField.memory) {
        if (history.isNotEmpty) result[field] = {'此前在线问答': history};
        continue;
      }
      if (field.dated && span == null) continue;
      if (field == ChatField.budget && span != null) {
        final cycle = BudgetCycle.values
            .where((c) => c.span(book, span.start) == span)
            .firstOrNull;
        final spent = stats.budgetOnly.forBook(book).sum(span, 0);
        result[field] = {
          if (cycle != null && cycle.limit(book) > 0)
            '预算': book.showTotal(cycle.limit(book)),
          '计入预算的支出': book.displayUnits(spent),
        };
        continue;
      }
      if (field == ChatField.details && span != null) {
        final data = details ?? ChatDetails.select(book, text, stats, span);
        result[field] = {data.label: data.rows};
        continue;
      }
      final section =
          promptPreview(
              book,
              text,
              requested: span ?? const DaySpan(0, 0),
              cached: stats,
              summary: field == ChatField.summary,
              categories: field == ChatField.categories,
              finances: field == ChatField.assets,
            )
            ..remove('问题')
            ..remove('期间')
            ..remove('预算');
      result[field] = section;
    }
    return result;
  }
}

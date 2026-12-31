part of 'services.dart';

// The planner receives exactly one user question. The model can request
// known fields but never supply a query, execute a command or grant consent.
bool asksToPost(String q) => RegExp(
  r'帮我记|记一笔|记个|记下|记账|入账|补记|新增|增加|添加|改|调整|换成|挪到|归到|算入|排除|不计|移到|exclude|add |edit |log |record |change |update ',
  caseSensitive: false,
).hasMatch(q);

bool explicitPost(String q) =>
    RegExp(r'^(请)?(帮我|给我)?(记一笔|记个|新增一笔|补记|把.+改|修改这笔|把.+排除)|帮我记下|帮我改成')
        .hasMatch(q);
bool needsAgent(String q) =>
    explicitPost(q) ||
    RegExp(r'帮我记|帮我改|记一笔|分析一下|做个分析|帮我分析|优化建议|开销建议|预测一下|修改.*金额').hasMatch(q);

String _scopeInstruction(String text, bool review) {
  final manual = RegExp(
    r'如何|怎么|在哪|哪[里儿]|设置|用法|功能|教程|说明|开启|关闭|打开|支持|找不到|指引|how |where |help',
    caseSensitive: false,
  ).hasMatch(text);
  final guide = manual
      ? '问应用用法调用 {"tool":"help","topic":"budget"}，主题可选 ${ledgerHelp.keys.join('、')}。不要猜测菜单。'
      : '';
  return '''你是 Ledger 手机助手。你只收到了当前问题，没有历史或账本。一次只返回一个 JSON 对象，不能声称已写入。
$guide
画图优先调用 {"tool":"chart","kind":"pie","period":"this_month","flow":"expense"}。kind 用 pie 分类占比、bar 分类柱状、line 日/月趋势、histogram 单笔金额分布，flow 用 income 或 expense。图表在本机计算，禁止提供数值。
${review ? _proposalPrompt : '只读。'}
若不需要账本，直接用中文简短回答或追问，格式 {"answer":"回答"}。不要编造金额。
若需要数据，选最少的字段，格式 {"period":"this_month","fields":["summary","categories"]}。
字段可选 summary（期间收支总额）、categories（分类支出）、budget（预算限额和计入预算的支出）、assets（当前资产负债汇总）、details（按问题中的商家、分类或账户在本机筛选，问特定商家或具体交易时需要，笔数由用户授权）、memory（最近对话，仅用于追问）。
时间可选 today、yesterday、this_week、last_week、this_month、last_month、this_quarter、last_quarter、this_year、last_year、last_7_days、last_30_days、last_90_days。指定日期用 {"start":"YYYY-MM-DD","end":"YYYY-MM-DD"} 作为 period 的值。没有指定时间默认本月。仅请求当前资产或历史时无需时间。不要返回额外字段。''';
}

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
  const ChatRequest._(
    this.fields,
    this.period,
    this.answer, {
    this.chart,
    this.proposal,
    this.help,
  });
  final ChartQuery? chart;
  final ChatProposal? proposal;
  final String? help;
  final Set<ChatField> fields;
  final DaySpan? period;
  final String? answer;

  static ChatRequest parse(
    String reply,
    LedgerBook book, {
    bool review = false,
  }) {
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
    if (data.containsKey('tool')) {
      switch (data['tool']) {
        case 'help':
          final topic = data['topic'];
          if (data.length != 2 ||
              topic is! String ||
              !ledgerHelp.containsKey(topic)) {
            throw failure;
          }
          return ChatRequest._(const {}, null, null, help: topic);
        case 'chart':
          final query = _requestedChart(data, book);
          return ChatRequest._(const {}, query.span, null, chart: query);
        case 'prepare':
          if (!review) throw const ServiceFailure('当前账本只读');
          return ChatRequest._(
            const {},
            null,
            null,
            proposal: ChatProposal.parse(data, book),
          );
        default:
          throw failure;
      }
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
    return ChatRequest._(
      Set.unmodifiable(fields),
      readPeriod(data['period'], book, fields),
      null,
    );
  }

  static DaySpan? readPeriod(
    Object? value,
    LedgerBook book, [
    Set<ChatField> fields = const {ChatField.summary},
  ]) {
    const failure = ServiceFailure('未能确认查询范围');
    DaySpan? period;
    if (fields.any((f) => f.dated)) {
      period = switch (value) {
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
            when (value as Map).length == 2 =>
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
    return period;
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
        final index = stats.budgetOnly.forBook(book);
        final prices = index.coverage(span, flow: Flow.expense);
        result[field] = {
          if (cycle != null && cycle.limit(book) > 0)
            '预算': book.showTotal(cycle.limit(book)),
          '计入预算的支出': prices.describe(book.displayUnits(index.sum(span, 0))),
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

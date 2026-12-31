part of 'services.dart';

// The planner receives exactly one user question. The model can request
// known fields but never supply a query, execute a command or grant consent.
bool _notACommand(String q) => RegExp(
  r'不要|别帮|别给|别记|别删|别改|不必|不需要|不删|不改|不允许|禁止|取消删除|撤销|怎么|如何|教程|do not|don.t|how ',
  caseSensitive: false,
).hasMatch(q);

bool asksToPost(String q) =>
    !_notACommand(q) &&
    (asksToDelete(q) ||
        RegExp(
          r'删除|删掉|删了|删去|移除|删一笔|删这|删那|删昨天|delete |remove |帮我记|记一笔|记个|记下|记账|入账|补记|新增|增加|添加|改|调整|换成|挪到|归到|算入|排除|不计|移到|exclude|add |edit |log |record |change |update ',
          caseSensitive: false,
        ).hasMatch(q));

bool asksToDelete(String q) =>
    RegExp(r'删|移除|delete\b|remove\b', caseSensitive: false).hasMatch(q) &&
    !_notACommand(q) &&
    (!RegExp(
          r'能否|能不能|可以.*[吗么]|能.*[吗么]|can you',
          caseSensitive: false,
        ).hasMatch(q) ||
        RegExp(r'昨天|今天|前天|[这那]笔|[0-9]月').hasMatch(q));

bool asksAboutChanges(String q) =>
    RegExp(
      r'修改|删除|改账|删账|记账|编辑|添加|新增|改.{0,6}记录|delete|edit|modify',
      caseSensitive: false,
    ).hasMatch(q) &&
    RegExp(
      r'你能|你可以|能否|可以.{0,20}吗|能.{0,20}吗|支持|权限|会不会|能不能|can you',
      caseSensitive: false,
    ).hasMatch(q) &&
    !RegExp(r'改成|改为|\d+元|\d+块|这笔|那笔|今天|昨天|前天|\d+月').hasMatch(q);

bool explicitPost(String q) =>
    !_notACommand(q) &&
    (asksToDelete(q) ||
        RegExp(
          r'^(请)?(帮我|给我)?(记一笔|记个|新增一笔|补记|把.+改|修改[这那今昨前]|把.+排除)|帮我记下|帮我改成|改[成为]\s*\d+|修改.*(金额|元|块)',
        ).hasMatch(q));

bool needsAgent(String q) =>
    explicitPost(q) ||
    RegExp(r'帮我记|帮我改|记一笔|分析一下|做个分析|帮我分析|优化建议|开销建议|预测一下|修改.*金额').hasMatch(q);

String _scopeInstruction(String text, bool review, {bool canPropose = false}) {
  final manual = RegExp(
    r'如何|怎么|在哪|哪[里儿]|设置|用法|功能|教程|说明|开启|关闭|打开|支持|找不到|指引|how |where |help',
    caseSensitive: false,
  ).hasMatch(text);
  final guide = manual
      ? '操作问题优先调用 lookup_guide，或返回 {"tool":"help","query":"用户要找的功能"}。应用在本机查阅说明书，并给出步骤和入口。'
      : '不确定 Ledger 的操作、功能或路径时先查 lookup_guide，查询词只写功能名。';
  return '''你是 Ledger 手机助手。今天是${stamp(today)}。只收到当前问题，没有明细。每次选一个工具，没有相应工具时仅返回一个 JSON 对象。不可声称已经改账。
先区分操作咨询、真实查账和单笔变更。操作咨询必须查阅本机说明，不可编造页面、按钮、能力或授权结果。不要把用户的问题当成已经发生的交易。
需要账本时直接请求字段，应用负责授权。不要用自然语言向用户索要权限，也不要凭空回答没有记录。
$guide 若不确定对应哪一项，先查全文（query 填「全文」），查完再回答。查账时不读说明书。
画图优先调用 {"tool":"chart","kind":"pie","period":"this_month","flow":"expense"}。kind 用 pie 分类占比、bar 分类柱状、line 日/月趋势、histogram 单笔金额分布，flow 用 income 或 expense。图表在本机计算，禁止提供数值。
${review
      ? _proposalPrompt
      : canPropose
      ? '可在用户明确要求时提交单笔增改删建议，必须由用户逐笔确认。'
      : '当前只读，可在右上角账本权限开启修改需批准。'}
若不需要账本，直接用中文简短回答或追问，格式 {"answer":"回答"}。不要编造金额。
若需要数据，选最少的字段，格式 {"period":"this_month","fields":["summary","categories"]}。
字段可选 summary（期间收支总额）、categories（分类支出）、budget（预算限额和计入预算的支出）、assets（当前资产负债汇总）、details（按问题中的商家、分类或账户在本机筛选，问特定商家或具体交易时需要，笔数由用户授权）、recurring（周期账单已扣及待扣，查询订阅或代扣时使用）、memory（同一对话最近问答，仅用于追问）。
时间可选 today、yesterday、this_week、last_week、this_month、last_month、this_quarter、last_quarter、this_year、last_year、last_7_days、last_30_days、last_90_days。指定日期用 {"start":"YYYY-MM-DD","end":"YYYY-MM-DD"} 作为 period 的值。没有指定时间默认本月。仅请求当前资产或历史时无需时间。不要返回额外字段。''';
}

enum ChatField {
  summary('期间收支'),
  categories('分类支出'),
  budget('预算'),
  assets('资产与负债'),
  details('收支明细'),
  recurring('周期账单'),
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
    this.moreHelp,
  });
  final ChartQuery? chart;
  final ChatProposal? proposal;
  final String? help, moreHelp;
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
        case 'lookup_guide':
        case 'help':
          if (data.length == 2 && data['query'] is String) {
            final query = (data['query'] as String).trim();
            if (query.isEmpty || query.length > 96) throw failure;
            final key = searchLedgerHelp(query);
            return key == null
                ? const ChatRequest._({}, null, '说明书里没有找到这项操作。能告诉我你在哪个页面吗？')
                : ChatRequest._(const {}, null, null, help: key);
          }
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
      if (field == ChatField.recurring && span != null) {
        if (span.length > 366) {
          throw const ServiceFailure('周期账单请按一年以内查询');
        }
        final paid = stats
            .rows(span)
            .where((e) => !e.planned && e.occurrence.isNotEmpty);
        final due = book.upcoming(span.start, span.end);
        final paidCount = paid.length;
        final count = paidCount + due.length;
        final rows = [
          for (final e in paid.take(300))
            '${stamp(dateAt(e.day))} · ${e.title} · ${e.amount(false)} · ${e.transfer
                ? "已转"
                : e.income
                ? "已收"
                : "已扣"}',
          for (final e in due.take(math.max(0, 300 - paidCount)))
            '${stamp(dateAt(e.day))} · ${e.title} · ${e.amount(false)} · ${e.category}',
        ];
        result[field] = {
          '周期账单（共$count笔${count > 300 ? "，仅显示前300笔" : ""}）': rows,
        };
        continue;
      }
      if (field == ChatField.details && span != null) {
        final data = details ?? ChatDetails.select(book, text, stats, span);
        result[field] = {
          '${data.subject.isEmpty ? '收支明细' : data.subject} · ${data.label}':
              data.rows,
        };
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

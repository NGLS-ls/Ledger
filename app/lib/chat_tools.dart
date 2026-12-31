part of 'services.dart';

// Only the topic names cross the network. Content and destinations are app-owned.
const ledgerHelp = <String, (String, String)>{
  'budget': ('每月预算', '点概览预算票看明细，点右上角调整金额。周预算和月预算可分别设置。'),
  'weekly': ('每周预算', '点每周预算输入金额，周起始日可以在记账设置调整。'),
  'category': ('分类', '在分类里点主分类，可新增或调整子分类。'),
  'backup': ('数据与备份', '导入前先备份。恢复点保存在本机，导出的明文账本请妥善保管。'),
  'import': ('数据与备份', '选择账单文件，在预览里核对金额和重复项，再确认导入。'),
  'wallet': ('账户管理', '添加银行卡时可以分开设置账户名、银行和卡组织。'),
  'bills': ('周期账单', '记一笔时点日期，再选周期。已有计划可在周期账单中调整。'),
  'suggestions': ('建议', '在「外观」里打开「建议」，可以按类型关闭。'),
  'voice': ('语音整理', '按住底部加号说话，松开后核对草稿，上滑取消。'),
  'draft': ('', '点小票旁的草稿继续填写。拖走可以删除，误删可点撤销。'),
  'widgets': ('桌面组件', '长按手机桌面空白处，打开小组件，找到 Ledger。添加后长按组件可调整尺寸。'),
  'privacy': ('助手设置', '本机问答不联网。在线查账会先列出所需范围，修改必须由你保存。'),
  'computer': ('电脑助手', '打开电脑助手，按页面提示连接，在手机确认访问范围。'),
  'pool': ('外观', '在外观里打开日历水池，滑动日历可以带动水面。'),
  'network': ('联网', '品牌图标、在线搜图和汇率可分别开启。'),
  'quick': ('随手记', '在随手记里添加常用项目，可以预设金额和付款账户。'),
  'report': ('', '在报告里选周、月、年或自选区间。点趋势图查看对应流水，橙色虚线表示预算。'),
};

String? localGuide(String text) {
  if (!RegExp('怎么|哪[里儿]|在哪|如何|设置|开启|打开|关闭|找不到|方法|怎样').hasMatch(text)) {
    return null;
  }
  for (final item in const [
    ('水池|水面', 'pool'),
    ('小组件|桌面组件', 'widgets'),
    ('草稿', 'draft'),
    ('语音|说话', 'voice'),
    ('银行卡|卡组织', 'wallet'),
    ('导入', 'import'),
    ('导出|备份', 'backup'),
    ('周期|订阅|[待代]扣', 'bills'),
    ('洞察|建议设置|设置建议|关闭建议|打开建议|开启建议|建议在哪|管理建议', 'suggestions'),
    ('随手记', 'quick'),
    ('二级分类|子分类', 'category'),
    ('周预算', 'weekly'),
    ('月预算|设置预算', 'budget'),
    ('电脑|MCP', 'computer'),
    ('报告|预算线', 'report'),
    ('助手权限|账本权限', 'privacy'),
    ('品牌图标|联网', 'network'),
  ]) {
    if (RegExp(item.$1, caseSensitive: false).hasMatch(text)) return item.$2;
  }
  return null;
}

const _proposalPrompt = '''仅当用户明确要求记一笔或修改单笔普通收支时，用 {"tool":"prepare","op":"add","title":"午餐","amount":"16.50","flow":"expense","period":"today"} 或 {"tool":"prepare","op":"edit","match":"午餐","period":"yesterday","amount":"18"}，仅预填核对页。
新增需给 title、amount、flow (income 或 expense)，未指定日期用 today。编辑 match 为原始账目关键词，period 为原记录区间，只给用户要求修改的属性。可选 title 新名称、category 分类名、excludeBudget 布尔、unit 货币代码。金额用十进制字符串。信息不明时追问。不接受删除、批量、转账或关联记录。''';

class ChatProposal {
  const ChatProposal._(
    this.add,
    this.span,
    this.match,
    this.title,
    this.amount,
    this.income,
    this.unit,
    this.category,
    this.exclude,
  );
  final bool add;
  final DaySpan span;
  final String? match, title, amount, unit, category;
  final bool? income, exclude;
  static const _bad = ServiceFailure('请说清要修改的账目和内容');
  static ChatProposal parse(Json obj, LedgerBook book) {
    if (obj.keys.any(
      (k) => !const {
        'tool',
        'op',
        'period',
        'match',
        'title',
        'amount',
        'flow',
        'unit',
        'category',
        'excludeBudget',
      }.contains(k),
    )) {
      throw _bad;
    }
    String? field(String k) {
      if (!obj.containsKey(k)) return null;
      final v = obj[k];
      if (v is! String ||
          v.trim().isEmpty ||
          v.length > 64 ||
          RegExp(r'[\x00-\x1f]').hasMatch(v)) {
        throw _bad;
      }
      return v.trim();
    }

    final add = switch (obj['op']) {
      'add' => true,
      'edit' => false,
      _ => throw _bad,
    };
    final span = ChatRequest.readPeriod(
      obj['period'] ?? (add ? 'today' : 'this_month'),
      book,
    )!;
    final match = field('match'),
        title = field('title'),
        amount = field('amount'),
        unit = field('unit'),
        cat = field('category');
    final income = switch (field('flow')) {
      null => null,
      'expense' => false,
      'income' => true,
      _ => throw _bad,
    };
    if (unit != null && !currencies.containsKey(unit)) throw _bad;
    if (amount != null) {
      // For edits the original currency is resolved after local matching.
      // Re-check the exact number of decimal places once a row is chosen.
      final selected = unit ?? (add ? book.base : null);
      final decimalPlaces = amount.contains('.')
          ? amount.split('.').last.length
          : 0;
      final digits = selected == null
          ? math.min(decimalPlaces, 8)
          : places(selected);
      if ((parseUnits(amount, digits) ?? 0) <= 0) throw _bad;
    }
    if (obj.containsKey('excludeBudget') && obj['excludeBudget'] is! bool) {
      throw _bad;
    }
    final exclude = obj['excludeBudget'] as bool?;
    if (add) {
      if (title == null ||
          amount == null ||
          income == null ||
          match != null ||
          span.length != 1 ||
          span.end > 0) {
        throw _bad;
      }
    } else if (match == null ||
        span.length > 366 ||
        (title == null && amount == null && cat == null && exclude == null)) {
      throw _bad;
    }
    return ChatProposal._(
      add,
      span,
      match,
      title,
      amount,
      income,
      unit,
      cat,
      exclude,
    );
  }

  // Select only on this device. No transaction ID or local search result
  // is sent back to the planner. Never assume the first match is the right one.
  List<Entry> matches(LedgerBook book, SpendingIndex stats) {
    if (add) return const [];
    final edit = PostingEdits(book), term = match!.toLowerCase();
    return stats
        .rows(span)
        .where(
          (e) =>
              identical(book.records[e.id], e) &&
              !e.isRefund &&
              edit.eligible(e) &&
              (income == null || income == e.income) &&
              (unit == null || unit == e.unit) &&
              [
                e.title,
                book.labelOf(e),
                book.rootLabel(e),
              ].any((s) => s.toLowerCase().contains(term)),
        )
        .take(21)
        .toList();
  }

  // Only used to seed the standard composer. The real entry, booked rates,
  // account and undo record are all produced by the normal posting path.
  Entry preview(LedgerBook b, {Entry? original}) {
    final editor = PostingEdits(b);
    if (add != (original == null) ||
        original != null &&
            (!identical(b.records[original.id], original) ||
                original.isRefund ||
                !editor.eligible(original))) {
      throw _bad;
    }
    final incoming = original?.income ?? income!;
    final code = original?.unit ?? unit ?? b.base;
    if (unit != null && unit != code || incoming && exclude == true) throw _bad;
    final raw = amount == null
        ? original?.raw
        : parseUnits(amount!, places(code));
    if (raw == null || raw <= 0) throw _bad;
    final list = b.categories.where(
      (c) => editor.visible(c) && c.income == incoming,
    );
    final named = list
        .where((c) => c.name == category || c.id == category)
        .toList();
    if (category != null && named.length != 1) {
      throw const ServiceFailure('未找到唯一分类，请核对分类名称');
    }
    final cat = named.firstOrNull;
    if (original != null) {
      return original.copy(
        title: title,
        nativeAmount: raw,
        excludeBudget: exclude,
        kind: cat?.icon,
        categoryId: cat?.id,
        subtype: cat?.name,
      );
    }
    final selected =
        cat ??
        b.suggestMerchant(title!, income: incoming) ??
        b.questionTargets(title!.toLowerCase()).$2;
    final chosen =
        (selected != null &&
                selected.income == incoming &&
                editor.visible(selected)
            ? selected
            : null) ??
        list.where((e) => e.name == '其他').firstOrNull ??
        list.firstOrNull;
    if (chosen == null) throw _bad;
    return Entry(
      span.start,
      '',
      title!,
      0,
      chosen.icon,
      flow: incoming ? Flow.income : Flow.expense,
      account: '',
      nativeAmount: raw,
      unit: code,
      categoryId: chosen.id,
      excludeBudget: exclude ?? false,
    );
  }
}

ChartQuery _requestedChart(Json obj, LedgerBook book) {
  const bad = ServiceFailure('无法识别图表范围');
  if (obj.keys.any(
    (k) => !const {'tool', 'kind', 'period', 'flow'}.contains(k),
  )) {
    throw bad;
  }
  final kind = ChartKind.values.where((k) => k.name == obj['kind']).firstOrNull;
  if (kind == null) throw bad;
  final income = switch (obj['flow']) {
    null || 'expense' => false,
    'income' => true,
    _ => throw bad,
  };
  return ChartQuery(
    kind,
    ChatRequest.readPeriod(obj['period'] ?? 'this_month', book)!,
    income,
  );
}

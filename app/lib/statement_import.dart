import 'dart:convert';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'book.dart';
import 'period.dart' show parseDate;

const statementPrompt = '''请将我提供的账单转换成 UTF-8 JSON 文件。格式如下
{"transactions":[{"date":"2026-01-02","time":"08:30","type":"支出","amount":"12.30","title":"早餐","category":"餐饮","account":"","note":"","currency":"CNY"}]}
仅保留已成功的人民币支出、收入，金额为正，最多两位小数。不要合并记录。排除转账、借贷、还款、退款、失败或有歧义的记录，另列原因。日期、时间、收支方向、金额、商户或项目名按原始数据，禁止猜测。账户仅在我明确提供 Ledger 账户名时填写，否则留空。不要保留订单号、手机号、银行卡号或其他身份信息。''';

Iterable<List<String>> _csv(String s) sync* {
  var row = <String>[], field = StringBuffer();
  bool quoted = false;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (c == '"') {
      if (quoted && i + 1 < s.length && s[i + 1] == '"') {
        field.write('"');
        i++;
      } else if (quoted || field.isEmpty) {
        quoted = !quoted;
      } else {
        field.write(c);
      }
    } else if (!quoted && (c == ',' || c == '\n' || c == '\r')) {
      row.add(field.toString().trim());
      field.clear();
      if (row.length > 256) throw const FormatException();
      if (c != ',') {
        if (row.any((e) => e.isNotEmpty)) yield row;
        row = [];
      }
    } else {
      field.write(c);
    }
  }
  if (quoted) throw const FormatException();
  if (row.isNotEmpty || field.isNotEmpty) {
    yield [...row, field.toString().trim()];
  }
}

Iterable<Json> _rows(String text) sync* {
  final s = text.replaceFirst(RegExp('^\ufeff'), '').trim();
  if (s.startsWith('[') || s.startsWith('{')) {
    final obj = jsonDecode(s);
    final list = obj is Json
        ? obj['transactions'] ?? (obj.containsKey('shopName') ? [obj] : null)
        : obj;
    if (list is! List) throw const FormatException();
    for (final value in list) {
      if (value is! Json) throw const FormatException();
      yield value;
    }
    return;
  }
  List<String>? keys;
  for (final fields in _csv(s)) {
    if (keys == null) {
      if (fields.any(const ['交易时间', '交易创建时间', '日期', 'date'].contains) &&
          fields.any(const ['金额', '金额(元)', '金额（元）', 'amount'].contains)) {
        keys = fields;
      }
      continue;
    }
    yield {
      for (final (i, key) in keys.indexed)
        if (key.isNotEmpty && i < fields.length) key: fields[i],
    };
  }
  if (keys == null) throw const FormatException();
}

Future<StatementPreview> previewStatement(LedgerBook source, String text) {
  final epoch = today;
  return Isolate.run(() {
    setBookDay(epoch);
    return StatementPreview.read(source, text);
  });
}

class StatementConflict {
  StatementConflict(this.incoming, this.match, this.number, this.key);
  final Entry incoming;
  final ReceiptMatch match;
  final int number;
  final String key;
  bool keep = false;
}

class StatementPreview {
  final conflicts = <StatementConflict>[];
  void resolve() {
    for (final row in conflicts) {
      if (row.keep) {
        final saved = book.postEntry(row.incoming);
        entries.add(saved);
        book.linkImport(row.key, saved.id);
        duplicates--;
      } else {
        book.linkImport(row.key, row.match.entry.id);
      }
    }
    conflicts.clear();
  }

  StatementPreview._(this.book);
  final LedgerBook book;
  final entries = <Entry>[];
  int rejected = 0, duplicates = 0;
  int get unbound => entries.where((e) => e.account.isEmpty).length;

  static StatementPreview read(LedgerBook source, String text) {
    final copy = decodeBook(encodeBook(source))
      ..options.addAll(source.options)
      ..draft = source.draft;
    final batch = StatementPreview._(copy);
    final buckets = <(int, int, Flow, String), List<Entry>>{};
    void index(Entry item) {
      if (item.unit == 'CNY' && item.counts) {
        (buckets[(
                  item.day,
                  item.raw,
                  item.flow,
                  ReceiptMatch.merchant(item.title),
                )] ??=
                [])
            .add(item);
      }
    }

    for (final e in source.records.values) {
      index(e);
    }
    final repeats = <String, int>{};
    int count = 0;
    for (final row in _rows(text)) {
      if (++count > 10000) throw const FormatException('每次最多 10000 笔');
      final e = _readRow(copy, row);
      if (e == null) {
        batch.rejected++;
        continue;
      }
      final digest = sha256.convert(utf8.encode(jsonEncode(row))).toString();
      final key =
          '$digest-${repeats.update(digest, (n) => n + 1, ifAbsent: () => 1)}';
      if (copy.seenImport(key)) {
        batch.duplicates++;
        continue;
      }
      final shop = ReceiptMatch.merchant(e.title);
      final match = ReceiptMatch.find(
        copy,
        e,
        candidates: [e.day, e.day - 1, e.day + 1].expand(
          (day) => buckets[(day, e.raw, e.flow, shop)] ?? const <Entry>[],
        ),
      );
      if (match != null) {
        batch.duplicates++;
        batch.conflicts.add(StatementConflict(e, match, count, key));
        continue;
      }
      final saved = copy.postEntry(e);
      copy.linkImport(key, saved.id);
      batch.entries.add(saved);
      index(saved);
    }
    return batch;
  }
}

Entry? _readRow(LedgerBook b, Json row) {
  String field(String keys) {
    for (final key in keys.split('|')) {
      final item = row[key];
      if (item is String || item is num) {
        final s = item.toString().trim();
        if (s.isNotEmpty && s != '/') return s;
      }
    }
    return '';
  }

  final auto = row.containsKey('shopName') && row.containsKey('money');
  final status = field('state|status|当前状态|交易状态');
  if (!const {
        '',
        '支付成功',
        '交易成功',
        '已收钱',
        '已收款',
        '成功',
        '对方已收钱',
        'Synced',
        'Edited',
      }.contains(status) ||
      !const {
        '',
        'CNY',
        '人民币',
        '¥',
        '￥',
        'RMB',
      }.contains(field('currency|币种')) ||
      RegExp('转账|退款|还款|提现|充值|借贷').hasMatch(field('交易类型|交易分类')) ||
      auto &&
          (!const {'Synced', 'Edited'}.contains(status) ||
              (row['fee'] ?? 0) != 0)) {
    return null;
  }
  final type = field('收/支|收支|type|类型|收/支类型|交易类型').toLowerCase();
  final income = const {'收入', 'income'}.contains(type);
  if (!income && !const {'支出', 'expense', 'expend'}.contains(type)) return null;
  final raw = field('amount|money|金额|金额(元)|金额（元）')
      .replaceFirst(RegExp(r'^[¥￥]\s*'), '');
  if (!RegExp(r'^(?:\d+|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$').hasMatch(raw)) {
    return null;
  }
  final fen = parseAmount(raw.replaceAll(',', ''));
  if (fen == null || fen <= 0) return null;
  final title = field('title|shopName|商户|交易对方|名称|项目|商品|商品说明|shopItem');
  if (title.isEmpty || title.length > 140) return null;
  int? day;
  String time;
  if (auto) {
    final ts = row['time'];
    if (ts is! int || ts < 100000000000 || ts > 7258118400000) return null;
    final dt = DateTime.fromMillisecondsSinceEpoch(ts);
    day = dayOffset(dt);
    time = '${two(dt.hour)}:${two(dt.minute)}';
  } else {
    final dt = field('date|日期|交易时间|交易创建时间').split(RegExp(r'[T\s]+'));
    if (dt.length > 2) return null;
    day = parseDate(dt.first);
    final clock = dt.length == 2 ? dt.last : field('time|时间');
    if (!RegExp(r'^(?:[01]?\d|2[0-3]):[0-5]\d(?::[0-5]\d)?$').hasMatch(clock)) {
      return null;
    }
    time = clock.split(':').take(2).join(':').padLeft(5, '0');
  }
  if (day == null) return null;
  final account = field(
    income ? 'account|账户|accountNameTo' : 'account|账户|accountNameFrom',
  );
  final matches = b.usable.where((a) => a.name == account && a.unit == 'CNY');
  final category = field('category|分类|cateName|交易分类');
  final choices = b.categories.where(
    (c) =>
        !c.hidden && c.income == income && b.category(c.parent)?.hidden != true,
  );
  final named = choices.where((c) => c.name == category);
  final cat = named.length == 1
      ? named.first
      : choices.where((c) => c.id == (income ? 'cash' : 'misc')).firstOrNull;
  final note = field('note|备注|remark');
  if (note.length > 1024) return null;
  return Entry(
    day,
    time,
    title,
    fen,
    cat?.icon ?? (income ? Kind.pay : Kind.home),
    subtype: cat?.name ?? (income ? '其他收入' : '其他'),
    categoryId: cat?.id ?? '',
    flow: income ? Flow.income : Flow.expense,
    account: matches.length == 1 ? matches.first.id : '',
    note: note,
    excludeBudget: !income && row['excludeBudget'] == true,
  );
}

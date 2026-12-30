import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/period.dart';
import 'package:ledger/storage.dart';

int date(int m, int d) => dayOffset(DateTime(2026, m, d));
void main() {
  late LedgerBook b;
  setUp(() {
    setBookDay(sampleDay);
    b = LedgerBook.showcase();
  });
  test('monthly service labels and pre-journal dates do not backfill missing charges', () {
    final copy = Library.preview(Library.export(b));
    final monthly = copy.plans.values.where(
      (p) => p.repeat == Repeat.monthly && !p.transfer,
    );
    expect(monthly, hasLength(13));
    expect(monthly.map((p) => p.subtype).toSet(), {
      '通讯',
      '社交',
      '视频',
      'AI 工具',
      '开发',
      '云与存储',
      '音乐',
    });
    final x = monthly.singleWhere((p) => p.title == 'X 订阅');
    expect((x.subtype, x.categoryId, x.day), ('社交', 'cloud', date(5, 4)));
    final history = copy.chargeHistory(x);
    expect((history.count, history.total), (6, 1524));
    expect(copy.nextDue(x)?.day, date(13, 4));
    for (final p in monthly) {
      final first = date(7, 1);
      expect(copy.chargeHistory(p).rows.every((e) => e.day >= first), isTrue);
      expect(copy.nextDue(p)?.day, date(13, dateAt(p.day).day));
      expect(copy.pausedAuto.contains(p.occurrenceKey), p.day < first);
    }
    expect(
      copy.postDue(
        start: date(1, 1),
        clock: sampleDay.add(const Duration(hours: 23)),
      ),
      0,
    );
    expect((copy.records.length, copy.linked.length), (1061, 78));
  });
  test('six months post to the same ledger and survive archival', () async {
    expect(b.records.length, 1061);
    expect(b.all.sum(Flow.expense), 8058587);
    expect(b.all.sum(Flow.income), 12703198);
    final months = [for (int m = 7; m <= 12; m++) b.month(DateTime(2026, m))];
    expect(months[4].length, 174);
    expect(months[4].sum(Flow.expense), 1337555);
    expect(months[4].sum(Flow.income), 1869140);
    expect(months[5].length, 160);
    expect(months[5].sum(Flow.expense), 1308926);
    expect(months[5].sum(Flow.income), 2371730);
    final old = Library.export(b);
    final archived = await Library.readPreview(old);
    expect(Library.export(archived), old);
    expect(archived.position().net, b.position().net);
    expect(archived.linked.length, 78);
    expect(
      archived.postDue(start: date(7, 1), clock: DateTime(2026, 12, 29, 23)),
      0,
    );
  });
  test('monthly category sums, native currencies, dates, merchant and linked receipt lookups', () {
    final paid = b.month(today).where((e) => e.flow == Flow.expense).toList();
    final categories = b.groupSpending(paid, b.rootLabel);
    expect(categories.length, 11);
    expect(categories.map((v) => (v.label, v.rows.length, v.sum)).toList(), [
      ('居住', 2, 436490),
      ('餐饮', 68, 276620),
      ('购物', 9, 206910),
      ('订阅', 9, 141195),
      ('日用', 9, 128190),
      ('娱乐', 6, 44482),
      ('交通', 36, 25430),
      ('咖啡饮品', 12, 21820),
      ('通讯', 2, 16000),
      ('学习', 1, 7200),
      ('运动', 1, 4590),
    ]);
    expect(
      b.byUnit(paid).map((u) => (u.code, u.original, u.converted)).toList(),
      [('CNY', 1157190, 1157190), ('USD', 22694, 151482), ('TRY', 1940, 254)],
    );
    expect(b.groupSpending(paid, (e) => e.title).length, 42);
    expect(b.on(0).map((e) => (e.title, e.time, e.fen)).toList(), [
      ('地铁', '08:21', 500),
      ('早餐', '07:50', 710),
      ('Copilot Pro', '07:00', 6675),
    ]);
    expect(b.on(date(10, 24)).length, 6);
    expect(b.on(date(10, 24)).sum(Flow.expense), 46620);
    expect(b.spent(b.rangeFor(Period.week)), 46922);
    expect(b.on(date(11, 1)).sum(Flow.expense), 42790);
    expect(b.on(date(11, 30)).sum(Flow.expense), 16250);
    expect(b.spent(DaySpan(date(11, 1), date(11, 29))), 1321305);
    final search = FinderIndex(b);
    expect(search.filter('copilot').actual.length, 6);
    expect(search.filter('copilot').sum(Flow.expense), 40050);
    expect(search.filter('copilot').pending.length, 1);
    expect(search.filter('15.90').actual.length, 15);
    final coffee = b.templates.first.entry;
    b.add(coffee.copy(id: b.newId(), day: 0));
    expect(FinderIndex(b).filter('15.90').actual.length, 16);
    expect(b.month(today).sum(Flow.expense), 1310516);
  });
  test('seven payment methods, three instalments, a credit card and two projected deficits', () {
    expect(b.usable.length, 7);
    expect(b.obligations.length, 4);
    expect(b.position().net, 1005360);
    expect(b.position().debts, 1606600);
    expect(b.balance('招商银行'), 2348620);
    expect(b.balance('工行信用卡'), -192600);
    expect(b.balance('支付宝'), 184260);
    expect(b.balance('微信'), 32680);
    expect(b.balance('Plasma 卡'), 6905);
    expect(b.balance('土耳其区'), 1500);
    expect(b.records.values.where((e) => e.involves('支付宝')).length, 656);
    final ali = b.month(today).where((e) => e.account == '支付宝').toList();
    expect(ali.sum(Flow.expense), 356550);
    expect(ali.sum(Flow.income), 9850);
    final gaps = b.fundingGaps();
    expect(gaps.length, 2);
    expect(gaps.values.map((v) => v.firstShortage).toList(), [
      date(13, 10),
      date(13, 4),
    ]);
    expect(
      gaps.entries.fold<int>(
        0,
        (v, e) => v + b.convert(e.value.gap, e.key.unit)!,
      ),
      82243,
    );
    expect(b.plans.values.where((p) => p.intent == Flow.expense).length, 18);
    expect(b.scheduledExpense(date(13, 1), date(24, 31)), 2287049);
  });
  test('every tracked balance stays on its normal side of zero', () {
    for (final a in b.accounts.where((a) => a.track)) {
      final sign = a.type.debtLike ? -1 : 1;
      var value = a.opening;
      expect(value * sign, greaterThanOrEqualTo(0));
      for (final row in b.all.actual.reversed.where((e) => e.involves(a.id))) {
        value += row.movement(a.id);
        expect(
          value * sign,
          greaterThanOrEqualTo(0),
          reason: '${a.name} · ${row.id}',
        );
      }
      expect(b.balance(a.id), value);
    }
    expect(b.paymentPlan(b.card('huabei')!)!.account, '支付宝');
  });
  test('edits and transfer cancellation update the demonstration totals', () {
    final e = b.add(
      const Entry(0, '10:00', '咖啡', 1500, Kind.coffee, account: '支付宝'),
    );
    expect(b.month(today).length, 161);
    expect(b.on(0).sum(Flow.expense), 9385);
    final updated = b.replace(e, e.copy(fen: 1900));
    expect(b.on(0).sum(Flow.expense), 9785);
    expect(b.monthRemaining, -110826);
    b.remove(updated);
    expect(b.on(0).sum(Flow.expense), 7885);
    final t = b.transfer('支付宝', '招商银行', 2000);
    expect(b.balance('支付宝'), 182260);
    expect(b.position().net, 1005360);
    expect(b.month(today).length, 160);
    b.remove(t);
    expect(b.balance('支付宝'), 184260);
  });
}

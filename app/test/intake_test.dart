import 'package:ledger/main.dart' show Ledger, Overview, device;
import 'package:material_ui/material_ui.dart' hide Flow;
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';

void main() {
  final b = LedgerBook.blank()
    ..accounts.addAll([
      Account('wx', '微信钱包', 30000),
      Account('bank', '招商银行', 30000),
    ]);
  IntakeDraft parse(String text) => IntakeDraft.parse(b, text);
  test('spoken amounts, dates and payer are a draft only', () {
    final coffee = parse('昨天瑞幸九块九，用招行卡');
    expect(coffee.amount, 990);
    expect(coffee.day, -1);
    expect(coffee.account, 'bank');
    expect(coffee.title, contains('瑞幸'));
    expect(parse('昨天打车 36 块，用微信').account, 'wx');
    expect(parse('午饭十六块五').amount, 1650);
    expect(parse('咖啡二十三点零五').amount, 2305);
    expect(parse('工资到账五千六百元').income, true);
    expect(parse('原价三十，优惠五块，实付二十五').amount, 2500);
    expect(b.records, isEmpty);
  });
  test('do not infer unrelated amounts or money directions', () {
    for (final s in [
      '退款二十',
      '还信用卡300',
      '转账五十',
      '买菜20打车36',
      '昨天前天10元',
      '明天20',
      '一个月30美元',
      '咖啡',
    ]) {
      expect(() => parse(s), throwsFormatException, reason: s);
    }
  });

  testWidgets('dictation fills but never commits until Done', (t) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      device,
      (call) async => call.method == 'dictate' ? '昨天打车三十六块，用微信' : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    setBookDay(sampleDay);
    await t.pumpWidget(const Ledger());
    await t.pumpAndSettle();
    final dynamic state = t.state(find.byType(Overview));
    final original = state.book as LedgerBook;
    final count = original.records.length;
    await t.tap(find.byKey(const Key('tab-2')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('entry-voice')));
    await t.pumpAndSettle();
    expect(original.records.length, count);
    await t.tap(find.byKey(const Key('key-完成')));
    await t.pumpAndSettle();
    expect(original.records.length, count + 1);
    final entry = original.records.values.last;
    expect(entry.day, -1);
    expect(entry.raw, 3600);
    expect(entry.title, '打车');
    expect(entry.income, false);
    expect(t.takeException(), isNull);
  });
}

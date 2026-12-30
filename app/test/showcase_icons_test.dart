import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart'
    show initialBrands, brandForTitle, prepareMark;
import 'package:ledger/book.dart';
import 'package:ledger/services.dart';

void main() {
  test('the sample plans, named shops and payment brands resolve to the starter set', () {
    final book = LedgerBook.showcase();
    final plans = {
      for (final p in book.plans.values)
        if (p.settlementId == null) p.title,
    };
    final repayments = {
      for (final p in book.plans.values)
        if (p.settlementId != null) book.card(p.settlementId!)?.name,
    };
    expect(repayments, {'花呗', '车贷', '小林'});
    expect(plans, hasLength(18));
    for (final label in {
      ...plans,
      '招行',
      '工行信用卡',
      '支付宝',
      '微信',
      'Plasma 卡',
      'App Store',
      '花呗',
      '瑞幸咖啡',
      '滴滴出行',
      '饿了么',
      '盒马',
      '美团',
      '淘宝',
      '永辉超市',
      '山姆会员商店',
      '星巴克',
      '京东',
      '海底捞',
      '麦当劳',
      'Manner',
    }) {
      final b = brandForTitle(label);
      expect(b, isNotNull, reason: label);
      expect(initialBrands, contains(b), reason: label);
    }
    expect(brandForTitle('Workers Paid')?.name, 'Cloudflare');
    expect(brandForTitle('Super 年付')?.name, 'Duolingo');
    expect(brandForTitle('大会员季卡')?.name, '哔哩哔哩');
    expect(brandForTitle('话费套餐'), isNull);
    expect(brandForTitle('宽带'), isNull);
    expect(brandForTitle('原神 · 空月祝福')?.name, '原神');
  });
  test(
    'all preloaded icons decode using production size limits',
    () async {
      final job = MarkSearch(OnlineServices({Online.icons.key: true}));
      addTearDown(job.cancel);
      final failures = <String>[];
      for (var i = 0; i < initialBrands.length; i += 5) {
        await Future.wait(
          initialBrands.skip(i).take(5).map((b) async {
            try {
              final bytes = await job.brandBytes(b);
              final art = await prepareMark(bytes, brand: true);
              expect(art.original, isNotEmpty);
            } catch (e) {
              failures.add('${b.name} ${b.id} $e');
            }
          }),
        );
      }
      expect(
        failures,
        isEmpty,
        reason: '${initialBrands.length} public images',
      );
    },
    skip: !const bool.fromEnvironment('LEDGER_LIVE_ICONS'),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

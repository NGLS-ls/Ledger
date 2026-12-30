import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/main.dart' show prepareMark;
import 'package:ledger/book.dart';
import 'package:ledger/services.dart';

void main() {
  test('online: real PNG and ICO decode and roundtrip through the ledger validator', () async {
    final api = OnlineServices({Online.icons.key: true});
    for (final q in ['GitHub', '支付宝', '招商银行']) {
      final ok = <String>[];
      await MarkSearch(api).search(q, null, (hit) async {
        final art = await prepareMark(hit.data);
        LedgerBook.showcase().validateEmblem(
          base64Encode(art.lifted ?? art.original),
        );
        ok.add(hit.source.title);
      });
      expect(ok, isNotEmpty, reason: q);
    }
    api.close();
  }, skip: !const bool.fromEnvironment('LEDGER_LIVE_ICONS'));
}

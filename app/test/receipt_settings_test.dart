import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device;
import 'package:ledger/services.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'bills_test.dart' show by, hit, pop;
import 'setup_checklist_test.dart' show mount, onlyPending;

Future<void> _open(WidgetTester t, String command) async {
  await hit(t, by('dock-search'));
  await t.enterText(by('global-query'), command);
  await t.pumpAndSettle();
  await hit(t, by('action-$command'));
}

void _active(String key) {
  expect(
    find.descendant(of: by(key), matching: find.byIcon(Icons.check_rounded)),
    findsOneWidget,
  );
}

void main() {
  late bool installed, stored, canRemove;
  late List<String> calls;
  late Json prefs;
  late LedgerBook book;

  setUp(() {
    setBookDay(sampleDay);
    book = LedgerBook.blank();
    prefs = onlyPending({});
    installed = stored = false;
    canRemove = true;
    calls = [];
    final platform =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    platform.setMockMethodCallHandler(device, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'serviceToken':
          if (call.arguments['operation'] == 'remove') {
            stored = false;
            return true;
          }
          expect(call.arguments['operation'], 'exists');
          return stored;
        case 'semanticReady':
          return installed;
        case 'pickSemantic':
          return installed = true;
        case 'semanticRemove':
          if (canRemove) installed = false;
          return canRemove;
        default:
          return null;
      }
    });
    addTearDown(() {
      platform.setMockMethodCallHandler(device, null);
      expect(calls, isNot(contains('pickReceipts')));
      expect(calls, isNot(contains('semanticSuggest')));
      expect(book.records, isEmpty);
    });
  });

  testWidgets(
    'reviewing a method leaves the other reminder and all grants alone',
    (t) async {
      prefs = onlyPending({'voice', 'receipt'});
      await mount(t, book, prefs, narrow: true);
      await _open(t, '语音整理');
      _active('speech-basic');
      expect(find.textContaining('转写全文'), findsOneWidget);
      expect(find.textContaining('录音和账本不上传'), findsOneWidget);
      expect(by('speech-pack'), findsOneWidget);
      expect(by('receipt-basic'), findsNothing);
      await pop(t);
      expect(prefs['setup.skip.voice'], true);
      expect(prefs['setup.skip.receipt'], isNull);
      await _open(t, '语音整理');
      await hit(t, by('receipt-settings'));
      _active('receipt-basic');
      expect(prefs['setup.skip.receipt'], true);
      expect(by('speech-pack'), findsNothing);
      expect(by('speech-follow'), findsNothing);
      expect(find.textContaining('本机提取文字'), findsOneWidget);
      expect(find.textContaining('3 个商家或商品候选词'), findsOneWidget);
      await hit(t, by('receipt-settings'));
      expect(by('receipt-basic'), findsNothing);
      expect(by('speech-basic'), findsNothing);
      expect(prefs['receiptCleanup'], isNull);
      expect(prefs['speechCleanup'], isNull);
      expect(prefs[Online.chat.key], isNot(true));
    },
  );

  testWidgets(
    'demo shows both local processing scopes without recording setup visits',
    (t) async {
      prefs = onlyPending({'voice', 'receipt'});
      await mount(t, LedgerBook.showcase(), prefs, narrow: true, english: true);
      await _open(t, '图片整理');
      expect(
        find.textContaining('up to 3 merchant or product names'),
        findsOneWidget,
      );
      expect(by('speech-pack'), findsNothing);
      await hit(t, by('cleanup-voice'));
      expect(find.textContaining('full transcript'), findsOneWidget);
      expect(by('receipt-basic'), findsNothing);
      expect(by('speech-pack'), findsOneWidget);
      await pop(t);
      expect(prefs['setup.skip.voice'], isNull);
      expect(prefs['setup.skip.receipt'], isNull);
      expect(prefs[Online.chat.key], isNot(true));
    },
  );

  testWidgets(
    'network access alone never enables transfer or supplies an API key',
    (t) async {
      prefs[Online.chat.key] = true;
      await mount(t, book, prefs);
      await _open(t, '图片整理');
      expect(find.textContaining('先配置助手 API'), findsOneWidget);
      await hit(t, by('receipt-online'));
      expect(by('assistant-key'), findsOneWidget);
      await pop(t);
      await hit(t, by('cleanup-voice'));
      await hit(t, by('speech-online'));
      expect(by('assistant-key'), findsOneWidget);
      await pop(t);
      expect(prefs['speechProvider'], anyOf(isNull, isEmpty));
      expect(prefs['speechCleanup'], isNull);
      expect(prefs['receiptCleanup'], isNull);
    },
  );

  testWidgets(
    'voice prompt names the destination and payload; cancelled and stale prompts grant nothing',
    (t) async {
      stored = true;
      prefs['model.deepseek'] = 'deepseek-v4-flash';
      await mount(t, book, prefs);
      await _open(t, '语音整理');
      await hit(t, by('speech-online'));
      expect(find.textContaining('转写全文'), findsWidgets);
      expect(find.textContaining('api.deepseek.com'), findsWidgets);
      await hit(t, find.text('取消'));
      expect(prefs[Online.chat.key], isNot(true));
      await hit(t, by('speech-online'));
      prefs['model.deepseek'] = 'deepseek-v4-pro';
      await hit(t, find.text('允许'));
      expect(prefs[Online.chat.key], isNot(true));
      expect(prefs['speechCleanup'], isNull);
      await hit(t, by('speech-online'));
      await hit(t, find.text('允许'));
      final online = OnlineServices(prefs);
      expect(online.canCleanSpeech, isTrue);
      expect(online.canCleanReceipt, isFalse);
      expect(prefs['respondOnline'], isNot(true));
      await hit(t, by('receipt-settings'));
      _active('receipt-basic');
      expect(find.textContaining('deepseek-v4-pro'), findsOneWidget);
    },
  );

  testWidgets('settings and search keep capture separate from cleanup', (
    t,
  ) async {
    await mount(t, book, prefs, narrow: true);
    await _open(t, '全部设置');
    await hit(t, by('book-settings'));
    await hit(t, by('speech-settings'));
    await hit(t, by('receipt-settings'));
    _active('receipt-basic');
    expect(prefs['receiptCleanup'], isNull);
    await hit(t, by('receipt-online'));
    expect(by('assistant-key'), findsOneWidget);
    expect(prefs['receiptCleanup'], isNull);
    expect(prefs[Online.chat.key], isNot(true));
    await pop(t);
    await pop(t);
    await pop(t);
    await pop(t);
    await pop(t);
    await _open(t, '图片识别');
    expect(by('receipt-pick'), findsOneWidget);
    await hit(t, by('receipt-mode'));
    _active('receipt-basic');
    await pop(t);
    expect(by('receipt-pick'), findsOneWidget);
    await pop(t);
    await _open(t, '图片整理');
    _active('receipt-basic');
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'receipt cleanup is optional and its offline default can be reopened',
    (t) async {
      await mount(t, book, prefs);
      expect(by('setup-list'), findsNothing);
      await _open(t, '全部设置');
      await hit(t, by('book-settings'));
      await hit(t, by('speech-settings'));
      await hit(t, by('receipt-settings'));
      await pop(t);
      expect(by('setup-settings'), findsNothing);
      expect(prefs['receiptCleanup'], isNull);
      await hit(t, by('speech-settings'));
      await hit(t, by('receipt-settings'));
      await hit(t, by('receipt-basic'));
      await pop(t);
      expect(prefs['receiptCleanup'], 'basic');
      expect(by('setup-settings'), findsNothing);
      expect(prefs['speechCleanup'], isNull);
      expect(Online.values.any((s) => prefs[s.key] == true), isFalse);
    },
  );

  testWidgets('one install, separate modes, safe removal from the voice page', (
    t,
  ) async {
    await mount(t, book, prefs);
    await _open(t, '图片整理');
    await hit(t, by('receipt-local'));
    await pop(t);
    expect(prefs['receiptCleanup'], isNull);
    await hit(t, by('receipt-local'));
    await hit(t, by('semantic-file'));
    _active('receipt-local');
    expect(prefs['speechCleanup'], isNull);
    await pop(t);
    await _open(t, '语音整理');
    _active('speech-basic');
    await hit(t, by('speech-local'));
    _active('speech-local');
    expect(calls.where((c) => c == 'pickSemantic'), hasLength(1));
    expect(calls, isNot(contains('semanticInstall')));
    await hit(t, by('speech-remove'));
    expect(find.textContaining('图片将恢复快速整理'), findsOneWidget);
    await hit(t, find.text('移除'));
    expect(installed, isFalse);
    expect(prefs['speechCleanup'], '');
    expect(prefs['receiptCleanup'], 'basic');
    _active('speech-basic');
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'removal failure preserves both choices; a retry preserves online voice',
    (t) async {
      installed = true;
      canRemove = false;
      prefs.addAll({
        Online.chat.key: true,
        'model.deepseek': 'deepseek-v4-flash',
        'speechProvider': '',
        'receiptCleanup': 'local-v1',
      });
      final online = OnlineServices(prefs);
      prefs['speechCleanup'] = online.speechScope;
      await mount(t, book, prefs, narrow: true, english: true);
      await _open(t, '图片整理');
      expect(find.text('Voice & images'), findsOneWidget);
      expect(find.text('Shared by speech and images'), findsOneWidget);
      expect(
        find.textContaining('Suggest categories for purchases'),
        findsOneWidget,
      );
      await hit(t, by('receipt-remove'));
      await hit(t, find.text('Remove'));
      expect(prefs['receiptCleanup'], 'local-v1');
      canRemove = true;
      await hit(t, by('receipt-remove'));
      await hit(t, find.text('Remove'));
      expect(prefs['receiptCleanup'], 'basic');
      expect(online.canCleanSpeech, isTrue);
      _active('receipt-basic');
      await hit(t, by('receipt-local'));
      expect(find.text('Hugging Face · Wi-Fi recommended'), findsOneWidget);
      await pop(t);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'removing a key revokes receipt consent and preserves local voice',
    (t) async {
      stored = installed = true;
      prefs.addAll({
        Online.chat.key: true,
        'model.deepseek': 'deepseek-v4-flash',
        'speechCleanup': 'local-v1',
      });
      final online = OnlineServices(prefs);
      prefs['receiptCleanup'] = online.receiptDestination.consent;
      await mount(t, book, prefs);
      await _open(t, '助手设置');
      await hit(t, by('assistant-key'));
      await hit(t, find.text('移除密钥'));
      await hit(t, find.text('移除'));
      expect(stored, isFalse);
      expect(online.canCleanReceipt, isFalse);
      expect(prefs['receiptCleanup'], 'basic');
      expect(prefs['speechCleanup'], 'local-v1');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'online receipt cleanup requires its own consent, even with an active voice API',
    (t) async {
      stored = true;
      prefs.addAll({
        Online.chat.key: true,
        'model.deepseek': 'deepseek-v4-flash',
        'speechProvider': '',
      });
      final online = OnlineServices(prefs);
      final speech = prefs['speechCleanup'] = online.speechScope;
      await mount(t, book, prefs, narrow: true);
      await _open(t, '图片整理');
      _active('receipt-basic');
      await hit(t, by('receipt-online'));
      expect(find.textContaining('api.deepseek.com'), findsWidgets);
      expect(find.textContaining('原图、全文、金额和账本不上传'), findsNWidgets(2));
      await hit(t, find.text('取消'));
      expect(online.canCleanReceipt, isFalse);
      expect(online.canCleanSpeech, isTrue);
      await hit(t, by('receipt-online'));
      await hit(t, find.text('允许'));
      _active('receipt-online');
      expect(online.canCleanReceipt, isTrue);
      expect(prefs['respondOnline'], isNot(true));
      await hit(t, by('receipt-basic'));
      expect(online.canCleanReceipt, isFalse);
      expect(prefs['speechCleanup'], speech);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('a stale model prompt cannot turn on network access', (t) async {
    stored = true;
    prefs['model.deepseek'] = 'deepseek-v4-flash';
    await mount(t, book, prefs);
    await _open(t, '图片整理');
    await hit(t, by('receipt-online'));
    expect(find.textContaining('同时允许 AI 助手联网'), findsOneWidget);
    prefs['model.deepseek'] = 'deepseek-v4-pro';
    await hit(t, find.text('允许'));
    expect(prefs[Online.chat.key], isNot(true));
    expect(prefs['receiptCleanup'], isNull);
    await hit(t, by('receipt-online'));
    // The selector and confirmation must both disclose the new model.
    expect(find.textContaining('deepseek-v4-pro'), findsNWidgets(2));
    await hit(t, find.text('允许'));
    expect(OnlineServices(prefs).canCleanReceipt, isTrue);
    expect(prefs['speechCleanup'], isNull);
    expect(prefs['respondOnline'], isNot(true));
  });
}

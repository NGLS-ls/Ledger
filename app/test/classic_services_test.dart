import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/book.dart';
import 'package:ledger/main.dart' show device, Overview;
import 'package:ledger/services.dart';
import 'package:material_ui/material_ui.dart' hide Flow;

import 'overview_test.dart' show boot;

void main() {
  setUp(() => setBookDay(sampleDay));
  tearDown(() => setBookDay(sampleDay));
  final rejects = throwsA(isA<ServiceFailure>());

  test(
    'base currency, direct prices and reciprocal edits preserve booked amounts',
    () {
      final book = LedgerBook.showcase();
      final old = {for (final e in book.all) e.id: e.fen};
      final online = OnlineServices({});
      final now = DateTime.utc(2026, 12, 29);
      String display(String code) => LedgerRate(book, code).display();
      expect(display('USD'), '6.692');
      expect(display('EUR'), '7.143');
      expect(display('JPY'), '0.0412');
      expect(display('SOL'), '402.63');
      expect(display('BTC'), '328,906');
      book.base = 'USD';
      expect(display('EUR'), '1.067');
      final pending = LedgerRate(book, 'EUR');
      expect(LedgerRate(book, 'CNY').replace('0.125', now), isTrue);
      expect(book.rate('CNY'), 1000000);
      expect(book.rate('USD'), 8000000);
      expect(pending.replace('1.5', now), isFalse);
      expect(online.useOnline(book, 'USD'), isTrue);
      expect(book.rate('USD'), 6691604);
      expect(book.rates['USD']!.from, '示例');
      expect(LedgerRate(book, 'EUR').replace('1.5', now), isTrue);
      expect(book.rate('EUR'), 10037406);
      expect({for (final e in book.all) e.id: e.fen}, old);
    },
  );

  test('manual price parser keeps six-place base precision and rejects stale edits', () {
    final book = LedgerBook.showcase();
    final quote = LedgerRate(book, 'USD');
    final now = DateTime.utc(2026, 12, 29);
    for (final bad in [
      '',
      '1e6',
      '0',
      '-1',
      '0.0000001',
      '1,002.15',
      '99/9',
      'Infinity',
      '99999999999999999999999',
    ]) {
      expect(quote.replace(bad, now), isFalse, reason: bad);
    }
    expect(quote.replace('6.000001', now), isTrue);
    expect(book.rate('USD'), 6000001);
    expect(LedgerRate(book, 'USD').display(exact: true), '6.000001');
    expect(quote.replace('5.20', now), isFalse);
    expect(LedgerRate(book, 'CNY').parse('2.00'), isNull);
    expect(LedgerRate(book, 'XXX').parse('2.00'), isNull);
    book.options['cached.USD'] = {'micros': -1, 'date': '2026-12-29'};
    expect(OnlineServices({}).useOnline(book, 'USD'), isFalse);
    expect(book.rate('USD'), 6000001);
  });

  test(
    'a provisional key can query only the selected HTTPS model list',
    () async {
      var sent = 0, reads = 0;
      final prefs = <String, dynamic>{};
      final online = OnlineServices(
        prefs,
        token: (scope) async {
          reads++;
          return null;
        },
        transport: (url, headers, body) async {
          sent++;
          expect(url.toString(), 'https://mock.example/v1/models');
          expect(headers, {'Authorization': 'Bearer draft-only'});
          expect(body, isNull);
          return {
            'data': [
              {'id': 'z'},
              {'id': 'chat/standard'},
              {'id': 'z'},
              {'id': 123},
              {'id': 'contains whitespace'},
              {'id': 'prefix/draft-only'},
              {'id': 'bad\nid'},
            ],
          };
        },
      );
      const endpoint = 'https://mock.example/v1/chat/completions/';
      await expectLater(
        online.probeModels(endpoint, candidate: 'draft-only'),
        rejects,
      );
      expect(sent, 0);
      online.setAllowed(Online.chat, true);
      for (final bad in [
        'http://mock.example/v1',
        'https://user@mock.example/v1',
        'https://mock.example/v1?k=1',
        'https://mock.example/%0D%0A',
        'https://mock.example/v1%2Ffoo',
        r'https://mock.example\host/v1',
      ]) {
        await expectLater(
          online.probeModels(bad, candidate: 'draft-only'),
          rejects,
        );
      }
      await expectLater(
        online.probeModels(endpoint, candidate: 'draft\nonly'),
        rejects,
      );
      expect(await online.probeModels(endpoint, candidate: 'draft-only'), [
        'chat/standard',
        'z',
      ]);
      expect((sent, reads), (1, 0));
      expect(jsonEncode(prefs), isNot(contains('draft-only')));
    },
  );

  test(
    'typed and echoed keys never become chat prompts, answers or model choices',
    () async {
      const dummy = 'demo-token-for-filter';
      final prefs = <String, dynamic>{
        'provider': 'custom',
        'customRoot': 'https://mock.example/v1',
        'model.custom': 'chat',
      };
      int sends = 0, reads = 0;
      final online = OnlineServices(
        prefs,
        token: (_) async {
          reads++;
          return dummy;
        },
        transport: (uri, headers, body) async {
          sends++;
          if (uri.path.endsWith('/models')) {
            return {
              'data': [
                {'id': 'model/$dummy'},
                {'id': 'clean-id'},
              ],
            };
          }
          return {
            'choices': [
              {
                'message': {'content': 'request echo: $dummy'},
              },
            ],
          };
        },
      )..setAllowed(Online.chat, true);
      for (final prompt in [
        '这是 sk-placeholder0123456789',
        'API Key：AIzaabc123456789',
        'Bearer abcdefghijklmnop',
      ]) {
        await expectLater(
          online.answerOnline({'问题': prompt}),
          throwsA(isA<SecretInPrompt>()),
        );
      }
      expect((sends, reads), (0, 0));
      await expectLater(
        online.answerOnline({'问题': '误贴 $dummy'}),
        throwsA(isA<SecretInPrompt>()),
      );
      expect(sends, 0);
      expect(await online.models(), ['clean-id']);
      await expectLater(
        online.answerOnline({'问题': '本月支出？'}),
        throwsA(
          isA<ServiceFailure>().having(
            (e) => e.message,
            'safe error',
            isNot(contains(dummy)),
          ),
        ),
      );
      expect(sends, 2);
      expect(resemblesApiKey('this risk-management-policy'), isFalse);
      expect(jsonEncode(prefs), isNot(contains(dummy)));
    },
  );

  test('closing access or changing the model while unlocking the key cancels the pending request', () async {
    for (final action in ['off', 'close', 'model', 'server']) {
      final gate = Completer<String?>();
      final prefs = <String, dynamic>{
        'provider': 'custom',
        'customRoot': 'https://mock.example/v1',
        'model.custom': 'chat',
      };
      int sent = 0;
      final online = OnlineServices(
        prefs,
        token: (scope) => gate.future,
        transport: (u, h, b) async {
          sent++;
          return {};
        },
      )..setAllowed(Online.chat, true);
      final future = online.answerOnline({'问题': '本月？'});
      await Future<void>.delayed(Duration.zero);
      switch (action) {
        case 'off':
          online.setAllowed(Online.chat, false);
          online.setAllowed(Online.chat, true);
        case 'close':
          online.close();
        case 'model':
          prefs['model.custom'] = 'different';
        case 'server':
          prefs['customRoot'] = 'https://other.example/v1';
      }
      gate.complete('fake');
      await expectLater(future, rejects);
      expect(sent, 0, reason: action);
    }
  });

  test(
    'online replies contain the reviewed fields only, without earlier messages',
    () async {
      final book = LedgerBook.showcase();
      book.options['questions'] = [
        {'ask': 'previous question'},
      ];
      const question = '12月花了多少';
      final payload = promptPreview(book, question, summary: false);
      expect(payload, {'问题': question});
      final categories = promptPreview(
        book,
        question,
        summary: false,
        categories: true,
      );
      expect(categories.keys, unorderedEquals(['问题', '分类支出']));
      final totals = promptPreview(
        book,
        question,
        summary: false,
        finances: true,
      );
      expect(totals.keys, unorderedEquals(['问题', '资产汇总']));
      final prefs = <String, dynamic>{
        'provider': 'deepseek',
        'model.deepseek': 'deepseek-flash',
        'thinking': true,
      };
      final online = OnlineServices(
        prefs,
        token: (scope) async => 'fake',
        transport: (url, headers, body) async {
          expect(body!['thinking'], {'type': 'enabled'});
          expect(body['model'], 'deepseek-flash');
          expect(body['messages'], hasLength(2));
          expect(jsonDecode(body['messages'][1]['content']), payload);
          for (final denied in ['招商银行', 'previous question', '支付宝']) {
            expect(jsonEncode(body), isNot(contains(denied)));
          }
          return {
            'choices': [
              {
                'message': {'content': '示例'},
              },
            ],
          };
        },
      )..setAllowed(Online.chat, true);
      expect(await online.answerOnline(payload), '示例');
    },
  );

  test(
    'manual version query is single-use and cancelled by revocation',
    () async {
      final prefs = <String, dynamic>{};
      var requests = 0;
      final gate = Completer<Json>();
      final online = OnlineServices(
        prefs,
        transport: (url, h, b) async {
          expect(
            url.toString(),
            'https://api.github.com/repos/owner/ledger/releases/latest',
          );
          expect(h, isEmpty);
          expect(b, isNull);
          requests++;
          if (requests > 1) return gate.future;
          return {'tag_name': 'v1.0.2', 'html_url': 'https://other.example'};
        },
      );
      const repo = 'owner/ledger';
      await expectLater(online.latest(repo), rejects);
      expect(
        (await online.latest(repo, once: true)).url,
        'https://github.com/owner/ledger/releases/tag/v1.0.2',
      );
      expect(prefs, isEmpty);
      await expectLater(online.latest(repo), rejects);
      final task = online.latest(repo, once: true);
      online.setAllowed(Online.updates, false);
      gate.complete({'tag_name': 'v1.0.3'});
      await expectLater(task, rejects);
      expect(requests, 2);
      expect(online.enabled(Online.updates), isFalse);
    },
  );

  test('oversized manual, cached and online conversions preserve the previous quotes', () async {
    final book = LedgerBook.blank();
    book.accounts.add(Account('dollar', '美元', maxUnits, unit: 'USD'));
    book.rates['USD'] = const Quote(1000000, '2026-12-01', '旧报价');
    book.rates['EUR'] = const Quote(7350000, '2026-12-01', '旧报价');
    final online = OnlineServices(
      {},
      transport: (url, h, b) async => {
        'result': 'success',
        'base_code': 'CNY',
        'rates': {'CNY': 1, 'USD': 0.00000002, 'EUR': 0.125},
      },
    )..setAllowed(Online.fiat, true);
    final before = book.revision;
    expect(book.canValue(), isTrue);
    expect(
      LedgerRate(book, 'USD').replace('50000000', DateTime.utc(2026)),
      isFalse,
    );
    expect(book.options.containsKey('cached.USD'), isFalse);
    book.options['cached.USD'] = {
      'micros': 50000000000000,
      'date': '2026-12-29',
    };
    expect(online.useOnline(book, 'USD'), isFalse);
    await expectLater(online.update(Online.fiat, book, manual: true), rejects);
    expect(book.rate('USD'), 1000000);
    expect(book.rate('EUR'), 7350000);
    expect(book.options.containsKey('cached.EUR'), isFalse);
    expect(book.options.containsKey('success.fiat'), isFalse);
    expect(book.revision, before);
    expect(book.position().net, maxUnits);
    book.rates['EUR'] = const Quote(1, '2026-12-01', '示例');
    expect(book.canValue(reporting: 'EUR'), isFalse);
    expect(book.base, 'CNY');
  });

  test(
    'MYR quotes convert balances and preserve historic native units',
    () async {
      final book = LedgerBook.blank();
      book.accounts.add(Account('myr', '林吉特', 10000, unit: 'MYR'));
      final service = OnlineServices(
        {},
        transport: (url, h, b) async => {
          'result': 'success',
          'base_code': 'CNY',
          'rates': {'CNY': 1, 'MYR': 0.625},
        },
      )..setAllowed(Online.fiat, true);
      await service.update(Online.fiat, book);
      expect(LedgerRate(book, 'MYR').display(), '1.600');
      expect(book.position().net, 16000);
      book.add(
        const Entry(
          0,
          '12:00',
          '午饭',
          1600,
          Kind.food,
          account: 'myr',
          unit: 'MYR',
          nativeAmount: 1000,
        ),
      );
      expect(book.balance('myr'), 9000);
      expect(
        LedgerRate(book, 'MYR').replace('1.605', DateTime.utc(2026)),
        isTrue,
      );
      expect(book.position().net, 14445);
      expect(book.records.values.single.fen, 1600);
      expect(book.records.values.single.raw, 1000);
      expect(book.canValue(reporting: 'MYR'), isTrue);
      book.base = 'MYR';
      expect(book.position().net, 9000);
      expect(book.inBase(1605), 1000);
    },
  );

  test(
    'network permissions and automatic work are independent and revocable',
    () {
      final s = OnlineServices({});
      for (final kind in Online.values) {
        s.setAllowed(kind, true);
      }
      s.prefs.addAll({
        'respondOnline': true,
        'ratesAuto': true,
        'weatherAuto': true,
        'updatesAuto': true,
      });
      s.setAllowed(Online.weather, false);
      expect(s.prefs['weatherAuto'], isFalse);
      expect(s.enabled(Online.updates), isTrue);
      expect(s.enabled(Online.chat), isTrue);
      s.setAllowed(Online.chat, false);
      expect(s.prefs['respondOnline'], isFalse);
      expect(s.enabled(Online.coins), isTrue);
      s.setAllowed(Online.coins, false);
      expect(s.prefs['ratesAuto'], isTrue);
      s.setAllowed(Online.fiat, false);
      expect(s.prefs['ratesAuto'], isFalse);
      expect(s.prefs['updatesAuto'], isTrue);
      s.setAllowed(Online.updates, false);
      expect(s.prefs['updatesAuto'], isFalse);
      expect(s.enabled(Online.icons), isTrue);
      s.setAllowed(Online.icons, false);
      expect(Online.values.any(s.enabled), isFalse);
    },
  );

  Future<List<String>> start(
    WidgetTester t, {
    bool stored = false,
    bool compact = false,
  }) async {
    final operations = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'serviceToken') {
        final action = call.arguments['operation'] as String;
        operations.add(action);
        return action == 'exists' ? stored : null;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    await boot(
      t,
      classic: true,
      size: compact ? const Size(320, 674) : const Size(360, 720),
      night: compact,
      scale: compact ? 1.4 : 1,
    );
    return operations;
  }

  Finder by(String id) => find.byKey(Key(id));
  Future<void> hit(WidgetTester t, String id) async {
    final target = by(id);
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> go(WidgetTester t, String title) async {
    await hit(t, 'dock-search');
    await t.enterText(by('global-query'), title);
    await t.pumpAndSettle();
    await hit(t, 'action-$title');
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  testWidgets(
    'classic network switches allow individual control and full revocation',
    (t) async {
      final calls = await start(t);
      await go(t, '联网');
      expect(by('service-off'), findsNothing);
      await hit(t, 'service-weather');
      expect(by('service-off'), findsOneWidget);
      await hit(t, 'service-weather');
      expect(by('service-off'), findsNothing);
      await hit(t, 'service-updates');
      expect(find.text('Ledger 的发布仓库'), findsOneWidget);
      await back(t);
      expect(by('service-off'), findsNothing);
      await hit(t, 'service-family');
      await hit(t, 'service-auto-rates');
      await hit(t, 'service-details');
      expect(by('permission-chat'), findsOneWidget);
      await back(t);
      // The optional long-press shortcut can scroll under the pinned header.
      await t.ensureVisible(by('service-family'));
      await t.pumpAndSettle();
      await t.longPress(by('service-family').hitTestable());
      await t.pumpAndSettle();
      await hit(t, 'permission-chat');
      await back(t);
      expect(find.textContaining('已开启法币汇率、虚拟币价'), findsOneWidget);
      await hit(t, 'service-off');
      expect(by('service-off'), findsNothing);
      await back(t);
      await go(t, '版本与来源');
      await hit(t, 'about-check');
      expect(find.text('Ledger 的发布仓库'), findsOneWidget);
      expect(calls, isEmpty);
    },
  );

  testWidgets(
    'classic rates can switch base, edit a price and restore the prior quote offline',
    (t) async {
      await start(t);
      await go(t, '汇率与币价');
      await hit(t, 'price-base');
      await hit(t, 'base-MYR');
      expect(find.text('马来西亚林吉特'), findsOneWidget);
      expect(by('price-MYR'), findsNothing);
      await hit(t, 'price-base');
      await hit(t, 'base-USD');
      expect(by('price-CNY'), findsOneWidget);
      expect(by('price-USD'), findsNothing);
      await hit(t, 'price-base');
      await hit(t, 'base-CNY');
      await hit(t, 'price-BTC');
      await hit(t, 'price-key-1');
      await hit(t, 'price-key-2');
      await hit(t, 'price-save');
      expect(find.text('12.000 · 手动'), findsOneWidget);
      await hit(t, 'price-BTC');
      await hit(t, 'price-restore');
      expect(find.text('328,906'), findsOneWidget);
      expect(find.text('12.000 · 手动'), findsNothing);
    },
  );

  testWidgets(
    'model selection and server changes never carry draft keys across endpoints',
    (t) async {
      final ops = await start(t, compact: true);
      String value(String id) => t.widget<TextField>(by(id)).controller!.text;
      await go(t, '助手设置');
      await hit(t, 'assistant-model');
      await hit(t, 'mode-hydrogen');
      expect(find.text('Gemini 4 Hydrogen'), findsOneWidget);
      await hit(t, 'assistant-provider');
      await hit(t, 'provider-deepseek');
      await hit(t, 'assistant-model');
      await hit(t, 'mode-think');
      expect(find.text('DeepSeek Reasoner'), findsOneWidget);
      await hit(t, 'assistant-provider');
      await hit(t, 'provider-custom');
      await hit(t, 'assistant-model');
      expect(value('custom-model-id'), 'gpt-4o-mini');
      await t.enterText(by('custom-model-id'), 'demo/custom');
      await hit(t, 'custom-model-save');
      expect(find.text('demo/custom'), findsOneWidget);
      await hit(t, 'assistant-key');
      const input = 'service-input-token';
      await t.enterText(by(input), 'placeholder');
      expect(t.widget<TextField>(by(input)).obscureText, isTrue);
      await hit(t, 'preset-qwen');
      expect(value(input), isEmpty);
      expect(value('service-input-alias'), '通义千问');
      expect(value('service-input-model'), 'qwen-plus');
      await hit(t, 'test-service');
      expect(find.text('请填写有效的 API Key'), findsOneWidget);
      expect(ops, everyElement('exists'));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'an accidentally pasted key is neither previewed nor kept in offline chat',
    (t) async {
      final ops = await start(t);
      await go(t, '问助手');
      const draft = '帮我看 sk-demo-dummy-only-not-real';
      await t.enterText(by('assistant-query'), draft);
      await hit(t, 'chat-send');
      expect(find.textContaining('提问中可能含有密钥'), findsOneWidget);
      expect(by('chat-preview-question'), findsNothing);
      await back(t);
      await go(t, '问助手');
      expect(find.textContaining(draft), findsNothing);
      expect(ops, everyElement('exists'));
    },
  );

  testWidgets(
    'local assistant shows source rows and removes retained conversations',
    (t) async {
      final ops = await start(t);
      await go(t, '问助手');
      await hit(t, 'chat-prompt-0');
      final summary = find.textContaining('13,089.26');
      expect(summary, findsOneWidget);
      await t.tap(summary);
      await t.pumpAndSettle();
      expect(find.text('相关流水'), findsOneWidget);
      await back(t);
      await hit(t, 'chat-settings');
      await hit(t, 'assistant-keep');
      await t.tap(find.text('清空').last);
      await t.pumpAndSettle();
      await back(t);
      expect(summary, findsNothing);
      await hit(t, 'chat-prompt-0');
      expect(summary, findsOneWidget);
      await back(t);
      await go(t, '问助手');
      expect(summary, findsNothing);
      expect(ops, everyElement('exists'));
    },
  );

  testWidgets(
    'local and online conversations are retained but never mixed in the outgoing preview',
    (t) async {
      final ops = await start(t, stored: true);
      await go(t, '联网');
      await hit(t, 'service-family');
      await back(t);
      await go(t, '助手设置');
      await back(t);
      final dynamic owner = t.state(find.byType(Overview));
      final book = owner.book as LedgerBook;
      book.options['questions'] = <Json>[
        {
          'ask': '之前的追问',
          'day': '2026-12-29',
          'time': '10:00',
          'count': 0,
          'action': '',
          'reply': '在线摘要',
          'source': '在线',
          'conversation': 'saved',
          'audience': conversationScope(owner.online),
        },
      ];
      await go(t, '问助手');
      Future<void> mode(String title) async {
        await t.tap(
          find.descendant(of: by('chat-mode'), matching: find.text(title)),
        );
        await t.pumpAndSettle();
      }

      await mode('在线');
      await hit(t, 'chat-prompt-0');
      expect(by('preview-memory'), findsOneWidget);
      expect(find.textContaining('答 · 在线摘要'), findsOneWidget);
      await hit(t, 'preview-memory');
      expect(find.textContaining('答 · 在线摘要'), findsNothing);
      await hit(t, 'preview-details');
      expect(find.textContaining('最多 25 笔'), findsOneWidget);
      await hit(t, 'preview-local');
      await mode('本机');
      await hit(t, 'chat-prompt-0');
      expect(by('chat-preview-question'), findsNothing);
      await mode('在线');
      await hit(t, 'chat-prompt-0');
      expect(find.text('最近 1 轮在线问答'), findsOneWidget);
      await back(t);
      await hit(t, 'chat-new');
      await hit(t, 'chat-prompt-0');
      expect(by('preview-memory'), findsNothing);
      expect(ops, everyElement('exists'));
    },
  );

  testWidgets(
    'preview can omit all totals and choose local processing without reading a key',
    (t) async {
      final ops = await start(t, stored: true);
      await go(t, '联网');
      await hit(t, 'service-family');
      await back(t);
      await go(t, '助手设置');
      await hit(t, 'assistant-online');
      await back(t);
      await go(t, '问助手');
      await hit(t, 'chat-prompt-0');
      expect(by('chat-preview-question'), findsOneWidget);
      expect(by('chat-preview-data'), findsOneWidget);
      await hit(t, 'preview-period');
      expect(by('chat-preview-data'), findsNothing);
      await hit(t, 'preview-groups');
      expect(by('chat-preview-data'), findsOneWidget);
      await hit(t, 'preview-local');
      expect(find.textContaining('13,089.26'), findsOneWidget);
      expect(ops, isNotEmpty);
      expect(ops, everyElement('exists'));
    },
  );

  testWidgets(
    'hiding balances hides prior questions and answers until explicitly restored',
    (t) async {
      final ops = await start(t);
      await go(t, '问助手');
      await t.enterText(by('assistant-query'), '支付宝余额多少');
      await hit(t, 'chat-send');
      final answer = find.textContaining('到下月底预计');
      expect(answer, findsOneWidget);
      await back(t);
      await go(t, '金额隐私');
      await go(t, '问助手');
      expect(answer, findsNothing);
      expect(find.textContaining('支付宝余额'), findsNothing);
      expect(by('assistant-query'), findsNothing);
      expect(by('chat-prompt-0'), findsNothing);
      expect(find.textContaining('金额已隐藏'), findsOneWidget);
      await back(t);
      await go(t, '金额隐私');
      await go(t, '问助手');
      expect(answer, findsOneWidget);
      expect(ops, everyElement('exists'));
    },
  );
}

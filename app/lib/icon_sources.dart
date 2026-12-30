part of 'services.dart';

// Only public brand names and website hints. No account names are used as queries.
const _webMarks = <String, String>{
  '工商银行 工行 icbc': 'icbc.com.cn',
  '农业银行 农行 abc': 'abchina.com',
  '建设银行 建行 ccb': 'ccb.com',
  '中国银行 中行 boc': 'boc.cn',
  '招商银行 招行 cmb': 'cmbchina.com',
  '交通银行 交行 bocom': 'bankcomm.com',
  '邮储银行 邮政 psbc': 'psbc.com',
  '平安银行 平安': 'bank.pingan.com',
  '浦发银行 浦发 spdb': 'spdb.com.cn',
  '兴业银行 兴业 cib': 'cib.com.cn',
  '中信银行 中信 citic': 'citicbank.com',
  '光大银行 光大 ceb': 'cebbank.com',
  '民生银行 民生 cmbc': 'cmbc.com.cn',
  '广发银行 广发 cgb': 'cgbchina.com.cn',
  '微众银行 微众 webank': 'webank.com',
  '网商银行 网商 mybank': 'mybank.cn',
  '汇丰银行 汇丰 hsbc': 'hsbc.com',
  '支付宝 支付宝支付 蚂蚁花呗 花呗 余额宝 alipay': 'alipay.com',
  '微信支付 微信 微信钱包 wechat weixin': 'wechat.com',
  '微信支付 微信 wechatpay': 'pay.weixin.qq.com',
  '云闪付 银联 unionpay': 'unionpay.com',
  '京东 京东白条 京东金融 jd': 'jd.com',
  '淘宝 taobao': 'taobao.com',
  '天猫 tmall': 'tmall.com',
  '拼多多 pdd': 'pinduoduo.com',
  '美团 美团外卖 meituan': 'meituan.com',
  '饿了么 外卖 eleme': 'ele.me',
  '瑞幸咖啡 瑞幸 luckin': 'luckincoffee.com',
  '星巴克 starbucks': 'starbucks.com',
  '麦当劳 mcdonalds': 'mcdonalds.com',
  '肯德基 kfc': 'kfc.com.cn',
  '滴滴 滴滴出行 didi': 'didiglobal.com',
  '铁路 火车票 12306': '12306.cn',
  '哔哩哔哩 b站 bilibili': 'bilibili.com',
  '腾讯视频 腾讯 qq': 'qq.com',
  '爱奇艺 iqiyi': 'iqiyi.com',
  '抖音 douyin': 'douyin.com',
  '网易云音乐 网易云': 'music.163.com',
  '百度 baidu': 'baidu.com',
  '中国移动 移动': '10086.cn',
  '中国联通 联通': '10010.com',
  '中国电信 电信': '189.cn',
  '小米 小米钱包 redmi mi': 'mi.com',
  '华为 huawei': 'huawei.com',
  '谷歌 google googlepay': 'google.com',
  '苹果 apple applepay appstore icloud': 'apple.com',
  '微软 microsoft office': 'microsoft.com',
  'chatgpt openai': 'openai.com',
  'chatgpt': 'chatgpt.com',
  'claude anthropic': 'claude.ai',
  'deepseek 深度求索': 'deepseek.com',
  'github': 'github.com',
  '奈飞 网飞 netflix': 'netflix.com',
  'spotify': 'spotify.com',
  '油管 youtube': 'youtube.com',
  'steam': 'steampowered.com',
  'paypal 贝宝': 'paypal.com',
  'visa': 'visa.com',
  '万事达 mastercard': 'mastercard.com',
  '美国运通 amex': 'americanexpress.com',
  'wise': 'wise.com',
  '欧易 okx': 'okx.com',
  '币安 binance': 'binance.com',
};
String _compactMark(String q) =>
    q.toLowerCase().replaceAll(RegExp(r'[\s\-_]+'), '');
final _validSite = RegExp(
  r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$',
);
final _validSlug = RegExp(r'^[a-z0-9][a-z0-9_\-\.]{0,80}$');
List<String> markSites(String query) {
  final clean = query.trim().toLowerCase();
  if (clean.isEmpty || clean.length > 96) return [];
  if (_validSite.hasMatch(clean)) return [clean];
  final key = _compactMark(clean);
  if (key.isEmpty) return [];
  final matches = <String>{};
  for (final exact in [true, false]) {
    for (final item in _webMarks.entries) {
      if (item.key
          .split(' ')
          .any(
            (s) => exact ? s == key : key.length >= 2 && s.startsWith(key),
          )) {
        matches.add(item.value);
      }
    }
    if (matches.isNotEmpty) break;
  }
  if (matches.isEmpty && RegExp(r'^[a-z][a-z0-9-]{1,34}$').hasMatch(clean)) {
    matches.add('$clean.com');
  }
  return matches.take(4).toList();
}

enum MarkSource {
  market('品牌精选'),
  dashboard('Dashboard Icons'),
  self('selfh.st'),
  duck('DuckDuckGo'),
  web('Favicon.im'),
  google('Google');

  const MarkSource(this.title);
  final String title;
  bool get directory => this == dashboard || this == self;
  String get folder =>
      this == dashboard ? 'homarr-labs/dashboard-icons' : 'selfhst/icons';
  Uri get directoryUrl => Uri.https(
    'cdn.jsdelivr.net',
    '/gh/$folder/${this == dashboard ? "tree" : "index"}.json',
  );
  Uri image(String name) {
    if (directory) {
      if (!_validSlug.hasMatch(name)) throw const FormatException();
      return Uri.https('cdn.jsdelivr.net', '/gh/$folder/png/$name.png');
    }
    if (!_validSite.hasMatch(name)) throw const FormatException();
    if (this == google) {
      return Uri.https('t1.gstatic.com', '/faviconV2', {
        'client': 'SOCIAL',
        'type': 'FAVICON',
        'fallback_opts': 'TYPE,SIZE,URL',
        'url': 'http://$name',
        'size': '128',
      });
    }
    return this == duck
        ? Uri.https('icons.duckduckgo.com', '/ip3/$name.ico')
        : Uri.https('a.favicon.im', '/$name', {'larger': 'true'});
  }
}

typedef MarkHit = ({String name, MarkSource source, Uint8List data});

List<String> parseMarkIndex(Uint8List data, MarkSource service) {
  final source = jsonDecode(utf8.decode(data));
  final Iterable<String> names = service == MarkSource.self
      ? (source as List)
            .whereType<Map>()
            .where((e) => e['PNG'] == 'Yes')
            .map((e) => e['Reference'])
            .whereType<String>()
      : (source['png'] as List)
            .whereType<String>()
            .where((s) => s.endsWith('.png'))
            .map((s) => s.substring(0, s.length - 4));
  return names.where(_validSlug.hasMatch).take(18000).toList();
}

// Each request belongs to exactly one search and one user permission generation.
Future<List<String>> _decodeIndex(Uint8List data, MarkSource source) =>
    Isolate.run(() => parseMarkIndex(data, source));

class MarkSearch {
  MarkSearch(this.online) : version = online._version[Online.icons];
  final OnlineServices online;
  final int? version;
  final _requests = <HttpClient>{};
  static final _indexes = <MarkSource, List<String>>{};
  bool stopped = false;
  int replies = 0;
  void cancel() {
    stopped = true;
    for (final client in _requests) {
      client.close(force: true);
    }
    _requests.clear();
  }

  void _check() {
    if (stopped) throw const ServiceCancelled();
    online._stillAllowed(Online.icons, version);
  }

  // Unversioned jsDelivr files can return a 301 to a different provider.
  // Retry the same path on a fixed CDN mirror. Never follow a Location header.
  bool _preferMirror = false;
  Future<Uint8List> _get(Uri uri, int limit) async {
    if (uri.host != 'cdn.jsdelivr.net') return _fetchOnce(uri, limit);
    final mirror = uri.replace(host: 'gcore.jsdelivr.net');
    final preferred = _preferMirror;
    try {
      return await _fetchOnce(preferred ? mirror : uri, limit);
    } on ServiceCancelled {
      rethrow;
    } catch (_) {
      _check();
      final result = await _fetchOnce(preferred ? uri : mirror, limit);
      _preferMirror = !preferred;
      return result;
    }
  }

  Future<Uint8List> _fetchOnce(Uri uri, int limit) async {
    _check();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    _requests.add(client);
    final active = online._clients.putIfAbsent(Online.icons, () => {});
    active.add(client);
    Future<Uint8List> fetch() async {
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      final res = await req.close();
      _check();
      replies++;
      if (res.statusCode != 200 || res.contentLength > limit) {
        throw const FormatException();
      }
      final b = BytesBuilder(copy: false);
      await for (final chunk in res) {
        _check();
        if (b.length + chunk.length > limit) throw const FormatException();
        b.add(chunk);
      }
      return b.takeBytes();
    }

    try {
      return await fetch().timeout(const Duration(seconds: 8));
    } finally {
      active.remove(client);
      _requests.remove(client);
      client.close(force: true);
    }
  }

  final _loading = <MarkSource, Future<List<String>>>{};
  Future<List<String>> _directory(MarkSource source) async {
    final ready = _indexes[source];
    if (ready != null) return ready;
    return _loading.putIfAbsent(source, () async {
      final raw = await _get(source.directoryUrl, 2500000);
      final list = await _decodeIndex(raw, source);
      _check();
      return _indexes[source] = list;
    });
  }

  Future<Uint8List> directoryIcon(DirectoryBrand brand) async {
    for (final source in [MarkSource.dashboard, MarkSource.self]) {
      _check();
      try {
        final slug = brand.exact(await _directory(source));
        if (slug != null) return await _get(source.image(slug), 768 * 1024);
      } on ServiceCancelled {
        rethrow;
      } catch (_) {
        // An unavailable public index must not block another source.
      }
    }
    throw const FormatException('没有精确匹配');
  }

  Future<void> search(
    String input,
    MarkSource? filter,
    Future<void> Function(MarkHit) emit,
  ) async {
    _check();
    final sites = markSites(input);
    final terms = <String>{
      _compactMark(input),
      for (final site in sites) _compactMark(site.split('.').first),
    }..removeWhere((e) => e.isEmpty || e.length > 64);
    if (terms.isEmpty) return;
    Future<void> run(MarkSource source) async {
      try {
        if (source == MarkSource.market) {
          final matches = findBrands(input)
              .take(filter == null ? 5 : 12)
              .toList();
          for (var i = 0; i < matches.length; i += 2) {
            _check();
            await Future.wait(
              matches.skip(i).take(2).map((b) async {
                try {
                  final bytes = await brandBytes(b);
                  _check();
                  await emit((name: b.name, source: source, data: bytes));
                } catch (_) {
                  // A failed brand must not hide the other results.
                }
              }),
            );
          }
          return;
        }
        var names = sites;
        if (source.directory) {
          final list = await _directory(source);
          _check();
          final ranked = <String, int>{};
          for (final n in list) {
            final s = _compactMark(n);
            var score = 4;
            for (final q in terms) {
              score = math.min(
                score,
                s == q
                    ? 0
                    : q.length < 2
                    ? 4
                    : s.startsWith(q)
                    ? 1
                    : s.contains(q)
                    ? 2
                    : 4,
              );
            }
            if (score < 4) ranked[n] = score;
          }
          final sorted = ranked.keys.toList()
            ..sort(
              (a, b) => ranked[a] != ranked[b]
                  ? ranked[a]!.compareTo(ranked[b]!)
                  : a.length.compareTo(b.length),
            );
          names = sorted.take(filter == null ? 5 : 10).toList();
        }
        for (var i = 0; i < names.length; i += 2) {
          _check();
          await Future.wait(
            names.skip(i).take(2).map((n) async {
              try {
                final bytes = await _get(source.image(n), 768 * 1024);
                _check();
                if (!supportedMark(bytes)) return;
                await emit((source: source, name: n, data: bytes));
              } catch (_) {
                /* A missing site or format is local to this result. */
              }
            }),
          );
        }
      } catch (_) {
        /* Other sources can still answer. */
      }
    }

    await Future.wait((filter == null ? MarkSource.values : [filter]).map(run));
  }
}

bool supportedMark(Uint8List data) {
  if (data.length < 24) return false;
  final header = ByteData.sublistView(data).getUint32(0);
  return header == 0x89504e47 ||
      header == 0x00000100 ||
      header >> 8 == 0xffd8ff ||
      (header == 0x52494646 &&
          ByteData.sublistView(data).getUint32(8) == 0x57454250);
}

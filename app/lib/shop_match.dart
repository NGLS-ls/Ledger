part of 'services.dart';

// Accept merchant decorations only when the remaining prefix is a known
// public alias. Never search a transaction's free text on the network.
final _storeLabel = RegExp(
  r'^(.{2,48}?)(?:\s*[（(【\[][^()（）【】\[\]]{1,34}[）)】\]]|\s*[·•｜|—-]\s*.{1,30}店)$',
);
final _branchEnd = RegExp(
  r'^(?:[\u3400-\u9fffA-Za-z0-9]{1,16})?(?:分店|门店|旗舰店|店)$',
);
Brand? matchShopBranch(String input) {
  final s = input.trim();
  if (s.length < 3 || s.length > 84) return null;
  final label = _storeLabel.firstMatch(s);
  if (label != null) {
    final known = matchBrand(label[1]!);
    if (known != null) return known;
  }
  if (!s.endsWith('店')) return null;
  final key = _brandKey(s);
  for (int i = key.length - 1; i >= math.max(2, key.length - 18); i--) {
    final brand = _brandAliases[key.substring(0, i)];
    if (brand == null || brand.name.contains('银行')) continue;
    if (_branchEnd.hasMatch(key.substring(i))) return brand;
  }
  return null;
}

// Only explicitly saved shortcuts are eligible for this secondary index.
// Even then the URL is built from a name in the public directory, never input.
class DirectoryBrand extends Brand {
  DirectoryBrand._(String key)
    : super(key, '', 'directory-${sha256.convert(utf8.encode(key))}');
  static final _simple = RegExp(r'^[a-zA-Z][a-zA-Z0-9 _.-]{1,47}$');
  static String? keyFor(String name) {
    final plain = name.trim().replaceFirst(
      RegExp(r'\.(?:com|app|io|net|org)$', caseSensitive: false),
      '',
    );
    if (!_simple.hasMatch(plain) || RegExp(r'\d{5,}').hasMatch(plain)) {
      return null;
    }
    final key = _compactMark(plain);
    return key.length < 3 || key.contains('.') ? null : key;
  }

  static DirectoryBrand? forName(String name) {
    final key = keyFor(name);
    return key == null ? null : DirectoryBrand._(key);
  }

  String? exact(Iterable<String> names) {
    String? match;
    for (final slug in names) {
      if (!_validSlug.hasMatch(slug) || _compactMark(slug) != name) continue;
      if (match != null && match != slug) return null;
      match = slug;
    }
    return match;
  }
}

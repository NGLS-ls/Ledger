part of 'main.dart';

/// Shared order for receipts, scheduled charges, shortcuts and edits.
/// Only the public brand layer may request a network image.
Widget _artwork(
  BuildContext ctx,
  LedgerBook book,
  String title,
  double size,
  Widget fallback, {
  Category? category,
  String? alias,
}) {
  final custom =
      titleMark(book, title, size) ??
      (alias == null ? null : titleMark(book, alias, size));
  if (custom != null) return custom;
  final base = _categoryArt(category, size) ?? fallback;
  return autoMark(ctx, title, size, base) ?? base;
}

Widget? _categoryArt(Category? category, double size) {
  final png = category?.emblem;
  return png == null || png.isEmpty
      ? null
      : BrandTile(base64Decode(png), size, key: ValueKey(png));
}

Widget? titleMark(LedgerBook book, String title, double size) {
  final encoded = resolvedMark(book, title);
  if (encoded == null) return null;
  return BrandTile(base64Decode(encoded), size, key: ValueKey(encoded));
}

// Exact overrides are scoped to the book. A named service can also provide
// the mark for its offers, without overwriting a different account's logo.
String? resolvedMark(LedgerBook book, String title) {
  final marks = book.titleMarks;
  if (marks.isEmpty) return null;
  final direct = marks[title] ?? marks[title.split(' · ').first.trim()];
  if (direct != null) return direct;
  final brand = brandForTitle(title);
  return brand == null ? null : marks[brand.name];
}

/// All editors keep the selection in their draft until the user saves it.
class _EditableMark extends StatelessWidget {
  const _EditableMark({
    super.key,
    required this.label,
    required this.onTap,
    required this.size,
    required this.image,
    required this.fallback,
  });
  final String label;
  final VoidCallback onTap;
  final double size;
  final String? image;
  final Widget fallback;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: context.uiLabel(label),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (image?.isNotEmpty == true)
            BrandTile(base64Decode(image!), size)
          else
            fallback,
          Positioned(
            right: -5,
            bottom: -4,
            child: Container(
              height: 28,
              width: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: context.surface,
                border: Border.all(color: context.text.withValues(alpha: .10)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x18000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Icon(LucideIcons.pencil, size: 13.5, color: context.text),
            ),
          ),
        ],
      ),
    ),
  );
}

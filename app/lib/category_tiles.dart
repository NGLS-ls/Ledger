part of 'main.dart';

const _categoryColumns = 4;

/// For a single category selection. Ordering belongs to the caller.
class _CategoryTiles extends StatelessWidget {
  const _CategoryTiles(
    this.categories,
    this.current,
    this.choose, {
    required this.prefix,
  });
  final List<Category> categories;
  final String current, prefix;
  final ValueChanged<Category> choose;

  @override
  Widget build(BuildContext context) {
    final rowHeight = 47 + MediaQuery.textScalerOf(context).scale(14);
    return Material(
      color: context.surface,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          children: [
            for (
              var start = 0;
              start < categories.length;
              start += _categoryColumns
            )
              SizedBox(
                height: rowHeight,
                child: Row(
                  children: [
                    for (int i = start; i < start + _categoryColumns; i++)
                      Expanded(
                        child: i < categories.length
                            ? tile(context, categories[i])
                            : const SizedBox(),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget tile(BuildContext ctx, Category item) {
    final selected = item.id == current;
    final (color, icon) = _receiptLook(item);
    final tint = ctx.dark ? mix(color, Colors.white, .27) : color;
    final r = BorderRadius.circular(16);
    return Semantics(
      button: true,
      selected: selected,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: InkWell(
          key: ValueKey('$prefix-${item.id}'),
          borderRadius: r,
          onTap: () => choose(item),
          child: AnimatedContainer(
            duration: Duration(
              milliseconds: MediaQuery.disableAnimationsOf(ctx) ? 0 : 165,
            ),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              borderRadius: r,
              color: ctx.link.withValues(
                alpha: selected ? (ctx.dark ? .21 : .095) : 0,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _categoryArt(item, 24) ??
                    Icon(icon, size: 23, color: selected ? ctx.link : tint),
                const SizedBox(height: 4),
                Flexible(
                  child: fitText(
                    _receiptLabel(item),
                    type(
                      13.5,
                      weight: selected ? strong : FontWeight.w500,
                      color: selected ? ctx.link : ctx.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

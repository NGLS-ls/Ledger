part of 'main.dart';

/// A 24 dp glyph plus its gap shares the preferences divider inset.
class _SettingsGlyph extends StatelessWidget {
  const _SettingsGlyph(this.icon, this.ink);
  final IconData icon;
  final Color ink;
  @override
  Widget build(BuildContext context) {
    final shade = switch (icon) {
      LucideIcons.book_open ||
      LucideIcons.list_checks ||
      LucideIcons.globe => const Color(0xff356cb2),
      LucideIcons.arrow_right_left ||
      Icons.mic_none_rounded ||
      LucideIcons.hard_drive => const Color(0xff167969),
      LucideIcons.palette || LucideIcons.sparkles => const Color(0xff8057ae),
      LucideIcons.bell || LucideIcons.lightbulb => const Color(0xffaa611a),
      _ => null,
    };
    final tone = shade == null
        ? ink
        : context.dark
        ? mix(shade, Colors.white, .42)
        : shade;
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: tone.withValues(alpha: context.dark ? .15 : .085),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Icon(icon, size: 16.5, color: tone),
    );
  }
}

/// Shared typography for settings that need a short disclosure under a switch.
class _ServiceRow extends StatelessWidget {
  const _ServiceRow(
    this.title,
    this.tap, {
    this.icon,
    this.trailing,
    this.detail = '',
    this.value = '',
    this.on,
    this.busy = false,
    this.hold,
    this.chevron = true,
    this.secondary = false,
    super.key,
  });
  final String title, detail, value;
  final Widget? trailing;
  final IconData? icon;
  final VoidCallback? tap, hold;
  final bool? on;
  final bool busy, chevron, secondary;

  @override
  Widget build(BuildContext context) {
    final muted = tap == null && !busy && on != null;
    final ink = muted ? context.text.withValues(alpha: .42) : context.text;
    final style = type(16.1, color: ink, weight: FontWeight.w500);
    final endStyle = type(
      14.8,
      color: context.secondary,
      weight: secondary ? FontWeight.w400 : FontWeight.w500,
    );
    return Semantics(
      button: true,
      enabled: tap != null && !busy,
      toggled: on,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : tap,
        onLongPress: busy ? null : hold,
        child: Container(
          constraints: const BoxConstraints(minHeight: 55.5),
          padding: EdgeInsets.fromLTRB(
            16,
            detail.isEmpty ? 9 : 10,
            icon == null ? 18 : 16,
            detail.isEmpty ? 9 : 10,
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                _SettingsGlyph(icon!, ink),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    fitText(
                      context.uiLabel(title),
                      style,
                      alignment: Alignment.centerLeft,
                    ),
                    if (detail.isNotEmpty) ...[
                      const SizedBox(height: 2.5),
                      Text(
                        detail,
                        style: type(
                          13,
                          color: context.secondary,
                          height: 1.385,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null ||
                  value.isNotEmpty ||
                  on != null ||
                  busy ||
                  (tap != null && chevron))
                const SizedBox(width: 9),
              if (busy)
                const SizedBox.square(
                  dimension: 23,
                  child: CircularProgressIndicator(strokeWidth: 2.15),
                )
              else if (on != null)
                Opacity(opacity: muted ? .45 : 1, child: _Toggle(on!))
              else ...[
                ?trailing,
                if (value.isNotEmpty)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: math.min(
                        166,
                        MediaQuery.sizeOf(context).width *
                            (detail.isEmpty ? .4 : .36),
                      ),
                    ),
                    child: fitText(
                      context.uiLabel(value),
                      endStyle,
                      alignment: Alignment.centerRight,
                    ),
                  ),
                if (chevron && tap != null) ...[
                  const SizedBox(width: 3),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: context.secondary.withValues(alpha: .8),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ChoiceItem extends StatelessWidget {
  const _ChoiceItem(
    this.title,
    this.description,
    this.selected,
    this.choose, {
    this.mark,
    super.key,
  });
  final String title, description;
  final bool selected;
  final VoidCallback choose;
  final Widget? mark;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: GestureDetector(
      onTap: choose,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? context.text.withValues(alpha: context.dark ? .09 : .065)
              : null,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            if (mark != null) ...[mark!, const SizedBox(width: 17)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: type(17.3, weight: strong, height: 1.28)),
                  if (description.isNotEmpty) ...[
                    const SizedBox(height: 2.5),
                    Text(
                      description,
                      style: type(13.2, height: 1.38, color: context.secondary),
                    ),
                  ],
                ],
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 12),
              Icon(Icons.check_rounded, color: context.link, size: 24),
              const SizedBox(width: 7),
            ],
          ],
        ),
      ),
    ),
  );
}

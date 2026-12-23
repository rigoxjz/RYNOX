import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';

/// One autocomplete line: what's already typed in regular weight and the
/// rest in bold (as YouTube does). The arrow puts the text in the search
/// box to keep typing; tapping the row searches it.
class SearchSuggestionRow extends StatelessWidget {
  final String text;
  final String query;
  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback? onFill;
  final VoidCallback? onRemove;

  const SearchSuggestionRow({
    super.key,
    required this.text,
    required this.query,
    required this.onTap,
    this.icon = CupertinoIcons.search,
    this.onFill,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final primary = AppleMusicTheme.labelPrimary(context);
    final typed = query.trim();
    final starts =
        typed.isNotEmpty && text.toLowerCase().startsWith(typed.toLowerCase());

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: AppleMusicTheme.labelSecondary(context),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text.rich(
                  TextSpan(
                    style: TextStyle(color: primary, fontSize: 16),
                    children: starts
                        ? [
                            TextSpan(text: text.substring(0, typed.length)),
                            TextSpan(
                              text: text.substring(typed.length),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ]
                        : [TextSpan(text: text)],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (onRemove != null)
              _IconTap(icon: CupertinoIcons.xmark, size: 15, onTap: onRemove!),
            if (onFill != null)
              _IconTap(
                icon: CupertinoIcons.arrow_up_left,
                size: 18,
                onTap: onFill!,
              ),
          ],
        ),
      ),
    );
  }
}

class _IconTap extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onTap;

  const _IconTap({required this.icon, required this.size, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: const EdgeInsets.all(8),
      minimumSize: const Size(36, 36),
      onPressed: onTap,
      child: Icon(
        icon,
        size: size,
        color: AppleMusicTheme.labelTertiary(context),
      ),
    );
  }
}

/// Small header between autocomplete groups ("Resultados rápidos").
class SuggestionHeader extends StatelessWidget {
  final String title;

  const SuggestionHeader(this.title, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
      child: Text(
        title,
        style: TextStyle(
          color: AppleMusicTheme.labelSecondary(context),
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

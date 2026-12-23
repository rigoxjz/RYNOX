import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';
import '../../dto/taste_dto.dart';
import 'artwork_image.dart';

/// One shortcut of the Home quick-access grid.
class QuickAccessItem {
  final String title;
  final Widget Function(double size) artwork;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Plays without opening (the small play button on the tile).
  final VoidCallback? onPlay;

  const QuickAccessItem({
    required this.title,
    required this.artwork,
    required this.onTap,
    this.onLongPress,
    this.onPlay,
  });
}

/// Spotify-style two-column grid of compact tiles at the top of Home:
/// Favoritos and what you saved or played lately, one tap away.
class HomeQuickAccess extends StatelessWidget {
  final List<QuickAccessItem> items;

  const HomeQuickAccess({super.key, required this.items});

  static const double _tileHeight = 58;
  static const double _gap = 8;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += 2) {
      rows.add(
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : _gap),
          child: Row(
            children: [
              Expanded(child: _QuickTile(item: items[i])),
              const SizedBox(width: _gap),
              Expanded(
                child: i + 1 < items.length
                    ? _QuickTile(item: items[i + 1])
                    : const SizedBox(height: _tileHeight),
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(children: rows),
    );
  }
}

class _QuickTile extends StatefulWidget {
  final QuickAccessItem item;

  const _QuickTile({required this.item});

  @override
  State<_QuickTile> createState() => _QuickTileState();
}

class _QuickTileState extends State<_QuickTile> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    const h = HomeQuickAccess._tileHeight;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: item.onTap,
      onLongPress: item.onLongPress == null
          ? null
          : () {
              _setPressed(false);
              item.onLongPress!();
            },
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: h,
          decoration: BoxDecoration(
            color: _pressed ? const Color(0x2EFFFFFF) : const Color(0x1AFFFFFF),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0x14FFFFFF), width: 0.5),
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              SizedBox(
                width: h,
                height: h,
                child: ClipRRect(
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(8),
                  ),
                  child: item.artwork(h),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppleMusicTheme.labelPrimaryDark,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                  ),
                ),
              ),
              if (item.onPlay != null)
                CupertinoButton(
                  padding: const EdgeInsets.only(right: 8, left: 2),
                  minimumSize: const Size(34, 34),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    item.onPlay!();
                  },
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: const BoxDecoration(
                      color: AppleMusicTheme.accent,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      CupertinoIcons.play_fill,
                      color: CupertinoColors.white,
                      size: 12,
                    ),
                  ),
                )
              else
                const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// Round photos of the artists picked in "Tus artistas favoritos".
class HomeArtistsShelf extends StatelessWidget {
  final List<TasteArtistDto> artists;
  final void Function(TasteArtistDto artist) onTap;

  const HomeArtistsShelf({
    super.key,
    required this.artists,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const side = 92.0;
    return SizedBox(
      height: side + 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: artists.length,
        separatorBuilder: (_, _) => const SizedBox(width: 16),
        itemBuilder: (context, i) {
          final a = artists[i];
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTap(a),
            child: SizedBox(
              width: side,
              child: Column(
                children: [
                  Container(
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x66000000),
                          blurRadius: 14,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ArtworkImage(
                      thumbs: a.thumbs,
                      size: side,
                      round: true,
                      cdnPx: 300,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    a.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppleMusicTheme.labelPrimaryDark,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

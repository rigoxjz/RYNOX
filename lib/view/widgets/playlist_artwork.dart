import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../dto/playlist_dto.dart';
import 'artwork_image.dart';

/// Cover of "Favoritos": a violet-to-gold gradient with the gold star, like
/// Spotify's "Tus me gusta" but in Rynox's colors.
class FavoritesCover extends StatelessWidget {
  final double size;
  final double borderRadius;

  const FavoritesCover({super.key, required this.size, this.borderRadius = 10});

  static const List<Color> gradient = [
    Color(0xFF3A1C71),
    Color(0xFFB0306A),
    Color(0xFFE9A85A),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradient,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        CupertinoIcons.star_fill,
        color: CupertinoColors.white,
        size: size * 0.42,
        shadows: const [
          Shadow(
            color: Color(0x55000000),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
    );
  }
}

/// Square cover of a local playlist: Favoritos' own cover, the playlist's
/// artwork, or a placeholder when it has no songs.
class PlaylistArtwork extends StatelessWidget {
  static final Map<String, Uint8List> _decoded = {};

  final LocalPlaylistDto playlist;
  final double size;
  final double borderRadius;
  final int cdnPx;

  const PlaylistArtwork({
    super.key,
    required this.playlist,
    required this.size,
    this.borderRadius = 10,
    this.cdnPx = 400,
  });

  @override
  Widget build(BuildContext context) {
    if (playlist.isFavorites) {
      return FavoritesCover(size: size, borderRadius: borderRadius);
    }
    final custom = playlist.coverData;
    if (custom != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Image.memory(
          _decoded.putIfAbsent(custom, () => base64Decode(custom)),
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      );
    }
    final thumbs = playlist.coverThumbs;
    if (thumbs.isNotEmpty) {
      return ArtworkImage(
        thumbs: thumbs,
        size: size,
        borderRadius: borderRadius,
        cdnPx: cdnPx,
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppleMusicTheme.surface(context),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Icon(
        CupertinoIcons.music_note_list,
        color: AppleMusicTheme.accent,
        size: size * 0.3,
      ),
    );
  }
}

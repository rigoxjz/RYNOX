import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../dao/art_dao.dart';
import '../../dto/track_dto.dart';

/// Square-cropped cached artwork widget matching Apple Music's rounded corners.
class ArtworkImage extends StatelessWidget {
  final List<ThumbDto> thumbs;
  final String? localCoverPath;
  final double size;
  final double borderRadius;
  final bool round;
  final int cdnPx;

  const ArtworkImage({
    super.key,
    required this.thumbs,
    this.localCoverPath,
    required this.size,
    this.borderRadius = 8,
    this.round = false,
    this.cdnPx = 544,
  });

  @override
  Widget build(BuildContext context) {
    final radius = round ? BorderRadius.circular(size / 2) : BorderRadius.circular(borderRadius);
    Widget child;

    // The downloaded cover wins over the network, so it shows offline too.
    final local = localCoverPath != null && File(localCoverPath!).existsSync()
        ? localCoverPath
        : ArtDao.offlineCoverFor(thumbs);
    if (local != null) {
      child = Image.file(
        File(local),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _placeholder(),
      );
    } else {
      final url = ArtDao.bestCoverUrl(thumbs, px: cdnPx);
      final decodePx = (size * MediaQuery.devicePixelRatioOf(context)).round();
      final wide = thumbs.isNotEmpty && thumbs.last.aspectRatio > 1.05;
      if (url == null || url.isEmpty) {
        child = _placeholder();
      } else if (url.startsWith('file://')) {
        // "Música local" covers extracted to the app's storage.
        child = Image.file(
          File(Uri.parse(url).toFilePath()),
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: decodePx,
          errorBuilder: (_, _, _) => _placeholder(),
        );
      } else {
        child = CachedNetworkImage(
          imageUrl: url,
          width: size,
          height: size,
          fit: BoxFit.cover,
          // Decode at on-screen size instead of the full CDN image (saves RAM).
          // Constrain the short side so BoxFit.cover never upscales.
          memCacheWidth: wide ? null : decodePx,
          memCacheHeight: wide ? decodePx : null,
          placeholder: (_, _) => _placeholder(),
          errorWidget: (_, _, _) => _placeholder(),
        );
      }
    }

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(width: size, height: size, child: child),
    );
  }

  Widget _placeholder() {
    return Container(
      width: size,
      height: size,
      color: AppleMusicTheme.surfaceElevatedDark,
      child: Icon(
        CupertinoIcons.music_note,
        color: AppleMusicTheme.labelTertiaryDark,
        size: size * 0.42,
      ),
    );
  }
}


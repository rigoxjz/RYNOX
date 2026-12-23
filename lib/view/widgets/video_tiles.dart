import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../dto/video_dto.dart';

/// 16:9 video thumbnail with the length in the corner, a "saved" mark and,
/// while it downloads, a progress bar along the bottom.
class VideoThumb extends StatelessWidget {
  final VideoDto video;
  final String? localThumbPath;
  final double radius;
  final bool saved;
  final double? progress;

  const VideoThumb({
    super.key,
    required this.video,
    this.localThumbPath,
    this.radius = 12,
    this.saved = false,
    this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final local = localThumbPath != null && File(localThumbPath!).existsSync()
        ? localThumbPath
        : null;
    final placeholder = Container(
      color: AppleMusicTheme.surfaceElevated(context),
      alignment: Alignment.center,
      child: Icon(
        CupertinoIcons.play_rectangle,
        color: AppleMusicTheme.labelTertiary(context),
        size: 30,
      ),
    );
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (local != null)
              Image.file(File(local), fit: BoxFit.cover)
            else
              CachedNetworkImage(
                imageUrl: video.thumbUrl,
                fit: BoxFit.cover,
                placeholder: (_, _) => placeholder,
                errorWidget: (_, _, _) => placeholder,
              ),
            if (video.durationFormatted.isNotEmpty)
              Positioned(
                right: 6,
                bottom: 6,
                child: _Badge(text: video.durationFormatted),
              ),
            if (saved)
              const Positioned(
                left: 6,
                bottom: 6,
                child: _Badge(icon: CupertinoIcons.arrow_down_circle_fill),
              ),
            if (progress != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  height: 3,
                  color: const Color(0x66000000),
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: progress!.clamp(0.02, 1.0),
                    child: Container(color: AppleMusicTheme.accent),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String? text;
  final IconData? icon;

  const _Badge({this.text, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xCC000000),
        borderRadius: BorderRadius.circular(5),
      ),
      child: icon != null
          ? Icon(icon, size: 13, color: const Color(0xFFFFFFFF))
          : Text(
              text!,
              style: const TextStyle(
                color: Color(0xFFFFFFFF),
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
    );
  }
}

/// Full-width YouTube-style result: big thumbnail, then title and
/// "channel · views · date".
class VideoCard extends StatelessWidget {
  final VideoDto video;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool saved;
  final bool favorite;
  final String? localThumbPath;

  const VideoCard({
    super.key,
    required this.video,
    required this.onTap,
    this.onLongPress,
    this.saved = false,
    this.favorite = false,
    this.localThumbPath,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VideoThumb(
              video: video,
              saved: saved,
              localThumbPath: localThumbPath,
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        video.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppleMusicTheme.labelPrimary(context),
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        video.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppleMusicTheme.labelSecondary(context),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                if (favorite)
                  const Padding(
                    padding: EdgeInsets.only(left: 8, top: 2),
                    child: Icon(
                      CupertinoIcons.star_fill,
                      size: 16,
                      color: AppleMusicTheme.accent,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact row: small thumbnail on the left, title and channel on the
/// right (up next list, saved videos, history).
class VideoRow extends StatelessWidget {
  final VideoDto video;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool saved;
  final String? localThumbPath;
  final double? progress;

  /// Replaces the channel line (e.g. a download's step and size).
  final String? detail;
  final Widget? trailing;

  const VideoRow({
    super.key,
    required this.video,
    required this.onTap,
    this.onLongPress,
    this.saved = false,
    this.localThumbPath,
    this.progress,
    this.detail,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 150,
              child: VideoThumb(
                video: video,
                radius: 8,
                saved: saved,
                localThumbPath: localThumbPath,
                progress: progress,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    detail ?? video.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// Horizontal row of medium thumbnails (favorites, recently watched).
class VideoCarousel extends StatelessWidget {
  final List<VideoDto> videos;
  final void Function(VideoDto) onTap;
  final void Function(VideoDto) onLongPress;

  const VideoCarousel({
    super.key,
    required this.videos,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    const width = 220.0;
    return SizedBox(
      height: width * 9 / 16 + 62,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: videos.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final v = videos[i];
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTap(v),
            onLongPress: () => onLongPress(v),
            child: SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  VideoThumb(video: v, radius: 10),
                  const SizedBox(height: 6),
                  Text(
                    v.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                  Text(
                    v.channel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 12,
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

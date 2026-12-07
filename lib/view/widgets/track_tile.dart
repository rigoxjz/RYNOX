import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';
import '../../controller/player_controller.dart';
import '../../dto/track_dto.dart';
import 'artwork_image.dart';
import 'download_indicator.dart';
import 'track_context_menu.dart';

/// Apple Music-style song row with artwork, explicit badge, download state, and Cupertino action sheet.
class TrackTile extends StatelessWidget {
  final TrackDto track;
  final PlayerController playerController;
  final DownloadController downloadController;
  final VoidCallback onTap;
  final int? trackNumber;
  final String? localCoverPath;

  /// Show the small "downloaded" arrow; off in lists where every song is
  /// already downloaded (Library, downloaded albums).
  final bool showDownloadedMark;

  const TrackTile({
    super.key,
    required this.track,
    required this.playerController,
    required this.downloadController,
    required this.onTap,
    this.trackNumber,
    this.localCoverPath,
    this.showDownloadedMark = true,
  });

  @override
  Widget build(BuildContext context) {
    final isCurrent = playerController.currentTrack?.id == track.id;
    final downloaded = downloadController.isDownloaded(track.id);
    final task = downloadController.taskFor(track.id);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: () => _showActions(context, downloaded),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        child: Row(
          children: [
            if (trackNumber != null)
              SizedBox(
                width: 28,
                child: isCurrent
                    ? const Icon(
                        CupertinoIcons.waveform,
                        color: AppleMusicTheme.accent,
                        size: 16,
                      )
                    : Text(
                        '$trackNumber',
                        style: TextStyle(
                          color: AppleMusicTheme.labelSecondary(context),
                          fontSize: 15,
                        ),
                      ),
              )
            else
              Stack(
                alignment: Alignment.center,
                children: [
                  ArtworkImage(
                    thumbs: track.thumbs,
                    localCoverPath: localCoverPath,
                    size: 48,
                    borderRadius: 6,
                    cdnPx: 226,
                  ),
                  if (isCurrent)
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: const Color(0x88000000),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(
                        CupertinoIcons.waveform,
                        color: AppleMusicTheme.accent,
                        size: 20,
                      ),
                    ),
                ],
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isCurrent
                                ? AppleMusicTheme.accent
                                : AppleMusicTheme.labelPrimary(context),
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (track.explicit) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: AppleMusicTheme.labelTertiaryDark,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: const Text(
                            'E',
                            style: TextStyle(
                              color: CupertinoColors.black,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      if (downloaded) ...[
                        Icon(
                          track.isLocal
                              ? CupertinoIcons.folder_fill
                              : CupertinoIcons.arrow_down_circle_fill,
                          size: 13,
                          color: AppleMusicTheme.labelSecondary(context),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          track.artistLine.isNotEmpty
                              ? track.artistLine
                              : (track.album?.name ?? ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppleMusicTheme.labelSecondary(context),
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (task != null || (downloaded && showDownloadedMark && !track.isLocal))
              Padding(
                padding: const EdgeInsets.only(left: 6, right: 4),
                child: TrackDownloadStatus(
                  downloads: downloadController,
                  videoId: track.id,
                ),
              ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(32, 32),
              onPressed: () => _showActions(context, downloaded),
              child: Icon(
                CupertinoIcons.ellipsis,
                color: AppleMusicTheme.labelSecondary(context),
                size: 19,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showActions(BuildContext context, bool downloaded) {
    showTrackContextMenu(
      context,
      track: track,
      playerController: playerController,
      downloadController: downloadController,
      localCoverPath: localCoverPath,
    );
  }
}


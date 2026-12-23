import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';
import '../../controller/player_controller.dart';
import '../../controller/playlist_controller.dart';
import '../../controller/video_controller.dart';
import '../../dto/track_dto.dart';
import '../../dto/video_dto.dart';
import '../video_player_view.dart';
import 'artwork_image.dart';

/// Apple Music-style blurred long-press context menu with floating artwork
/// preview card and translucent action list (Play Next, Add to Queue,
/// Add to Local Playlist, Download / Remove Download).
Future<void> showTrackContextMenu(
  BuildContext context, {
  required TrackDto track,
  required PlayerController playerController,
  required DownloadController downloadController,
  String? localCoverPath,
}) async {
  HapticFeedback.mediumImpact();
  final downloaded = downloadController.isDownloaded(track.id);
  final playlistController = PlaylistScope.maybeOf(context);
  final videoController = VideoScope.read(context);

  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Cerrar menú',
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, _, _) => const SizedBox.shrink(),
    transitionBuilder: (ctx, anim, _, _) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: 22 * curved.value,
            sigmaY: 22 * curved.value,
          ),
          child: Center(
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.90, end: 1.0).animate(curved),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Floating Song Preview Card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xE6222226),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: const Color(0x2AFFFFFF),
                          width: 0.8,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x66000000),
                            blurRadius: 28,
                            offset: Offset(0, 12),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          ArtworkImage(
                            thumbs: track.thumbs,
                            localCoverPath: localCoverPath,
                            size: 68,
                            borderRadius: 10,
                            cdnPx: 300,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  track.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: CupertinoColors.white,
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.2,
                                  ),
                                ),
                                if (track.artistLine.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    track.artistLine,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppleMusicTheme.labelSecondaryDark,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // Translucent Action List
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: const Color(0xE6222226),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: const Color(0x26FFFFFF),
                            width: 0.7,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ContextActionRow(
                              label: 'Reproducir a continuación',
                              icon: CupertinoIcons.text_insert,
                              onTap: () {
                                Navigator.pop(ctx);
                                playerController.playNextInQueue(track);
                              },
                            ),
                            _divider(),
                            _ContextActionRow(
                              label: 'Agregar a la cola',
                              icon: CupertinoIcons.list_bullet,
                              onTap: () {
                                Navigator.pop(ctx);
                                playerController.addToQueue(track);
                              },
                            ),
                            if (videoController != null &&
                                videosSupported &&
                                !track.isLocal) ...[
                              _divider(),
                              _ContextActionRow(
                                label: 'Ver video',
                                icon: CupertinoIcons.play_rectangle,
                                onTap: () {
                                  Navigator.pop(ctx);
                                  VideoPlayerView.open(
                                    context,
                                    video: VideoDto.fromTrack(track),
                                    song: track,
                                    videos: videoController,
                                    player: playerController,
                                    downloads: downloadController,
                                  );
                                },
                              ),
                            ],
                            if (playlistController != null) ...[
                              _divider(),
                              _ContextActionRow(
                                label: 'Agregar a una playlist…',
                                icon: CupertinoIcons.music_note_list,
                                onTap: () {
                                  Navigator.pop(ctx);
                                  _showAddToPlaylistSheet(
                                    context,
                                    track: track,
                                    playlists: playlistController,
                                  );
                                },
                              ),
                            ],
                            if (!track.isLocal) _divider(),
                            if (track.isLocal)
                              const SizedBox.shrink()
                            else if (!downloaded)
                              _ContextActionRow(
                                label: 'Descargar para escuchar offline',
                                icon: CupertinoIcons.arrow_down_circle,
                                onTap: () {
                                  Navigator.pop(ctx);
                                  downloadController.downloadTrack(track);
                                },
                              )
                            else
                              _ContextActionRow(
                                label: 'Eliminar descarga',
                                icon: CupertinoIcons.trash,
                                destructive: true,
                                onTap: () {
                                  Navigator.pop(ctx);
                                  downloadController.deleteDownload(track.id);
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

Widget _divider() => Container(
      height: 0.5,
      color: const Color(0x22FFFFFF),
    );

void _showAddToPlaylistSheet(
  BuildContext context, {
  required TrackDto track,
  required PlaylistController playlists,
}) {
  showCupertinoModalPopup<void>(
    context: context,
    builder: (ctx) => CupertinoActionSheet(
      title: const Text('Agregar a playlist'),
      message: Text(track.title),
      actions: [
        CupertinoActionSheetAction(
          onPressed: () {
            Navigator.pop(ctx);
            _showCreatePlaylistWithTrack(context, track: track, playlists: playlists);
          },
          child: const Text(
            '+ Nueva playlist',
            style: TextStyle(
              color: AppleMusicTheme.accent,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        for (final pl in playlists.playlists)
          CupertinoActionSheetAction(
            onPressed: () async {
              Navigator.pop(ctx);
              await playlists.addTrack(pl.id, track);
            },
            child: Text('${pl.name} (${pl.tracks.length})'),
          ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Cancelar'),
      ),
    ),
  );
}

void _showCreatePlaylistWithTrack(
  BuildContext context, {
  required TrackDto track,
  required PlaylistController playlists,
}) {
  final ctrl = TextEditingController();
  showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Nueva playlist'),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          controller: ctrl,
          placeholder: 'Ej. Gym, Viaje, C-Kan…',
          autofocus: true,
          style: const TextStyle(color: CupertinoColors.white),
          decoration: BoxDecoration(
            color: const Color(0xFF2C2C2E),
            borderRadius: BorderRadius.circular(8),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () async {
            final name = ctrl.text.trim();
            if (name.isEmpty) return;
            Navigator.pop(ctx);
            await playlists.createPlaylist(name, initialTrack: track);
          },
          child: const Text('Crear'),
        ),
      ],
    ),
  );
}

class _ContextActionRow extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool destructive;

  const _ContextActionRow({
    required this.label,
    required this.icon,
    required this.onTap,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final color =
        destructive ? CupertinoColors.systemRed : CupertinoColors.white;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Icon(icon, color: color, size: 20),
          ],
        ),
      ),
    );
  }
}


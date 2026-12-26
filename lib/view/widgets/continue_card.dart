import 'package:flutter/cupertino.dart';

import '../../controller/download_controller.dart';
import '../../controller/player_controller.dart';
import '../../dto/track_dto.dart';
import 'artwork_image.dart';
import 'track_context_menu.dart';

const Color _purple = Color(0xFF8B1CF6);
const Color _muted = Color(0xFFB9B2C9);

/// "Sigue escuchando" card of Inicio: cover, progress bar and play button.
class ContinueCard extends StatelessWidget {
  final TrackDto track;
  final String? localCoverPath;
  final PlayerController player;
  final DownloadController downloads;
  final List<TrackDto> recent;
  final VoidCallback onOpenNowPlaying;

  const ContinueCard({
    super.key,
    required this.track,
    required this.localCoverPath,
    required this.player,
    required this.downloads,
    required this.recent,
    required this.onOpenNowPlaying,
  });

  void _showRecent(BuildContext context) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheet) => CupertinoActionSheet(
        title: const Text('Escuchado recientemente'),
        actions: [
          for (final t in recent)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(sheet).pop();
                player.playTrack(t);
              },
              child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(sheet).pop(),
          child: const Text('Cerrar'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final live = player.currentTrack?.id == track.id;
        final playing = live && player.isPlaying;
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          padding: const EdgeInsets.fromLTRB(14, 6, 8, 14),
          decoration: BoxDecoration(
            color: const Color(0xFF17102A),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: const Color(0x558B1CF6)),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(CupertinoIcons.waveform, color: _purple, size: 24),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Sigue escuchando',
                      style: TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.only(right: 6),
                    onPressed: () => _showRecent(context),
                    child: const Text(
                      'Ver todo →',
                      style: TextStyle(color: _purple, fontSize: 14),
                    ),
                  ),
                ],
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: live ? onOpenNowPlaying : () => player.playTrack(track),
                child: Row(
                  children: [
                    ArtworkImage(
                      thumbs: track.thumbs,
                      localCoverPath: localCoverPath,
                      size: 96,
                      borderRadius: 12,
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
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            track.artistLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _muted, fontSize: 14),
                          ),
                          const SizedBox(height: 12),
                          _progress(live),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      onPressed: () => live
                          ? player.togglePlayPause()
                          : player.playTrack(track),
                      child: Container(
                        width: 50,
                        height: 50,
                        decoration: const BoxDecoration(
                          color: _purple,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          playing
                              ? CupertinoIcons.pause_fill
                              : CupertinoIcons.play_fill,
                          color: CupertinoColors.white,
                          size: 22,
                        ),
                      ),
                    ),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(28, 40),
                      onPressed: () => showTrackContextMenu(
                        context,
                        track: track,
                        playerController: player,
                        downloadController: downloads,
                        localCoverPath: localCoverPath,
                      ),
                      child: const Icon(
                        CupertinoIcons.ellipsis_vertical,
                        color: _muted,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _progress(bool live) {
    return StreamBuilder<Duration>(
      stream: player.positionStream,
      builder: (context, _) {
        final total = player.duration.inMilliseconds;
        final value = live && total > 0
            ? (player.position.inMilliseconds / total).clamp(0.0, 1.0)
            : 0.0;
        return ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Container(
            height: 4,
            color: const Color(0xFF342A4C),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: value,
              heightFactor: 1,
              child: const ColoredBox(color: _purple),
            ),
          ),
        );
      },
    );
  }
}

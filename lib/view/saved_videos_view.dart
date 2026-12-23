import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/video_controller.dart';
import '../dto/video_dto.dart';
import 'video_player_view.dart';
import 'widgets/video_tiles.dart';

/// Library → Videos: the videos saved on the phone, to watch without
/// internet one after another (in order or shuffled).
class SavedVideosView extends StatelessWidget {
  final VideoController videos;
  final PlayerController player;
  final DownloadController downloads;

  const SavedVideosView({
    super.key,
    required this.videos,
    required this.player,
    required this.downloads,
  });

  void _play(BuildContext context, List<VideoDto> list, VideoDto start) {
    unawaited(
      VideoPlayerView.open(
        context,
        video: start,
        list: list,
        videos: videos,
        player: player,
        downloads: downloads,
      ),
    );
  }

  void _actions(BuildContext context, VideoDto v) => showVideoSaveSheet(
    context,
    video: v,
    videos: videos,
    downloads: downloads,
    favorite: false,
  );

  @override
  Widget build(BuildContext context) {
    unawaited(videos.init());
    return CupertinoPageScaffold(
      child: ListenableBuilder(
        listenable: videos,
        builder: (context, _) {
          final saved = videos.saved;
          final list = [for (final s in saved) s.video];
          final tasks = videos.tasks;
          final bytes = saved.fold<int>(0, (sum, s) => sum + s.sizeBytes);
          return CustomScrollView(
            slivers: [
              const CupertinoSliverNavigationBar(
                largeTitle: Text('Videos'),
                previousPageTitle: 'Biblioteca',
                border: null,
              ),
              if (saved.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: _BigButton(
                            icon: CupertinoIcons.play_fill,
                            label: 'Reproducir',
                            onPressed: () => _play(context, list, list.first),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _BigButton(
                            icon: CupertinoIcons.shuffle,
                            label: 'Aleatorio',
                            onPressed: () {
                              final mixed = [...list]..shuffle(Random());
                              _play(context, mixed, mixed.first);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Text(
                      '${saved.length} '
                      '${saved.length == 1 ? 'video' : 'videos'}'
                      '${bytes > 0 ? ' · ${_formatSize(bytes)}' : ''}'
                      ' · se ven sin internet',
                      style: TextStyle(
                        color: AppleMusicTheme.labelSecondary(context),
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ],
              if (tasks.isNotEmpty) ...[
                const _Header('Descargando'),
                SliverList.list(
                  children: [
                    for (final t in tasks)
                      VideoRow(
                        video: t.video,
                        progress: t.failed ? null : t.progress,
                        detail: t.failed
                            ? 'No se pudo descargar: ${t.error}'
                            : '${t.stage} · ${t.quality.label}',
                        onTap: () {},
                        trailing: CupertinoButton(
                          padding: const EdgeInsets.only(left: 6),
                          minimumSize: Size.zero,
                          onPressed: () => t.failed
                              ? videos.download(t.video, t.quality)
                              : videos.cancel(t.video.id),
                          child: Icon(
                            t.failed
                                ? CupertinoIcons.arrow_clockwise
                                : CupertinoIcons.xmark_circle_fill,
                            color: AppleMusicTheme.labelSecondary(context),
                          ),
                        ),
                      ),
                  ],
                ),
                if (saved.isNotEmpty) const _Header('Descargados'),
              ],
              if (saved.isEmpty && tasks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(40, 0, 40, 120),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          CupertinoIcons.play_rectangle,
                          size: 48,
                          color: AppleMusicTheme.labelTertiary(context),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Aún no tienes videos descargados',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppleMusicTheme.labelPrimary(context),
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Abre un video y toca “Descargar”. Aquí podrás '
                          'verlos sin internet, uno tras otro.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppleMusicTheme.labelSecondary(context),
                            fontSize: 15,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: saved.length,
                  itemBuilder: (context, i) {
                    final s = saved[i];
                    return VideoRow(
                      video: s.video,
                      saved: true,
                      localThumbPath: videos.thumbPathOf(s),
                      detail: [
                        s.video.channel,
                        [
                          s.quality.label,
                          if (s.sizeBytes > 0) _formatSize(s.sizeBytes),
                        ].join(' · '),
                      ].where((e) => e.isNotEmpty).join('\n'),
                      onTap: () => _play(context, list, s.video),
                      onLongPress: () => _actions(context, s.video),
                      trailing: CupertinoButton(
                        padding: const EdgeInsets.only(left: 4),
                        minimumSize: const Size(32, 32),
                        onPressed: () => _actions(context, s.video),
                        child: Icon(
                          CupertinoIcons.ellipsis,
                          size: 20,
                          color: AppleMusicTheme.labelSecondary(context),
                        ),
                      ),
                    );
                  },
                ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 140 + MediaQuery.of(context).padding.bottom,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _BigButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  const _BigButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      color: AppleMusicTheme.surface(context),
      borderRadius: BorderRadius.circular(12),
      padding: const EdgeInsets.symmetric(vertical: 12),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: AppleMusicTheme.accent),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              color: AppleMusicTheme.accent,
              fontWeight: FontWeight.w600,
              fontSize: 15.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String title;

  const _Header(this.title);

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Text(
          title,
          style: TextStyle(
            color: AppleMusicTheme.labelPrimary(context),
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

String _formatSize(int bytes) {
  final mb = bytes / (1024 * 1024);
  return mb >= 1024
      ? '${(mb / 1024).toStringAsFixed(1)} GB'
      : '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
}

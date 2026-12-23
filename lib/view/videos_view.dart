import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/video_controller.dart';
import '../dto/video_dto.dart';
import 'video_player_view.dart';
import 'widgets/video_tiles.dart';

/// Videos section: what you saved, starred or watched, and what to watch
/// next. Searching happens in Buscar (its "Videos" filter), so the app has
/// one search box; the magnifier here takes you there. Opens
/// [VideoPlayerView].
class VideosView extends StatefulWidget {
  final VideoController videos;
  final PlayerController player;
  final DownloadController downloads;

  /// Goes to Buscar with the "Videos" filter on.
  final VoidCallback? onSearch;

  const VideosView({
    super.key,
    required this.videos,
    required this.player,
    required this.downloads,
    this.onSearch,
  });

  @override
  State<VideosView> createState() => _VideosViewState();
}

class _VideosViewState extends State<VideosView> {
  VideoController get _videos => widget.videos;

  @override
  void initState() {
    super.initState();
    unawaited(_videos.init().then((_) => _videos.loadSuggestions()));
  }

  void _play(VideoDto v, {List<VideoDto>? list}) {
    unawaited(
      VideoPlayerView.open(
        context,
        video: v,
        list: list,
        videos: _videos,
        player: widget.player,
        downloads: widget.downloads,
      ),
    );
  }

  void _actions(VideoDto v) => showVideoSaveSheet(
    context,
    video: v,
    videos: _videos,
    downloads: widget.downloads,
    favorite: true,
  );

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      child: ListenableBuilder(
        listenable: _videos,
        builder: (context, _) {
          return CustomScrollView(
            slivers: [
              CupertinoSliverNavigationBar(
                largeTitle: const Text('Videos'),
                border: null,
                trailing: widget.onSearch == null
                    ? null
                    : CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(36, 36),
                        onPressed: widget.onSearch,
                        child: const Icon(
                          CupertinoIcons.search,
                          size: 24,
                          color: AppleMusicTheme.accent,
                        ),
                      ),
              ),
              ..._homeSlivers(),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 120 + MediaQuery.of(context).padding.bottom,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _card(VideoDto v) {
    final saved = _videos.savedEntry(v.id);
    return VideoCard(
      video: v,
      saved: saved != null,
      favorite: _videos.isFavorite(v.id),
      localThumbPath: saved == null ? null : _videos.thumbPathOf(saved),
      onTap: () => _play(v),
      onLongPress: () => _actions(v),
    );
  }

  List<Widget> _homeSlivers() {
    final tasks = _videos.tasks;
    final saved = _videos.saved;
    final savedIds = {for (final s in saved) s.video.id};
    final favorites = _videos.favorites
        .where((v) => !savedIds.contains(v.id))
        .toList();
    final history = _videos.history;
    final suggestions = _videos.suggestions;

    return [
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
                onTap: () => _play(t.video),
                trailing: CupertinoButton(
                  padding: const EdgeInsets.only(left: 6),
                  minimumSize: Size.zero,
                  onPressed: () => t.failed
                      ? _videos.download(t.video, t.quality)
                      : _videos.cancel(t.video.id),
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
      ],
      if (saved.isNotEmpty) ...[
        _Header('Guardados', count: saved.length),
        SliverList.list(
          children: [
            for (final s in saved)
              VideoRow(
                video: s.video,
                saved: true,
                localThumbPath: _videos.thumbPathOf(s),
                detail: '${s.video.channel}\n${s.quality.label}',
                // Saved videos play one after another, offline too.
                onTap: () =>
                    _play(s.video, list: [for (final e in saved) e.video]),
                onLongPress: () => _actions(s.video),
              ),
          ],
        ),
      ],
      if (favorites.isNotEmpty) ...[
        const _Header('Favoritos'),
        SliverToBoxAdapter(
          child: VideoCarousel(
            videos: favorites,
            onTap: _play,
            onLongPress: _actions,
          ),
        ),
      ],
      if (history.isNotEmpty) ...[
        _Header(
          'Historial',
          action: 'Borrar',
          onAction: () => _videos.clearHistory(),
        ),
        SliverToBoxAdapter(
          child: VideoCarousel(
            videos: history,
            onTap: _play,
            onLongPress: _actions,
          ),
        ),
      ],
      if (suggestions.isNotEmpty) ...[
        const _Header('Para ver'),
        SliverList.builder(
          itemCount: suggestions.length,
          itemBuilder: (context, i) => _card(suggestions[i]),
        ),
      ] else if (saved.isEmpty && history.isEmpty)
        const SliverToBoxAdapter(
          child: _Message(
            icon: CupertinoIcons.play_rectangle,
            text:
                'Toca la lupa para buscar cualquier video de YouTube. Con '
                'la estrella lo guardas en favoritos y lo descargas: la '
                'canción, el video o los dos.',
          ),
        ),
    ];
  }
}

class _Header extends StatelessWidget {
  final String title;
  final int? count;
  final String? action;
  final VoidCallback? onAction;

  const _Header(this.title, {this.count, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
        child: Row(
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppleMusicTheme.labelPrimary(context),
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 8),
              Text(
                '$count',
                style: TextStyle(
                  color: AppleMusicTheme.labelSecondary(context),
                  fontSize: 17,
                ),
              ),
            ],
            const Spacer(),
            if (action != null)
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                onPressed: onAction,
                child: Text(
                  action!,
                  style: const TextStyle(
                    color: AppleMusicTheme.accent,
                    fontSize: 15,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Message({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 50, 40, 0),
      child: Column(
        children: [
          Icon(icon, size: 44, color: AppleMusicTheme.labelTertiary(context)),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppleMusicTheme.labelSecondary(context),
              fontSize: 15,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

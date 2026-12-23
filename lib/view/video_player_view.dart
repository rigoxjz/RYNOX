import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../controller/video_controller.dart';
import '../controller/video_session.dart';
import '../dto/track_dto.dart';
import '../dto/video_dto.dart';
import 'widgets/video_tiles.dart';

/// YouTube-style watch page: the video on top (full screen sideways), then
/// title, actions (favorite, save, listen in Rynox, share), description and
/// what plays next. Plays the saved file when the video is on the phone.
///
/// It shows the app's [VideoSession]: closing the page leaves the video
/// playing in the corner mini player.
class VideoPlayerView extends StatefulWidget {
  final VideoSession session;
  final VideoController videos;
  final PlayerController player;
  final DownloadController downloads;

  const VideoPlayerView({
    super.key,
    required this.session,
    required this.videos,
    required this.player,
    required this.downloads,
  });

  /// Plays [video] (the official video of [song] when given) and opens its
  /// page over everything, tab bar and mini players included. With [list]
  /// it plays that list one after another, starting at [video].
  static Future<void> open(
    BuildContext context, {
    required VideoDto video,
    required VideoController videos,
    required PlayerController player,
    required DownloadController downloads,
    TrackDto? song,
    List<VideoDto>? list,
  }) async {
    final session = VideoScope.sessionOf(context);
    if (session == null) return;
    if (list != null && list.isNotEmpty) {
      final start = list.indexWhere((v) => v.id == video.id);
      unawaited(session.playList(list, start: start < 0 ? 0 : start));
    } else {
      unawaited(session.open(video, song: song));
    }
    // Already on screen (a related video): it just changes.
    if (session.pageOpen) return;
    // Before the page builds: the mini player goes away with it.
    session.pageOpen = true;
    await Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute<void>(
        builder: (_) => VideoPlayerView(
          session: session,
          videos: videos,
          player: player,
          downloads: downloads,
        ),
      ),
    );
  }

  @override
  State<VideoPlayerView> createState() => _VideoPlayerViewState();
}

class _VideoPlayerViewState extends State<VideoPlayerView> {
  VideoSession get _s => widget.session;

  bool _controlsVisible = true;
  Timer? _hideTimer;
  bool _fullscreen = false;
  bool _descriptionOpen = false;
  String? _shownId;

  /// "+10 s" / "−10 s" flash after a double tap.
  String? _seekFlash;
  Timer? _seekFlashTimer;

  static bool get _mobile => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    _s.addListener(_onSession);
    widget.videos.addListener(_onSession);
    _shownId = _s.video?.id;
    if (_mobile) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
    _scheduleHide();
  }

  @override
  void dispose() {
    _s.removeListener(_onSession);
    widget.videos.removeListener(_onSession);
    // Not from inside dispose: the mini player rebuilds on this.
    final session = _s;
    Timer.run(() => session.pageOpen = false);
    _hideTimer?.cancel();
    _seekFlashTimer?.cancel();
    if (_mobile) {
      SystemChrome.setPreferredOrientations(const []);
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
    }
    super.dispose();
  }

  void _onSession() {
    if (!mounted) return;
    // The session ended (mini player's X elsewhere, "Escuchar en Rynox").
    if (_s.video == null) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      if (_s.video!.id != _shownId) {
        // Another video: start from the top of its page.
        _shownId = _s.video!.id;
        _descriptionOpen = false;
        _controlsVisible = true;
        _scheduleHide();
      }
    });
  }

  // ---------------------------------------------------------------- controls

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && (_s.controller?.value.isPlaying ?? false)) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  Future<void> _togglePlay() async {
    final wasPlaying = _s.controller?.value.isPlaying ?? false;
    await _s.togglePlay();
    if (wasPlaying) {
      _hideTimer?.cancel();
    } else {
      _scheduleHide();
    }
    if (mounted) setState(() {});
  }

  Future<void> _seekBy(int seconds) async {
    final c = _s.controller;
    if (c == null) return;
    await _s.seekTo(c.value.position + Duration(seconds: seconds));
    _seekFlashTimer?.cancel();
    if (!mounted) return;
    setState(() => _seekFlash = seconds > 0 ? '+$seconds s' : '−${-seconds} s');
    _seekFlashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekFlash = null);
    });
  }

  Future<void> _setFullscreen(bool on) async {
    setState(() => _fullscreen = on);
    if (!_mobile) return;
    if (on) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  // ----------------------------------------------------------------- actions

  Future<void> _listenInRynox(VideoDto video) async {
    await _s.close();
    await widget.player.playTrack(video.toTrack());
  }

  Future<void> _share(VideoDto video) async {
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        text: '${video.title}\nhttps://youtu.be/${video.id}',
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  // ------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final video = _s.video;
    if (video == null) {
      return CupertinoPageScaffold(
        backgroundColor: AppleMusicTheme.bg(context),
        child: const SizedBox.expand(),
      );
    }

    if (_fullscreen) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _setFullscreen(false);
        },
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: Center(child: _buildPlayer(video, fullscreen: true)),
        ),
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: AppleMusicTheme.bg(context),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ColoredBox(
              color: const Color(0xFF000000),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: _buildPlayer(video, fullscreen: false),
              ),
            ),
            Expanded(child: _buildInfo(context, video)),
          ],
        ),
      ),
    );
  }

  Widget _buildPlayer(VideoDto video, {required bool fullscreen}) {
    final c = _s.controller;
    final error = _s.error;
    final ratio = c != null && c.value.isInitialized && c.value.aspectRatio > 0
        ? c.value.aspectRatio
        : 16 / 9;

    Widget surface;
    if (error != null) {
      surface = _PlayerMessage(text: error, onRetry: _s.retry);
    } else if (c == null) {
      surface = Stack(
        fit: StackFit.expand,
        children: [
          Opacity(opacity: 0.35, child: VideoThumb(video: video, radius: 0)),
          const Center(child: CupertinoActivityIndicator(radius: 14)),
        ],
      );
    } else {
      surface = Center(
        child: AspectRatio(aspectRatio: ratio, child: VideoPlayer(c)),
      );
    }

    final player = Stack(
      fit: StackFit.expand,
      children: [
        surface,
        if (c != null && error == null)
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: c,
            builder: (context, v, _) => _Controls(
              controller: c,
              // Finished without autoplay: show what to do next.
              visible: _controlsVisible || v.isCompleted,
              fullscreen: fullscreen,
              seekFlash: _seekFlash,
              onTap: _toggleControls,
              onTogglePlay: _togglePlay,
              onSeekBy: _seekBy,
              onToggleFullscreen: () => _setFullscreen(!fullscreen),
              onInteract: _scheduleHide,
              onPrevious: _s.hasPrevious ? () => unawaited(_s.previous()) : null,
              onNext: _s.hasNext ? () => unawaited(_s.next()) : null,
            ),
          ),
        if (!fullscreen && (_controlsVisible || c == null || error != null))
          Positioned(
            left: 4,
            top: 4,
            child: CupertinoButton(
              padding: const EdgeInsets.all(8),
              minimumSize: Size.zero,
              // Down to the corner; the video goes on playing.
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Icon(
                CupertinoIcons.chevron_down,
                color: Color(0xFFFFFFFF),
                size: 24,
                shadows: [Shadow(color: Color(0x99000000), blurRadius: 6)],
              ),
            ),
          ),
      ],
    );

    return fullscreen ? AspectRatio(aspectRatio: ratio, child: player) : player;
  }

  Widget _buildInfo(BuildContext context, VideoDto video) {
    final videos = widget.videos;
    final details = _s.details;
    final related = details?.related ?? const <VideoDto>[];
    final playlists = PlaylistScope.maybeOf(context);
    final track = video.toTrack();
    final songFavorite = playlists?.isFavorite(video.id) ?? false;
    final favorite = videos.isFavorite(video.id) || songFavorite;
    final saved = videos.savedEntry(video.id);
    final task = videos.taskFor(video.id);

    final views = [
      if (video.views != null) video.views!,
      if (video.published != null) video.published!,
    ].join(' · ');

    return ListenableBuilder(
      listenable: widget.downloads,
      builder: (context, _) {
        final songSaved = widget.downloads.isDownloaded(track.id);
        String saveLabel;
        IconData saveIcon;
        if (task != null && !task.failed) {
          saveLabel = '${(task.progress * 100).round()} %';
          saveIcon = CupertinoIcons.arrow_down_circle;
        } else if (saved != null) {
          saveLabel = 'Guardado';
          saveIcon = CupertinoIcons.checkmark_circle_fill;
        } else if (task?.failed ?? false) {
          saveLabel = 'Reintentar';
          saveIcon = CupertinoIcons.exclamationmark_circle;
        } else {
          saveLabel = 'Descargar';
          saveIcon = CupertinoIcons.arrow_down_circle;
        }

        return ListView(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).padding.bottom + 24,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Text(
                video.title,
                style: TextStyle(
                  color: AppleMusicTheme.labelPrimary(context),
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  height: 1.25,
                ),
              ),
            ),
            if (views.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Text(
                  views,
                  style: TextStyle(
                    color: AppleMusicTheme.labelSecondary(context),
                    fontSize: 13,
                  ),
                ),
              ),
            const SizedBox(height: 14),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _ActionPill(
                    icon: favorite
                        ? CupertinoIcons.star_fill
                        : CupertinoIcons.star,
                    label: favorite ? 'En favoritos' : 'Favorito',
                    highlighted: favorite,
                    onTap: () => showVideoSaveSheet(
                      context,
                      video: video,
                      videos: videos,
                      downloads: widget.downloads,
                      favorite: true,
                    ),
                  ),
                  _ActionPill(
                    icon: saveIcon,
                    label: saveLabel,
                    highlighted: saved != null,
                    onTap: () => showVideoSaveSheet(
                      context,
                      video: video,
                      videos: videos,
                      downloads: widget.downloads,
                      favorite: false,
                    ),
                  ),
                  _ActionPill(
                    icon: songSaved
                        ? CupertinoIcons.music_note_2
                        : CupertinoIcons.headphones,
                    label: 'Escuchar en Rynox',
                    onTap: () => _listenInRynox(video),
                  ),
                  _ActionPill(
                    icon: CupertinoIcons.share,
                    label: 'Compartir',
                    onTap: () => _share(video),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _ChannelRow(name: video.channel, subscribers: details?.subscribers),
            if ((details?.description ?? '').trim().isNotEmpty)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () =>
                    setState(() => _descriptionOpen = !_descriptionOpen),
                child: Container(
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppleMusicTheme.surface(context),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        details!.description.trim(),
                        maxLines: _descriptionOpen ? null : 3,
                        overflow: _descriptionOpen
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppleMusicTheme.labelPrimary(context),
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _descriptionOpen ? 'Mostrar menos' : 'Más',
                        style: const TextStyle(
                          color: AppleMusicTheme.accent,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_s.hasList)
              ..._buildList(context)
            else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 22, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'A continuación',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppleMusicTheme.labelPrimary(context),
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    'Auto',
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 13,
                    ),
                  ),
                  Transform.scale(
                    scale: 0.75,
                    child: CupertinoSwitch(
                      value: _s.autoplay,
                      activeTrackColor: AppleMusicTheme.accent,
                      onChanged: (v) => _s.autoplay = v,
                    ),
                  ),
                ],
              ),
            ),
            if (details == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: CupertinoActivityIndicator(),
              ),
            for (final v in related)
              VideoRow(
                video: v,
                saved: videos.savedEntry(v.id) != null,
                onTap: () => _s.play(v),
                onLongPress: () => showVideoSaveSheet(
                  context,
                  video: v,
                  videos: videos,
                  downloads: widget.downloads,
                  favorite: true,
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  /// The list playing one after another: where it goes, and what is left.
  List<Widget> _buildList(BuildContext context) {
    final videos = widget.videos;
    final list = _s.list;
    final current = _s.listIndex;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 2),
        child: Text(
          'En esta lista',
          style: TextStyle(
            color: AppleMusicTheme.labelPrimary(context),
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(
          'Video ${current + 1} de ${list.length} · se reproducen uno tras otro',
          style: TextStyle(
            color: AppleMusicTheme.labelSecondary(context),
            fontSize: 13,
          ),
        ),
      ),
      for (var i = 0; i < list.length; i++)
        Container(
          color: i == current
              ? AppleMusicTheme.accent.withValues(alpha: 0.12)
              : null,
          child: VideoRow(
            video: list[i],
            saved: videos.savedEntry(list[i].id) != null,
            localThumbPath: switch (videos.savedEntry(list[i].id)) {
              final saved? => videos.thumbPathOf(saved),
              null => null,
            },
            detail: i == current ? 'Reproduciendo' : null,
            onTap: () => _s.play(list[i]),
          ),
        ),
    ];
  }
}

/// Favorite / save chooser. With [favorite] the choice also goes to the
/// favorites: the song to "Favoritos" (and the Library, downloaded), the
/// video to the saved videos. Shows the remove options when it's there.
Future<void> showVideoSaveSheet(
  BuildContext context, {
  required VideoDto video,
  required VideoController videos,
  required DownloadController downloads,
  required bool favorite,
}) {
  HapticFeedback.selectionClick();
  final playlists = PlaylistScope.maybeOf(context);
  final track = video.toTrack();
  final songFavorite = playlists?.isFavorite(video.id) ?? false;
  final videoFavorite = videos.isFavorite(video.id);
  final saved = videos.savedEntry(video.id);
  final task = videos.taskFor(video.id);
  final songSaved = downloads.isDownloaded(video.id);

  Future<void> saveSong() async {
    if (favorite && playlists != null && !playlists.isFavorite(track.id)) {
      await playlists.toggleFavorite(track);
    }
    if (!downloads.isDownloaded(track.id)) {
      unawaited(downloads.downloadTrack(track));
    }
  }

  Future<void> saveVideo(VideoQuality q) async {
    if (favorite) {
      await videos.favoriteAndSave(video, q);
    } else {
      videos.download(video, q);
    }
  }

  CupertinoActionSheetAction option(
    BuildContext ctx,
    IconData icon,
    String label,
    String detail,
    Future<void> Function() onPressed, {
    bool destructive = false,
  }) {
    return CupertinoActionSheetAction(
      isDestructiveAction: destructive,
      onPressed: () {
        Navigator.pop(ctx);
        unawaited(onPressed());
      },
      child: Row(
        children: [
          Icon(
            icon,
            size: 22,
            color: destructive
                ? CupertinoColors.destructiveRed
                : AppleMusicTheme.accent,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 17)),
                if (detail.isNotEmpty)
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppleMusicTheme.labelSecondary(ctx),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  return showCupertinoModalPopup<void>(
    context: context,
    builder: (ctx) => CupertinoActionSheet(
      title: Text(favorite ? 'Guardar en favoritos' : 'Descargar'),
      message: Text(
        favorite
            ? '¿Qué quieres conservar de “${video.title}”? Se descarga para '
                  'tenerlo sin conexión.'
            : video.title,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        if (task != null && !task.failed)
          option(
            ctx,
            CupertinoIcons.stop_circle,
            'Cancelar descarga',
            task.stage,
            () async => videos.cancel(video.id),
            destructive: true,
          ),
        if (!(favorite ? songFavorite && songSaved : songSaved))
          option(
            ctx,
            CupertinoIcons.music_note,
            'La canción (solo audio)',
            favorite
                ? 'A Favoritos y a tu Biblioteca, como cualquier canción'
                : 'A tu Biblioteca, como cualquier canción',
            saveSong,
          ),
        if (saved?.quality != VideoQuality.hd && (task == null || task.failed))
          option(
            ctx,
            CupertinoIcons.film,
            'El video en HD 720p',
            'Mejor imagen; ocupa más espacio',
            () => saveVideo(VideoQuality.hd),
          ),
        if (saved == null && (task == null || task.failed))
          option(
            ctx,
            CupertinoIcons.play_rectangle,
            'El video ligero 360p',
            'Descarga rápida y pesa poco',
            () => saveVideo(VideoQuality.light),
          ),
        if (favorite &&
            !songFavorite &&
            saved == null &&
            (task == null || task.failed))
          option(
            ctx,
            CupertinoIcons.square_stack_3d_up,
            'Canción y video HD',
            'Las dos cosas',
            () async {
              await saveSong();
              await saveVideo(VideoQuality.hd);
            },
          ),
        if (favorite && (songFavorite || videoFavorite))
          option(
            ctx,
            CupertinoIcons.star_slash,
            'Quitar de favoritos',
            'Lo descargado se queda en el teléfono',
            () async {
              if (songFavorite && playlists != null) {
                await playlists.toggleFavorite(track);
              }
              if (videoFavorite) await videos.unfavorite(video);
            },
            destructive: true,
          ),
        if (saved != null)
          option(
            ctx,
            CupertinoIcons.trash,
            'Borrar el video descargado',
            '${saved.quality.label} · ${_formatSize(saved.sizeBytes)}',
            () => videos.deleteSaved(video.id),
            destructive: true,
          ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Cancelar'),
      ),
    ),
  );
}

String _formatSize(int bytes) {
  if (bytes <= 0) return '';
  final mb = bytes / (1024 * 1024);
  return mb >= 1024
      ? '${(mb / 1024).toStringAsFixed(1)} GB'
      : '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
}

class _Controls extends StatelessWidget {
  final VideoPlayerController controller;
  final bool visible;
  final bool fullscreen;
  final String? seekFlash;
  final VoidCallback onTap;
  final VoidCallback onTogglePlay;
  final void Function(int seconds) onSeekBy;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onInteract;

  /// Previous / next video of the list playing; null hides the button.
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  const _Controls({
    required this.controller,
    required this.visible,
    required this.fullscreen,
    required this.seekFlash,
    required this.onTap,
    required this.onTogglePlay,
    required this.onSeekBy,
    required this.onToggleFullscreen,
    required this.onInteract,
    this.onPrevious,
    this.onNext,
  });

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final v = controller.value;
    const white = Color(0xFFFFFFFF);
    const shadow = [Shadow(color: Color(0x99000000), blurRadius: 6)];

    return LayoutBuilder(
      builder: (context, box) {
        return Stack(
          fit: StackFit.expand,
          children: [
            // Tap: show/hide. Double tap on a side: ∓10 s.
            Row(
              children: [
                for (final dir in const [-10, 10])
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onTap,
                      onDoubleTap: () {
                        onSeekBy(dir);
                        onInteract();
                      },
                    ),
                  ),
              ],
            ),
            IgnorePointer(
              ignoring: !visible,
              child: AnimatedOpacity(
                opacity: visible ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onTap,
                      child: const ColoredBox(color: Color(0x55000000)),
                    ),
                    Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (onPrevious != null) ...[
                            _RoundButton(
                              icon: CupertinoIcons.backward_end_fill,
                              size: 26,
                              onPressed: onPrevious!,
                            ),
                            SizedBox(width: box.maxWidth * 0.06),
                          ],
                          _RoundButton(
                            icon: CupertinoIcons.gobackward_10,
                            size: 30,
                            onPressed: () {
                              onSeekBy(-10);
                              onInteract();
                            },
                          ),
                          SizedBox(
                            width: box.maxWidth *
                                (onPrevious != null || onNext != null
                                    ? 0.06
                                    : 0.1),
                          ),
                          v.isBuffering && !v.isCompleted
                              ? const SizedBox(
                                  width: 56,
                                  height: 56,
                                  child: CupertinoActivityIndicator(
                                    radius: 16,
                                    color: white,
                                  ),
                                )
                              : _RoundButton(
                                  icon: v.isCompleted
                                      ? CupertinoIcons.arrow_counterclockwise
                                      : (v.isPlaying
                                            ? CupertinoIcons.pause_fill
                                            : CupertinoIcons.play_fill),
                                  size: 44,
                                  onPressed: onTogglePlay,
                                ),
                          SizedBox(
                            width: box.maxWidth *
                                (onPrevious != null || onNext != null
                                    ? 0.06
                                    : 0.1),
                          ),
                          _RoundButton(
                            icon: CupertinoIcons.goforward_10,
                            size: 30,
                            onPressed: () {
                              onSeekBy(10);
                              onInteract();
                            },
                          ),
                          if (onNext != null) ...[
                            SizedBox(width: box.maxWidth * 0.06),
                            _RoundButton(
                              icon: CupertinoIcons.forward_end_fill,
                              size: 26,
                              onPressed: onNext!,
                            ),
                          ],
                        ],
                      ),
                    ),
                    Positioned(
                      left: 12,
                      right: 4,
                      bottom: fullscreen ? 14 : 0,
                      child: Row(
                        children: [
                          Text(
                            '${_fmt(v.position)} / ${_fmt(v.duration)}',
                            style: const TextStyle(
                              color: white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                              shadows: shadow,
                            ),
                          ),
                          const Spacer(),
                          CupertinoButton(
                            padding: const EdgeInsets.all(8),
                            minimumSize: Size.zero,
                            onPressed: onToggleFullscreen,
                            child: Icon(
                              fullscreen
                                  ? CupertinoIcons.fullscreen_exit
                                  : CupertinoIcons.fullscreen,
                              color: white,
                              size: 20,
                              shadows: shadow,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (seekFlash != null)
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x99000000),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    seekFlash!,
                    style: const TextStyle(
                      color: white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            // Always there, thin when the controls are hidden (like YouTube).
            Positioned(
              left: fullscreen ? 12 : 0,
              right: fullscreen ? 12 : 0,
              bottom: fullscreen ? 6 : 0,
              child: Listener(
                onPointerDown: (_) => onInteract(),
                child: VideoProgressIndicator(
                  controller,
                  allowScrubbing: true,
                  padding: EdgeInsets.only(top: visible ? 14 : 0),
                  colors: VideoProgressColors(
                    playedColor: AppleMusicTheme.accent,
                    bufferedColor: const Color(0x66FFFFFF),
                    backgroundColor: const Color(0x33FFFFFF),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onPressed;

  const _RoundButton({
    required this.icon,
    required this.size,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: const EdgeInsets.all(6),
      minimumSize: Size.zero,
      onPressed: onPressed,
      child: Icon(
        icon,
        size: size,
        color: const Color(0xFFFFFFFF),
        shadows: const [Shadow(color: Color(0x99000000), blurRadius: 8)],
      ),
    );
  }
}

class _PlayerMessage extends StatelessWidget {
  final String text;
  final VoidCallback onRetry;

  const _PlayerMessage({required this.text, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              CupertinoIcons.exclamationmark_triangle,
              color: Color(0xCCFFFFFF),
              size: 28,
            ),
            const SizedBox(height: 10),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 14),
            ),
            CupertinoButton(
              onPressed: onRetry,
              child: const Text(
                'Reintentar',
                style: TextStyle(color: AppleMusicTheme.accent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlighted;

  const _ActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        minimumSize: Size.zero,
        color: highlighted
            ? AppleMusicTheme.accentSoft
            : AppleMusicTheme.surface(context),
        borderRadius: BorderRadius.circular(20),
        onPressed: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 18,
              color: highlighted
                  ? AppleMusicTheme.accent
                  : AppleMusicTheme.labelPrimary(context),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: AppleMusicTheme.labelPrimary(context),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChannelRow extends StatelessWidget {
  final String name;
  final String? subscribers;

  const _ChannelRow({required this.name, this.subscribers});

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppleMusicTheme.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Text(
              initial,
              style: const TextStyle(
                color: AppleMusicTheme.accent,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppleMusicTheme.labelPrimary(context),
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subscribers != null)
                  Text(
                    subscribers!,
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// True where the platform can show the Videos section.
bool get videosSupported =>
    Platform.isAndroid || Platform.isIOS || Platform.isLinux;

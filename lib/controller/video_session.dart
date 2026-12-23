import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../dto/track_dto.dart';
import '../dto/video_dto.dart';
import 'player_controller.dart';
import 'video_controller.dart';

/// The video being watched, kept above every screen so it goes on playing
/// in the floating mini player while the user moves around the app.
///
/// The watch page and the mini player are two views of this one session:
/// closing the page leaves the video in the corner; the mini player's X
/// ends it. Video and music never play at the same time.
class VideoSession extends ChangeNotifier with WidgetsBindingObserver {
  VideoSession(this.videos, this.player) : _musicPlaying = player.isPlaying {
    WidgetsBinding.instance.addObserver(this);
    player.addListener(_onMusic);
  }

  final VideoController videos;
  final PlayerController player;

  VideoDto? _video;
  VideoDetailsDto? _details;
  VideoPlayerController? _controller;
  String? _error;
  int _loadId = 0;
  bool _endHandled = false;
  bool _pageOpen = false;
  bool _autoplay = true;
  bool _disposed = false;
  bool _musicPlaying;

  /// A list played in order (the saved videos), or empty.
  List<VideoDto> _list = const [];
  int _listIndex = -1;

  /// What is loaded; null when nothing is being watched.
  VideoDto? get video => _video;
  VideoDetailsDto? get details => _details;

  /// Null while the video loads or after an error.
  VideoPlayerController? get controller => _controller;
  String? get error => _error;
  bool get autoplay => _autoplay;
  bool get pageOpen => _pageOpen;

  /// The list being played one after another; empty when there is none
  /// and what comes next is YouTube's related videos.
  List<VideoDto> get list => _list;
  int get listIndex => _listIndex;
  bool get hasList => _list.isNotEmpty;
  bool get hasNext => hasList && _listIndex < _list.length - 1;
  bool get hasPrevious => hasList && _listIndex > 0;

  /// The corner player shows while a video is loaded and its page is closed.
  bool get showMini => _video != null && !_pageOpen;

  set autoplay(bool v) {
    _autoplay = v;
    _notify();
  }

  /// Set by the watch page while it is on screen.
  set pageOpen(bool v) {
    if (_pageOpen == v) return;
    _pageOpen = v;
    _notify();
  }

  /// Starts [video] (the official video of [song] when given). Opening the
  /// one already loaded keeps it where it is.
  Future<void> open(VideoDto video, {TrackDto? song}) async {
    if (song == null && video.id == _video?.id && _error == null) return;
    _leaveList(video);
    final id = ++_loadId;
    _pauseMusic();
    var target = video;
    if (song != null) {
      _reset(video);
      final videoId = await player.videoIdFor(song);
      if (id != _loadId) return;
      if (videoId != song.id) {
        target = VideoDto(
          id: videoId,
          title: song.title,
          channel: song.artistLine,
        );
      }
    }
    await _load(target, id);
  }

  /// Loads the current video again (after an error).
  Future<void> retry() async {
    final v = _video;
    if (v != null) await _load(v, ++_loadId);
  }

  /// Plays [video] in place of the current one (related list, autoplay).
  Future<void> play(VideoDto video) {
    _leaveList(video);
    return _load(video, ++_loadId);
  }

  /// Plays [videos] one after another from [start].
  Future<void> playList(List<VideoDto> videos, {int start = 0}) {
    if (videos.isEmpty) return Future.value();
    _list = List.unmodifiable(videos);
    _listIndex = start.clamp(0, videos.length - 1);
    return _load(_list[_listIndex], ++_loadId);
  }

  Future<void> next() async {
    if (!hasNext) return;
    _listIndex++;
    await _load(_list[_listIndex], ++_loadId);
  }

  Future<void> previous() async {
    if (!hasPrevious) return;
    _listIndex--;
    await _load(_list[_listIndex], ++_loadId);
  }

  /// A video picked from inside the list moves along it; any other one
  /// leaves the list.
  void _leaveList(VideoDto video) {
    final i = _list.indexWhere((v) => v.id == video.id);
    if (i >= 0) {
      _listIndex = i;
    } else {
      _list = const [];
      _listIndex = -1;
    }
  }

  void _reset(VideoDto video) {
    final old = _controller;
    _video = video;
    _controller = null;
    _error = null;
    _details = null;
    _endHandled = false;
    _notify();
    if (old != null) {
      old.removeListener(_onTick);
      unawaited(old.dispose());
    }
  }

  Future<void> _load(VideoDto video, int id) async {
    _reset(video);
    _pauseMusic();

    unawaited(
      videos
          .details(video)
          .then((d) {
            if (id != _loadId) return;
            _details = d;
            // The watch page knows the title and channel better than a
            // related list does; keep the length we already had.
            _video = VideoDto(
              id: d.video.id,
              title: d.video.title.isNotEmpty ? d.video.title : video.title,
              channel: d.video.channel.isNotEmpty
                  ? d.video.channel
                  : video.channel,
              channelId: d.video.channelId ?? video.channelId,
              durationSeconds: video.durationSeconds,
              views: d.video.views ?? video.views,
              published: d.video.published ?? video.published,
            );
            _notify();
            unawaited(videos.markWatched(_video!));
          })
          .catchError((_) {
            unawaited(videos.markWatched(video));
          }),
    );

    VideoPlayerController? c;
    try {
      final source = await videos.sourceFor(video);
      if (id != _loadId) return;
      c = source.isFile
          ? VideoPlayerController.file(File(source.url))
          : VideoPlayerController.networkUrl(
              Uri.parse(source.url),
              formatHint: source.isHls ? VideoFormat.hls : null,
              httpHeaders: source.headers,
            );
      await c.initialize();
      if (id != _loadId) {
        await c.dispose();
        return;
      }
      c.addListener(_onTick);
      _controller = c;
      _notify();
      _pauseMusic();
      await c.play();
      unawaited(WakelockPlus.enable());
    } catch (e) {
      await c?.dispose();
      if (id != _loadId) return;
      _error = errorText(e);
      _notify();
    }
  }

  static String errorText(Object e) {
    final s = e.toString();
    if (s.contains('UnimplementedError') || s.contains('MissingPlugin')) {
      return 'Este dispositivo todavía no reproduce videos.';
    }
    if (s.contains('LOGIN_REQUIRED') || s.contains('AGE_')) {
      return 'YouTube pide iniciar sesión para ver este video.';
    }
    if (s.contains('UNPLAYABLE') || s.contains('ERROR:')) {
      return 'Este video no está disponible.';
    }
    return 'No se pudo cargar el video. Revisa tu conexión.';
  }

  void _onTick() {
    final c = _controller;
    if (c == null) return;
    if (c.value.isCompleted && !_endHandled) {
      _endHandled = true;
      unawaited(WakelockPlus.disable());
      // A list goes on to its next video and stops at its end.
      final next = hasList
          ? (hasNext ? _list[_listIndex + 1] : null)
          : (_autoplay ? _details?.related.firstOrNull : null);
      if (next != null) {
        // Not from inside this controller's own notification: loading the
        // next one disposes it.
        Timer.run(() {
          if (!_disposed && _controller == c) unawaited(play(next));
        });
      } else {
        _notify();
      }
    }
  }

  Future<void> togglePlay() async {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      await pause();
      return;
    }
    if (c.value.isCompleted) {
      _endHandled = false;
      await c.seekTo(Duration.zero);
    }
    _pauseMusic();
    await c.play();
    unawaited(WakelockPlus.enable());
  }

  Future<void> pause() async {
    await _controller?.pause();
    unawaited(WakelockPlus.disable());
  }

  Future<void> seekTo(Duration position) async {
    final c = _controller;
    if (c == null) return;
    final end = c.value.duration;
    await c.seekTo(
      position < Duration.zero
          ? Duration.zero
          : (position > end ? end : position),
    );
    _endHandled = false;
  }

  /// Ends the session: the mini player goes away.
  Future<void> close() async {
    _loadId++;
    final old = _controller;
    _controller = null;
    _video = null;
    _details = null;
    _error = null;
    _list = const [];
    _listIndex = -1;
    _notify();
    unawaited(WakelockPlus.disable());
    if (old != null) {
      old.removeListener(_onTick);
      await old.dispose();
    }
  }

  void _pauseMusic() {
    if (player.isPlaying) unawaited(player.togglePlayPause());
  }

  /// Music started (mini player, lock screen, headphones...): the video
  /// steps aside.
  void _onMusic() {
    final started = player.isPlaying && !_musicPlaying;
    _musicPlaying = player.isPlaying;
    final c = _controller;
    if (started && c != null && c.value.isPlaying) unawaited(pause());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // No video in the background: "Escuchar en Rynox" is for that.
    if (state == AppLifecycleState.paused) unawaited(pause());
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    player.removeListener(_onMusic);
    _loadId++;
    unawaited(_controller?.dispose());
    super.dispose();
  }
}

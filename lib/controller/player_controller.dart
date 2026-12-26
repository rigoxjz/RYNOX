import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../dao/rynox_audio_handler.dart';
import '../dao/art_dao.dart';
import '../dao/audio_proxy_dao.dart';
import '../dao/download_dao.dart';
import '../dao/error_report_dao.dart';
import '../dao/network_dao.dart';
import '../dao/playback_settings_dao.dart';
import '../dao/stream_dao.dart';
import '../dao/taste_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/download_dto.dart';
import '../dto/stream_dto.dart';
import '../dto/track_dto.dart';
import 'equalizer_controller.dart';
import 'sleep_timer_controller.dart';

/// off → all (loop the queue) → once (play this song one more time, then
/// carry on) → one (loop this song) → off.
enum PlaybackRepeatMode {
  off,
  all,
  once,
  one;

  /// Short label for the UI.
  String get label => switch (this) {
        PlaybackRepeatMode.off => 'Sin repetir',
        PlaybackRepeatMode.all => 'Repetir todo',
        PlaybackRepeatMode.once => 'Repetir 1 vez',
        PlaybackRepeatMode.one => 'Repetir en bucle',
      };

  /// The current song plays again instead of advancing.
  bool get repeatsSong =>
      this == PlaybackRepeatMode.once || this == PlaybackRepeatMode.one;
}

/// Tracks the currently playing playlist or album so the user can jump back
/// to it from any tab or from the Now Playing sheet.
class ActiveCollectionContext {
  final String browseId;
  final bool isAlbum;
  final String title;

  const ActiveCollectionContext({
    required this.browseId,
    required this.isAlbum,
    required this.title,
  });
}

class PlayerController extends ChangeNotifier {
  final RynoxAudioHandler _audioHandler;
  final StreamDao _streamDao;
  final AudioProxyDao _audioProxy;
  final YtmDao _ytmDao;
  final DownloadDao _downloadDao;
  final ArtDao _artDao;

  AudioPlayer get _player => _audioHandler.player;

  List<TrackDto> _queue = [];
  int _currentIndex = -1;
  bool _loadingTrack = false;
  bool _isBuffering = false;
  bool _shuffle = false;
  PlaybackRepeatMode _repeat = PlaybackRepeatMode.off;
  bool _autoplayRadio = true;
  PlaybackSettings _settings = const PlaybackSettings();

  /// Next song's stream resolved ahead of time (cuts the gap between songs).
  final Map<String, ({ResolvedAudioDto stream, DateTime at})> _prefetched = {};
  String? _prefetchingId;

  /// Songs whose prefetch failed: not retried (they resolve when played).
  final Set<String> _prefetchFailed = {};

  /// Generation whose fade-out into the next song already started.
  int _crossfadeGen = -1;

  /// Fade-in length for the next load (longer after a crossfade).
  Duration? _nextFadeIn;

  /// What the main player is playing now, so a crossfade can hand the tail
  /// of the song over to [_tailPlayer].
  ({Uri uri, Map<String, String>? headers})? _currentSource;

  /// Second player that keeps the outgoing song's last seconds playing
  /// (fading out) while the main player fades the next song in.
  AudioPlayer? _tailPlayer;
  int _tailId = 0;

  /// The queue was started from a single song and is being filled with its
  /// radio (similar songs); it keeps growing as it runs out.
  bool _radioMode = false;
  bool _radioFetching = false;
  String? _error;
  String? _statusHint;
  ArtPaletteDto _palette = ArtPaletteDto.fallback;
  ResolvedAudioDto? _currentStream;
  ActiveCollectionContext? _activeCollection;
  int _playGeneration = 0;
  int _completedGeneration = -1;
  int _autoRecoveryAttempts = 0;
  Duration _lastKnownPosition = Duration.zero;
  Timer? _stallWatchdog;

  /// True when the next load comes from a song ending on its own (not a tap).
  bool _autoAdvance = false;

  /// Songs skipped in a row because they failed to load during auto-advance.
  int _autoSkipFailures = 0;

  /// Direction of the last track change: 1 = forward (next / finished),
  /// -1 = back (previous), 0 = a new selection. The UI uses it to slide the
  /// artwork the right way.
  int _lastChangeDirection = 0;

  /// Index shuffle will play next, chosen ahead of time so the UI can show it.
  int? _shuffleNextIndex;

  /// Original order of the queue while shuffle has rearranged it.
  List<TrackDto>? _unshuffledQueue;

  /// When true, playback stops when the current song ends (sleep timer).
  bool _stopAfterCurrent = false;

  /// Bumps on every volume ramp so an older ramp stops when a new one starts.
  int _volumeRampId = 0;

  late final SleepTimerController sleepTimer = SleepTimerController(this);

  /// Android system equalizer applied to everything Rynox plays.
  late final EqualizerController equalizer =
      EqualizerController(_audioHandler.equalizer);

  Duration _position = Duration.zero;
  Duration _buffered = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = false;

  final List<StreamSubscription<dynamic>> _subs = [];

  PlayerController(
    this._audioHandler,
    this._streamDao,
    this._audioProxy,
    this._ytmDao,
    this._downloadDao,
    this._artDao,
  ) {
    unawaited(equalizer.init());
    unawaited(_loadSettings());
    _audioHandler.onSkipNext = skipNext;
    _audioHandler.onSkipPrevious = skipPrevious;
    _initAudioSession();
    _subs.add(_player.positionStream.listen((pos) {
      _position = pos;
      if (pos > Duration.zero) {
        _lastKnownPosition = pos;
      }
      _onPositionTick(pos);
      notifyListeners();
    }));
    _subs.add(_player.bufferedPositionStream.listen((buf) {
      _buffered = buf;
      notifyListeners();
    }));
    _subs.add(_player.durationStream.listen((dur) {
      if (dur != null) {
        _duration = dur;
        notifyListeners();
      }
    }));
    _subs.add(_player.playbackEventStream.listen(
      (_) {},
      onError: (Object err, StackTrace _) {
        _handlePlaybackStreamError(err);
      },
    ));
    _subs.add(_player.playerStateStream.listen((state) {
      _isPlaying = state.playing;
      final bufferingNow = state.processingState == ProcessingState.buffering ||
          state.processingState == ProcessingState.loading;
      _isBuffering = bufferingNow;

      if (bufferingNow && state.playing && !_loadingTrack) {
        _statusHint = 'Cargando audio...';
        _armStallWatchdog();
      } else {
        _cancelStallWatchdog();
        if (state.processingState == ProcessingState.ready) {
          _statusHint = null;
          _autoRecoveryAttempts = 0;
          if (state.playing && !_loadingTrack) {
            _autoSkipFailures = 0;
            _audioHandler.endTransition();
          }
        }
      }

      if (_loadingTrack &&
          (state.playing || state.processingState == ProcessingState.ready)) {
        _loadingTrack = false;
      }
      // Re-arm the completion guard once playback leaves `completed` (e.g.
      // repeat-one seeks back to 0 without starting a new generation), so the
      // next natural end is handled again instead of silently pausing.
      if (state.processingState != ProcessingState.completed) {
        _completedGeneration = -1;
      }
      if (state.processingState == ProcessingState.completed &&
          _completedGeneration != _playGeneration &&
          !_loadingTrack) {
        _completedGeneration = _playGeneration;
        unawaited(_onTrackCompleted());
      }
      notifyListeners();
    }));
  }

  Future<void> _initAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    } catch (_) {}
  }

  TrackDto? get currentTrack =>
      (_currentIndex >= 0 && _currentIndex < _queue.length)
          ? _queue[_currentIndex]
          : null;

  List<TrackDto> get queue => List.unmodifiable(_queue);
  int get currentIndex => _currentIndex;
  bool get loadingTrack => _loadingTrack;
  bool get isBuffering => _isBuffering;
  bool get isPlaying => _isPlaying;
  bool get shuffle => _shuffle;
  PlaybackRepeatMode get repeat => _repeat;
  bool get autoplayRadio => _autoplayRadio;
  PlaybackSettings get settings => _settings;

  Future<void> _loadSettings() async {
    _settings = await PlaybackSettingsDao.load();
    _autoplayRadio = _settings.autoplayRadio;
    notifyListeners();
  }

  void _saveSettings(PlaybackSettings next) {
    _settings = next;
    notifyListeners();
    unawaited(PlaybackSettingsDao.save(next));
  }

  void setCrossfade(int seconds) =>
      _saveSettings(_settings.copyWith(crossfadeSeconds: seconds.clamp(0, 12)));

  void setWifiQuality(StreamQuality q) {
    _prefetched.clear();
    _saveSettings(_settings.copyWith(wifiQuality: q));
  }

  void setMobileQuality(StreamQuality q) {
    _prefetched.clear();
    _saveSettings(_settings.copyWith(mobileQuality: q));
  }

  void setOfflineSkip(bool value) =>
      _saveSettings(_settings.copyWith(offlineSkip: value));
  String? get error => _error;
  String? get statusHint {
    if (_statusHint != null) return _statusHint;
    final until = _noticeUntil;
    if (_notice != null && until != null && DateTime.now().isBefore(until)) {
      return _notice;
    }
    return null;
  }

  /// Short message that outlives the loading hints (e.g. offline skip).
  String? _notice;
  DateTime? _noticeUntil;

  void _showNotice(String text) {
    _notice = text;
    _noticeUntil = DateTime.now().add(const Duration(seconds: 6));
    Timer(const Duration(seconds: 6, milliseconds: 100), notifyListeners);
  }
  Duration get lastKnownPosition => _lastKnownPosition;
  ArtPaletteDto get palette => _palette;
  ResolvedAudioDto? get currentStream => _currentStream;
  ActiveCollectionContext? get activeCollection => _activeCollection;
  Duration get position => _position;
  Duration get buffered => _buffered;
  Duration get duration => _duration;

  Stream<Duration> get positionStream => _player.positionStream;

  int get lastChangeDirection => _lastChangeDirection;

  /// Song that "Siguiente" would play, or null if there's none.
  TrackDto? get peekNext {
    if (_queue.isEmpty) return null;
    if (_shuffle && _queue.length > 1) {
      final i = _shuffleNextIndex;
      return (i != null && i < _queue.length) ? _queue[i] : null;
    }
    if (_currentIndex + 1 < _queue.length) return _queue[_currentIndex + 1];
    if (_repeat == PlaybackRepeatMode.all && _queue.length > 1) {
      return _queue.first;
    }
    return null;
  }

  /// Song that "Anterior" would go back to, or null if there's none.
  TrackDto? get peekPrevious {
    if (_currentIndex > 0 && _currentIndex - 1 < _queue.length) {
      return _queue[_currentIndex - 1];
    }
    if (_repeat == PlaybackRepeatMode.all && _queue.length > 1) {
      return _queue.last;
    }
    return null;
  }

  bool get stopAfterCurrent => _stopAfterCurrent;
  set stopAfterCurrent(bool value) {
    if (_stopAfterCurrent == value) return;
    _stopAfterCurrent = value;
    notifyListeners();
  }

  /// Volume for the current song. `loudnessDb` is how far it is above the
  /// reference level; only loud songs are lowered (the player can't go past 1).
  double get _songVolume {
    final db = _currentStream?.loudnessDb;
    if (!_settings.normalizeVolume || db == null || db <= 0) return 1;
    return pow(10, -db / 20).toDouble();
  }

  void setNormalizeVolume(bool value) {
    _saveSettings(_settings.copyWith(normalizeVolume: value));
    ++_volumeRampId;
    unawaited(_player.setVolume(_songVolume).catchError((_) {}));
  }

  /// Smoothly changes the player volume (not the device volume).
  Future<void> _rampVolume(double to, Duration over) async {
    final id = ++_volumeRampId;
    final from = _player.volume;
    const step = Duration(milliseconds: 16);
    final steps =
        (over.inMilliseconds / step.inMilliseconds).ceil().clamp(1, 1000);
    for (var i = 1; i <= steps; i++) {
      if (id != _volumeRampId) return;
      final t = i / steps;
      // Ease-in-out so the fade sounds natural.
      final eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2;
      try {
        await _player.setVolume(from + (to - from) * eased);
      } catch (_) {
        return;
      }
      await Future<void>.delayed(step);
    }
  }

  /// Fades out over [over] and pauses; used by the sleep timer.
  Future<void> fadeOutAndPause({Duration over = const Duration(seconds: 8)}) async {
    if (!_isPlaying) return;
    final gen = _playGeneration;
    await _rampVolume(0, over);
    // Cancelled (song changed or timer cancelled) if the volume didn't reach 0.
    if (gen != _playGeneration || _player.volume > 0.05) return;
    await _audioHandler.pause();
    ++_volumeRampId;
    await _player.setVolume(_songVolume);
  }

  /// Stops a sleep-timer fade-out in progress and restores the volume.
  Future<void> cancelFadeOut() async {
    ++_volumeRampId;
    try {
      await _player.setVolume(_songVolume);
    } catch (_) {}
  }

  /// With shuffle on, the songs after the current one are rearranged so the
  /// queue shows the real playing order; turning it off restores the order.
  void _syncQueueWithShuffle() {
    if (_currentIndex < 0 || _currentIndex >= _queue.length) return;
    if (_shuffle && _unshuffledQueue == null && _queue.length > 2) {
      _unshuffledQueue = List<TrackDto>.from(_queue);
      final head = _queue.sublist(0, _currentIndex + 1);
      final tail = _queue.sublist(_currentIndex + 1)..shuffle(Random());
      _queue = [...head, ...tail];
    } else if (!_shuffle && _unshuffledQueue != null) {
      final order = <String, int>{
        for (var i = 0; i < _unshuffledQueue!.length; i++)
          _unshuffledQueue![i].id: i,
      };
      final head = _queue.sublist(0, _currentIndex + 1);
      final tail = _queue.sublist(_currentIndex + 1)
        ..sort(
          (a, b) => (order[a.id] ?? 1 << 30).compareTo(order[b.id] ?? 1 << 30),
        );
      _queue = [...head, ...tail];
      _unshuffledQueue = null;
    }
  }

  /// Removes a song that has not played yet from the "up next" list.
  void removeFromQueue(int index) {
    if (index <= _currentIndex || index < 0 || index >= _queue.length) return;
    final removed = _queue.removeAt(index);
    _unshuffledQueue?.removeWhere((t) => t.id == removed.id);
    _pickShuffleNext();
    notifyListeners();
  }

  /// Moves an upcoming song ([newIndex] follows ReorderableList: it is the
  /// position before the song is taken out).
  void moveInQueue(int oldIndex, int newIndex) {
    if (oldIndex <= _currentIndex || oldIndex >= _queue.length) return;
    var target = newIndex.clamp(_currentIndex + 1, _queue.length);
    if (target > oldIndex) target -= 1;
    if (target == oldIndex) return;
    final t = _queue.removeAt(oldIndex);
    _queue.insert(target, t);
    _pickShuffleNext();
    notifyListeners();
  }

  void _pickShuffleNext() {
    _syncQueueWithShuffle();
    if (!_shuffle || _queue.length < 2) {
      _shuffleNextIndex = null;
      return;
    }
    if (_currentIndex >= 0 && _currentIndex + 1 < _queue.length) {
      _shuffleNextIndex = _currentIndex + 1;
      return;
    }
    // End of the list: keep shuffling at random, like before.
    final rng = Random();
    int idx;
    do {
      idx = rng.nextInt(_queue.length);
    } while (idx == _currentIndex);
    _shuffleNextIndex = idx;
  }

  Future<void> playTrack(
    TrackDto track, {
    List<TrackDto>? contextQueue,
    ActiveCollectionContext? collection,
  }) async {
    _activeCollection = collection;
    _lastChangeDirection = 0;
    _radioMode = false;
    if (contextQueue != null && contextQueue.isNotEmpty) {
      _queue = List<TrackDto>.from(contextQueue);
      _unshuffledQueue = null;
      final idx = _queue.indexWhere((t) => t.id == track.id);
      if (idx >= 0) {
        _currentIndex = idx;
      } else {
        _queue.insert(0, track);
        _currentIndex = 0;
      }
    } else {
      _queue = [track];
      _unshuffledQueue = null;
      _currentIndex = 0;
    }
    await _loadAndPlayCurrent();

    // Seed radio automatically if playing a single track
    if ((contextQueue == null || contextQueue.length <= 1) &&
        _autoplayRadio &&
        !track.isLocal) {
      _radioMode = true;
      _appendRadio(track.id);
    }
  }

  // Rynox Together
  AudioPlayer get audioPlayer => _player;

  Future<void> syncPause() => _audioHandler.pause();

  Future<void> playQueue(
    List<TrackDto> tracks, {
    int startIndex = 0,
    bool shuffled = false,
    ActiveCollectionContext? collection,
  }) async {
    if (tracks.isEmpty) return;
    _activeCollection = collection;
    _lastChangeDirection = 0;
    _radioMode = false;
    _queue = List<TrackDto>.from(tracks);
    _unshuffledQueue = shuffled ? List<TrackDto>.from(tracks) : null;
    _shuffle = shuffled;
    if (shuffled) {
      _queue.shuffle(Random());
      _currentIndex = 0;
    } else {
      _currentIndex = startIndex.clamp(0, _queue.length - 1);
    }
    await _loadAndPlayCurrent();
  }

  void addToQueue(TrackDto track) {
    _queue.add(track);
    notifyListeners();
  }

  void playNextInQueue(TrackDto track) {
    if (_queue.isEmpty) {
      playTrack(track);
      return;
    }
    final insertAt = (_currentIndex + 1).clamp(0, _queue.length);
    _queue.insert(insertAt, track);
    notifyListeners();
  }

  Future<void> jumpToIndex(int index) async {
    if (index < 0 || index >= _queue.length) return;
    _lastChangeDirection =
        index > _currentIndex ? 1 : (index < _currentIndex ? -1 : 0);
    _currentIndex = index;
    await _loadAndPlayCurrent();
  }

  Future<void> togglePlayPause() async {
    if (_isPlaying) {
      await _audioHandler.pause();
    } else {
      await _audioHandler.play();
    }
  }

  Future<void> seek(Duration pos) async {
    await _audioHandler.seek(pos);
  }

  /// Player (software) volume, 0..1. Desktop has no hardware volume keys
  /// wired to the app, so the desktop player bar drives this instead.
  double get volume => _player.volume;

  Future<void> setVolume(double value) async {
    await _player.setVolume(value.clamp(0.0, 1.0));
    notifyListeners();
  }

  Future<void> skipNext() async {
    if (_queue.isEmpty) return;
    _lastChangeDirection = 1;
    if (_shuffle && _queue.length > 1) {
      if (_shuffleNextIndex == null || _shuffleNextIndex! >= _queue.length) {
        _pickShuffleNext();
      }
      _currentIndex = _shuffleNextIndex!;
      await _loadAndPlayCurrent();
      return;
    }
    if (_currentIndex + 1 >= _queue.length && _radioMode && _autoplayRadio) {
      await _appendRadio(_queue[_currentIndex].id);
    }
    if (_currentIndex + 1 < _queue.length) {
      _currentIndex++;
      _maybeExtendRadio();
      await _loadAndPlayCurrent();
    } else if (_repeat == PlaybackRepeatMode.all) {
      _currentIndex = 0;
      await _loadAndPlayCurrent();
    }
  }

  /// Goes back one song. With [restartIfPlayed] (the button), a song that has
  /// played more than 3 s restarts instead; swiping always changes song.
  Future<void> skipPrevious({bool restartIfPlayed = true}) async {
    if (restartIfPlayed && _position.inSeconds > 3) {
      await _player.seek(Duration.zero);
      return;
    }
    _lastChangeDirection = -1;
    if (_currentIndex > 0) {
      _currentIndex--;
      await _loadAndPlayCurrent();
    } else if (_repeat == PlaybackRepeatMode.all && _queue.isNotEmpty) {
      _currentIndex = _queue.length - 1;
      await _loadAndPlayCurrent();
    } else {
      await _player.seek(Duration.zero);
    }
  }

  void toggleShuffle() {
    _shuffle = !_shuffle;
    _pickShuffleNext();
    notifyListeners();
  }

  void cycleRepeat() {
    _repeat = switch (_repeat) {
      PlaybackRepeatMode.off => PlaybackRepeatMode.all,
      PlaybackRepeatMode.all => PlaybackRepeatMode.once,
      PlaybackRepeatMode.once => PlaybackRepeatMode.one,
      PlaybackRepeatMode.one => PlaybackRepeatMode.off,
    };
    notifyListeners();
  }

  void setVinyl(bool value) => _saveSettings(_settings.copyWith(vinyl: value));

  void setCoverStyle(CoverStyle value) =>
      _saveSettings(_settings.copyWith(coverStyle: value));

  void setCanvasMode(CanvasMode mode) =>
      _saveSettings(_settings.copyWith(canvas: mode));

  /// The official video of [track] for "Ver video" (same lookup and cache as
  /// the Canvas); the song's own id when there's none.
  Future<String> videoIdFor(TrackDto track) async {
    if (track.musicVideo || track.video) return track.id;
    try {
      final String? videoId;
      if (_canvasIds.containsKey(track.id)) {
        videoId = _canvasIds[track.id];
      } else {
        videoId = await _ytmDao.fetchVideoCounterpart(track);
        _canvasIds[track.id] = videoId;
      }
      return videoId ?? track.id;
    } catch (_) {
      return track.id;
    }
  }

  /// Song id → its Canvas video id (null: it has none), so each song is
  /// looked up once per session.
  final Map<String, String?> _canvasIds = {};

  /// Local URL of [track]'s Canvas: its official video, video only (720p on
  /// Wi-Fi, 480p on mobile data), served through the loopback proxy. Null
  /// when there's none, Canvas is off, or it's Wi-Fi only and the
  /// connection is metered.
  Future<Uri?> resolveCanvas(TrackDto track) async {
    if (track.isLocal || _settings.canvas == CanvasMode.off) return null;
    final net = await NetworkDao.status();
    final onWifi = net.connected && !net.metered;
    if (_settings.canvas == CanvasMode.wifi && !onWifi) return null;
    try {
      final String? videoId;
      if (_canvasIds.containsKey(track.id)) {
        videoId = _canvasIds[track.id];
      } else {
        videoId = await _ytmDao.fetchVideoCounterpart(track);
        _canvasIds[track.id] = videoId;
      }
      if (videoId == null) return null;
      final stream = await _streamDao.resolveCanvasVideo(
        videoId,
        highQuality: onWifi,
      );
      if (stream == null) return null;
      return await _audioProxy.register(stream);
    } catch (_) {
      return null;
    }
  }

  void toggleAutoplayRadio() {
    _autoplayRadio = !_autoplayRadio;
    _saveSettings(_settings.copyWith(autoplayRadio: _autoplayRadio));
  }

  // ------------------------------------------------ Crossfade & prefetch

  /// Runs on every position update: pre-resolves the next song near the end
  /// and starts the fade into it when crossfade is on.
  void _onPositionTick(Duration pos) {
    if (!_isPlaying || _loadingTrack || _duration <= Duration.zero) return;
    final remaining = _duration - pos;

    if (remaining <= const Duration(seconds: 25)) {
      final next = peekNext;
      if (next != null) unawaited(_prefetch(next));
    }

    final fade = _settings.crossfadeSeconds;
    if (fade <= 0 ||
        _crossfadeGen == _playGeneration ||
        _repeat.repeatsSong ||
        _stopAfterCurrent ||
        peekNext == null ||
        _duration < Duration(seconds: fade * 3) ||
        remaining > Duration(seconds: fade)) {
      return;
    }
    _crossfadeGen = _playGeneration;
    unawaited(_crossfadeIntoNext(remaining));
  }

  Future<void> _crossfadeIntoNext(Duration remaining) async {
    final gen = _playGeneration;
    final fade = Duration(seconds: _settings.crossfadeSeconds);
    // Real crossfade: the outgoing song's tail moves to a second player and
    // fades out there while the main player loads and fades in the next one.
    if (await _startTail(remaining)) {
      if (gen != _playGeneration) return;
      _autoAdvance = true;
      _nextFadeIn = fade;
      await skipNext();
      return;
    }
    // Fallback (tail player unavailable): fade out, then fade the next one in.
    final over = remaining - const Duration(milliseconds: 250);
    if (over > Duration.zero) await _rampVolume(0, over);
    // The user skipped, paused or seeked back meanwhile.
    final seekedBack = _duration - _position > fade + const Duration(seconds: 1);
    if (gen != _playGeneration || !_isPlaying || seekedBack) {
      if (gen == _playGeneration) {
        ++_volumeRampId;
        unawaited(_player.setVolume(_songVolume).catchError((_) {}));
        _crossfadeGen = -1;
      }
      return;
    }
    _autoAdvance = true;
    _nextFadeIn = Duration(milliseconds: (fade.inMilliseconds * 0.6).round());
    await skipNext();
  }

  /// Starts playing the current song's tail on [_tailPlayer], in sync with the
  /// main player, then mutes the main player. Returns false if it couldn't.
  Future<bool> _startTail(Duration remaining) async {
    final src = _currentSource;
    if (src == null) return false;
    final gen = _playGeneration;
    final id = ++_tailId;
    await _stopTail();
    AudioPlayer? tail;
    try {
      tail = AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
      );
      _tailPlayer = tail;
      await tail
          .setAudioSource(AudioSource.uri(src.uri, headers: src.headers))
          .timeout(const Duration(seconds: 3));
      if (gen != _playGeneration || id != _tailId || !_isPlaying) {
        throw StateError('cancelled');
      }
      final volume = _player.volume;
      await tail.setVolume(volume);
      await tail.seek(_player.position).timeout(const Duration(seconds: 2));
      if (gen != _playGeneration || id != _tailId || !_isPlaying) {
        throw StateError('cancelled');
      }
      unawaited(tail.play().catchError((_) {}));
      // Hand over: the tail player carries the song from here.
      ++_volumeRampId;
      await _player.setVolume(0);
      final left = _duration - _player.position;
      unawaited(_fadeOutTail(tail, id, volume,
          left > Duration.zero ? left : remaining, _audioHandler.pauseCount));
      return true;
    } catch (_) {
      if (_tailPlayer == tail) _tailPlayer = null;
      unawaited(tail?.dispose().catchError((_) {}));
      return false;
    }
  }

  Future<void> _fadeOutTail(AudioPlayer tail, int id, double from,
      Duration over, int pauseMark) async {
    const step = Duration(milliseconds: 40);
    final steps = (over.inMilliseconds / step.inMilliseconds).ceil().clamp(1, 1000);
    for (var i = 1; i <= steps; i++) {
      // Superseded, or the user paused: stop the tail right away.
      if (id != _tailId || _audioHandler.pauseCount != pauseMark) break;
      final t = i / steps;
      final eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2;
      try {
        await tail.setVolume(from * (1 - eased));
      } catch (_) {
        break;
      }
      await Future<void>.delayed(step);
    }
    if (_tailPlayer == tail) _tailPlayer = null;
    try {
      await tail.stop();
    } catch (_) {}
    unawaited(tail.dispose().catchError((_) {}));
  }

  /// Stops a crossfade tail still playing (song changed by hand, pause...).
  Future<void> _stopTail() async {
    final tail = _tailPlayer;
    _tailPlayer = null;
    if (tail == null) return;
    try {
      await tail.stop();
    } catch (_) {}
    unawaited(tail.dispose().catchError((_) {}));
  }

  Future<StreamQuality> _currentQuality([NetworkStatus? net]) async {
    final n = net ?? await NetworkDao.status();
    return n.metered ? _settings.mobileQuality : _settings.wifiQuality;
  }

  Future<void> _prefetch(TrackDto track) async {
    if (track.isLocal ||
        _prefetchingId == track.id ||
        _prefetched.containsKey(track.id) ||
        _prefetchFailed.contains(track.id) ||
        _downloadDao.isDownloaded(track.id)) {
      return;
    }
    _prefetchingId = track.id;
    try {
      final net = await NetworkDao.status();
      if (!net.connected) {
        _prefetchFailed.add(track.id);
        return;
      }
      final stream = await _streamDao.resolveAudio(
        track.id,
        preferOpus: true,
        track: track,
        quality: await _currentQuality(net),
      );
      _prefetched
        ..removeWhere((k, v) =>
            DateTime.now().difference(v.at) > const Duration(minutes: 30))
        ..[track.id] = (stream: stream, at: DateTime.now());
    } catch (_) {
      // It'll be resolved normally when it plays.
      if (_prefetchFailed.length > 200) _prefetchFailed.clear();
      _prefetchFailed.add(track.id);
    } finally {
      if (_prefetchingId == track.id) _prefetchingId = null;
    }
  }

  /// Index of the next song that can play without internet, or null.
  int? _nextOfflineIndex() {
    if (_queue.isEmpty) return null;
    final n = _queue.length;
    final wrap = _repeat == PlaybackRepeatMode.all;
    for (var step = 1; step < n; step++) {
      final i = _currentIndex + step;
      if (i >= n && !wrap) break;
      final t = _queue[i % n];
      if (t.isLocal || _downloadDao.isDownloaded(t.id)) return i % n;
    }
    return null;
  }

  /// No internet and the song isn't downloaded: jump to the next one that is.
  bool _skipToOffline(TrackDto failed) {
    if (!_settings.offlineSkip) return false;
    final idx = _nextOfflineIndex();
    if (idx == null) return false;
    _showNotice('Sin conexión: reproduciendo solo tus descargas.');
    _currentIndex = idx;
    _lastChangeDirection = 1;
    _autoAdvance = true;
    notifyListeners();
    unawaited(_loadAndPlayCurrent());
    return true;
  }

  Future<void> _onTrackCompleted() async {
    if (_stopAfterCurrent) {
      _stopAfterCurrent = false;
      sleepTimer.onStoppedAfterTrack();
      await _audioHandler.pause();
      await _audioHandler.seek(Duration.zero);
      notifyListeners();
      return;
    }
    if (_repeat.repeatsSong) {
      // "Repetir 1 vez" is used up by this replay; afterwards play on.
      if (_repeat == PlaybackRepeatMode.once) {
        _repeat = PlaybackRepeatMode.off;
        notifyListeners();
      }
      await _audioHandler.seek(Duration.zero);
      await _audioHandler.play();
      return;
    }
    if (_currentIndex + 1 < _queue.length ||
        _repeat == PlaybackRepeatMode.all ||
        _shuffle ||
        (_radioMode && _autoplayRadio)) {
      _autoAdvance = true;
      await skipNext();
    }
  }

  void _armStallWatchdog() {
    _stallWatchdog?.cancel();
    final gen = _playGeneration;
    _stallWatchdog = Timer(const Duration(seconds: 9), () {
      if (gen != _playGeneration) return;
      if (!_isBuffering || !_isPlaying || _loadingTrack) return;
      _handlePlaybackStreamError(TimeoutException('Reproducción detenida por conexión lenta'));
    });
  }

  void _cancelStallWatchdog() {
    _stallWatchdog?.cancel();
    _stallWatchdog = null;
  }

  void _handlePlaybackStreamError(Object err) {
    final track = currentTrack;
    if (track == null || _loadingTrack) return;
    if (_currentStream?.isLocal == true) return;

    final resumePos = _position > Duration.zero ? _position : _lastKnownPosition;

    // Auto-recover up to 2 times from the exact timestamp where playback stalled,
    // switching to HLS if progressive streaming throttled/stalled.
    if (_autoRecoveryAttempts < 2) {
      _autoRecoveryAttempts++;
      final preferHls = _currentStream?.isHls == false;
      _statusHint = 'Reconectando desde ${_fmtShort(resumePos)}...';
      _error = null;
      notifyListeners();
      unawaited(
        _loadAndPlayCurrent(
          resumeAt: resumePos,
          forceHls: preferHls,
        ),
      );
      return;
    }

    _cancelStallWatchdog();
    if (!_isNetworkError(err)) {
      ErrorReportDao.report(err, StackTrace.current, tipo: 'reproduccion', extra: {
        'video_id': track.id,
        'detalle': 'Se detuvo tras 2 reintentos',
        'posicion_s': resumePos.inSeconds,
        'hls': _currentStream?.isHls,
      });
    }
    _isBuffering = false;
    _statusHint = null;
    _error = 'La reproducción se detuvo en ${_fmtShort(resumePos)}. Toca Reintentar para continuar.';
    notifyListeners();
  }

  static String _fmtShort(Duration d) {
    final secs = d.inSeconds.clamp(0, 86400);
    return '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
  }

  /// Loads and plays the current song.
  ///
  /// [skipOffline] ignores a downloaded file (used when it failed to play),
  /// [skipClients] avoids InnerTube clients whose stream already failed, and
  /// [altRetried] marks the one retry with an alternate source.
  Future<void> _loadAndPlayCurrent({
    Duration? resumeAt,
    bool forceHls = false,
    bool skipOffline = false,
    Set<String> skipClients = const {},
    bool altRetried = false,
    int? pauseMark,
  }) async {
    final pauses = pauseMark ?? _audioHandler.pauseCount;
    final track = currentTrack;
    if (track == null) return;
    final automatic = _autoAdvance;
    _autoAdvance = false;
    if (!automatic) {
      _nextFadeIn = null;
      ++_tailId;
      unawaited(_stopTail());
    }
    final gen = ++_playGeneration;
    ResolvedAudioDto? attempted;
    _cancelStallWatchdog();
    _pickShuffleNext();
    var fadedIn = false;

    _loadingTrack = true;
    _isBuffering = false;
    _error = null;
    if (resumeAt == null) {
      _autoRecoveryAttempts = 0;
      _position = Duration.zero;
      _lastKnownPosition = Duration.zero;
      _statusHint = 'Cargando canción...';
    } else {
      _statusHint = 'Reconectando desde ${_fmtShort(resumeAt)}...';
    }
    _buffered = Duration.zero;
    _duration = Duration(seconds: track.durationSeconds ?? 0);
    _currentSource = null;
    notifyListeners();

    // Keep Android's media session (and its foreground service) "playing"
    // while the song loads, so it survives a locked screen.
    _audioHandler.beginTransition();

    // Update lock screen / notification MediaItem right away
    _publishMediaItem(track);

    // Update dynamic Apple Music palette in background
    _updatePalette(track);

    try {
      // Pause safely instead of hard-stopping to avoid ExoPlayer race crashes
      // when transitioning between playlist tracks while minimized.
      // A short fade-out keeps track changes from cutting off abruptly.
      try {
        if (_player.playing) {
          // A song that just finished has nothing left to fade.
          if (resumeAt == null &&
              _player.processingState != ProcessingState.completed) {
            await _rampVolume(0, const Duration(milliseconds: 180));
            if (gen != _playGeneration) return;
          }
          await _player.pause();
        }
      } catch (_) {}
      if (gen != _playGeneration) return;

      // 0. "Música local": a file of the user's own; never goes online.
      final localPath = track.localPath;
      if (localPath != null) {
        if (!File(localPath).existsSync()) {
          _statusHint = null;
          _error = 'Este archivo ya no está en tu teléfono.';
          return;
        }
        _currentStream = attempted = ResolvedAudioDto(
          sourceType: AudioSourceType.localFile,
          urlOrPath: localPath,
          durationMs: (track.durationSeconds ?? 0) * 1000,
        );
        await _player.setFilePath(localPath);
        _currentSource = (uri: Uri.file(localPath), headers: null);
        if (gen != _playGeneration) return;
        if (resumeAt != null && resumeAt > Duration.zero) {
          await _player.seek(resumeAt);
        }
        _loadingTrack = false;
        _statusHint = null;
        notifyListeners();
        fadedIn = true;
        unawaited(_playWithFadeIn(gen, pauses));
        return;
      }

      // 1. Offline downloaded file takes priority
      await _downloadDao.init();
      final offline = skipOffline ? null : _downloadDao.getEntry(track.id);
      if (offline != null) {
        _currentStream = attempted = ResolvedAudioDto(
          sourceType: AudioSourceType.localFile,
          urlOrPath: offline.audioPath,
          durationMs: offline.durationMs,
          loudnessDb: offline.loudnessDb,
        );
        await _player.setFilePath(offline.audioPath);
        _currentSource = (uri: Uri.file(offline.audioPath), headers: null);
        if (gen != _playGeneration) return;
        if (resumeAt != null && resumeAt > Duration.zero) {
          await _player.seek(resumeAt);
        }
        _loadingTrack = false;
        _statusHint = null;
        notifyListeners();
        fadedIn = true;
        unawaited(_playWithFadeIn(gen, pauses));
        return;
      }

      // 2. Online resolution (quality per Wi-Fi / mobile data setting)
      // via local 127.0.0.1 range proxy -> fallback HLS
      final net = await NetworkDao.status();
      if (gen != _playGeneration) return;
      if (!net.connected) {
        if (_skipToOffline(track)) return;
        throw const SocketException('Sin conexión');
      }
      final pre = _prefetched.remove(track.id);
      final ResolvedAudioDto resolved;
      if (pre != null &&
          !forceHls &&
          skipClients.isEmpty &&
          DateTime.now().difference(pre.at) < const Duration(minutes: 30)) {
        resolved = pre.stream;
      } else {
        resolved = await _streamDao.resolveAudio(
          track.id,
          preferOpus: true,
          preferHls: forceHls,
          skipClients: skipClients,
          track: track,
          quality: await _currentQuality(net),
        );
      }
      if (gen != _playGeneration) return;
      _currentStream = attempted = resolved;

      try {
        if (resolved.isHls) {
          await _player.setAudioSource(
            AudioSource.uri(
              Uri.parse(resolved.urlOrPath),
              headers: resolved.headers,
            ),
          );
          _currentSource =
              (uri: Uri.parse(resolved.urlOrPath), headers: resolved.headers);
        } else {
          final proxyUri = await _audioProxy.register(resolved);
          if (gen != _playGeneration) return;
          await _player.setAudioSource(AudioSource.uri(proxyUri));
          _currentSource = (uri: proxyUri, headers: null);
        }
      } catch (_) {
        // Fallback to VISIONOS HLS if progressive proxy failed
        if (!resolved.isHls) {
          final hls = await _streamDao.resolveHlsAudio(track.id);
          if (gen != _playGeneration) return;
          _currentStream = attempted = hls;
          await _player.setAudioSource(
            AudioSource.uri(Uri.parse(hls.urlOrPath), headers: hls.headers),
          );
          _currentSource = (uri: Uri.parse(hls.urlOrPath), headers: hls.headers);
        } else {
          rethrow;
        }
      }

      if (gen != _playGeneration) return;
      if (resumeAt != null && resumeAt > Duration.zero) {
        await _player.seek(resumeAt);
      }
      // Clear loading BEFORE triggering play(): just_audio's play() Future
      // does not resolve until playback finishes or pauses.
      _loadingTrack = false;
      _statusHint = null;
      notifyListeners();
      fadedIn = true;
      unawaited(_playWithFadeIn(gen, pauses));
    } on PlayerInterruptedException {
      // Normal when user or playlist rapidly switches tracks; ignore cleanly.
    } catch (e, st) {
      if (track.isLocal) {
        // A local file has no online fallback (and its id is a file path).
        if (gen == _playGeneration) {
          _statusHint = null;
          _error = 'No se pudo reproducir este archivo de tu música local.';
          if (automatic && _autoSkipFailures < 3 && peekNext != null) {
            _autoSkipFailures++;
            _autoAdvance = true;
            unawaited(skipNext());
          }
        }
        return;
      }
      if (gen == _playGeneration) {
        final network = _isNetworkError(e);
        // Age-restricted with no other upload found: retrying with another
        // client or reporting it won't change anything.
        final ageGate = e is StreamRefusedException && e.isAgeGate;

        // One more try with a different source before giving up: a broken
        // download falls back to streaming; a stream that ExoPlayer couldn't
        // open/decode switches progressive <-> HLS and InnerTube client.
        if (!network && !ageGate && !altRetried) {
          final local = attempted?.isLocal == true;
          final client = attempted?.client;
          _autoAdvance = automatic;
          unawaited(_loadAndPlayCurrent(
            resumeAt: resumeAt,
            forceHls: local ? forceHls : attempted?.isHls != true,
            skipOffline: skipOffline || local,
            skipClients: {
              ...skipClients,
              if (!local && client != null && attempted?.isHls != true) client,
            },
            altRetried: !local,
            pauseMark: pauses,
          ));
          return;
        }

        if (network && _skipToOffline(track)) return;

        if (!network && !ageGate) {
          ErrorReportDao.report(e, st, tipo: 'reproduccion', extra: {
            'video_id': track.id,
            'fuente': attempted?.sourceType.name,
            'hls': attempted?.isHls,
            'cliente': attempted?.client,
            'itag': attempted?.itag,
            'reintento_alterno': altRetried,
            'automatico': automatic,
          });
        }

        // In the background (song ended on its own) don't stall the whole
        // playlist on one bad song: move on to the next one.
        if (automatic && !network && _autoSkipFailures < 3 && peekNext != null) {
          _autoSkipFailures++;
          _statusHint = 'No se pudo reproducir "${track.title}". Pasando a la siguiente...';
          notifyListeners();
          _autoAdvance = true;
          unawaited(skipNext());
          return;
        }

        _statusHint = null;
        _error = _friendlyError(e);
      }
    } finally {
      if (gen == _playGeneration) {
        if (!fadedIn) {
          // Never leave the player muted after a failed load.
          ++_volumeRampId;
          unawaited(_player.setVolume(_songVolume).catchError((_) {}));
          _audioHandler.endTransition();
        }
        if (_loadingTrack) {
          _loadingTrack = false;
          notifyListeners();
        }
      }
    }
  }

  Future<void> _playWithFadeIn(int gen, int pauseMark) async {
    // The user paused (notification / headphones) while the song loaded.
    if (_audioHandler.pauseCount != pauseMark) {
      _audioHandler.endTransition();
      ++_volumeRampId;
      try {
        await _player.setVolume(_songVolume);
      } catch (_) {}
      return;
    }
    try {
      ++_volumeRampId;
      await _player.setVolume(0);
    } catch (_) {}
    unawaited(_audioHandler.play());
    if (gen != _playGeneration) return;
    final fadeIn = _nextFadeIn ?? const Duration(milliseconds: 520);
    _nextFadeIn = null;
    await _rampVolume(_songVolume, fadeIn);
  }

  static bool _isNetworkError(Object e) {
    final msg = e.toString();
    return e is SocketException ||
        e is TimeoutException ||
        msg.contains('SocketException') ||
        msg.contains('Failed host lookup') ||
        msg.contains('ClientException') ||
        msg.contains('HandshakeException') ||
        msg.contains('Connection refused') ||
        msg.contains('Network is unreachable');
  }

  /// Retries loading and playing the current track from where it left off.
  Future<void> retryCurrent() {
    final resumePos = _position > Duration.zero ? _position : _lastKnownPosition;
    _autoRecoveryAttempts = 0;
    return _loadAndPlayCurrent(
      resumeAt: resumePos > Duration.zero ? resumePos : null,
      forceHls: _currentStream?.isHls == false && resumePos > Duration.zero,
    );
  }

  static String _friendlyError(Object e) {
    final msg = e.toString();
    if (e is SocketException ||
        e is TimeoutException ||
        msg.contains('SocketException') ||
        msg.contains('Failed host lookup') ||
        msg.contains('ClientException') ||
        msg.contains('HandshakeException') ||
        msg.contains('Connection refused') ||
        msg.contains('Network is unreachable')) {
      return 'Sin conexión a internet. Verifica tu red o reproduce canciones descargadas en Biblioteca.';
    }
    if (e is StreamRefusedException && e.isAgeGate) {
      return 'YouTube marcó esta canción con restricción de edad y no encontramos otra versión para reproducirla.';
    }
    return 'No se pudo reproducir esta canción. Intenta de nuevo.';
  }

  void _publishMediaItem(TrackDto track) {
    try {
      Uri? artUri;
      final offline = _downloadDao.getEntry(track.id);
      if (offline?.coverPath != null && File(offline!.coverPath!).existsSync()) {
        artUri = Uri.file(offline.coverPath!);
      } else {
        final coverUrl = ArtDao.bestCoverUrl(track.thumbs, px: 512);
        if (coverUrl != null && coverUrl.isNotEmpty) {
          artUri = Uri.tryParse(coverUrl);
        }
      }
      _audioHandler.updateNowPlaying(
        track,
        artUri: artUri,
        duration: track.durationSeconds != null && track.durationSeconds! > 0
            ? Duration(seconds: track.durationSeconds!)
            : null,
      );
    } catch (_) {}
  }

  Future<void> _updatePalette(TrackDto track) async {
    try {
      final offline = _downloadDao.getEntry(track.id);
      if (offline?.coverPath != null) {
        final f = File(offline!.coverPath!);
        if (await f.exists()) {
          final bytes = await f.readAsBytes();
          _palette = _artDao.extractPaletteFromBytes(bytes);
          notifyListeners();
          return;
        }
      }
      final coverUrl = ArtDao.bestCoverUrl(track.thumbs, px: 120);
      _palette = await _artDao.extractPaletteFromUrl(coverUrl);
      notifyListeners();
    } catch (_) {}
  }

  /// In radio mode, fetches more similar songs when 3 or fewer are left.
  void _maybeExtendRadio() {
    if (!_radioMode || !_autoplayRadio || _queue.isEmpty) return;
    if (_queue.length - 1 - _currentIndex > 3) return;
    unawaited(_appendRadio(_queue[_currentIndex].id));
  }

  Future<void> _appendRadio(String seedVideoId) async {
    if (_radioFetching) return;
    _radioFetching = true;
    try {
      final tracks = await _ytmDao.fetchRadio(seedVideoId, limit: 20);
      final existingIds = _queue.map((t) => t.id).toSet();
      var fresh = tracks.where((t) => !existingIds.contains(t.id)).toList();
      // Radio drifts (rap mexicano → corridos): when the song it started from
      // is inside the profile's circle, keep only songs from that circle.
      final circle = TasteDao.active.value?.circle;
      final seed = _queue.where((t) => t.id == seedVideoId).firstOrNull;
      if (circle != null &&
          !circle.isEmpty &&
          seed != null &&
          seed.artists.any(circle.containsArtist)) {
        final inCircle = fresh.where(circle.containsTrack).toList();
        if (inCircle.isNotEmpty) fresh = inCircle;
      }
      if (fresh.isNotEmpty) {
        _queue.addAll(fresh);
        if (_shuffle) _pickShuffleNext();
        notifyListeners();
      }
    } catch (_) {
    } finally {
      _radioFetching = false;
    }
  }

  /// Called when the active user profile changes: stops playback and clears
  /// any queue items so a profile never plays tracks saved in another profile.
  Future<void> onProfileSwitched() async {
    ++_playGeneration;
    sleepTimer.cancel();
    _loadingTrack = false;
    _error = null;
    _queue = [];
    _unshuffledQueue = null;
    _currentIndex = -1;
    _currentStream = null;
    _position = Duration.zero;
    _buffered = Duration.zero;
    _duration = Duration.zero;
    _isPlaying = false;
    try {
      await _audioHandler.stop();
    } catch (_) {}
    notifyListeners();
  }

  @override
  void dispose() {
    _cancelStallWatchdog();
    ++_tailId;
    unawaited(_stopTail());
    sleepTimer.dispose();
    equalizer.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    // Keep _audioHandler.player alive so background audio survives UI detach.
    super.dispose();
  }
}

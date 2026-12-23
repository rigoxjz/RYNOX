import 'dart:async';

import 'package:flutter/widgets.dart';

import '../dao/stream_dao.dart';
import '../dao/video_dao.dart';
import '../dto/video_dto.dart';
import 'video_session.dart';

/// Videos section state: search, favorites, saved videos and the downloads
/// in progress (one at a time, the rest wait in line).
class VideoController extends ChangeNotifier {
  final VideoDao _dao;
  final StreamDao _streams;

  /// Active profile: each profile has its own saved videos and favorites.
  final String Function() _profileId;

  VideoController(this._dao, this._streams, this._profileId);

  bool _ready = false;
  bool get ready => _ready;

  // ---------------------------------------------------------------- search

  String _query = '';
  List<VideoDto> _results = const [];
  String? _continuation;
  bool _searching = false;
  bool _loadingMore = false;
  String? _searchError;
  int _searchId = 0;

  String get query => _query;
  List<VideoDto> get results => _results;
  bool get searching => _searching;
  bool get loadingMore => _loadingMore;
  bool get canLoadMore => _continuation != null && !_loadingMore;
  String? get searchError => _searchError;

  Future<void> search(String query) async {
    final q = query.trim();
    final id = ++_searchId;
    _query = q;
    _continuation = null;
    _searchError = null;
    if (q.isEmpty) {
      _results = const [];
      _searching = false;
      notifyListeners();
      return;
    }
    _searching = true;
    _typed = q;
    _completions = const [];
    _completeTimer?.cancel();
    notifyListeners();
    unawaited(_dao.addSearch(q));
    try {
      final page = await _dao.search(q);
      if (id != _searchId) return;
      _results = page.items;
      _continuation = page.continuation;
    } catch (_) {
      if (id != _searchId) return;
      _results = const [];
      _searchError = 'No se pudo buscar. Revisa tu conexión.';
    }
    _searching = false;
    notifyListeners();
  }

  Future<void> loadMore() async {
    final token = _continuation;
    if (token == null || _loadingMore) return;
    final id = _searchId;
    _loadingMore = true;
    notifyListeners();
    try {
      final page = await _dao.search(_query, continuation: token);
      if (id != _searchId) return;
      final seen = {for (final v in _results) v.id};
      _results = [..._results, ...page.items.where((v) => seen.add(v.id))];
      _continuation = page.items.isEmpty ? null : page.continuation;
    } catch (_) {
      // Keeps the token: scrolling to the end again retries.
    } finally {
      if (id == _searchId) {
        _loadingMore = false;
        notifyListeners();
      }
    }
  }

  // ---------------------------------------------------------- autocomplete

  String _typed = '';
  List<String> _completions = const [];
  Timer? _completeTimer;
  int _completeId = 0;

  /// What is in the search box right now.
  String get typed => _typed;

  /// YouTube's ways to finish [typed], without the past searches already
  /// shown in [searchMatches].
  List<String> get completions {
    final mine = searchMatches.map((s) => s.toLowerCase()).toSet();
    return [
      for (final c in _completions)
        if (!mine.contains(c.toLowerCase())) c,
    ];
  }

  /// Past searches (newest first).
  List<String> get searches => _dao.searches;

  /// Past searches that start like what is typed (at most three).
  List<String> get searchMatches {
    final q = _typed.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return _dao.searches
        .where((s) => s.toLowerCase() != q && s.toLowerCase().startsWith(q))
        .take(3)
        .toList();
  }

  /// Something other than what the results are for is being typed: the
  /// autocomplete shows instead of them.
  bool get showingCompletions =>
      _typed.trim().isNotEmpty &&
      _typed.trim().toLowerCase() != _query.toLowerCase();

  /// The search box changed: autocomplete after a short pause.
  void typing(String text) {
    _typed = text;
    _completeTimer?.cancel();
    final id = ++_completeId;
    if (text.trim().isEmpty) {
      _completions = const [];
      notifyListeners();
      return;
    }
    notifyListeners();
    _completeTimer = Timer(const Duration(milliseconds: 180), () async {
      try {
        final found = await _dao.suggest(text);
        if (id != _completeId) return;
        _completions = found;
        notifyListeners();
      } catch (_) {}
    });
  }

  Future<void> removeSearch(String query) async {
    await _dao.removeSearch(query);
    notifyListeners();
  }

  Future<void> clearSearches() async {
    await _dao.clearSearches();
    notifyListeners();
  }

  // ----------------------------------------------------------- suggestions

  List<VideoDto> _suggestions = const [];
  String? _suggestionsFor;
  List<VideoDto> get suggestions => _suggestions;

  /// "Para ver": what YouTube puts next to the last video watched, or
  /// popular music videos for someone who hasn't watched any yet.
  Future<void> loadSuggestions() async {
    await _ensureReady();
    final seed = _dao.history.firstOrNull?.id ?? '';
    if (_suggestionsFor == seed && _suggestions.isNotEmpty) return;
    _suggestionsFor = seed;
    try {
      _suggestions = seed.isEmpty
          ? (await _dao.search('videos musicales populares')).items
          : (await _dao.details(seed)).related;
    } catch (_) {
      _suggestionsFor = null;
    }
    notifyListeners();
  }

  // --------------------------------------------------------- watch page

  Future<VideoDetailsDto> details(VideoDto video) =>
      _dao.details(video.id, known: video);

  /// Where the player reads [video] from: the saved file when there is one.
  Future<VideoSourceDto> sourceFor(VideoDto video) async {
    await _ensureReady();
    final saved = _dao.savedEntry(video.id);
    if (saved != null) {
      return VideoSourceDto(url: _dao.pathOf(saved), isFile: true);
    }
    return _streams.resolveVideoPlayback(video.id);
  }

  Future<void> markWatched(VideoDto video) async {
    await _ensureReady();
    await _dao.addToHistory(video);
    notifyListeners();
  }

  List<VideoDto> get history => _dao.history;

  Future<void> clearHistory() async {
    await _dao.clearHistory();
    notifyListeners();
  }

  // ------------------------------------------------- favorites & downloads

  List<VideoDto> get favorites => _ready ? _dao.favorites : const [];
  List<SavedVideoDto> get saved => _ready ? _dao.saved : const [];
  bool isFavorite(String id) => _ready && _dao.isFavorite(id);
  SavedVideoDto? savedEntry(String id) => _ready ? _dao.savedEntry(id) : null;
  String pathOf(SavedVideoDto s) => _dao.pathOf(s);
  String? thumbPathOf(SavedVideoDto s) => _dao.thumbPathOf(s);

  final Map<String, VideoTaskDto> _tasks = {};
  final List<String> _queue = [];
  final Set<String> _cancelled = {};
  bool _working = false;

  /// Downloads in progress or waiting, oldest first.
  List<VideoTaskDto> get tasks => [
    for (final id in _queue)
      if (_tasks[id] != null) _tasks[id]!,
  ];
  VideoTaskDto? taskFor(String id) => _tasks[id];

  /// Adds [video] to the video favorites and saves it in [quality].
  Future<void> favoriteAndSave(VideoDto video, VideoQuality quality) async {
    await _ensureReady();
    await _dao.setFavorite(video, true);
    notifyListeners();
    final saved = _dao.savedEntry(video.id);
    if (saved == null || saved.quality != quality) download(video, quality);
  }

  /// Takes [video] out of the favorites; [deleteFile] also frees the space.
  Future<void> unfavorite(VideoDto video, {bool deleteFile = false}) async {
    await _ensureReady();
    await _dao.setFavorite(video, false);
    if (deleteFile) {
      cancel(video.id);
      await _dao.deleteSaved(video.id);
    }
    notifyListeners();
  }

  Future<void> deleteSaved(String id) async {
    cancel(id);
    await _dao.deleteSaved(id);
    notifyListeners();
  }

  void download(VideoDto video, VideoQuality quality) {
    final current = _tasks[video.id];
    if (current != null && !current.failed) return;
    _cancelled.remove(video.id);
    _tasks[video.id] = VideoTaskDto(video: video, quality: quality);
    _queue
      ..remove(video.id)
      ..add(video.id);
    notifyListeners();
    unawaited(_pump());
  }

  void cancel(String id) {
    if (!_tasks.containsKey(id)) return;
    _cancelled.add(id);
    final task = _tasks[id];
    // Not started yet: drop it right away.
    if (task != null && task.progress == 0 && task.stage == 'En cola') {
      _tasks.remove(id);
      _queue.remove(id);
    }
    notifyListeners();
  }

  /// Forgets a failed download.
  void dismissTask(String id) {
    _tasks.remove(id);
    _queue.remove(id);
    notifyListeners();
  }

  Future<void> _pump() async {
    if (_working) return;
    _working = true;
    try {
      while (true) {
        final id = _queue
            .where((i) => _tasks[i] != null && !_tasks[i]!.failed)
            .firstOrNull;
        if (id == null) break;
        final task = _tasks[id]!;
        var lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
        try {
          await _dao.download(
            task.video,
            task.quality,
            isCancelled: () => _cancelled.contains(id),
            onProgress: (p, stage) {
              final t = _tasks[id];
              if (t == null) return;
              _tasks[id] = t.copyWith(progress: p, stage: stage);
              final now = DateTime.now();
              if (now.difference(lastNotify).inMilliseconds > 250 || p >= 1) {
                lastNotify = now;
                notifyListeners();
              }
            },
          );
          _tasks.remove(id);
          _queue.remove(id);
        } on VideoDownloadCancelled {
          _tasks.remove(id);
          _queue.remove(id);
        } catch (e) {
          final t = _tasks[id];
          if (t != null) {
            _tasks[id] = t.copyWith(error: _friendly(e), stage: 'Error');
          }
        }
        _cancelled.remove(id);
        notifyListeners();
      }
    } finally {
      _working = false;
    }
  }

  static String _friendly(Object e) {
    final s = e.toString();
    if (s.contains('SocketException') || s.contains('TimeoutException')) {
      return 'Sin conexión';
    }
    if (s.contains('FileSystemException')) return 'No hay espacio';
    return s.replaceFirst('Exception: ', '');
  }

  // ---------------------------------------------------------------- profile

  Future<void> _ensureReady() async {
    if (_ready) return;
    await _dao.init(profileId: _profileId());
    _ready = true;
    notifyListeners();
  }

  Future<void> init() => _ensureReady();

  Future<void> switchProfile(String profileId) async {
    // Downloads belong to the profile that asked for them.
    _queue.toList().forEach(cancel);
    _tasks.removeWhere((_, t) => t.failed);
    _queue.removeWhere((id) => !_tasks.containsKey(id));
    await _dao.switchProfile(profileId);
    _ready = true;
    _suggestionsFor = null;
    _suggestions = const [];
    notifyListeners();
  }

  @override
  void dispose() {
    _completeTimer?.cancel();
    super.dispose();
  }
}

/// Makes the [VideoController] reachable from any screen (track menus,
/// Library), like `PlaylistScope`.
class VideoScope extends InheritedNotifier<VideoController> {
  const VideoScope({
    super.key,
    required VideoController controller,
    this.session,
    required super.child,
  }) : super(notifier: controller);

  /// The video being watched (mini player included).
  final VideoSession? session;

  /// The app's [VideoSession], without rebuilding the caller.
  static VideoSession? sessionOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<VideoScope>()?.session;

  static VideoController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VideoScope>()?.notifier;

  /// Same as [maybeOf] without rebuilding the caller on every change.
  static VideoController? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<VideoScope>()?.notifier;
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../dao/network_dao.dart';
import '../dao/spotify_matcher.dart';
import '../dao/ytm_dao.dart';
import '../dto/track_dto.dart';

enum SearchTab { all, songs, albums, artists, playlists, videos }

class MusicSearchController extends ChangeNotifier {
  static const int maxHistoryItems = 12;

  final YtmDao _ytmDao;

  String _query = '';
  SearchTab _tab = SearchTab.all;
  List<SearchSuggestionDto> _suggestions = const [];
  List<CardDto> _quickResults = const [];
  List<String> _history = [];
  SearchResultsDto? _results;
  bool _searching = false;
  bool _loadingMore = false;
  String? _error;
  Timer? _debounce;
  int _suggestRound = 0;

  /// Songs playable without internet (downloads + "Música local"); set by
  /// the app. Searched instead of YouTube Music when there's no connection.
  Future<List<TrackDto>> Function()? offlineLibrary;
  List<TrackDto>? _offlineTracks;

  MusicSearchController(this._ytmDao) {
    _loadHistory();
  }

  String get query => _query;
  SearchTab get tab => _tab;
  List<SearchSuggestionDto> get suggestions => _suggestions;

  /// Artist, album and songs YouTube Music matches with what's typed so
  /// far, to open without searching.
  List<CardDto> get quickResults => _quickResults;

  /// Past searches that start like what's typed (at most three).
  List<String> get historyMatches {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return _history
        .where((h) => h.toLowerCase() != q && h.toLowerCase().startsWith(q))
        .take(3)
        .toList();
  }

  /// The user is typing something other than what the results are for:
  /// show the autocomplete instead of the old results.
  bool get showingSuggestions {
    final q = _query.trim();
    if (q.isEmpty || _offlineTracks != null) return false;
    final r = _results;
    return r == null || r.query.trim().toLowerCase() != q.toLowerCase();
  }
  List<String> get history => List.unmodifiable(_history);
  SearchResultsDto? get results => _results;
  bool get searching => _searching;
  bool get loadingMore => _loadingMore;
  String? get error => _error;

  /// Non-null while showing results from the songs on the phone (offline).
  List<TrackDto>? get offlineTracks => _offlineTracks;

  bool get canLoadMoreForCurrentTab {
    final r = _results;
    if (r == null) return false;
    return switch (_tab) {
      SearchTab.all || SearchTab.songs => r.tracksContinuation != null,
      SearchTab.videos => r.videosContinuation != null,
      SearchTab.albums => r.albumsContinuation != null,
      SearchTab.artists => r.artistsContinuation != null,
      SearchTab.playlists => r.playlistsContinuation != null,
    };
  }

  Future<void> loadMoreForCurrentTab() async {
    final r = _results;
    if (r == null || _loadingMore) return;

    _loadingMore = true;
    notifyListeners();
    try {
      switch (_tab) {
        case SearchTab.all:
        case SearchTab.songs:
          final token = r.tracksContinuation;
          if (token == null) return;
          final more = await _ytmDao.searchTracksMore(token);
          final seen = r.tracks.map((t) => t.id).toSet();
          final merged = [
            ...r.tracks,
            for (final t in more.items)
              if (seen.add(t.id)) t,
          ];
          final seenUnf = r.unfilteredTracks.map((t) => t.id).toSet();
          final mergedUnf = [
            ...r.unfilteredTracks,
            for (final t in more.items)
              if (seenUnf.add(t.id)) t,
          ];
          _results = SearchResultsDto(
            query: r.query,
            tracks: merged,
            videos: r.videos,
            albums: r.albums,
            artists: r.artists,
            playlists: r.playlists,
            unfilteredCards: r.unfilteredCards,
            unfilteredTracks: mergedUnf,
            tracksContinuation: more.continuation,
            videosContinuation: r.videosContinuation,
            albumsContinuation: r.albumsContinuation,
            artistsContinuation: r.artistsContinuation,
            playlistsContinuation: r.playlistsContinuation,
          );
        case SearchTab.videos:
          final token = r.videosContinuation;
          if (token == null) return;
          final more = await _ytmDao.searchTracksMore(token);
          final seen = r.videos.map((t) => t.id).toSet();
          _results = r.copyWith(
            videos: [
              ...r.videos,
              for (final t in more.items)
                if (seen.add(t.id)) t,
            ],
            videosContinuation: more.continuation,
            clearVideosCont: more.continuation == null,
          );
        case SearchTab.albums:
          final token = r.albumsContinuation;
          if (token == null) return;
          final more = await _ytmDao.searchCardsMore(token);
          _results = r.copyWith(
            albums: [...r.albums, ...more.items],
            albumsContinuation: more.continuation,
            clearAlbumsCont: more.continuation == null,
          );
        case SearchTab.artists:
          final token = r.artistsContinuation;
          if (token == null) return;
          final more = await _ytmDao.searchCardsMore(token);
          _results = r.copyWith(
            artists: [...r.artists, ...more.items],
            artistsContinuation: more.continuation,
            clearArtistsCont: more.continuation == null,
          );
        case SearchTab.playlists:
          final token = r.playlistsContinuation;
          if (token == null) return;
          final more = await _ytmDao.searchCardsMore(token);
          _results = r.copyWith(
            playlists: [...r.playlists, ...more.items],
            playlistsContinuation: more.continuation,
            clearPlaylistsCont: more.continuation == null,
          );
      }
    } catch (_) {
    } finally {
      _loadingMore = false;
      notifyListeners();
    }
  }

  Future<File?> _historyFile() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      return File('${dir.path}/rynox_search_history.json');
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadHistory() async {
    try {
      final f = await _historyFile();
      if (f == null || !await f.exists()) return;
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is List) {
        _history = decoded
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .take(maxHistoryItems)
            .toList();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    try {
      final f = await _historyFile();
      if (f == null) return;
      await f.writeAsString(jsonEncode(_history), flush: true);
    } catch (_) {}
  }

  void _recordHistory(String q) {
    final trimmed = q.trim();
    if (trimmed.isEmpty) return;
    _history.removeWhere((item) => item.toLowerCase() == trimmed.toLowerCase());
    _history.insert(0, trimmed);
    if (_history.length > maxHistoryItems) {
      _history = _history.sublist(0, maxHistoryItems);
    }
    unawaited(_saveHistory());
  }

  void removeHistoryItem(String q) {
    _history.remove(q);
    unawaited(_saveHistory());
    notifyListeners();
  }

  void clearHistory() {
    _history.clear();
    unawaited(_saveHistory());
    notifyListeners();
  }

  void setTab(SearchTab tab) {
    if (_tab == tab) return;
    _tab = tab;
    notifyListeners();
  }

  bool _wantsFocus = false;

  /// Another screen (the Videos tab's search button) asks Buscar to put
  /// the keyboard on its box.
  void requestFocus() {
    _wantsFocus = true;
    notifyListeners();
  }

  /// True once after [requestFocus]: the search screen takes it.
  bool takeFocusRequest() {
    final wanted = _wantsFocus;
    _wantsFocus = false;
    return wanted;
  }

  void onQueryChanged(String value) {
    _query = value;
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      _suggestions = const [];
      _quickResults = const [];
      _results = null;
      _error = null;
      _offlineTracks = null;
      notifyListeners();
      return;
    }
    notifyListeners();
    _debounce = Timer(const Duration(milliseconds: 180), () async {
      final round = ++_suggestRound;
      // Offline: filter the songs on the phone as the user types.
      if (!(await NetworkDao.status()).connected) {
        final found = await _searchOffline(value);
        if (round == _suggestRound) {
          _suggestions = const [];
          _quickResults = const [];
          _results = null;
          _error = null;
          _offlineTracks = found;
          notifyListeners();
        }
        return;
      }
      if (_offlineTracks != null && round == _suggestRound) {
        _offlineTracks = null;
        notifyListeners();
      }
      try {
        final found = await _ytmDao.suggestionsFull(value.trim());
        if (round == _suggestRound) {
          final fromHistory = historyMatches.map((h) => h.toLowerCase()).toSet();
          _suggestions = [
            for (final s in found.texts)
              if (!fromHistory.contains(s.text.toLowerCase())) s,
          ];
          _quickResults = found.cards;
          notifyListeners();
        }
      } catch (_) {}
    });
  }

  Future<void> submitSearch(String raw) async {
    final q = raw.trim();
    if (q.isEmpty) return;
    _debounce?.cancel();
    _query = q;
    _recordHistory(q);
    _suggestions = const [];
    _quickResults = const [];
    _searching = true;
    _error = null;
    _offlineTracks = null;
    notifyListeners();

    try {
      if (!(await NetworkDao.status()).connected) {
        _results = null;
        _offlineTracks = await _searchOffline(q);
        return;
      }
      _results = await _ytmDao.searchAll(q);
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('SocketException') ||
          msg.contains('Failed host lookup') ||
          msg.contains('ClientException') ||
          msg.contains('TimeoutException')) {
        _results = null;
        _offlineTracks = await _searchOffline(q);
      } else {
        _error = 'No se pudo completar la búsqueda. Intenta de nuevo.';
      }
    } finally {
      _searching = false;
      notifyListeners();
    }
  }

  /// Downloaded and local songs matching every word of [query] (accents and
  /// case ignored); title matches first.
  Future<List<TrackDto>> _searchOffline(String query) async {
    final words = SpotifyMatcher.normalizeName(query)
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return const [];
    List<TrackDto> library;
    try {
      library = await offlineLibrary?.call() ?? const [];
    } catch (_) {
      library = const [];
    }
    final seen = <String>{};
    final scored = <(int, TrackDto)>[];
    for (final t in library) {
      final title = SpotifyMatcher.normalizeName(t.title);
      final artist = SpotifyMatcher.normalizeName(t.artistLine);
      final album = SpotifyMatcher.normalizeName(t.album?.name ?? '');
      final hay = '$title $artist $album';
      if (!words.every(hay.contains)) continue;
      if (!seen.add(t.id)) continue;
      final q = words.join(' ');
      final score = title.startsWith(q)
          ? 0
          : title.contains(q)
              ? 1
              : artist.contains(q)
                  ? 2
                  : 3;
      scored.add((score, t));
    }
    scored.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final e in scored) e.$2];
  }

  void clear() {
    _debounce?.cancel();
    _offlineTracks = null;
    _query = '';
    _suggestions = const [];
    _quickResults = const [];
    _results = null;
    _error = null;
    _searching = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}


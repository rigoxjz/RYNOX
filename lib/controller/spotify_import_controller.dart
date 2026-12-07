import 'dart:async';

import 'package:flutter/foundation.dart';

import '../dao/apple_music_import_dao.dart';
import '../dao/spotify_import_dao.dart';
import '../dto/playlist_dto.dart';
import '../dto/spotify_import_dto.dart';
import '../dto/track_dto.dart';
import 'playlist_controller.dart';

enum SpotifyImportPhase { idle, loading, matching, ready, saving, error }

/// Drives "Importar playlist de Spotify / Apple Music (Beta)".
///
/// Gentle on weak devices: at most [_parallel] searches in flight, a short
/// pause between searches, and UI updates coalesced to ~5 per second instead
/// of one rebuild per song.
class SpotifyImportController extends ChangeNotifier {
  static const int _parallel = 2;
  static const Duration _pause = Duration(milliseconds: 150);
  static const Duration _notifyEvery = Duration(milliseconds: 200);

  final SpotifyImportDao _dao;

  SpotifyImportController(this._dao);

  SpotifyImportPhase phase = SpotifyImportPhase.idle;
  String? error;
  SpotifyPlaylistDto? playlist;
  List<ImportItemDto> items = const [];

  /// Rows the user unchecked (kept matched, but left out of the playlist).
  final Set<int> _excluded = {};

  int _generation = 0;
  Timer? _notifyTimer;
  bool _disposed = false;

  int get total => items.length;
  int get processed =>
      items.where((i) => i.status != ImportMatchStatus.pending).length;
  int get matchedCount =>
      items.where((i) => i.status == ImportMatchStatus.matched).length;
  int get reviewCount =>
      items.where((i) => i.status == ImportMatchStatus.review).length;
  int get notFoundCount =>
      items.where((i) => i.status == ImportMatchStatus.notFound).length;
  int get selectedCount {
    var n = 0;
    for (var i = 0; i < items.length; i++) {
      if (items[i].chosen != null && !_excluded.contains(i)) n++;
    }
    return n;
  }

  /// Rows that have a song to include (checkbox enabled).
  int get selectableCount => items.where((i) => i.chosen != null).length;

  bool isIncluded(int index) =>
      items[index].chosen != null && !_excluded.contains(index);

  void toggleIncluded(int index) {
    if (index < 0 || index >= items.length || items[index].chosen == null) return;
    if (!_excluded.remove(index)) _excluded.add(index);
    _notifyNow();
  }

  /// Checks (or unchecks) every row that has a song.
  void setAllIncluded(bool included) {
    _excluded.clear();
    if (!included) {
      for (var i = 0; i < items.length; i++) {
        if (items[i].chosen != null) _excluded.add(i);
      }
    }
    _notifyNow();
  }

  /// Songs that will go into the playlist, in Spotify order, without repeats.
  List<TrackDto> get includedTracks {
    final tracks = <TrackDto>[];
    final seen = <String>{};
    for (var i = 0; i < items.length; i++) {
      final t = items[i].chosen;
      if (t != null && !_excluded.contains(i) && seen.add(t.id)) tracks.add(t);
    }
    return tracks;
  }
  double get progress => total == 0 ? 0 : processed / total;
  bool get isBusy =>
      phase == SpotifyImportPhase.loading ||
      phase == SpotifyImportPhase.matching ||
      phase == SpotifyImportPhase.saving;

  Future<void> start(String input) async {
    if (AppleMusicImportDao.isAppleMusicLink(input)) {
      final apple = AppleMusicImportDao.parsePlaylist(input);
      if (apple == null) {
        _fail(input.contains('/album/') || input.contains('/song/')
            ? 'Por ahora solo se pueden importar playlists, no álbumes ni canciones sueltas.'
            : input.contains('/library/')
                ? 'Ese link es de tu biblioteca privada. En Apple Music abre la playlist, '
                    'toca ••• › Compartir › Copiar y pega ese link.'
                : 'Ese no parece un link de playlist de Apple Music.');
        return;
      }
      await _load(() => _dao.fetchApplePlaylist(apple.$1, apple.$2), 'Apple Music');
      return;
    }
    if (SpotifyImportDao.isLikedSongsLink(input)) {
      _fail('"Tus me gusta" no se puede importar directo. En Spotify, '
          'selecciona tus canciones, agrégalas a una playlist pública y '
          'comparte el link de esa playlist.');
      return;
    }
    var id = SpotifyImportDao.parsePlaylistId(input);
    if (id == null && SpotifyImportDao.isShortLink(input)) {
      phase = SpotifyImportPhase.loading;
      error = null;
      _notifyNow();
      try {
        id = await _dao.expandShortLink(input);
      } catch (_) {}
    }
    if (id == null) {
      _fail(input.contains('/album/') || input.contains('/track/')
          ? 'Por ahora solo se pueden importar playlists, no álbumes ni canciones sueltas.'
          : 'Ese no parece un link de playlist de Spotify.');
      return;
    }
    final playlistId = id;
    await _load(() => _dao.fetchPlaylist(playlistId), 'Spotify');
  }

  Future<void> _load(Future<SpotifyPlaylistDto> Function() fetch, String service) async {
    final gen = ++_generation;
    phase = SpotifyImportPhase.loading;
    error = null;
    playlist = null;
    items = const [];
    _excluded.clear();
    _notifyNow();

    try {
      final pl = await fetch();
      if (gen != _generation) return;
      playlist = pl;
      items = [for (final t in pl.tracks) ImportItemDto(spotify: t)];
      phase = SpotifyImportPhase.matching;
      _notifyNow();
      await _matchAll(gen);
    } on SpotifyImportException catch (e) {
      if (gen == _generation) _fail(e.message);
    } catch (_) {
      if (gen == _generation) {
        _fail('No hay conexión o $service no respondió. Intenta de nuevo.');
      }
    }
  }

  Future<void> _matchAll(int gen) async {
    var next = 0;

    Future<void> worker() async {
      while (gen == _generation) {
        final i = next++;
        if (i >= items.length) return;
        final sp = items[i].spotify;

        final cached = await _dao.cachedMatch(sp.id);
        if (gen != _generation) return;
        if (cached != null) {
          _set(i, items[i].copyWith(
            status: ImportMatchStatus.matched,
            candidates: [cached],
            chosen: cached,
            score: 1,
            fromCache: true,
          ));
          continue; // no network, no pause
        }

        ImportItemDto result;
        try {
          result = await _dao.match(sp);
        } catch (_) {
          result = items[i].copyWith(status: ImportMatchStatus.notFound);
        }
        if (gen != _generation) return;
        _set(i, result);
        if (result.status == ImportMatchStatus.matched) {
          await _dao.remember(sp.id, result.chosen);
        }
        await Future<void>.delayed(_pause);
      }
    }

    await Future.wait([for (var w = 0; w < _parallel; w++) worker()]);
    if (gen != _generation) return;
    await _dao.flushCache();
    phase = SpotifyImportPhase.ready;
    _notifyNow();
  }

  /// User picked [track] for row [index] (null = leave the song out).
  void choose(int index, TrackDto? track) {
    if (index < 0 || index >= items.length) return;
    final item = items[index];
    if (track != null) _excluded.remove(index);
    _set(
      index,
      track == null
          ? item.copyWith(clearChosen: true, status: ImportMatchStatus.notFound)
          : item.copyWith(chosen: track, status: ImportMatchStatus.matched, score: 1),
    );
    unawaited(_dao.remember(item.spotify.id, track));
    _notifyNow();
  }

  /// Saves the chosen songs as a library playlist. Importing the same Spotify
  /// playlist again updates that playlist instead of making a copy.
  Future<LocalPlaylistDto?> save(PlaylistController playlists) async {
    final pl = playlist;
    if (pl == null || phase != SpotifyImportPhase.ready) return null;
    final tracks = includedTracks;
    if (tracks.isEmpty) return null;

    phase = SpotifyImportPhase.saving;
    _notifyNow();
    try {
      final saved = await playlists.saveDownloadedCollection(
        sourceId: pl.sourceId,
        name: pl.name,
        thumbs: [
          if (pl.coverUrl != null) ThumbDto(url: pl.coverUrl!, width: 300, height: 300),
        ],
        tracks: tracks,
      );
      await _dao.flushCache();
      phase = SpotifyImportPhase.ready;
      _notifyNow();
      return saved;
    } catch (_) {
      phase = SpotifyImportPhase.ready;
      error = 'No se pudo guardar la playlist.';
      _notifyNow();
      return null;
    }
  }

  void cancel() {
    _generation++;
    if (phase == SpotifyImportPhase.matching) {
      unawaited(_dao.flushCache());
      phase = SpotifyImportPhase.ready; // keep what was found so far
    } else if (phase == SpotifyImportPhase.loading) {
      phase = SpotifyImportPhase.idle;
    }
    _notifyNow();
  }

  void reset() {
    _generation++;
    phase = SpotifyImportPhase.idle;
    error = null;
    playlist = null;
    items = const [];
    _excluded.clear();
    _notifyNow();
  }

  void _set(int index, ImportItemDto item) {
    items[index] = item; // in place: no list copy per song
    _scheduleNotify();
  }

  void _fail(String message) {
    phase = SpotifyImportPhase.error;
    error = message;
    _notifyNow();
  }

  void _scheduleNotify() {
    if (_notifyTimer != null || _disposed) return;
    _notifyTimer = Timer(_notifyEvery, () {
      _notifyTimer = null;
      if (!_disposed) notifyListeners();
    });
  }

  void _notifyNow() {
    _notifyTimer?.cancel();
    _notifyTimer = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _notifyTimer?.cancel();
    unawaited(_dao.flushCache());
    _dao.dispose();
    super.dispose();
  }
}

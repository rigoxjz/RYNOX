import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../dto/playlist_dto.dart';
import '../dto/track_dto.dart';
import 'backup_dao.dart';

/// Persists local custom playlists per isolated profile (`ytm_profiles/<id>/playlists.json`).
class PlaylistDao {
  /// Se llama cada vez que las playlists se guardan en disco (la sincronización
  /// en la nube lo usa para saber que hay cambios).
  static void Function()? onChanged;

  Directory? _profileDir;
  String _profileId = 'default';
  List<LocalPlaylistDto> _playlists = [];
  bool _initialized = false;

  List<LocalPlaylistDto> get playlists => List.unmodifiable(_playlists);

  Future<void> init({String? profileId}) async {
    final target = _safe(profileId ?? _profileId);
    if (_initialized && _profileId == target) return;
    _profileId = target;
    _playlists = [];
    final appDir = await getApplicationDocumentsDirectory();
    _profileDir = Directory('${appDir.path}/ytm_profiles/$_profileId');
    await _profileDir!.create(recursive: true);
    await _load();
    _initialized = true;
  }

  Future<void> switchProfile(String profileId) async {
    final target = _safe(profileId);
    if (_initialized && _profileId == target) return;
    _initialized = false;
    await init(profileId: target);
  }

  Future<LocalPlaylistDto> createPlaylist(String name, {TrackDto? initialTrack}) async {
    await init();
    final now = DateTime.now();
    final pl = LocalPlaylistDto(
      id: 'pl_${now.millisecondsSinceEpoch}',
      name: name.trim(),
      tracks: initialTrack != null ? [initialTrack] : const [],
      createdAt: now,
      updatedAt: now,
    );
    _playlists.insert(0, pl);
    await _save();
    return pl;
  }

  /// Creates or updates the local copy of a downloaded YouTube Music
  /// playlist (matched by [sourceId]) with its name, cover and song order.
  Future<LocalPlaylistDto> saveDownloadedCollection({
    required String sourceId,
    required String name,
    required List<ThumbDto> thumbs,
    required List<TrackDto> tracks,
  }) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.sourceId == sourceId);
    final LocalPlaylistDto pl;
    if (idx >= 0) {
      pl = _playlists[idx].copyWith(
        name: name.trim().isEmpty ? null : name.trim(),
        tracks: tracks,
        thumbs: thumbs.isEmpty ? null : thumbs,
      );
      _playlists.removeAt(idx);
    } else {
      final now = DateTime.now();
      pl = LocalPlaylistDto(
        id: 'pl_dl_${now.millisecondsSinceEpoch}',
        name: name.trim().isEmpty ? 'Playlist' : name.trim(),
        tracks: tracks,
        createdAt: now,
        updatedAt: now,
        sourceId: sourceId,
        thumbs: thumbs,
      );
    }
    _playlists.insert(0, pl);
    await _save();
    return pl;
  }

  LocalPlaylistDto? bySource(String sourceId) {
    for (final p in _playlists) {
      if (p.sourceId == sourceId) return p;
    }
    return null;
  }

  /// Fixed id of the per-profile "Favoritos" playlist (star button in Now Playing).
  static const String favoritesId = 'pl_favorites';
  static const String favoritesName = 'Favoritos';

  bool isFavorite(String trackId) {
    for (final p in _playlists) {
      if (p.id == favoritesId) return p.tracks.any((t) => t.id == trackId);
    }
    return false;
  }

  /// Adds/removes [track] from Favoritos (creating the playlist on first use).
  /// Returns `true` when the track is now a favorite.
  Future<bool> toggleFavorite(TrackDto track) async {
    await init();
    var idx = _playlists.indexWhere((p) => p.id == favoritesId);
    if (idx < 0) {
      final now = DateTime.now();
      _playlists.insert(
        0,
        LocalPlaylistDto(
          id: favoritesId,
          name: favoritesName,
          createdAt: now,
          updatedAt: now,
        ),
      );
      idx = 0;
    }
    final pl = _playlists[idx];
    final bool nowFavorite;
    if (pl.tracks.any((t) => t.id == track.id)) {
      _playlists[idx] = pl.copyWith(
        tracks: pl.tracks.where((t) => t.id != track.id).toList(),
      );
      nowFavorite = false;
    } else {
      // Newest favorites first, like Apple Music "Favorite Songs".
      _playlists[idx] = pl.copyWith(tracks: [track, ...pl.tracks]);
      nowFavorite = true;
    }
    await _save();
    return nowFavorite;
  }

  /// Reemplaza todas las playlists (Favoritos incluido), p. ej. al traerlas
  /// de la nube.
  Future<void> replaceAll(List<LocalPlaylistDto> list) async {
    await init();
    _playlists = List<LocalPlaylistDto>.of(list);
    await _save();
  }

  Future<void> renamePlaylist(String playlistId, String newName) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx < 0) return;
    _playlists[idx] = _playlists[idx].copyWith(name: newName.trim());
    await _save();
  }

  /// Sets the user's cover; null goes back to the automatic one.
  Future<void> setCover(String playlistId, String? data) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx < 0) return;
    _playlists[idx] =
        _playlists[idx].copyWith(coverData: data, clearCover: data == null);
    await _save();
  }

  Future<void> deletePlaylist(String playlistId) async {
    await init();
    _playlists.removeWhere((p) => p.id == playlistId);
    await _save();
  }

  Future<bool> addTrack(String playlistId, TrackDto track) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx < 0) return false;
    final pl = _playlists[idx];
    if (pl.tracks.any((t) => t.id == track.id)) return false;
    _playlists[idx] = pl.copyWith(tracks: [...pl.tracks, track]);
    await _save();
    return true;
  }

  Future<void> removeTrack(String playlistId, String trackId) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx < 0) return;
    final pl = _playlists[idx];
    _playlists[idx] = pl.copyWith(
      tracks: pl.tracks.where((t) => t.id != trackId).toList(),
    );
    await _save();
  }

  Future<void> moveTrack(String playlistId, int fromIndex, int toIndex) async {
    await init();
    final idx = _playlists.indexWhere((p) => p.id == playlistId);
    if (idx < 0) return;
    final pl = _playlists[idx];
    if (fromIndex < 0 ||
        fromIndex >= pl.tracks.length ||
        toIndex < 0 ||
        toIndex >= pl.tracks.length ||
        fromIndex == toIndex) {
      return;
    }
    final list = List<TrackDto>.from(pl.tracks);
    final item = list.removeAt(fromIndex);
    list.insert(toIndex, item);
    _playlists[idx] = pl.copyWith(tracks: list);
    await _save();
  }

  Future<void> _load() async {
    final file = File('${_profileDir!.path}/playlists.json');
    if (!await file.exists()) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is List) {
        _playlists = decoded
            .map((e) => LocalPlaylistDto.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {
      _playlists = [];
    }
  }

  Future<void> _save() async {
    final file = File('${_profileDir!.path}/playlists.json');
    final tmp = File('${_profileDir!.path}/playlists.json.tmp');
    await tmp.writeAsString(
      jsonEncode(_playlists.map((p) => p.toJson()).toList()),
      flush: true,
    );
    await tmp.rename(file.path);
    BackupDao.scheduleBackup(reason: 'playlist_change');
    onChanged?.call();
  }

  static String _safe(String s) => s.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
}


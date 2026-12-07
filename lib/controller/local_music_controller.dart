import 'dart:async';

import 'package:flutter/foundation.dart';

import '../dao/local_music_dao.dart';
import '../dao/spotify_matcher.dart';
import '../dao/storage_access_dao.dart';
import '../dto/track_dto.dart';

enum LocalMusicSort { title, artist, album }

/// "Música local": songs from the folders the user picked on the phone.
/// Shared app-wide (the Library and the player read the same list).
class LocalMusicController extends ChangeNotifier {
  LocalMusicController._(this._dao);

  static final LocalMusicController instance = LocalMusicController._(LocalMusicDao());

  final LocalMusicDao _dao;

  List<String> _folders = const [];
  List<TrackDto> _tracks = const [];
  DateTime? _scannedAt;
  bool _loaded = false;
  bool _scanning = false;
  String? _error;
  LocalMusicSort _sort = LocalMusicSort.title;

  List<String> get folders => _folders;
  List<TrackDto> get tracks => _tracks;
  bool get loaded => _loaded;
  bool get scanning => _scanning;
  String? get error => _error;
  DateTime? get scannedAt => _scannedAt;
  LocalMusicSort get sort => _sort;

  /// Loads the cached list; rescans in the background when it's old.
  Future<void> init() async {
    if (_loaded) return;
    final data = await _dao.load();
    _folders = data.folders;
    _tracks = _sorted(data.tracks);
    _scannedAt = data.scannedAt;
    _loaded = true;
    notifyListeners();
    final stale = _scannedAt == null ||
        DateTime.now().difference(_scannedAt!) > const Duration(hours: 6);
    if (_folders.isNotEmpty && stale) unawaited(rescan());
  }

  /// Asks for a folder and adds it. Returns false when nothing was added.
  Future<bool> addFolder() async {
    _error = null;
    if (!await StorageAccessDao.hasAccess() && !await StorageAccessDao.requestAccess()) {
      _error = 'Apolo necesita permiso para leer tus archivos de música.';
      notifyListeners();
      return false;
    }
    final path = await _dao.pickFolder();
    if (path == null || path.isEmpty) return false;
    if (_folders.any((f) => path == f || path.startsWith('$f/'))) {
      // Already covered by a folder in the list.
      await rescan();
      return true;
    }
    _folders = [
      ..._folders.where((f) => !f.startsWith('$path/')),
      path,
    ];
    notifyListeners();
    await rescan();
    return true;
  }

  /// Main phone storage (Android's folder picker refuses to pick its root).
  static const String wholePhone = '/storage/emulated/0';

  /// Uses every song on the phone's main storage.
  Future<bool> addWholePhone() async {
    _error = null;
    if (!await StorageAccessDao.hasAccess() && !await StorageAccessDao.requestAccess()) {
      _error = 'Apolo necesita permiso para leer tus archivos de música.';
      notifyListeners();
      return false;
    }
    _folders = [
      ..._folders.where((f) => !f.startsWith('$wholePhone/') && f != wholePhone),
      wholePhone,
    ];
    notifyListeners();
    await rescan();
    return true;
  }

  Future<void> removeFolder(String path) async {
    _folders = _folders.where((f) => f != path).toList();
    _tracks = _tracks.where((t) => !(t.localPath ?? '').startsWith('$path/')).toList();
    notifyListeners();
    await _dao.save(_folders, _tracks, _scannedAt);
  }

  Future<void> rescan() async {
    if (_scanning) return;
    if (_folders.isEmpty) {
      _tracks = const [];
      notifyListeners();
      return;
    }
    _scanning = true;
    _error = null;
    notifyListeners();
    try {
      final found = await _dao.scan(_folders);
      _tracks = _sorted(found);
      _scannedAt = DateTime.now();
      await _dao.save(_folders, _tracks, _scannedAt);
    } catch (_) {
      _error = 'No se pudieron leer las carpetas. Revisa el permiso de archivos.';
    } finally {
      _scanning = false;
      notifyListeners();
    }
  }

  void setSort(LocalMusicSort sort) {
    if (_sort == sort) return;
    _sort = sort;
    _tracks = _sorted(_tracks);
    notifyListeners();
  }

  /// Songs whose title, artist or album contains [query] (accent-insensitive).
  List<TrackDto> filter(String query) {
    final q = SpotifyMatcher.normalizeName(query);
    if (q.isEmpty) return _tracks;
    return _tracks.where((t) {
      final hay = SpotifyMatcher.normalizeName(
        '${t.title} ${t.artistLine} ${t.album?.name ?? ''}',
      );
      return hay.contains(q);
    }).toList();
  }

  List<TrackDto> _sorted(List<TrackDto> list) {
    String key(TrackDto t) => switch (_sort) {
          LocalMusicSort.title => SpotifyMatcher.normalizeName(t.title),
          LocalMusicSort.artist =>
            '${SpotifyMatcher.normalizeName(t.artistLine)} ${SpotifyMatcher.normalizeName(t.title)}',
          LocalMusicSort.album =>
            '${SpotifyMatcher.normalizeName(t.album?.name ?? '')} ${(t.trackNr ?? 999).toString().padLeft(3, '0')}',
        };
    final keys = {for (final t in list) t.id: key(t)};
    return [...list]..sort((a, b) => keys[a.id]!.compareTo(keys[b.id]!));
  }
}

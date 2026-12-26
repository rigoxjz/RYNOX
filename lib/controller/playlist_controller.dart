import 'package:flutter/cupertino.dart';

import '../dao/playlist_dao.dart';
import '../dto/playlist_dto.dart';
import '../dto/track_dto.dart';

/// Controller for local user-created playlists, isolated per active profile.
class PlaylistController extends ChangeNotifier {
  final PlaylistDao _dao;

  PlaylistController(this._dao);

  List<LocalPlaylistDto> get playlists => _dao.playlists;

  LocalPlaylistDto? byId(String id) {
    for (final p in _dao.playlists) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> init({String? profileId}) async {
    await _dao.init(profileId: profileId);
    notifyListeners();
  }

  Future<void> switchProfile(String profileId) async {
    await _dao.switchProfile(profileId);
    notifyListeners();
  }

  Future<LocalPlaylistDto> createPlaylist(String name, {TrackDto? initialTrack}) async {
    final pl = await _dao.createPlaylist(name, initialTrack: initialTrack);
    notifyListeners();
    return pl;
  }

  bool isFavorite(String trackId) => _dao.isFavorite(trackId);

  LocalPlaylistDto? bySource(String sourceId) => _dao.bySource(sourceId);

  /// Saves a downloaded YouTube Music playlist as a local playlist.
  Future<LocalPlaylistDto> saveDownloadedCollection({
    required String sourceId,
    required String name,
    required List<ThumbDto> thumbs,
    required List<TrackDto> tracks,
  }) async {
    final pl = await _dao.saveDownloadedCollection(
      sourceId: sourceId,
      name: name,
      thumbs: thumbs,
      tracks: tracks,
    );
    notifyListeners();
    return pl;
  }

  /// Toggles [track] in the "Favoritos" playlist. Returns the new favorite state.
  Future<bool> toggleFavorite(TrackDto track) async {
    final fav = await _dao.toggleFavorite(track);
    notifyListeners();
    return fav;
  }

  /// Reemplaza todas las playlists (usado por la sincronización en la nube).
  Future<void> replaceAll(List<LocalPlaylistDto> list) async {
    await _dao.replaceAll(list);
    notifyListeners();
  }

  Future<void> renamePlaylist(String id, String name) async {
    await _dao.renamePlaylist(id, name);
    notifyListeners();
  }

  Future<void> setCover(String id, String? data) async {
    await _dao.setCover(id, data);
    notifyListeners();
  }

  Future<void> deletePlaylist(String id) async {
    await _dao.deletePlaylist(id);
    notifyListeners();
  }

  Future<bool> addTrack(String playlistId, TrackDto track) async {
    final added = await _dao.addTrack(playlistId, track);
    if (added) notifyListeners();
    return added;
  }

  Future<void> removeTrack(String playlistId, String trackId) async {
    await _dao.removeTrack(playlistId, trackId);
    notifyListeners();
  }

  Future<void> moveTrack(String playlistId, int fromIndex, int toIndex) async {
    await _dao.moveTrack(playlistId, fromIndex, toIndex);
    notifyListeners();
  }
}

/// InheritedNotifier scope so any screen or TrackTile can access local playlists
/// without threading extra constructor arguments everywhere.
class PlaylistScope extends InheritedNotifier<PlaylistController> {
  const PlaylistScope({
    super.key,
    required PlaylistController controller,
    required super.child,
  }) : super(notifier: controller);

  static PlaylistController? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<PlaylistScope>()?.notifier;
  }
}


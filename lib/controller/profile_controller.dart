import 'package:flutter/foundation.dart';

import '../dao/profile_dao.dart';
import '../dto/profile_dto.dart';
import 'download_controller.dart';
import 'player_controller.dart';
import 'playlist_controller.dart';

/// Manages local user profiles and keeps each profile's downloaded library,
/// custom playlists, and playback strictly isolated.
class ProfileController extends ChangeNotifier {
  final ProfileDao _profileDao;
  final DownloadController _downloadController;
  final PlayerController _playerController;
  final PlaylistController _playlistController;

  bool _ready = false;

  ProfileController(
    this._profileDao,
    this._downloadController,
    this._playerController,
    this._playlistController,
  );

  bool get ready => _ready;
  List<ProfileDto> get profiles => _profileDao.profiles;
  ProfileDto get activeProfile => _profileDao.activeProfile;
  String get activeProfileId => _profileDao.activeProfileId;

  Future<void> init() async {
    await _profileDao.init();
    await _downloadController.init(profileId: _profileDao.activeProfileId);
    await _playlistController.init(profileId: _profileDao.activeProfileId);
    _ready = true;
    notifyListeners();
  }

  /// Idempotent: loads profiles.json if it hasn't been read yet.
  Future<void> ensureProfilesLoaded() => _profileDao.init();

  Future<void> selectProfile(String profileId) async {
    if (profileId == _profileDao.activeProfileId) return;
    await _profileDao.setActiveProfile(profileId);
    await _playerController.onProfileSwitched();
    await _downloadController.switchProfile(profileId);
    await _playlistController.switchProfile(profileId);
    notifyListeners();
  }

  Future<ProfileDto> createProfile(
    String name, {
    int? colorValue,
    bool switchToNew = true,
  }) async {
    final created = await _profileDao.createProfile(name, colorValue: colorValue);
    if (switchToNew) {
      await _profileDao.setActiveProfile(created.id);
      await _playerController.onProfileSwitched();
      await _downloadController.switchProfile(created.id);
      await _playlistController.switchProfile(created.id);
    }
    notifyListeners();
    return created;
  }

  Future<void> renameProfile(String id, String newName, {int? colorValue}) async {
    await _profileDao.renameProfile(id, newName, colorValue: colorValue);
    notifyListeners();
  }

  Future<void> saveOnboardingProfile({
    required String name,
    Uint8List? avatarBytes,
  }) async {
    await _profileDao.saveOnboardingProfile(
      name: name,
      avatarBytes: avatarBytes,
    );
    notifyListeners();
  }

  Future<bool> deleteProfile(String id) async {
    final wasActive = id == _profileDao.activeProfileId;
    final deleted = await _profileDao.deleteProfile(id);
    if (deleted) {
      if (wasActive) {
        await _playerController.onProfileSwitched();
        await _downloadController.switchProfile(_profileDao.activeProfileId);
        await _playlistController.switchProfile(_profileDao.activeProfileId);
      }
      notifyListeners();
    }
    return deleted;
  }
}


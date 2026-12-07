import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../dto/profile_dto.dart';
import 'backup_dao.dart';

/// Persists local Apolo user profiles (`profiles.json`) and manages the
/// active profile ID. Automatically migrates legacy `ytm_downloads/` into
/// the initial profile so previously saved downloads are preserved.
class ProfileDao {
  static const List<int> paletteColors = [
    0xFFFA243C, // Apple Music Crimson
    0xFF0A84FF, // iOS Blue
    0xFF30D158, // iOS Green
    0xFFFF9F0A, // iOS Orange
    0xFFBF5AF2, // iOS Purple
    0xFF64D2FF, // iOS Teal
    0xFFFF375F, // Rose
    0xFF5E5CE6, // Indigo
  ];

  Directory? _baseDir;
  List<ProfileDto> _profiles = [];
  String _activeProfileId = 'default';
  bool _initialized = false;

  List<ProfileDto> get profiles => List.unmodifiable(_profiles);
  String get activeProfileId => _activeProfileId;

  ProfileDto get activeProfile {
    for (final p in _profiles) {
      if (p.id == _activeProfileId) return p;
    }
    return _profiles.isNotEmpty
        ? _profiles.first
        : ProfileDto(
            id: 'default',
            name: 'Principal',
            colorValue: paletteColors.first,
            createdAt: DateTime.now(),
          );
  }

  Future<void> init() async {
    if (_initialized) return;
    final appDir = await getApplicationDocumentsDirectory();
    _baseDir = Directory('${appDir.path}/ytm_profiles');
    await _baseDir!.create(recursive: true);

    final configFile = File('${_baseDir!.path}/profiles.json');
    if (await configFile.exists()) {
      try {
        final raw = jsonDecode(await configFile.readAsString()) as Map<String, dynamic>;
        final list = (raw['profiles'] as List<dynamic>? ?? const [])
            .map((e) => ProfileDto.fromJson(e as Map<String, dynamic>))
            .toList();
        if (list.isNotEmpty) {
          var relocatedAvatar = false;
          _profiles = list.map((p) {
            final ap = p.avatarPath;
            if (ap != null && !File(ap).existsSync()) {
              final candidate = File('${_baseDir!.path}/${p.id}/avatar.jpg');
              if (candidate.existsSync()) {
                relocatedAvatar = true;
                return p.copyWith(avatarPath: candidate.path);
              }
            }
            return p;
          }).toList();
          final savedActive = raw['activeProfileId'] as String?;
          if (savedActive != null && _profiles.any((p) => p.id == savedActive)) {
            _activeProfileId = savedActive;
          } else {
            _activeProfileId = _profiles.first.id;
          }
          if (relocatedAvatar) {
            await _save();
          }
        }
      } catch (_) {}
    }

    if (_profiles.isEmpty) {
      _profiles = [
        ProfileDto(
          id: 'default',
          name: 'Principal',
          colorValue: paletteColors.first,
          createdAt: DateTime.now(),
        ),
      ];
      _activeProfileId = 'default';
      await _migrateLegacyDownloadsIfNeeded(appDir);
      await _save();
    }

    _initialized = true;
  }

  Future<void> _migrateLegacyDownloadsIfNeeded(Directory appDir) async {
    final legacyDir = Directory('${appDir.path}/ytm_downloads');
    final targetDir = Directory('${_baseDir!.path}/default/downloads');
    if (await legacyDir.exists() && !await targetDir.exists()) {
      try {
        await Directory('${_baseDir!.path}/default').create(recursive: true);
        await legacyDir.rename(targetDir.path);
      } catch (_) {}
    }
  }

  Future<ProfileDto> createProfile(String name, {int? colorValue}) async {
    await init();
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('El nombre del perfil no puede estar vacío.');
    }
    final id = 'p_${DateTime.now().millisecondsSinceEpoch}';
    final color = colorValue ?? paletteColors[_profiles.length % paletteColors.length];
    final profile = ProfileDto(
      id: id,
      name: trimmed,
      colorValue: color,
      createdAt: DateTime.now(),
    );
    _profiles.add(profile);
    await _save();
    return profile;
  }

  Future<void> renameProfile(String id, String newName, {int? colorValue}) async {
    await init();
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final idx = _profiles.indexWhere((p) => p.id == id);
    if (idx < 0) return;
    _profiles[idx] = _profiles[idx].copyWith(
      name: trimmed,
      colorValue: colorValue,
    );
    await _save();
  }

  /// Saves the mandatory onboarding username and, when provided, the resized
  /// 200×200 JPEG avatar on the active profile. The avatar is optional.
  Future<void> saveOnboardingProfile({
    required String name,
    Uint8List? avatarBytes,
  }) async {
    await init();
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('El nombre de usuario es obligatorio.');
    }

    String? newAvatarPath;
    if (avatarBytes != null && avatarBytes.isNotEmpty) {
      final profileDir = Directory('${_baseDir!.path}/$_activeProfileId');
      await profileDir.create(recursive: true);
      final avatarFile = File('${profileDir.path}/avatar.jpg');

      // Resize & compress to a crisp 200×200 JPEG for local UI and telemetry
      Uint8List outBytes = avatarBytes;
      try {
        final decoded = img.decodeImage(avatarBytes);
        if (decoded != null) {
          final square = img.copyResizeCropSquare(decoded, size: 200);
          outBytes = Uint8List.fromList(img.encodeJpg(square, quality: 82));
        }
      } catch (_) {}

      await avatarFile.writeAsBytes(outBytes, flush: true);
      newAvatarPath = avatarFile.path;
    }

    final idx = _profiles.indexWhere((p) => p.id == _activeProfileId);
    if (idx >= 0) {
      // Without a new photo, copyWith keeps whatever avatar the profile had.
      _profiles[idx] = _profiles[idx].copyWith(
        name: trimmed,
        avatarPath: newAvatarPath,
      );
      await _save();
      await BackupDao.backupAll(reason: 'onboarding');
    }
  }

  Future<void> setActiveProfile(String id) async {
    await init();
    if (!_profiles.any((p) => p.id == id)) return;
    _activeProfileId = id;
    await _save();
  }

  Future<bool> deleteProfile(String id) async {
    await init();
    if (_profiles.length <= 1) return false;
    final idx = _profiles.indexWhere((p) => p.id == id);
    if (idx < 0) return false;
    _profiles.removeAt(idx);
    if (_activeProfileId == id) {
      _activeProfileId = _profiles.first.id;
    }
    // Remove isolated profile directory from disk
    final dir = Directory('${_baseDir!.path}/$id');
    if (await dir.exists()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
    await _save();
    return true;
  }

  Future<void> _save() async {
    final file = File('${_baseDir!.path}/profiles.json');
    final tmp = File('${_baseDir!.path}/profiles.json.tmp');
    final payload = jsonEncode({
      'activeProfileId': _activeProfileId,
      'profiles': _profiles.map((p) => p.toJson()).toList(),
    });
    await tmp.writeAsString(payload, flush: true);
    await tmp.rename(file.path);
    BackupDao.scheduleBackup(reason: 'profile_change');
  }
}


import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'storage_access_dao.dart';

/// Metadata describing the latest local database & configuration backup.
class BackupStatusInfo {
  final String musicBasePath;
  final String backupPath;
  final DateTime? lastBackupAt;
  final String? lastReason;

  const BackupStatusInfo({
    required this.musicBasePath,
    required this.backupPath,
    this.lastBackupAt,
    this.lastReason,
  });
}

/// A place the user can choose to keep downloaded music in.
class MusicStorageOption {
  final String label;
  final String path;
  final bool removable;

  /// App-specific folder on the SD card: Android deletes it on uninstall.
  final bool wipedOnUninstall;

  const MusicStorageOption({
    required this.label,
    required this.path,
    this.removable = false,
    this.wipedOnUninstall = false,
  });
}

/// Manages persistent storage paths for downloaded music and automatic/pre-update
/// backups of the local database and user configuration so app updates or
/// reinstalls never lose songs, profiles, playlists, or settings.
class BackupDao {
  static const String _storageConfigName = 'apolo_storage_config.json';
  static const String _backupMetaName = 'backup_meta.json';
  static const String _androidPublicMusic = '/storage/emulated/0/Music/Apolo';
  static const String _androidPublicDownload =
      '/storage/emulated/0/Download/ApoloMusic';
  static const String _androidPublicDocsMusic =
      '/storage/emulated/0/Documents/ApoloMusic';
  static const String _androidPublicBackup =
      '/storage/emulated/0/Documents/ApoloBackup';

  static const List<String> _rootConfigFiles = [
    'apolo_search_history.json',
    'apolo_lyrics_style.txt',
    'apolo_equalizer.json',
    'apolo_playback.json',
    'apolo_easter_eggs.json',
    'apolo_client_id.txt',
    'whatsapp_invite_seen.flag',
    _userSetupFlag,
    _storageConfigName,
  ];

  static Timer? _debounceTimer;
  static bool _backingUp = false;

  /// Resolves and persists the base directory where per-profile downloaded
  /// music is stored (`<musicBase>/<profileId>/downloads`).
  ///
  /// Once a writable path is chosen, it is saved in `apolo_storage_config.json`
  /// (both internally and in the backup directory) so future updates conserve
  /// the exact same route.
  /// App-private folders on the phone's own storage are wiped on uninstall,
  /// so they're never kept as the music folder. The SD card's app folder is
  /// allowed when the user picks it explicitly.
  static bool _isAppPrivateAndroidPath(String path) =>
      (path.contains('/Android/data/') && path.startsWith('/storage/emulated/')) ||
      path.contains('/data/user/');

  static const String _preferredKey = 'musicBasePathPreferred';

  /// Folders the user can pick for downloads: the phone's Music folder and,
  /// when an SD card is inserted, a folder on it.
  static Future<List<MusicStorageOption>> musicStorageOptions() async {
    final options = <MusicStorageOption>[];
    if (!Platform.isAndroid) return options;
    final internal = Directory(_androidPublicMusic);
    if (await _ensureWritable(internal)) {
      options.add(const MusicStorageOption(
          label: 'Teléfono', path: _androidPublicMusic));
    }
    List<Directory> appDirs = const [];
    try {
      appDirs = await getExternalStorageDirectories() ?? const [];
    } catch (_) {}
    for (final appDir in appDirs) {
      // /storage/<volume>/Android/data/<pkg>/files
      final path = appDir.path;
      if (path.startsWith('/storage/emulated/')) continue;
      final cut = path.indexOf('/Android/data/');
      if (cut <= 0) continue;
      final volume = path.substring(0, cut);
      final public = Directory('$volume/Music/Apolo');
      if (await _ensureWritable(public)) {
        options.add(MusicStorageOption(
            label: 'Tarjeta SD', path: public.path, removable: true));
        continue;
      }
      final private = Directory('$path/ApoloMusic');
      if (await _ensureWritable(private)) {
        options.add(MusicStorageOption(
          label: 'Tarjeta SD',
          path: private.path,
          removable: true,
          wipedOnUninstall: true,
        ));
      }
    }
    return options;
  }

  /// Saves [path] as the music folder the user chose. It's kept even while
  /// the SD card is out, so the songs show up again once it's back.
  static Future<void> setPreferredMusicBase(String path) async {
    final appDir = await getApplicationDocumentsDirectory();
    await _saveStorageConfig(appDir, musicBasePath: path, preferredPath: path);
  }

  static Future<Directory> resolveMusicBaseDir() async {
    final appDir = await getApplicationDocumentsDirectory();

    final saved = await _readSavedStorageConfig(appDir);

    // 0. A folder the user picked (e.g. the SD card). While it's missing
    //    (card removed) fall back below without forgetting the choice.
    final preferred = saved[_preferredKey] as String?;
    if (preferred != null && preferred.isNotEmpty) {
      final dir = Directory(preferred);
      if (await _ensureWritable(dir)) return dir;
    }

    // 1. Check if a persistent (non-sandboxed) music path was already saved.
    final savedMusicPath = saved['musicBasePath'] as String?;
    if (savedMusicPath != null &&
        savedMusicPath.isNotEmpty &&
        savedMusicPath != preferred &&
        (!Platform.isAndroid || !_isAppPrivateAndroidPath(savedMusicPath))) {
      final dir = Directory(savedMusicPath);
      if (await _ensureWritable(dir)) {
        return dir;
      }
    }

    // 2. On Android, prefer persistent public folders so songs survive
    //    uninstalls and updates (never wiped with app sandbox).
    if (Platform.isAndroid) {
      for (final candidate in const [
        _androidPublicMusic,
        _androidPublicDownload,
        _androidPublicDocsMusic,
      ]) {
        final publicDir = Directory(candidate);
        if (await _ensureWritable(publicDir)) {
          await _saveStorageConfig(appDir, musicBasePath: publicDir.path);
          return publicDir;
        }
      }

      try {
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          final extMusic = Directory('${ext.path}/ApoloMusic');
          if (await _ensureWritable(extMusic)) {
            await _saveStorageConfig(appDir, musicBasePath: extMusic.path);
            return extMusic;
          }
        }
      } catch (_) {}
    }

    // 3. Fallback to internal app documents directory.
    final fallback = Directory('${appDir.path}/ytm_profiles');
    await fallback.create(recursive: true);
    await _saveStorageConfig(appDir, musicBasePath: fallback.path);
    return fallback;
  }

  /// Resolves the persistent backup directory for local DB & configuration.
  static Future<Directory> resolveBackupDir() async {
    final appDir = await getApplicationDocumentsDirectory();

    if (Platform.isAndroid) {
      final docsBackup = Directory(_androidPublicBackup);
      if (await _ensureWritable(docsBackup)) {
        return docsBackup;
      }

      final musicBackup = Directory('$_androidPublicMusic/.apolo_backup');
      if (await _ensureWritable(musicBackup)) {
        return musicBackup;
      }

      try {
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          final extBackup = Directory('${ext.path}/ApoloBackup');
          if (await _ensureWritable(extBackup)) {
            return extBackup;
          }
        }
      } catch (_) {}
    }

    final fallback = Directory('${appDir.path}/apolo_backup');
    await fallback.create(recursive: true);
    return fallback;
  }

  /// Schedules a debounced background backup after local DB/config changes.
  static void scheduleBackup({String reason = 'auto'}) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(seconds: 3), () {
      unawaited(backupAll(reason: reason));
    });
  }

  /// Creates an immediate full backup of all local DB files (profiles,
  /// playlists, download indexes, offline lyrics) and app configuration.
  static Future<BackupStatusInfo?> backupAll({String reason = 'manual'}) async {
    if (_backingUp) return null;
    _backingUp = true;
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final musicDir = await resolveMusicBaseDir();
      final backupDir = await resolveBackupDir();
      // Profile photos are copied here: keep them out of the gallery.
      unawaited(StorageAccessDao.hideFromGallery(backupDir));

      // Never overwrite a completed backup (user, avatar, playlists...) with
      // the empty state of a fresh install that hasn't been restored yet.
      if (!await File('${appDir.path}/$_userSetupFlag').exists() &&
          await File('${backupDir.path}/$_userSetupFlag').exists()) {
        return null;
      }

      await _saveStorageConfig(
        appDir,
        musicBasePath: musicDir.path,
        backupPath: backupDir.path,
      );

      // Copy root configuration files
      for (final name in _rootConfigFiles) {
        final src = File('${appDir.path}/$name');
        if (await src.exists()) {
          await _copyFile(src, File('${backupDir.path}/$name'));
        }
      }

      // Copy ytm_profiles/profiles.json & each profile's playlists + download metadata
      final profilesRoot = Directory('${appDir.path}/ytm_profiles');
      final backupProfilesRoot = Directory('${backupDir.path}/ytm_profiles');
      await backupProfilesRoot.create(recursive: true);

      final profilesJson = File('${profilesRoot.path}/profiles.json');
      if (await profilesJson.exists()) {
        await _copyFile(
          profilesJson,
          File('${backupProfilesRoot.path}/profiles.json'),
        );
      }

      if (await profilesRoot.exists()) {
        await for (final entity in profilesRoot.list()) {
          if (entity is! Directory) continue;
          final profileId = entity.path.split(Platform.pathSeparator).last;
          final targetProfileDir = Directory(
            '${backupProfilesRoot.path}/$profileId',
          );

          final plFile = File('${entity.path}/playlists.json');
          if (await plFile.exists()) {
            await targetProfileDir.create(recursive: true);
            await _copyFile(
              plFile,
              File('${targetProfileDir.path}/playlists.json'),
            );
          }

          final historyFile = File('${entity.path}/history.json');
          if (await historyFile.exists()) {
            await targetProfileDir.create(recursive: true);
            await _copyFile(
              historyFile,
              File('${targetProfileDir.path}/history.json'),
            );
          }

          final tasteFile = File('${entity.path}/taste.json');
          if (await tasteFile.exists()) {
            await targetProfileDir.create(recursive: true);
            await _copyFile(
              tasteFile,
              File('${targetProfileDir.path}/taste.json'),
            );
          }

          final avatarFile = File('${entity.path}/avatar.jpg');
          if (await avatarFile.exists()) {
            await targetProfileDir.create(recursive: true);
            await _copyFile(
              avatarFile,
              File('${targetProfileDir.path}/avatar.jpg'),
            );
          }

          // Backup downloads.json & lyrics from either musicDir or internal dir
          for (final dlBase in [
            Directory('${musicDir.path}/$profileId/downloads'),
            Directory('${entity.path}/downloads'),
          ]) {
            if (!await dlBase.exists()) continue;
            final dlBackup = Directory('${targetProfileDir.path}/downloads');
            final idxFile = File('${dlBase.path}/downloads.json');
            if (await idxFile.exists()) {
              await dlBackup.create(recursive: true);
              await _copyFile(idxFile, File('${dlBackup.path}/downloads.json'));
            }
            final lyricsDir = Directory('${dlBase.path}/lyrics');
            if (await lyricsDir.exists()) {
              final lyricsBackup = Directory('${dlBackup.path}/lyrics');
              await lyricsBackup.create(recursive: true);
              await for (final lf in lyricsDir.list()) {
                if (lf is File && lf.path.endsWith('.json')) {
                  final name = lf.path.split(Platform.pathSeparator).last;
                  await _copyFile(lf, File('${lyricsBackup.path}/$name'));
                }
              }
            }
          }
        }
      }

      final now = DateTime.now();
      final metaFile = File('${backupDir.path}/$_backupMetaName');
      await metaFile.writeAsString(
        jsonEncode({
          'updatedAt': now.toIso8601String(),
          'reason': reason,
          'musicBasePath': musicDir.path,
          'backupPath': backupDir.path,
        }),
        flush: true,
      );

      return BackupStatusInfo(
        musicBasePath: musicDir.path,
        backupPath: backupDir.path,
        lastBackupAt: now,
        lastReason: reason,
      );
    } catch (_) {
      return null;
    } finally {
      _backingUp = false;
    }
  }

  /// Restores local DB & configuration automatically on startup if the internal
  /// database is missing (for example, after an uninstall/reinstall or APK update
  /// that cleared app-private storage).
  static Future<bool> restoreIfNeeded() async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final internalProfiles = File('${appDir.path}/ytm_profiles/profiles.json');
      if (await internalProfiles.exists() && !await _isFreshInstallWithBackup(appDir)) {
        return false;
      }
      return await restoreFromBackup();
    } catch (_) {
      return false;
    }
  }

  static const String _userSetupFlag = 'apolo_user_setup.flag';

  /// True when this install never completed the profile setup but a backup
  /// from a previous install did (e.g. the app was first opened without
  /// storage access and only got it later). The empty local state must then
  /// be replaced by the backup instead of being kept.
  static Future<bool> _isFreshInstallWithBackup(Directory appDir) async {
    if (await File('${appDir.path}/$_userSetupFlag').exists()) return false;
    final backupDir = await _findExistingBackupDir(appDir);
    if (backupDir == null) return false;
    return File('${backupDir.path}/$_userSetupFlag').exists();
  }

  /// Restores all backed-up config, profiles, playlists, and download metadata
  /// from the persistent backup directory into the app's working directories.
  static Future<bool> restoreFromBackup() async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final backupDir = await _findExistingBackupDir(appDir);
      if (backupDir == null) return false;

      var restoredAny = false;

      // 1. Restore root config files
      for (final name in _rootConfigFiles) {
        final src = File('${backupDir.path}/$name');
        if (await src.exists()) {
          await _copyFile(src, File('${appDir.path}/$name'));
          restoredAny = true;
        }
      }

      // 2. Restore profiles.json & per-profile playlists + download indexes
      final backupProfiles = Directory('${backupDir.path}/ytm_profiles');
      final internalProfilesDir = Directory('${appDir.path}/ytm_profiles');
      await internalProfilesDir.create(recursive: true);

      final profilesJson = File('${backupProfiles.path}/profiles.json');
      if (await profilesJson.exists()) {
        await _copyFile(
          profilesJson,
          File('${internalProfilesDir.path}/profiles.json'),
        );
        restoredAny = true;
      }

      final musicDir = await resolveMusicBaseDir();
      if (await backupProfiles.exists()) {
        await for (final entity in backupProfiles.list()) {
          if (entity is! Directory) continue;
          final profileId = entity.path.split(Platform.pathSeparator).last;
          final targetProfileDir = Directory(
            '${internalProfilesDir.path}/$profileId',
          );
          await targetProfileDir.create(recursive: true);

          final plFile = File('${entity.path}/playlists.json');
          if (await plFile.exists()) {
            await _copyFile(plFile, File('${targetProfileDir.path}/playlists.json'));
            restoredAny = true;
          }

          final historyFile = File('${entity.path}/history.json');
          if (await historyFile.exists()) {
            await _copyFile(historyFile, File('${targetProfileDir.path}/history.json'));
          }

          final tasteFile = File('${entity.path}/taste.json');
          if (await tasteFile.exists()) {
            await _copyFile(
              tasteFile,
              File('${targetProfileDir.path}/taste.json'),
            );
          }

          final avatarFile = File('${entity.path}/avatar.jpg');
          if (await avatarFile.exists()) {
            await _copyFile(avatarFile, File('${targetProfileDir.path}/avatar.jpg'));
            restoredAny = true;
          }

          final dlBackup = Directory('${entity.path}/downloads');
          if (await dlBackup.exists()) {
            final targetDl = Directory('${musicDir.path}/$profileId/downloads');
            await targetDl.create(recursive: true);

            final idxFile = File('${dlBackup.path}/downloads.json');
            if (await idxFile.exists() &&
                !await File('${targetDl.path}/downloads.json').exists()) {
              await _copyFile(idxFile, File('${targetDl.path}/downloads.json'));
              restoredAny = true;
            }

            final lyricsBackup = Directory('${dlBackup.path}/lyrics');
            if (await lyricsBackup.exists()) {
              final targetLyrics = Directory('${targetDl.path}/lyrics');
              await targetLyrics.create(recursive: true);
              await for (final lf in lyricsBackup.list()) {
                if (lf is File && lf.path.endsWith('.json')) {
                  final name = lf.path.split(Platform.pathSeparator).last;
                  final dest = File('${targetLyrics.path}/$name');
                  if (!await dest.exists()) {
                    await _copyFile(lf, dest);
                  }
                }
              }
            }
          }
        }
      }

      return restoredAny;
    } catch (_) {
      return false;
    }
  }

  /// Returns current storage & backup status for display in About / Settings.
  static Future<BackupStatusInfo> getStatus() async {
    final appDir = await getApplicationDocumentsDirectory();
    final musicDir = await resolveMusicBaseDir();
    final backupDir = await resolveBackupDir();
    DateTime? lastAt;
    String? reason;
    try {
      final metaFile = File('${backupDir.path}/$_backupMetaName');
      if (await metaFile.exists()) {
        final map =
            jsonDecode(await metaFile.readAsString()) as Map<String, dynamic>;
        lastAt = DateTime.tryParse(map['updatedAt'] as String? ?? '');
        reason = map['reason'] as String?;
      }
    } catch (_) {}
    if (lastAt == null) {
      final cfg = await _readSavedStorageConfig(appDir);
      final ts = cfg['updatedAt'] as String?;
      if (ts != null) lastAt = DateTime.tryParse(ts);
    }
    return BackupStatusInfo(
      musicBasePath: musicDir.path,
      backupPath: backupDir.path,
      lastBackupAt: lastAt,
      lastReason: reason,
    );
  }

  static Future<Directory?> _findExistingBackupDir(Directory appDir) async {
    final candidates = <String>[];
    final cfg = await _readSavedStorageConfig(appDir);
    final savedBackup = cfg['backupPath'] as String?;
    if (savedBackup != null && savedBackup.isNotEmpty) {
      candidates.add(savedBackup);
    }
    if (Platform.isAndroid) {
      candidates.add(_androidPublicBackup);
      candidates.add('$_androidPublicMusic/.apolo_backup');
      try {
        final ext = await getExternalStorageDirectory();
        if (ext != null) candidates.add('${ext.path}/ApoloBackup');
      } catch (_) {}
    }
    candidates.add('${appDir.path}/apolo_backup');

    for (final path in candidates) {
      final dir = Directory(path);
      if (await File('${dir.path}/ytm_profiles/profiles.json').exists() ||
          await File('${dir.path}/$_backupMetaName').exists()) {
        return dir;
      }
    }
    return null;
  }

  static Future<Map<String, dynamic>> _readSavedStorageConfig(
    Directory appDir,
  ) async {
    final candidates = <File>[
      File('${appDir.path}/$_storageConfigName'),
      if (Platform.isAndroid) ...[
        File('$_androidPublicBackup/$_storageConfigName'),
        File('$_androidPublicMusic/.apolo_backup/$_storageConfigName'),
      ],
    ];
    for (final f in candidates) {
      try {
        if (await f.exists()) {
          final decoded = jsonDecode(await f.readAsString());
          if (decoded is Map<String, dynamic>) return decoded;
        }
      } catch (_) {}
    }
    return {};
  }

  static Future<void> _saveStorageConfig(
    Directory appDir, {
    required String musicBasePath,
    String? backupPath,
    String? preferredPath,
  }) async {
    final existing = await _readSavedStorageConfig(appDir);
    final preferred = preferredPath ?? existing[_preferredKey];
    final payload = jsonEncode({
      'musicBasePath': musicBasePath,
      'backupPath': backupPath ?? existing['backupPath'],
      _preferredKey: ?preferred,
      'updatedAt': DateTime.now().toIso8601String(),
    });
    try {
      await File('${appDir.path}/$_storageConfigName')
          .writeAsString(payload, flush: true);
    } catch (_) {}
    if (backupPath != null) {
      try {
        await File('$backupPath/$_storageConfigName')
            .writeAsString(payload, flush: true);
      } catch (_) {}
    }
  }

  static Future<bool> _ensureWritable(Directory dir) async {
    try {
      await dir.create(recursive: true);
      final probe = File('${dir.path}/.apolo_write_probe');
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _copyFile(File src, File dst) async {
    await dst.parent.create(recursive: true);
    await src.copy(dst.path);
  }
}


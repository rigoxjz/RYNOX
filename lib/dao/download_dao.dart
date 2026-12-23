import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../dto/download_dto.dart';
import '../dto/lyrics_dto.dart';
import '../dto/track_dto.dart';
import 'art_dao.dart';
import 'backup_dao.dart';
import 'lyrics_dao.dart';
import 'storage_access_dao.dart';
import 'stream_dao.dart';

/// Local offline downloads DAO: downloads AAC `.m4a` in 256 KiB `&range=` chunks
/// (with `ftyp` dash -> M4A patch), saves 1200px cover art, persists atomic
/// `downloads.json` and offline lyrics JSON (ported from ytm-rs/src/downloads.rs).
class DownloadDao {
  static const int _chunkSize = 256 * 1024;

  final StreamDao _streamDao;
  final LyricsDao _lyricsDao;
  final http.Client _http;

  Directory? _rootDir;
  String _profileId = 'default';
  Map<String, DownloadEntryDto> _index = {};
  bool _initialized = false;

  DownloadDao(this._streamDao, this._lyricsDao, {http.Client? client})
      : _http = client ?? http.Client();

  String get currentProfileId => _profileId;

  Future<void> init({String? profileId}) async {
    final targetProfile = _safeFileName(profileId ?? _profileId);
    if (_initialized && _profileId == targetProfile) return;
    _profileId = targetProfile;
    _index = {};
    final appDir = await getApplicationDocumentsDirectory();
    final musicBaseDir = await BackupDao.resolveMusicBaseDir();
    _rootDir = Directory('${musicBaseDir.path}/$_profileId/downloads');
    await _rootDir!.create(recursive: true);
    await Directory('${_rootDir!.path}/audio').create(recursive: true);
    await Directory('${_rootDir!.path}/covers').create(recursive: true);
    await Directory('${_rootDir!.path}/lyrics').create(recursive: true);
    // Covers are app artwork, not the user's photos: keep them out of the
    // gallery (the audio stays visible to other music players).
    unawaited(
      StorageAccessDao.hideFromGallery(Directory('${_rootDir!.path}/covers')),
    );
    await _migrateLegacyProfileDownloadsIfNeeded(appDir);
    await _loadIndex(appDir);
    _initialized = true;
  }

  Future<void> _migrateLegacyProfileDownloadsIfNeeded(Directory appDir) async {
    final candidates = <Directory>[
      Directory('${appDir.path}/ytm_profiles/$_profileId/downloads'),
    ];
    if (Platform.isAndroid) {
      try {
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          candidates.add(Directory('${ext.path}/RynoxMusic/$_profileId/downloads'));
        }
      } catch (_) {}
    }

    for (final legacyDir in candidates) {
      if (legacyDir.path == _rootDir!.path || !await legacyDir.exists()) continue;
      final currentIdx = File('${_rootDir!.path}/downloads.json');
      final legacyIdx = File('${legacyDir.path}/downloads.json');
      if (await currentIdx.exists() || !await legacyIdx.exists()) continue;

      try {
        for (final sub in ['audio', 'covers', 'lyrics']) {
          final srcSub = Directory('${legacyDir.path}/$sub');
          if (!await srcSub.exists()) continue;
          final dstSub = Directory('${_rootDir!.path}/$sub');
          await dstSub.create(recursive: true);
          await for (final f in srcSub.list()) {
            if (f is File) {
              final name = f.path.split(Platform.pathSeparator).last;
              final dst = File('${dstSub.path}/$name');
              if (!await dst.exists()) {
                await f.copy(dst.path);
              }
            }
          }
        }
        await legacyIdx.copy(currentIdx.path);
        break;
      } catch (_) {}
    }
  }

  /// Moves every profile's downloads from the current music folder to
  /// [newBase] (e.g. the SD card) and makes it the music folder. Files are
  /// copied first; the originals are deleted only once everything copied,
  /// so a full card or a removed SD never loses songs.
  Future<void> moveMusicTo(
    String newBase, {
    void Function(int done, int total)? onProgress,
  }) async {
    await init();
    final oldBase = (await BackupDao.resolveMusicBaseDir()).path;
    if (oldBase == newBase) return;

    // <base>/<profile>/downloads/** for every profile.
    final files = <File>[];
    final oldDir = Directory(oldBase);
    if (await oldDir.exists()) {
      await for (final profile in oldDir.list(followLinks: false)) {
        if (profile is! Directory) continue;
        final dl = Directory('${profile.path}/downloads');
        if (!await dl.exists()) continue;
        await for (final f in dl.list(recursive: true, followLinks: false)) {
          if (f is File && !f.path.endsWith('.rynox_write_probe')) files.add(f);
        }
      }
    }

    final copied = <File>[];
    try {
      for (var i = 0; i < files.length; i++) {
        final src = files[i];
        final rel = src.path.substring(oldBase.length);
        final dst = File('$newBase$rel');
        await dst.parent.create(recursive: true);
        if (rel.endsWith('downloads.json')) {
          // Point the index at the new folder.
          final raw =
              jsonDecode(await src.readAsString()) as Map<String, dynamic>;
          Object? move(Object? p) => p is String && p.startsWith(oldBase)
              ? '$newBase${p.substring(oldBase.length)}'
              : p;
          for (final e in raw.values) {
            if (e is Map<String, dynamic>) {
              for (final key in const ['audio_path', 'cover_path']) {
                if (e.containsKey(key)) e[key] = move(e[key]);
              }
            }
          }
          await dst.writeAsString(jsonEncode(raw), flush: true);
        } else {
          await src.copy(dst.path);
          if (await dst.length() != await src.length()) {
            throw const FileSystemException('Copia incompleta');
          }
        }
        copied.add(dst);
        onProgress?.call(i + 1, files.length);
      }
    } catch (_) {
      for (final f in copied) {
        try {
          await f.delete();
        } catch (_) {}
      }
      rethrow;
    }

    await BackupDao.setPreferredMusicBase(newBase);
    for (final f in files) {
      try {
        await f.delete();
      } catch (_) {}
    }

    _initialized = false;
    await init(profileId: _profileId);
    await BackupDao.backupAll(reason: 'music_moved');
  }

  /// Switches the active profile storage so downloads are 100% isolated per profile.
  Future<void> switchProfile(String profileId) async {
    final target = _safeFileName(profileId);
    if (_initialized && _profileId == target) return;
    _initialized = false;
    await init(profileId: target);
  }

  List<DownloadEntryDto> get allDownloads {
    final list = _index.values
        .where((e) => File(e.audioPath).existsSync())
        .toList()
      ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
    return list;
  }

  bool isDownloaded(String videoId) {
    final e = _index[videoId];
    return e != null && File(e.audioPath).existsSync();
  }

  DownloadEntryDto? getEntry(String videoId) {
    final e = _index[videoId];
    if (e != null && File(e.audioPath).existsSync()) return e;
    return null;
  }

  /// Downloads audio (.m4a), 1200×1200 cover, and offline lyrics for [track].
  Future<DownloadEntryDto> downloadTrack(
    TrackDto track, {
    void Function(double progress)? onProgress,
  }) async {
    await init();
    final existing = getEntry(track.id);
    if (existing != null) {
      onProgress?.call(1.0);
      return existing;
    }

    // Downloads always take AAC (preferOpus: false) so the file is standard .m4a
    final stream = await _streamDao.resolveAudio(track.id,
        preferOpus: false, track: track);
    if (stream.isHls) {
      throw Exception('Esta canción solo está disponible en HLS y no admite descarga directa .m4a');
    }

    final audioBytes = await _downloadChunked(
      stream.urlOrPath,
      headers: stream.headers,
      totalSize: stream.sizeBytes,
      onProgress: (p) => onProgress?.call(p * 0.85),
    );

    // Patch YouTube DASH brand (`dash` -> `M4A `) in ftyp header bytes 8..12
    final isMp4 = audioBytes.length >= 12 &&
        audioBytes[4] == 0x66 && // f
        audioBytes[5] == 0x74 && // t
        audioBytes[6] == 0x79 && // y
        audioBytes[7] == 0x70; // p
    if (isMp4 &&
        audioBytes[8] == 0x64 && // d
        audioBytes[9] == 0x61 && // a
        audioBytes[10] == 0x73 && // s
        audioBytes[11] == 0x68) {
      audioBytes[8] = 0x4D; // M
      audioBytes[9] = 0x34; // 4
      audioBytes[10] = 0x41; // A
      audioBytes[11] = 0x20; // ' '
    }

    final ext = isMp4 ? 'm4a' : 'webm';
    final safeId = _safeFileName(track.id);
    final audioFile = File('${_rootDir!.path}/audio/$safeId.$ext');
    final partFile = File('${audioFile.path}.part');
    await partFile.writeAsBytes(audioBytes, flush: true);
    await partFile.rename(audioFile.path);

    onProgress?.call(0.90);

    // Download 1200×1200 cover art
    String? coverPath;
    final coverUrl = ArtDao.bestCoverUrl(track.thumbs, px: 1200);
    if (coverUrl != null) {
      try {
        final coverResp = await _http
            .get(Uri.parse(coverUrl))
            .timeout(const Duration(seconds: 15));
        if (coverResp.statusCode >= 200 && coverResp.statusCode < 300) {
          final cf = File('${_rootDir!.path}/covers/$safeId.jpg');
          await cf.writeAsBytes(coverResp.bodyBytes, flush: true);
          coverPath = cf.path;
        }
      } catch (_) {}
    }

    onProgress?.call(0.95);

    // Fetch and cache offline lyrics (preserving any user-created custom lyrics)
    try {
      final existingOffline = await loadOfflineLyrics(track.id);
      final existingCustom = existingOffline?.getByProvider(LyricsProvider.custom);
      final lyricsSet = await _lyricsDao.fetchLyrics(track);
      if (existingCustom != null) {
        final merged = [
          existingCustom,
          ...lyricsSet.sources.where((s) => s.provider != LyricsProvider.custom),
        ];
        await saveOfflineLyrics(track.id, LyricsSetDto(sources: merged));
      } else if (!lyricsSet.isEmpty) {
        await saveOfflineLyrics(track.id, lyricsSet);
      }
    } catch (_) {}

    final entry = DownloadEntryDto(
      videoId: track.id,
      audioPath: audioFile.path,
      coverPath: coverPath,
      durationMs: stream.durationMs > 0
          ? stream.durationMs
          : (track.durationSeconds ?? 0) * 1000,
      loudnessDb: stream.loudnessDb,
      track: track,
      downloadedAt: DateTime.now(),
    );

    _index[track.id] = entry;
    await _saveIndex();
    BackupDao.scheduleBackup(reason: 'download');
    onProgress?.call(1.0);
    return entry;
  }

  /// Downloads [url] in 256 KiB `&range=start-end` chunks (matching `ytm-rs/src/stream.rs`)
  /// so YouTube's single-GET throttling never stalls or aborts the download.
  Future<Uint8List> _downloadChunked(
    String url, {
    required Map<String, String> headers,
    required int totalSize,
    void Function(double)? onProgress,
  }) async {
    final builder = BytesBuilder(copy: false);
    var cursor = 0;
    var activeUrl = url;

    if (totalSize > 0) {
      while (cursor < totalSize) {
        final end = math.min(cursor + _chunkSize - 1, totalSize - 1);
        final res = await _streamDao.fetchRangeChunk(
          activeUrl,
          cursor,
          end,
          headers: headers,
        );
        activeUrl = res.usedUrl;
        if (res.bytes.isEmpty) break;
        builder.add(res.bytes);
        cursor += res.bytes.length;
        onProgress?.call((cursor / totalSize).clamp(0.0, 1.0));
      }
      if (builder.length < totalSize * 0.95) {
        throw Exception('Descarga incompleta (${builder.length}/$totalSize bytes)');
      }
      return builder.takeBytes();
    }

    // Fallback when contentLength is unknown
    while (true) {
      final end = cursor + _chunkSize - 1;
      final res = await _streamDao.fetchRangeChunk(
        activeUrl,
        cursor,
        end,
        headers: headers,
      );
      activeUrl = res.usedUrl;
      if (res.bytes.isEmpty) break;
      builder.add(res.bytes);
      cursor += res.bytes.length;
      if (res.bytes.length < _chunkSize) break;
    }
    return builder.takeBytes();
  }

  Future<void> deleteDownload(String videoId) async {
    await init();
    final entry = _index.remove(videoId);
    if (entry != null) {
      final af = File(entry.audioPath);
      if (await af.exists()) await af.delete();
      if (entry.coverPath != null) {
        final cf = File(entry.coverPath!);
        if (await cf.exists()) await cf.delete();
      }
      final lf = File('${_rootDir!.path}/lyrics/${_safeFileName(videoId)}.json');
      if (await lf.exists()) await lf.delete();
      await _saveIndex();
      BackupDao.scheduleBackup(reason: 'delete_download');
    }
  }

  Future<void> saveOfflineLyrics(String videoId, LyricsSetDto set) async {
    await init();
    if (set.isEmpty) return;
    final file = File('${_rootDir!.path}/lyrics/${_safeFileName(videoId)}.json');
    await file.writeAsString(jsonEncode(set.toJson()), flush: true);
  }

  /// Saves user-authored (and optionally synced) lyrics locally for [videoId],
  /// keeping it as the primary source and backing it up.
  Future<void> saveCustomLyrics(String videoId, LyricsDto customLyrics) async {
    await init();
    final existing = await loadOfflineLyrics(videoId);
    final merged = <LyricsDto>[
      customLyrics,
      if (existing != null)
        ...existing.sources.where((s) => s.provider != LyricsProvider.custom),
    ];
    await saveOfflineLyrics(videoId, LyricsSetDto(sources: merged));
    BackupDao.scheduleBackup(reason: 'custom_lyrics');
  }

  /// Songs the user had downloaded whose audio file no longer exists (e.g. it
  /// lived in `Android/data` and was wiped by an uninstall). Sources: the
  /// current index plus this profile's persistent backup index. Songs the user
  /// deleted on purpose are removed from both, so they never come back.
  Future<List<TrackDto>> missingDownloads() async {
    await init();
    final missing = <String, TrackDto>{};
    for (final e in _index.values) {
      if (!File(e.audioPath).existsSync()) missing[e.videoId] = e.track;
    }
    try {
      final backupDir = await BackupDao.resolveBackupDir();
      final idx = File(
        '${backupDir.path}/ytm_profiles/$_profileId/downloads/downloads.json',
      );
      if (await idx.exists()) {
        final raw = jsonDecode(await idx.readAsString()) as Map<String, dynamic>;
        for (final entry in raw.entries) {
          if (_index.containsKey(entry.key)) continue; // handled above
          try {
            final dto = DownloadEntryDto.fromJson(entry.value as Map<String, dynamic>);
            if (!File(dto.audioPath).existsSync()) missing[entry.key] = dto.track;
          } catch (_) {}
        }
      }
    } catch (_) {}
    return missing.values.toList();
  }

  /// Scans all known storage/backup paths from previous Rynox versions and
  /// imports any downloaded songs, covers, and lyrics missing from the
  /// current profile's library. Returns the number of newly imported tracks.
  Future<int> importFromOtherVersions() async {
    await init();
    final appDir = await getApplicationDocumentsDirectory();
    final candidateDirs = <String>[
      if (Platform.isAndroid) ...[
        '/storage/emulated/0/Music/Rynox',
        '/storage/emulated/0/Download/RynoxMusic',
        '/storage/emulated/0/Documents/RynoxMusic',
        '/storage/emulated/0/Documents/RynoxBackup',
        '/storage/emulated/0/Documents/RynoxBackup/ytm_profiles',
        '/storage/emulated/0/Android/data/mx.com.softwarescobedo.apolo/files/RynoxMusic',
      ],
      '${appDir.path}/ytm_profiles',
    ];

    if (Platform.isAndroid) {
      try {
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          candidateDirs.add('${ext.path}/RynoxMusic');
          candidateDirs.add('${ext.path}/RynoxBackup');
          candidateDirs.add('${ext.path}/RynoxBackup/ytm_profiles');
        }
      } catch (_) {}
    }

    // Collect download folders across candidate roots (both active profile and 'default')
    final dlDirs = <Directory>[];
    final seenPaths = <String>{_rootDir!.path};
    for (final base in candidateDirs) {
      for (final sub in [
        '$base/$_profileId/downloads',
        '$base/default/downloads',
        '$base/downloads',
      ]) {
        if (seenPaths.add(sub)) {
          final d = Directory(sub);
          if (await d.exists()) dlDirs.add(d);
        }
      }
    }

    var imported = 0;
    for (final srcDl in dlDirs) {
      final idxFile = File('${srcDl.path}/downloads.json');
      if (!await idxFile.exists()) continue;
      try {
        final raw = jsonDecode(await idxFile.readAsString()) as Map<String, dynamic>;
        for (final entry in raw.entries) {
          final videoId = entry.key;
          if (_index.containsKey(videoId) &&
              File(_index[videoId]!.audioPath).existsSync()) {
            continue;
          }
          final dto = DownloadEntryDto.fromJson(
            entry.value as Map<String, dynamic>,
          );
          final audioName = dto.audioPath.split(Platform.pathSeparator).last;
          File? srcAudio;
          for (final p in [
            dto.audioPath,
            '${srcDl.path}/audio/$audioName',
          ]) {
            final f = File(p);
            if (await f.exists()) {
              srcAudio = f;
              break;
            }
          }
          if (srcAudio == null) continue;

          final dstAudio = File('${_rootDir!.path}/audio/$audioName');
          if (!await dstAudio.exists()) {
            await dstAudio.parent.create(recursive: true);
            await srcAudio.copy(dstAudio.path);
          }

          String? dstCoverPath;
          if (dto.coverPath != null) {
            final coverName = dto.coverPath!.split(Platform.pathSeparator).last;
            for (final p in [
              dto.coverPath!,
              '${srcDl.path}/covers/$coverName',
            ]) {
              final cf = File(p);
              if (await cf.exists()) {
                final dstCover = File('${_rootDir!.path}/covers/$coverName');
                if (!await dstCover.exists()) {
                  await dstCover.parent.create(recursive: true);
                  await cf.copy(dstCover.path);
                }
                dstCoverPath = dstCover.path;
                break;
              }
            }
          }

          final lyricsName = '${_safeFileName(videoId)}.json';
          final srcLyrics = File('${srcDl.path}/lyrics/$lyricsName');
          if (await srcLyrics.exists()) {
            final dstLyrics = File('${_rootDir!.path}/lyrics/$lyricsName');
            if (!await dstLyrics.exists()) {
              await dstLyrics.parent.create(recursive: true);
              await srcLyrics.copy(dstLyrics.path);
            }
          }

          _index[videoId] = DownloadEntryDto(
            videoId: dto.videoId,
            audioPath: dstAudio.path,
            coverPath: dstCoverPath,
            durationMs: dto.durationMs,
            loudnessDb: dto.loudnessDb,
            track: dto.track,
            downloadedAt: dto.downloadedAt,
          );
          imported++;
        }
      } catch (_) {}
    }

    if (imported > 0) {
      await _saveIndex();
      await BackupDao.backupAll(reason: 'import_songs');
    }
    return imported;
  }

  Future<LyricsSetDto?> loadOfflineLyrics(String videoId) async {
    await init();
    final file = File('${_rootDir!.path}/lyrics/${_safeFileName(videoId)}.json');
    if (!await file.exists()) return null;
    try {
      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final set = LyricsSetDto.fromJson(map);
      return set.isEmpty ? null : set;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadIndex(Directory appDir) async {
    final file = File('${_rootDir!.path}/downloads.json');
    if (!await file.exists()) return;
    try {
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      _index = {};
      var relocatedAny = false;
      final legacyDownloads = '${appDir.path}/ytm_profiles/$_profileId/downloads';
      for (final entry in raw.entries) {
        final dto = DownloadEntryDto.fromJson(entry.value as Map<String, dynamic>);
        // Re-resolve audio/cover paths relative to current _rootDir or legacy
        // locations so backups/restores or container path changes never lose songs.
        var audioPath = dto.audioPath;
        if (!File(audioPath).existsSync()) {
          final fileName = audioPath.split(Platform.pathSeparator).last;
          for (final candidate in [
            '${_rootDir!.path}/audio/$fileName',
            '$legacyDownloads/audio/$fileName',
            if (Platform.isAndroid)
              '/storage/emulated/0/Music/Rynox/$_profileId/downloads/audio/$fileName',
          ]) {
            if (File(candidate).existsSync()) {
              audioPath = candidate;
              relocatedAny = true;
              break;
            }
          }
        }
        var coverPath = dto.coverPath;
        if (coverPath != null && !File(coverPath).existsSync()) {
          final fileName = coverPath.split(Platform.pathSeparator).last;
          for (final candidate in [
            '${_rootDir!.path}/covers/$fileName',
            '$legacyDownloads/covers/$fileName',
            if (Platform.isAndroid)
              '/storage/emulated/0/Music/Rynox/$_profileId/downloads/covers/$fileName',
          ]) {
            if (File(candidate).existsSync()) {
              coverPath = candidate;
              relocatedAny = true;
              break;
            }
          }
        }
        _index[entry.key] = DownloadEntryDto(
          videoId: dto.videoId,
          audioPath: audioPath,
          coverPath: coverPath,
          durationMs: dto.durationMs,
          loudnessDb: dto.loudnessDb,
          track: dto.track,
          downloadedAt: dto.downloadedAt,
        );
      }
      if (relocatedAny) {
        await _saveIndex();
      }
    } catch (_) {
      _index = {};
    }
  }

  Future<void> _saveIndex() async {
    final file = File('${_rootDir!.path}/downloads.json');
    final tmp = File('${_rootDir!.path}/downloads.json.tmp');
    final encoded = jsonEncode(_index.map((k, v) => MapEntry(k, v.toJson())));
    await tmp.writeAsString(encoded, flush: true);
    await tmp.rename(file.path);
  }

  static String _safeFileName(String s) =>
      s.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

  /// Deletes several downloads (audio, cover and lyrics) and saves the index
  /// once. Returns how many were removed.
  Future<int> deleteDownloads(Iterable<String> videoIds) async {
    await init();
    var removed = 0;
    for (final videoId in videoIds) {
      final entry = _index.remove(videoId);
      if (entry == null) continue;
      removed++;
      try {
        final af = File(entry.audioPath);
        if (await af.exists()) await af.delete();
        if (entry.coverPath != null) {
          final cf = File(entry.coverPath!);
          if (await cf.exists()) await cf.delete();
        }
        final lf = File('${_rootDir!.path}/lyrics/${_safeFileName(videoId)}.json');
        if (await lf.exists()) await lf.delete();
      } catch (_) {
        // A file we can't delete must not keep the song in the Library.
      }
    }
    if (removed > 0) {
      await _saveIndex();
      BackupDao.scheduleBackup(reason: 'delete_download');
    }
    return removed;
  }

}

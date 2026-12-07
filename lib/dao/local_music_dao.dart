import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../dto/track_dto.dart';

/// "Música local": the folders the user picked and the songs found in them
/// (`apolo/local_music`, see LocalMusicScanner.kt). The last scan is cached
/// in `local_music.json` so the list shows instantly on the next launch.
class LocalMusicDao {
  static const MethodChannel _channel = MethodChannel('apolo/local_music');
  static const String _fileName = 'local_music.json';

  /// Opens Android's folder picker. Returns the folder's path, or null.
  Future<String?> pickFolder() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('pickFolder');
    } catch (_) {
      return null;
    }
  }

  /// Lists every song under [folders] (subfolders included).
  Future<List<TrackDto>> scan(List<String> folders) async {
    if (!Platform.isAndroid || folders.isEmpty) return const [];
    final raw = await _channel.invokeMethod<List<Object?>>('scan', {'folders': folders});
    final tracks = <TrackDto>[];
    for (final e in raw ?? const []) {
      if (e is! Map) continue;
      final t = _fromScan(e);
      if (t != null) tracks.add(t);
    }
    return tracks;
  }

  static TrackDto? _fromScan(Map m) {
    final path = m['path'] as String?;
    if (path == null || path.isEmpty) return null;
    final artist = (m['artist'] as String?)?.trim();
    final album = (m['album'] as String?)?.trim();
    final art = m['art'] as String?;
    final ms = (m['durationMs'] as num?)?.toInt() ?? 0;
    final nr = (m['track'] as num?)?.toInt() ?? 0;
    return TrackDto(
      id: '${TrackDto.localPrefix}$path',
      title: ((m['title'] as String?) ?? '').trim().isEmpty
          ? path.split('/').last
          : (m['title'] as String).trim(),
      artists: [
        if (artist != null && artist.isNotEmpty) MediaLinkDto(name: artist),
      ],
      album: album != null && album.isNotEmpty ? MediaLinkDto(name: album) : null,
      durationSeconds: ms > 0 ? (ms / 1000).round() : null,
      thumbs: [
        if (art != null && art.isNotEmpty)
          ThumbDto(url: Uri.file(art).toString(), width: 512, height: 512),
      ],
      trackNr: nr > 0 ? nr : null,
    );
  }

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  Future<({List<String> folders, List<TrackDto> tracks, DateTime? scannedAt})> load() async {
    try {
      final f = await _file();
      if (await f.exists()) {
        final json = jsonDecode(await f.readAsString());
        if (json is Map) {
          return (
            folders: [
              for (final p in (json['folders'] as List? ?? const []))
                if (p is String) p,
            ],
            tracks: [
              for (final t in (json['tracks'] as List? ?? const []))
                if (t is Map<String, dynamic>) TrackDto.fromJson(t),
            ],
            scannedAt: DateTime.tryParse(json['scanned_at'] as String? ?? ''),
          );
        }
      }
    } catch (_) {}
    return (folders: const <String>[], tracks: const <TrackDto>[], scannedAt: null);
  }

  Future<void> save(List<String> folders, List<TrackDto> tracks, DateTime? scannedAt) async {
    try {
      final f = await _file();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'folders': folders,
          'scanned_at': scannedAt?.toIso8601String(),
          'tracks': tracks.map((t) => t.toJson()).toList(),
        }),
        flush: true,
      );
      await tmp.rename(f.path);
    } catch (_) {}
  }
}

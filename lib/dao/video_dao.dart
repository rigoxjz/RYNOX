import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../dto/stream_dto.dart';
import '../dto/video_dto.dart';
import 'backup_dao.dart';
import 'innertube_dao.dart';
import 'mp4_muxer.dart';
import 'storage_access_dao.dart';
import 'stream_dao.dart';

/// Thrown when the user cancels a video download.
class VideoDownloadCancelled implements Exception {
  const VideoDownloadCancelled();
}

/// Videos section: YouTube search and watch page (InnerTube WEB client on
/// www.youtube.com, not YouTube Music), plus the profile's saved videos,
/// favorites and watch history in `<music>/<profile>/downloads/videos/`.
class VideoDao {
  static const String _origin = 'https://www.youtube.com';
  static const String _webVersion = '2.20261210.10.00';
  static const String _searchVideosOnly = 'EgIQAQ%3D%3D';
  static const int _chunkSize = 512 * 1024;
  static const int _parallelChunks = 4;
  static const int _historyMax = 40;
  static const int _searchesMax = 12;

  final InnerTubeDao _api;
  final StreamDao _streams;
  final http.Client _http;

  Directory? _dir;
  String _profileId = 'default';
  bool _initialized = false;

  final Map<String, SavedVideoDto> _saved = {};
  final List<VideoDto> _favorites = [];
  final List<VideoDto> _history = [];
  final List<String> _searches = [];

  VideoDao(this._api, this._streams) : _http = _api.httpClient;

  // ---------------------------------------------------------------- storage

  Future<void> init({String? profileId}) async {
    final target = _safe(profileId ?? _profileId);
    if (_initialized && target == _profileId) return;
    _profileId = target;
    _saved.clear();
    _favorites.clear();
    _history.clear();
    _searches.clear();
    final base = await BackupDao.resolveMusicBaseDir();
    _dir = Directory('${base.path}/$_profileId/downloads/videos');
    await Directory('${_dir!.path}/thumbs').create(recursive: true);
    unawaited(
      StorageAccessDao.hideFromGallery(Directory('${_dir!.path}/thumbs')),
    );
    await _load();
    _initialized = true;
  }

  Future<void> switchProfile(String profileId) async {
    if (_initialized && _safe(profileId) == _profileId) return;
    _initialized = false;
    await init(profileId: profileId);
  }

  List<SavedVideoDto> get saved =>
      _saved.values.where((s) => File(pathOf(s)).existsSync()).toList()
        ..sort((a, b) => b.savedAt.compareTo(a.savedAt));

  List<VideoDto> get favorites => List.unmodifiable(_favorites);
  List<VideoDto> get history => List.unmodifiable(_history);

  /// What was searched in Videos, newest first.
  List<String> get searches => List.unmodifiable(_searches);

  Future<void> addSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    await init();
    _searches.removeWhere((s) => s.toLowerCase() == q.toLowerCase());
    _searches.insert(0, q);
    if (_searches.length > _searchesMax) _searches.removeLast();
    await _save();
  }

  Future<void> removeSearch(String query) async {
    await init();
    _searches.remove(query);
    await _save();
  }

  Future<void> clearSearches() async {
    await init();
    _searches.clear();
    await _save();
  }

  SavedVideoDto? savedEntry(String id) {
    final s = _saved[id];
    return s != null && File(pathOf(s)).existsSync() ? s : null;
  }

  String pathOf(SavedVideoDto s) => '${_dir!.path}/${s.fileName}';

  String? thumbPathOf(SavedVideoDto s) => s.thumbFileName == null
      ? null
      : '${_dir!.path}/thumbs/${s.thumbFileName}';

  bool isFavorite(String id) => _favorites.any((v) => v.id == id);

  Future<void> setFavorite(VideoDto video, bool favorite) async {
    await init();
    _favorites.removeWhere((v) => v.id == video.id);
    if (favorite) _favorites.insert(0, video);
    await _save();
  }

  Future<void> addToHistory(VideoDto video) async {
    await init();
    _history.removeWhere((v) => v.id == video.id);
    _history.insert(0, video);
    if (_history.length > _historyMax) _history.removeLast();
    await _save();
  }

  Future<void> clearHistory() async {
    await init();
    _history.clear();
    await _save();
  }

  Future<void> deleteSaved(String id) async {
    await init();
    final s = _saved.remove(id);
    if (s == null) return;
    for (final path in [pathOf(s), thumbPathOf(s)]) {
      if (path == null) continue;
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    await _save();
  }

  Future<void> _load() async {
    final file = File('${_dir!.path}/videos.json');
    if (!await file.exists()) return;
    try {
      final raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      for (final e in (raw['saved'] as List<dynamic>? ?? const [])) {
        final s = SavedVideoDto.fromJson(e as Map<String, dynamic>);
        _saved[s.video.id] = s;
      }
      _favorites.addAll([
        for (final e in (raw['favorites'] as List<dynamic>? ?? const []))
          VideoDto.fromJson(e as Map<String, dynamic>),
      ]);
      _history.addAll([
        for (final e in (raw['history'] as List<dynamic>? ?? const []))
          VideoDto.fromJson(e as Map<String, dynamic>),
      ]);
      _searches.addAll([
        for (final e in (raw['searches'] as List<dynamic>? ?? const []))
          if (e is String && e.isNotEmpty) e,
      ]);
    } catch (_) {}
  }

  Future<void> _save() async {
    final file = File('${_dir!.path}/videos.json');
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode({
        'saved': [for (final s in _saved.values) s.toJson()],
        'favorites': [for (final v in _favorites) v.toJson()],
        'history': [for (final v in _history) v.toJson()],
        'searches': _searches,
      }),
      flush: true,
    );
    await tmp.rename(file.path);
  }

  // ------------------------------------------------------------- YouTube API

  /// YouTube's own autocomplete for [query] (what people search on
  /// YouTube, not YouTube Music).
  Future<List<String>> suggest(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final uri = Uri.https(
      'suggestqueries-clients6.youtube.com',
      '/complete/search',
      {'client': 'youtube', 'ds': 'yt', 'hl': _api.hl, 'gl': _api.gl, 'q': q},
    );
    final resp = await _http
        .get(uri, headers: {'User-Agent': InnerTubeDao.webUserAgent})
        .timeout(const Duration(seconds: 6));
    if (resp.statusCode != 200) return const [];
    // JSONP: window.google.ac.h(["query",[["text",0,[…]],…],{…}])
    final body = utf8.decode(resp.bodyBytes, allowMalformed: true);
    final start = body.indexOf('(');
    final end = body.lastIndexOf(')');
    if (start < 0 || end <= start) return const [];
    final data = jsonDecode(body.substring(start + 1, end));
    if (data is! List || data.length < 2 || data[1] is! List) return const [];
    return [
      for (final item in data[1] as List)
        if (item is List && item.isNotEmpty && item[0] is String)
          item[0] as String,
    ];
  }

  /// Videos for [query] (no shorts, channels or live streams) and the token
  /// for the next page.
  Future<({List<VideoDto> items, String? continuation})> search(
    String query, {
    String? continuation,
  }) async {
    final json = await _call(
      'search',
      continuation != null
          ? {'continuation': continuation}
          : {'query': query, 'params': _searchVideosOnly},
    );
    final items = <VideoDto>[];
    final seen = <String>{};
    for (final r in _findAll(json, 'videoRenderer')) {
      final v = _fromVideoRenderer(r);
      if (v != null && seen.add(v.id)) items.add(v);
    }
    // Only the results' own "load more" item: the filter chips in the
    // header carry continuation tokens too.
    String? next;
    for (final c in _findAll(json, 'continuationItemRenderer')) {
      final token = c['continuationEndpoint']?['continuationCommand']?['token'];
      if (token is String && token.isNotEmpty) next = token;
    }
    return (items: items, continuation: next);
  }

  /// Watch page of [videoId]: title, channel, description and up next.
  Future<VideoDetailsDto> details(String videoId, {VideoDto? known}) async {
    final json = await _call('next', {'videoId': videoId});
    final primary =
        _findAll(json, 'videoPrimaryInfoRenderer').firstOrNull ?? const {};
    final secondary =
        _findAll(json, 'videoSecondaryInfoRenderer').firstOrNull ?? const {};
    final owner = (secondary['owner'] as Map?)?['videoOwnerRenderer'] as Map?;
    final ownerRun = ((owner?['title'] as Map?)?['runs'] as List?)?.firstOrNull;

    final video = VideoDto(
      id: videoId,
      title: _text(primary['title']) ?? known?.title ?? '',
      channel: _text(owner?['title']) ?? known?.channel ?? '',
      channelId: _browseId(ownerRun) ?? known?.channelId,
      durationSeconds: known?.durationSeconds,
      views:
          _text(
            (primary['viewCount']
                as Map?)?['videoViewCountRenderer']?['shortViewCount'],
          ) ??
          known?.views,
      published:
          _text(primary['relativeDateText']) ??
          _text(primary['dateText']) ??
          known?.published,
    );

    final related = <VideoDto>[];
    final seen = <String>{videoId};
    for (final l in _findAll(json, 'lockupViewModel')) {
      final v = _fromLockup(l);
      if (v != null && seen.add(v.id)) related.add(v);
    }
    for (final r in _findAll(json, 'compactVideoRenderer')) {
      final v = _fromVideoRenderer(r);
      if (v != null && seen.add(v.id)) related.add(v);
    }

    return VideoDetailsDto(
      video: video,
      description:
          ((secondary['attributedDescription'] as Map?)?['content']
              as String?) ??
          '',
      subscribers: _text(owner?['subscriberCountText']),
      related: related,
    );
  }

  Future<Map<String, dynamic>> _call(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final visitor = await _api.getVisitorData();
    final payload = {
      ...body,
      'context': {
        'client': {
          'clientName': 'WEB',
          'clientVersion': _webVersion,
          'hl': _api.hl,
          'gl': _api.gl,
          'visitorData': visitor,
        },
      },
    };
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final resp = await _http
            .post(
              Uri.parse('$_origin/youtubei/v1/$endpoint?prettyPrint=false'),
              headers: {
                'User-Agent': InnerTubeDao.webUserAgent,
                'X-YouTube-Client-Name': '1',
                'X-YouTube-Client-Version': _webVersion,
                'X-Goog-Visitor-Id': visitor,
                'Origin': _origin,
                'Cookie': InnerTubeDao.consentCookie,
                'Content-Type': 'application/json',
              },
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 15));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          return jsonDecode(resp.body) as Map<String, dynamic>;
        }
        lastError = InnerTubeHttpException(resp.statusCode, '');
        if (resp.statusCode < 500 && resp.statusCode != 429) break;
      } catch (e) {
        lastError = e;
      }
      await Future<void>.delayed(Duration(milliseconds: 600 * (attempt + 1)));
    }
    throw lastError ?? Exception('YouTube no respondió');
  }

  static VideoDto? _fromVideoRenderer(Map<String, dynamic> r) {
    final id = r['videoId'] as String?;
    final length = _text(r['lengthText']);
    // No length = live stream or premiere: nothing to save.
    if (id == null || length == null) return null;
    final ownerRun =
        ((r['ownerText'] ?? r['shortBylineText'] ?? r['longBylineText'])
                as Map?)?['runs']
            as List?;
    return VideoDto(
      id: id,
      title: _text(r['title']) ?? '',
      channel: _text((ownerRun?.firstOrNull as Map?)) ?? '',
      channelId: _browseId(ownerRun?.firstOrNull),
      durationSeconds: _parseDuration(length),
      views: _text(r['shortViewCountText']) ?? _text(r['viewCountText']),
      published: _text(r['publishedTimeText']),
    );
  }

  static VideoDto? _fromLockup(Map<String, dynamic> l) {
    if (l['contentType'] != 'LOCKUP_CONTENT_TYPE_VIDEO') return null;
    final id = l['contentId'] as String?;
    if (id == null) return null;
    String? duration;
    for (final b in _findAll(l['contentImage'], 'thumbnailBadgeViewModel')) {
      final t = b['text'];
      if (t is String && RegExp(r'^\d+(:\d+)+$').hasMatch(t)) duration = t;
    }
    if (duration == null) return null;
    final md = l['metadata']?['lockupMetadataViewModel'] as Map?;
    final rows =
        (md?['metadata']?['contentMetadataViewModel']?['metadataRows']
            as List?) ??
        const [];
    List<String> parts(int i) => i < rows.length
        ? [
            for (final p
                in ((rows[i] as Map)['metadataParts'] as List? ?? const []))
              if ((p as Map)['text']?['content'] is String)
                p['text']['content'] as String,
          ]
        : const [];
    final stats = parts(1);
    final views = stats.firstOrNull;
    return VideoDto(
      id: id,
      title: (md?['title']?['content'] as String?) ?? '',
      channel: parts(0).firstOrNull ?? '',
      durationSeconds: _parseDuration(duration),
      views: views == null
          ? null
          : (views.contains(RegExp('[a-zA-Z]')) ? views : '$views vistas'),
      published: stats.length > 1 ? stats[1] : null,
    );
  }

  static String? _text(Object? o) {
    if (o is! Map) return null;
    final simple = o['simpleText'];
    if (simple is String) return simple;
    final runs = o['runs'];
    if (runs is List) {
      final s = runs.map((r) => (r as Map)['text'] ?? '').join();
      return s.isEmpty ? null : s;
    }
    final text = o['text'];
    if (text is String) return text;
    final content = o['content'];
    return content is String ? content : null;
  }

  static String? _browseId(Object? run) =>
      ((run as Map?)?['navigationEndpoint']
              as Map?)?['browseEndpoint']?['browseId']
          as String?;

  static int? _parseDuration(String text) {
    var total = 0;
    for (final part in text.trim().split(':')) {
      final n = int.tryParse(part);
      if (n == null) return null;
      total = total * 60 + n;
    }
    return total;
  }

  static List<Map<String, dynamic>> _findAll(Object? node, String key) {
    final out = <Map<String, dynamic>>[];
    void walk(Object? o) {
      if (o is Map) {
        for (final e in o.entries) {
          if (e.key == key && e.value is Map<String, dynamic>) {
            out.add(e.value as Map<String, dynamic>);
          } else {
            walk(e.value);
          }
        }
      } else if (o is List) {
        o.forEach(walk);
      }
    }

    walk(node);
    return out;
  }

  // -------------------------------------------------------------- downloads

  /// Saves [video] on the phone: H.264 video (up to 720p or 360p) and AAC
  /// audio joined by [Mp4Muxer]; when that's not offered, or fails, YouTube's
  /// own 360p MP4. [onProgress] gets 0..1 and a short step label.
  Future<SavedVideoDto> download(
    VideoDto video,
    VideoQuality quality, {
    required void Function(double progress, String stage) onProgress,
    required bool Function() isCancelled,
  }) async {
    await init();
    final existing = savedEntry(video.id);
    if (existing != null && existing.quality == quality) return existing;

    final id = _safe(video.id);
    final out = File('${_dir!.path}/$id.mp4');
    final part = File('${out.path}.part');
    var used = await _downloadJoined(
      video,
      part,
      quality.height,
      onProgress,
      isCancelled,
    );
    if (used == null) {
      used = VideoQuality.light;
      onProgress(0, 'Buscando video');
      final muxed = await _streams.resolveMuxedVideo(video.id);
      if (muxed == null) {
        throw Exception('YouTube no deja descargar este video');
      }
      await _downloadToFile(
        muxed,
        part,
        isCancelled: isCancelled,
        onProgress: (p) => onProgress(p * 0.95, 'Descargando video'),
      );
    }
    if (await out.exists()) await out.delete();
    await part.rename(out.path);

    onProgress(0.97, 'Guardando');
    final thumb = await _saveThumb(video, id);
    final entry = SavedVideoDto(
      video: video,
      fileName: '$id.mp4',
      thumbFileName: thumb,
      quality: used,
      sizeBytes: await out.length(),
      savedAt: DateTime.now(),
    );
    _saved[video.id] = entry;
    await _save();
    onProgress(1, 'Listo');
    return entry;
  }

  /// Downloads video and audio apart and joins them into [part]. Returns
  /// the quality it got, or null when YouTube doesn't offer the pair.
  Future<VideoQuality?> _downloadJoined(
    VideoDto video,
    File part,
    int maxHeight,
    void Function(double, String) onProgress,
    bool Function() isCancelled,
  ) async {
    onProgress(0, 'Buscando video');
    ({ResolvedAudioDto video, ResolvedAudioDto audio})? sources;
    try {
      sources = await _streams.resolveVideoDownload(
        video.id,
        maxHeight: maxHeight,
      );
    } catch (_) {
      return null;
    }
    if (sources == null) return null;

    final tmpDir = Directory('${_dir!.path}/.tmp');
    await tmpDir.create(recursive: true);
    // Half-downloaded parts must not show up in the gallery.
    unawaited(StorageAccessDao.hideFromGallery(tmpDir));
    final id = _safe(video.id);
    final vFile = File('${tmpDir.path}/$id.video.mp4');
    final aFile = File('${tmpDir.path}/$id.audio.m4a');
    final total = sources.video.sizeBytes + sources.audio.sizeBytes;
    final vShare = sources.video.sizeBytes / total;
    try {
      await _downloadToFile(
        sources.video,
        vFile,
        isCancelled: isCancelled,
        onProgress: (p) => onProgress(p * vShare * 0.92, 'Descargando video'),
      );
      await _downloadToFile(
        sources.audio,
        aFile,
        isCancelled: isCancelled,
        onProgress: (p) =>
            onProgress((vShare + p * (1 - vShare)) * 0.92, 'Descargando audio'),
      );
      if (isCancelled()) throw const VideoDownloadCancelled();
      onProgress(0.93, 'Uniendo audio y video');
      await Mp4Muxer.mux(
        videoPath: vFile.path,
        audioPath: aFile.path,
        outPath: part.path,
      );
      // 136 = 720p and up (137 = 1080p).
      return (sources.video.itag ?? 0) >= 136 && sources.video.itag != 160
          ? VideoQuality.hd
          : VideoQuality.light;
    } on VideoDownloadCancelled {
      rethrow;
    } catch (_) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      return null;
    } finally {
      for (final f in [vFile, aFile]) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  /// Downloads [stream] into [file] in `&range=` chunks, a few at a time
  /// (one long GET gets throttled by YouTube).
  Future<void> _downloadToFile(
    ResolvedAudioDto stream,
    File file, {
    required bool Function() isCancelled,
    required void Function(double) onProgress,
  }) async {
    final total = stream.sizeBytes;
    if (total <= 0) throw Exception('Tamaño del video desconocido');
    final raf = await file.open(mode: FileMode.write);
    final source = RenewingStream(stream);
    var next = 0;
    var received = 0;
    var writes = Future<void>.value();
    var aborted = false;
    try {
      Future<void> worker() async {
        try {
          while (!aborted) {
            if (isCancelled()) throw const VideoDownloadCancelled();
            final start = next;
            if (start >= total) return;
            final end = math.min(start + _chunkSize, total) - 1;
            next = end + 1;
            final bytes = await _streams.fetchRenewing(source, start, end);
            if (aborted) return;
            if (bytes.length != end - start + 1) {
              throw Exception('Bloque incompleto del video');
            }
            // One write at a time: RandomAccessFile has a single position.
            writes = writes.then((_) async {
              await raf.setPosition(start);
              await raf.writeFrom(bytes);
            });
            await writes;
            received += bytes.length;
            onProgress(received / total);
          }
        } catch (_) {
          aborted = true;
          rethrow;
        }
      }

      await Future.wait([for (var i = 0; i < _parallelChunks; i++) worker()]);
      await writes;
    } catch (_) {
      await raf.close();
      try {
        await file.delete();
      } catch (_) {}
      rethrow;
    }
    await raf.close();
  }

  Future<String?> _saveThumb(VideoDto video, String id) async {
    for (final url in [video.bigThumbUrl, video.thumbUrl]) {
      try {
        final resp = await _http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 15));
        // maxresdefault answers 404 for videos without an HD thumbnail.
        if (resp.statusCode != 200 || resp.bodyBytes.length < 2000) continue;
        final name = '$id.jpg';
        await File('${_dir!.path}/thumbs/$name')
            .writeAsBytes(resp.bodyBytes, flush: true);
        return name;
      } catch (_) {}
    }
    return null;
  }

  static String _safe(String s) => s.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
}

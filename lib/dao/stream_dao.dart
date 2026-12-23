import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../dto/stream_dto.dart';
import '../dto/track_dto.dart';
import '../dto/video_dto.dart';
import 'innertube_dao.dart';

/// Direct InnerTube `/player` DAO using VISIONOS client (ported from ytm-rs/src/innertube.rs).
/// Returns plain (unciphered) audio URLs and HLS audio playlists without requiring a PO token.
class StreamDao {
  static const String visionOsUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
      '(KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  final InnerTubeDao _api;
  final http.Client _http;

  StreamDao(this._api, {http.Client? client})
      : _http = client ?? _api.httpClient;

  /// Song search used to find another upload of an age-restricted track
  /// (wired to `YtmDao.searchTracks` in main).
  Future<List<TrackDto>> Function(String query)? substituteSearch;

  /// InnerTube clients tried in order. VISIONOS is the main one (also gives
  /// HLS); IOS and ANDROID_VR return plain URLs too and are used when YouTube
  /// answers VISIONOS with "Sign in to confirm you're not a bot".
  static const List<_YtClient> _clients = [
    _YtClient(
      name: 'VISIONOS',
      id: '101',
      version: '1.02',
      userAgent: visionOsUa,
      extra: {
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice17,1',
        'osName': 'visionOS',
        'osVersion': '26.5.23O471',
      },
    ),
    _YtClient(
      name: 'IOS',
      id: '5',
      version: '20.10.4',
      userAgent:
          'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
      extra: {
        'deviceMake': 'Apple',
        'deviceModel': 'iPhone16,2',
        'osName': 'iPhone',
        'osVersion': '18.3.2.22D82',
      },
    ),
    _YtClient(
      name: 'ANDROID_VR',
      id: '28',
      version: '1.62.27',
      userAgent:
          'com.google.android.apps.youtube.vr.oculus/1.62.27 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
      extra: {
        'deviceMake': 'Oculus',
        'deviceModel': 'Quest 3',
        'androidSdkVersion': 32,
        'osName': 'Android',
        'osVersion': '12L',
      },
    ),
  ];

  /// Resolves the highest-quality audio stream for [videoId].
  /// Prefers 256k AAC (141) -> 160k Opus (251) -> 128k AAC (140) when streaming,
  /// and 256k AAC (141) -> 128k AAC (140) -> 160k Opus (251) for `.m4a` downloads.
  /// Avoids low-bitrate 48k HE-AAC (139) unless no higher-quality stream exists.
  ///
  /// [skipClients] lets a caller retry with a different client than the one
  /// whose stream just failed to play.
  ///
  /// When YouTube asks to confirm the age (no anonymous client can play it)
  /// and [track] is given, another upload of the same song is looked up and
  /// its audio is returned instead.
  Future<ResolvedAudioDto> resolveAudio(
    String videoId, {
    bool preferOpus = false,
    bool preferHls = false,
    Set<String> skipClients = const {},
    TrackDto? track,
    StreamQuality quality = StreamQuality.high,
  }) async {
    try {
      return await _resolveAudio(videoId,
          preferOpus: preferOpus,
          preferHls: preferHls,
          skipClients: skipClients,
          quality: quality);
    } on StreamRefusedException catch (e, st) {
      if (!e.isAgeGate || track == null) rethrow;
      final sub = await _resolveSubstitute(track,
          preferOpus: preferOpus, preferHls: preferHls, quality: quality);
      if (sub == null) Error.throwWithStackTrace(e, st);
      return sub;
    }
  }

  /// Tries up to three other uploads of [track] (same title and artist,
  /// similar length) and returns the first one that resolves.
  Future<ResolvedAudioDto?> _resolveSubstitute(
    TrackDto track, {
    required bool preferOpus,
    required bool preferHls,
    StreamQuality quality = StreamQuality.high,
  }) async {
    final search = substituteSearch;
    if (search == null) return null;
    final artist = track.artists.isNotEmpty ? track.artists.first.name : '';
    List<TrackDto> found;
    try {
      found = await search('${track.title} $artist'.trim());
    } catch (_) {
      return null;
    }
    final wantTitle = _norm(track.title);
    final wantArtist = _norm(artist);
    if (wantTitle.isEmpty) return null;
    final candidates = found.where((t) {
      if (t.id == track.id || t.isLocal) return false;
      final title = _norm(t.title);
      if (!(title.contains(wantTitle) || wantTitle.contains(title))) {
        return false;
      }
      if (wantArtist.isNotEmpty &&
          !t.artists.any((a) {
            final n = _norm(a.name);
            return n.contains(wantArtist) || wantArtist.contains(n);
          })) {
        return false;
      }
      final a = track.durationSeconds, b = t.durationSeconds;
      if (a != null && a > 0 && b != null && b > 0 && (a - b).abs() > 10) {
        return false;
      }
      return true;
    }).take(3);

    for (final c in candidates) {
      try {
        return await _resolveAudio(c.id,
            preferOpus: preferOpus, preferHls: preferHls, quality: quality);
      } catch (_) {}
    }
    return null;
  }

  static String _norm(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  Future<ResolvedAudioDto> _resolveAudio(
    String videoId, {
    required bool preferOpus,
    required bool preferHls,
    Set<String> skipClients = const {},
    StreamQuality quality = StreamQuality.high,
  }) async {
    final (resp, client) = await _playerWithFallback(videoId, skipClients);

    if (preferHls) {
      final hls = await _extractHlsAudio(resp, client);
      if (hls != null) return hls;
    }

    final progressive =
        _extractProgressiveAudio(resp, client,
            preferOpus: preferOpus, quality: quality);
    if (progressive != null) {
      // Quick probe of first 16 KiB to ensure googlevideo doesn't return 403 on this network
      if (await probeProgressive(progressive)) {
        return progressive;
      }
    }

    final hlsFallback = await _extractHlsAudio(resp, client);
    if (hlsFallback != null) return hlsFallback;

    if (progressive != null) return progressive;
    throw Exception('No se encontró stream de audio para $videoId');
  }

  /// Low-resolution, video-only MP4 (H.264, up to 360p) of [videoId] for
  /// the Canvas behind Now Playing: a few hundred kbps, no sound.
  Future<ResolvedAudioDto?> resolveCanvasVideo(
    String videoId, {
    bool highQuality = false,
  }) async {
    final (resp, client) = await _playerWithFallback(videoId, const {});
    final streaming = resp['streamingData'] as Map<String, dynamic>?;
    final formats = (streaming?['adaptiveFormats'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .where((f) {
          final url = f['url'] as String?;
          final mime = (f['mimeType'] as String? ?? '').toLowerCase();
          return url != null &&
              url.isNotEmpty &&
              mime.startsWith('video/mp4') &&
              mime.contains('avc1');
        })
        .toList();
    // Wi-Fi: 720p, then 480p; mobile data: 480p. 360p/240p as last resort.
    final itags = highQuality
        ? const [136, 135, 134, 133]
        : const [135, 134, 133];
    for (final itag in itags) {
      for (final f in formats) {
        if ((f['itag'] as num?)?.toInt() != itag) continue;
        final stream = ResolvedAudioDto(
          sourceType: AudioSourceType.visionOsProgressive,
          urlOrPath: f['url'] as String,
          headers: {'User-Agent': client.userAgent},
          sizeBytes: int.tryParse('${f['contentLength'] ?? ''}') ?? 0,
          durationMs: int.tryParse('${f['approxDurationMs'] ?? ''}') ?? 0,
          itag: itag,
          client: client.name,
          videoId: videoId,
          mimeType: 'video/mp4',
        );
        if (stream.sizeBytes > 0 && await probeProgressive(stream)) {
          return stream;
        }
      }
    }
    return null;
  }

  /// What the Videos player opens for [videoId]: YouTube's HLS manifest
  /// (picture and sound together, adapting up to 1080p to the connection),
  /// or the 360p MP4 with sound when no client offers HLS.
  Future<VideoSourceDto> resolveVideoPlayback(String videoId) async {
    Object? error;
    try {
      // Only VISIONOS and IOS return an HLS manifest.
      final (resp, client) =
          await _playerWithFallback(videoId, const {'ANDROID_VR'});
      final hls = resp['streamingData']?['hlsManifestUrl'] as String?;
      if (hls != null && hls.isNotEmpty) {
        return VideoSourceDto(
          url: hls,
          headers: {'User-Agent': client.userAgent},
          isHls: true,
        );
      }
    } catch (e) {
      error = e;
    }
    final muxed = await resolveMuxedVideo(videoId);
    if (muxed != null) {
      return VideoSourceDto(url: muxed.urlOrPath, headers: muxed.headers);
    }
    throw error ?? Exception('No se encontró el video $videoId');
  }

  /// YouTube's 360p MP4 with sound (itag 18). Only ANDROID_VR still gets it.
  Future<ResolvedAudioDto?> resolveMuxedVideo(String videoId) async {
    final client = _clients.firstWhere((c) => c.name == 'ANDROID_VR');
    Map<String, dynamic> resp;
    try {
      resp = await _player(videoId, await _api.getVisitorData(), client);
    } catch (_) {
      return null;
    }
    final formats = (resp['streamingData']?['formats'] as List<dynamic>? ??
            const [])
        .whereType<Map<String, dynamic>>();
    for (final f in formats) {
      final url = f['url'] as String?;
      if ((f['itag'] as num?)?.toInt() != 18 || url == null) continue;
      // Muxed formats come without contentLength: ask the CDN.
      var size = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
      if (size <= 0) {
        try {
          final head = await _http
              .head(Uri.parse(url), headers: {'User-Agent': client.userAgent})
              .timeout(const Duration(seconds: 10));
          size = int.tryParse(head.headers['content-length'] ?? '') ?? 0;
        } catch (_) {}
      }
      final stream = ResolvedAudioDto(
        sourceType: AudioSourceType.visionOsProgressive,
        urlOrPath: url,
        headers: {'User-Agent': client.userAgent},
        sizeBytes: size,
        durationMs: int.tryParse('${f['approxDurationMs'] ?? ''}') ?? 0,
        itag: 18,
        client: client.name,
        videoId: videoId,
        mimeType: 'video/mp4',
      );
      if (await probeProgressive(stream)) return stream;
    }
    return null;
  }

  /// The two files an HD download joins: the best H.264 video up to
  /// [maxHeight] and the AAC audio. Null when either is missing.
  Future<({ResolvedAudioDto video, ResolvedAudioDto audio})?>
      resolveVideoDownload(String videoId, {int maxHeight = 720}) async {
    final (resp, client) = await _playerWithFallback(videoId, const {});
    final formats = (resp['streamingData']?['adaptiveFormats']
                as List<dynamic>? ??
            const [])
        .whereType<Map<String, dynamic>>()
        .where((f) => (f['url'] as String?)?.isNotEmpty ?? false)
        .toList();

    ResolvedAudioDto? pick(List<int> itags, String mime) {
      for (final itag in itags) {
        for (final f in formats) {
          if ((f['itag'] as num?)?.toInt() != itag) continue;
          if (itag == 140 || itag == 141) {
            // Original audio track first (dubbed videos have several).
            final track = f['audioTrack'] as Map<String, dynamic>?;
            if (track != null && track['audioIsDefault'] != true) continue;
          }
          return ResolvedAudioDto(
            sourceType: AudioSourceType.visionOsProgressive,
            urlOrPath: f['url'] as String,
            headers: {'User-Agent': client.userAgent},
            sizeBytes: int.tryParse('${f['contentLength'] ?? ''}') ?? 0,
            durationMs: int.tryParse('${f['approxDurationMs'] ?? ''}') ?? 0,
            itag: itag,
            client: client.name,
            videoId: videoId,
            mimeType: mime,
          );
        }
      }
      return null;
    }

    // H.264 only: every phone decodes it in hardware (AV1/VP9 do not).
    const videoItags = {1080: 137, 720: 136, 480: 135, 360: 134, 240: 133};
    final wanted = [
      for (final e in videoItags.entries)
        if (e.key <= maxHeight) e.value,
    ];
    final video = pick(wanted, 'video/mp4');
    final audio = pick(const [140, 141], 'audio/mp4') ??
        _extractProgressiveAudio(resp, client, preferOpus: false);
    if (video == null || audio == null || audio.isOpus) return null;
    if (video.sizeBytes <= 0 || audio.sizeBytes <= 0) return null;
    if (!await probeProgressive(video) || !await probeProgressive(audio)) {
      return null;
    }
    return (video: video, audio: audio);
  }

  /// Resolves specifically the HLS audio rendition (itag 234, AAC-LC) when a network
  /// throttles or cuts progressive googlevideo URLs at 1 MiB.
  Future<ResolvedAudioDto> resolveHlsAudio(String videoId) async {
    // Only VISIONOS and IOS return an HLS manifest.
    final (resp, client) =
        await _playerWithFallback(videoId, const {'ANDROID_VR'});
    final hls = await _extractHlsAudio(resp, client);
    if (hls == null) {
      throw Exception('No hay manifiesto HLS disponible para $videoId');
    }
    return hls;
  }

  /// Calls `/player` with each client in turn until one returns a playable
  /// response. A refusal (bot check, region block...) moves to the next
  /// client; a transport error is retried once with fresh visitorData.
  Future<(Map<String, dynamic>, _YtClient)> _playerWithFallback(
    String videoId,
    Set<String> skipClients,
  ) async {
    final clients =
        _clients.where((c) => !skipClients.contains(c.name)).toList();
    if (clients.isEmpty) clients.add(_clients.first);

    Object? firstError;
    StackTrace? firstStack;
    var freshTried = false;
    for (final client in clients) {
      try {
        final vd = await _api.getVisitorData();
        return (await _player(videoId, vd, client), client);
      } on StreamRefusedException catch (e, st) {
        firstError ??= e;
        firstStack ??= st;
      } catch (e, st) {
        firstError ??= e;
        firstStack ??= st;
        if (!freshTried) {
          // Retry once with a fresh visitorData (as ytm-rs does).
          freshTried = true;
          try {
            final vd = await _api.getVisitorData(fresh: true);
            return (await _player(videoId, vd, client), client);
          } catch (_) {}
        }
      }
    }

    // Every client refused with the bot check: a new visitorData sometimes
    // clears it.
    if (!freshTried &&
        firstError is StreamRefusedException &&
        firstError.isBotCheck) {
      try {
        final vd = await _api.getVisitorData(fresh: true);
        return (await _player(videoId, vd, clients.first), clients.first);
      } catch (_) {}
    }
    Error.throwWithStackTrace(firstError!, firstStack!);
  }

  /// Verifies that a progressive googlevideo URL accepts `&range=0-16383`.
  Future<bool> probeProgressive(ResolvedAudioDto stream) async {
    try {
      final res = await fetchRangeChunk(
        stream.urlOrPath,
        0,
        16383,
        headers: stream.headers,
        maxAttempts: 2,
      );
      return res.bytes.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Fetches byte range `[start, end]` from a googlevideo URL using `&range=start-end`
  /// with automatic retries and `secondHostUrl` CDN fallback (ported from ytm-rs/src/stream.rs).
  Future<({Uint8List bytes, String usedUrl})> fetchRangeChunk(
    String url,
    int start,
    int end, {
    Map<String, String> headers = const {'User-Agent': visionOsUa},
    int maxAttempts = 4,
  }) async {
    var currentUrl = url;
    var switchedHost = false;
    Object? lastErr;

    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final rangedUrl = '$currentUrl&range=$start-$end';
      try {
        final resp = await _http
            .get(Uri.parse(rangedUrl), headers: headers)
            .timeout(const Duration(seconds: 20));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          return (bytes: resp.bodyBytes, usedUrl: currentUrl);
        }
        lastErr = Exception('HTTP ${resp.statusCode}');
        if (resp.statusCode == 403) {
          throw lastErr;
        }
      } catch (e) {
        lastErr = e;
        if (e.toString().contains('HTTP 403')) rethrow;
        if (!switchedHost) {
          final alt = secondHostUrl(currentUrl);
          if (alt != null) {
            currentUrl = alt;
            switchedHost = true;
            continue;
          }
        }
      }
      await Future<void>.delayed(Duration(milliseconds: 350 * (attempt + 1)));
    }
    throw lastErr ?? Exception('Error descargando bloque $start-$end');
  }

  /// Reads bytes [start]..[end] of [stream] like [fetchRangeChunk]. When
  /// googlevideo answers 403 (YouTube limits some visitorData to the first
  /// ~1 MB of every stream), gets a new visitorData and the same format's URL
  /// again, and retries. [stream] keeps the URL that last worked, so readers
  /// running in parallel share one renewal.
  Future<Uint8List> fetchRenewing(
    RenewingStream stream,
    int start,
    int end,
  ) async {
    for (var attempt = 0;; attempt++) {
      final url = stream.url;
      try {
        final res = await fetchRangeChunk(
          url,
          start,
          end,
          headers: stream.headers,
        );
        if (stream.url == url) stream.url = res.usedUrl;
        return res.bytes;
      } catch (e) {
        if (attempt >= 2 || !e.toString().contains('HTTP 403')) rethrow;
        if (!await stream._renew(this, url)) rethrow;
      }
    }
  }

  /// A fresh URL for format [itag] of [videoId], asked with new visitorData.
  Future<({String url, Map<String, String> headers})?> _renewedUrl(
    String videoId,
    int itag,
  ) async {
    await _api.getVisitorData(fresh: true);
    final (resp, client) = await _playerWithFallback(videoId, const {});
    final streaming = resp['streamingData'] as Map<String, dynamic>?;
    for (final key in const ['adaptiveFormats', 'formats']) {
      final formats = (streaming?[key] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>();
      for (final f in formats) {
        if ((f['itag'] as num?)?.toInt() != itag) continue;
        final url = f['url'] as String?;
        if (url == null || url.isEmpty) continue;
        // Dubbed videos list one audio per language: keep the original.
        final track = f['audioTrack'] as Map<String, dynamic>?;
        if (track != null && track['audioIsDefault'] != true) continue;
        return (url: url, headers: {'User-Agent': client.userAgent});
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> _player(
    String videoId,
    String visitorData,
    _YtClient client,
  ) async {
    final body = {
      'context': {
        'client': {
          'clientName': client.name,
          'clientVersion': client.version,
          ...client.extra,
          'userAgent': client.userAgent,
          'hl': 'en',
          'gl': 'US',
          'visitorData': visitorData,
        },
      },
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
    };

    final resp = await _http
        .post(
          Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
          headers: {
            'User-Agent': client.userAgent,
            'X-YouTube-Client-Name': client.id,
            'X-YouTube-Client-Version': client.version,
            'X-Goog-Visitor-Id': visitorData,
            'Origin': 'https://www.youtube.com',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 10));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Player HTTP ${resp.statusCode}');
    }

    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    final playability = json['playabilityStatus'] as Map<String, dynamic>?;
    final status = (playability?['status'] as String?) ?? 'UNPLAYABLE';
    if (status != 'OK') {
      final reason = (playability?['reason'] as String?) ?? 'No playable stream';
      throw StreamRefusedException(status, reason);
    }
    return json;
  }

  ResolvedAudioDto? _extractProgressiveAudio(
    Map<String, dynamic> resp,
    _YtClient client, {
    required bool preferOpus,
    StreamQuality quality = StreamQuality.high,
  }) {
    final streaming = resp['streamingData'] as Map<String, dynamic>?;
    final formats = (streaming?['adaptiveFormats'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .where((f) {
          final url = f['url'] as String?;
          final mime = (f['mimeType'] as String? ?? '').toLowerCase();
          if (url == null || url.isEmpty || !mime.startsWith('audio/')) {
            return false;
          }
          // AVPlayer cannot decode Opus/WebM: iOS only gets AAC (audio/mp4).
          return !Platform.isIOS || mime.startsWith('audio/mp4');
        })
        .toList();

    if (formats.isEmpty) return null;

    // Prefer highest-quality bitrates first:
    // 141 = 256kbps AAC-LC, 251 = 160kbps Opus, 140 = 128kbps AAC-LC,
    // 250 = 70kbps Opus, 139 = 48kbps HE-AAC (last resort only).
    // Data saver: 249/250 = ~50/70 kbps Opus, 139 = 48 kbps HE-AAC.
    final itags = switch (quality) {
      StreamQuality.saver => const [250, 249, 139, 140, 251, 141],
      StreamQuality.normal => preferOpus
          ? const [140, 251, 250, 141, 139]
          : const [140, 141, 251, 250, 139],
      StreamQuality.high => preferOpus
          ? const [141, 251, 140, 250, 139]
          : const [141, 140, 251, 250, 139],
    };

    for (final wanted in itags) {
      final matches = formats
          .where((f) => (f['itag'] as num?)?.toInt() == wanted)
          .toList();
      if (matches.isEmpty) continue;

      // Prefer original/default audio track and highest bitrate among matching itags
      matches.sort((a, b) {
        final aDef = (a['audioTrack']?['audioIsDefault'] == true) ? 1 : 0;
        final bDef = (b['audioTrack']?['audioIsDefault'] == true) ? 1 : 0;
        if (aDef != bDef) return bDef.compareTo(aDef);
        final aRate = (a['averageBitrate'] as num?)?.toInt() ??
            (a['bitrate'] as num?)?.toInt() ??
            0;
        final bRate = (b['averageBitrate'] as num?)?.toInt() ??
            (b['bitrate'] as num?)?.toInt() ??
            0;
        return bRate.compareTo(aRate);
      });

      final f = matches.first;
      final url = f['url'] as String;
      final size = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
      final durMs = int.tryParse('${f['approxDurationMs'] ?? ''}') ?? 0;
      return ResolvedAudioDto(
        sourceType: AudioSourceType.visionOsProgressive,
        urlOrPath: url,
        headers: {'User-Agent': client.userAgent},
        sizeBytes: size,
        durationMs: durMs,
        loudnessDb: _extractLoudness(resp, f),
        isOpus: wanted == 251 || wanted == 250,
        itag: wanted,
        client: client.name,
        videoId: resp['videoDetails']?['videoId'] as String?,
      );
    }

    // Generic fallback: pick highest-bitrate audio format available
    formats.sort((a, b) {
      final aRate = (a['averageBitrate'] as num?)?.toInt() ??
          (a['bitrate'] as num?)?.toInt() ??
          0;
      final bRate = (b['averageBitrate'] as num?)?.toInt() ??
          (b['bitrate'] as num?)?.toInt() ??
          0;
      return bRate.compareTo(aRate);
    });
    final best = formats.first;
    final bestItag = (best['itag'] as num?)?.toInt() ?? 140;
    final mime = (best['mimeType'] as String? ?? '').toLowerCase();
    return ResolvedAudioDto(
      sourceType: AudioSourceType.visionOsProgressive,
      urlOrPath: best['url'] as String,
      headers: {'User-Agent': client.userAgent},
      sizeBytes: int.tryParse('${best['contentLength'] ?? ''}') ?? 0,
      durationMs: int.tryParse('${best['approxDurationMs'] ?? ''}') ?? 0,
      loudnessDb: _extractLoudness(resp, best),
      isOpus: mime.contains('opus') || mime.contains('webm'),
      itag: bestItag,
      client: client.name,
      videoId: resp['videoDetails']?['videoId'] as String?,
    );
  }

  Future<ResolvedAudioDto?> _extractHlsAudio(
    Map<String, dynamic> resp,
    _YtClient client,
  ) async {
    final streaming = resp['streamingData'] as Map<String, dynamic>?;
    final masterUrl = streaming?['hlsManifestUrl'] as String?;
    if (masterUrl == null || masterUrl.isEmpty) return null;

    final masterResp = await _http
        .get(Uri.parse(masterUrl), headers: {'User-Agent': client.userAgent})
        .timeout(const Duration(seconds: 8));
    if (masterResp.statusCode < 200 || masterResp.statusCode >= 300) {
      return null;
    }

    final mediaUrl = _findHlsAudioPlaylist(masterResp.body, '234') ??
        _findHlsAudioPlaylist(masterResp.body, '233') ??
        masterUrl;

    final formats = (streaming?['adaptiveFormats'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final aac = formats.where((f) => (f['itag'] as num?)?.toInt() == 140).firstOrNull;
    final durMs = int.tryParse('${aac?['approxDurationMs'] ?? ''}') ?? 0;

    return ResolvedAudioDto(
      sourceType: AudioSourceType.visionOsHls,
      urlOrPath: mediaUrl,
      headers: {'User-Agent': client.userAgent},
      durationMs: durMs,
      loudnessDb: _extractLoudness(resp, aac),
      isOpus: false,
      itag: 234,
      client: client.name,
      videoId: resp['videoDetails']?['videoId'] as String?,
    );
  }

  String? _findHlsAudioPlaylist(String master, String groupId) {
    final targetGroup = 'GROUP-ID="$groupId"';
    for (final raw in master.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('#EXT-X-MEDIA:') &&
          line.contains('TYPE=AUDIO') &&
          line.contains(targetGroup)) {
        final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
        if (uriMatch != null) return uriMatch.group(1);
      }
    }
    return null;
  }

  double? _extractLoudness(
    Map<String, dynamic> resp,
    Map<String, dynamic>? format,
  ) {
    final direct = (format?['loudnessDb'] as num?)?.toDouble();
    if (direct != null) return direct;
    final audioCfg =
        resp['playerConfig']?['audioConfig'] as Map<String, dynamic>?;
    if (audioCfg == null) return null;
    final track = (audioCfg['trackAbsoluteLoudnessLkfs'] as num?)?.toDouble() ??
        (audioCfg['perceptualLoudnessDb'] as num?)?.toDouble();
    if (track == null) return null;
    final target = (audioCfg['loudnessTargetLkfs'] as num?)?.toDouble() ?? -14.0;
    return track - target;
  }

  /// Fallback CDN host switcher ported from ytm-rs/src/stream.rs (`second_host`).
  /// Uses `mn=sn-a,sn-b` and `fvip=N` -> `rr{fvip}---{mn[1]}.googlevideo.com`.
  static String? secondHostUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.host.endsWith('.googlevideo.com')) return null;

    String? param(String name) {
      final fromQuery = uri.queryParameters[name];
      if (fromQuery != null && fromQuery.isNotEmpty) return fromQuery;
      final segs = uri.pathSegments;
      final idx = segs.indexOf(name);
      if (idx >= 0 && idx + 1 < segs.length) return segs[idx + 1];
      return null;
    }

    final mnRaw = param('mn');
    final fvip = param('fvip');
    if (mnRaw == null || fvip == null) return null;
    final clusters = mnRaw.replaceAll('%2C', ',').replaceAll('%2c', ',').split(',');
    if (clusters.length < 2) return null;
    final cluster = clusters[1];
    if (!cluster.startsWith('sn-')) return null;
    final nextHost = 'rr$fvip---$cluster.googlevideo.com';
    if (nextHost == uri.host) return null;
    return uri.replace(host: nextHost).toString();
  }
}

class _YtClient {
  final String name;
  final String id;
  final String version;
  final String userAgent;
  final Map<String, Object> extra;

  const _YtClient({
    required this.name,
    required this.id,
    required this.version,
    required this.userAgent,
    this.extra = const {},
  });
}

/// A googlevideo stream read in `&range=` chunks whose URL can be replaced
/// mid-read (see [StreamDao.fetchRenewing]).
class RenewingStream {
  RenewingStream(ResolvedAudioDto stream)
      : videoId = stream.videoId,
        itag = stream.itag,
        url = stream.urlOrPath,
        headers = stream.headers;

  final String? videoId;
  final int? itag;
  String url;
  Map<String, String> headers;
  Future<bool>? _renewing;

  /// Swaps [url] for a fresh one unless another reader already replaced
  /// [staleUrl]. False when YouTube gives no new URL.
  Future<bool> _renew(StreamDao dao, String staleUrl) {
    if (url != staleUrl) return Future.value(true);
    final id = videoId;
    final tag = itag;
    if (id == null || tag == null) return Future.value(false);
    return _renewing ??= () async {
      try {
        final fresh = await dao._renewedUrl(id, tag);
        if (fresh == null) return false;
        url = fresh.url;
        headers = fresh.headers;
        return true;
      } catch (_) {
        return false;
      } finally {
        _renewing = null;
      }
    }();
  }
}

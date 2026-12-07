import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../dto/spotify_import_dto.dart';
import '../dto/track_dto.dart';
import 'apple_music_import_dao.dart';
import 'spotify_matcher.dart';
import 'ytm_dao.dart';

/// Reads public Spotify playlists (from the embed page, no keys or login) and
/// finds each song on YouTube Music.
///
/// Built for low-end devices:
/// * the embed HTML is parsed in a short-lived isolate, so the UI never stutters;
/// * only the few fields we need survive parsing (the ~100 KB page is dropped);
/// * each search keeps at most 3 candidates;
/// * found songs are cached on disk (`spotify_matches.json`, capped), so
///   importing the same playlist again costs no searches at all.
class SpotifyImportDao {
  static const String _ua =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/130.0 Mobile Safari/537.36';
  static const int _maxCacheEntries = 3000;
  static const int _maxCandidates = 3;

  static final RegExp _playlistId =
      RegExp(r'playlist[/:]([A-Za-z0-9]{22})(?![A-Za-z0-9])');

  final YtmDao _ytm;
  final http.Client _http;

  /// spotifyTrackId -> YouTube Music track JSON, oldest first.
  LinkedHashMap<String, Map<String, dynamic>>? _cache;
  bool _cacheDirty = false;

  SpotifyImportDao(this._ytm, {http.Client? client})
      : _http = client ?? http.Client();

  /// Accepts a share link (`open.spotify.com/playlist/<id>?si=…`), an
  /// `spotify:playlist:<id>` URI or the bare 22-char id.
  static String? parsePlaylistId(String input) {
    final text = input.trim();
    final m = _playlistId.firstMatch(text);
    if (m != null) return m.group(1);
    if (RegExp(r'^[A-Za-z0-9]{22}$').hasMatch(text)) return text;
    return null;
  }

  static final RegExp _shortLink = RegExp(
      r'https?://(?:spotify\.link|spotify\.app\.link)/[A-Za-z0-9_-]+',
      caseSensitive: false);

  /// Short share links (`spotify.link/…`) that some phones' share sheet
  /// produces instead of `open.spotify.com/playlist/…`.
  static bool isShortLink(String input) => _shortLink.hasMatch(input);

  /// "Tus me gusta" (`open.spotify.com/collection/tracks`) isn't a playlist.
  static bool isLikedSongsLink(String input) =>
      input.contains('collection/tracks') || input.contains(':collection');

  /// Follows a short link to the playlist id it points to.
  Future<String?> expandShortLink(String input) async {
    final m = _shortLink.firstMatch(input);
    if (m == null) return null;
    var url = Uri.parse(m.group(0)!);
    for (var hop = 0; hop < 6; hop++) {
      final req = http.Request('GET', url)
        ..followRedirects = false
        ..headers['User-Agent'] = _ua;
      final resp = await _http.send(req).timeout(const Duration(seconds: 10));
      final location = resp.headers['location'];
      if (location != null && location.isNotEmpty) {
        await resp.stream.drain<void>();
        final id = parsePlaylistId(location);
        if (id != null) return id;
        url = url.resolve(location);
        continue;
      }
      // Branch.io answers 200 with the destination inside the HTML.
      final body = await resp.stream.bytesToString();
      return parsePlaylistId(body);
    }
    return null;
  }

  /// Public Apple Music playlist; its songs match like Spotify's.
  Future<SpotifyPlaylistDto> fetchApplePlaylist(String storefront, String playlistId) =>
      AppleMusicImportDao(_http).fetchPlaylist(storefront, playlistId);

  Future<SpotifyPlaylistDto> fetchPlaylist(String playlistId) async {
    final uri = Uri.parse('https://open.spotify.com/embed/playlist/$playlistId');
    final resp = await _http.get(uri, headers: {
      'User-Agent': _ua,
      'Accept-Language': 'es-MX,es;q=0.9,en;q=0.8',
    }).timeout(const Duration(seconds: 15));

    if (resp.statusCode == 404) {
      throw const SpotifyImportException(
          'No encontramos esa playlist. Revisa que sea pública en Spotify. '
          'Las listas que arma Spotify para ti, como '
          'Daily Mix o Descubrimiento semanal, no se pueden importar: '
          'agrégalas primero a una playlist tuya.');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SpotifyImportException(
          'Spotify respondió con un error (${resp.statusCode}). Intenta más tarde.');
    }

    final html = resp.body;
    final playlist = await Isolate.run(() => _parseEmbed(html, playlistId));
    if (playlist == null) {
      throw const SpotifyImportException(
          'No pudimos leer la playlist. Spotify pudo haber cambiado su página.');
    }
    if (playlist.tracks.isEmpty) {
      throw const SpotifyImportException('La playlist está vacía o es privada. Revisa que sea pública en Spotify.');
    }
    return playlist;
  }

  /// Reads one public Spotify song (title, artists, length) from its embed
  /// page. Returns null when Spotify doesn't answer or changed the page.
  Future<SpotifyTrackDto?> fetchTrack(String trackId) async {
    try {
      final resp = await _http.get(
        Uri.parse('https://open.spotify.com/embed/track/$trackId'),
        headers: {'User-Agent': _ua, 'Accept-Language': 'es-MX,es;q=0.9,en;q=0.8'},
      ).timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return null;
      final html = resp.body;
      const marker = '<script id="__NEXT_DATA__" type="application/json">';
      final start = html.indexOf(marker);
      if (start < 0) return null;
      final end = html.indexOf('</script>', start + marker.length);
      if (end < 0) return null;
      final root = jsonDecode(html.substring(start + marker.length, end));
      final e = root['props']?['pageProps']?['state']?['data']?['entity'];
      if (e is! Map) return null;
      final title = ((e['name'] ?? e['title']) as String? ?? '').trim();
      if (title.isEmpty) return null;
      final artists = <String>[
        for (final a in (e['artists'] as List? ?? const []))
          if (a is Map && (a['name'] as String? ?? '').trim().isNotEmpty)
            (a['name'] as String).trim(),
      ];
      return SpotifyTrackDto(
        id: trackId,
        title: title,
        artists: artists,
        durationMs: (e['duration'] as num?)?.toInt() ?? 0,
        explicit: e['isExplicit'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Runs inside an isolate: pulls `__NEXT_DATA__` out of the embed page.
  static SpotifyPlaylistDto? _parseEmbed(String html, String playlistId) {
    const marker = '<script id="__NEXT_DATA__" type="application/json">';
    final start = html.indexOf(marker);
    if (start < 0) return null;
    final end = html.indexOf('</script>', start + marker.length);
    if (end < 0) return null;

    try {
      final root = jsonDecode(html.substring(start + marker.length, end));
      final entity = root['props']?['pageProps']?['state']?['data']?['entity'];
      if (entity is! Map) return null;

      final tracks = <SpotifyTrackDto>[];
      for (final t in (entity['trackList'] as List? ?? const [])) {
        if (t is! Map) continue;
        final uri = (t['uri'] as String?) ?? '';
        final title = ((t['title'] as String?) ?? '').trim();
        if (!uri.startsWith('spotify:track:') || title.isEmpty) continue;
        final artists = ((t['subtitle'] as String?) ?? '')
            .split(', ')
            .map((a) => a.trim())
            .where((a) => a.isNotEmpty)
            .toList();
        tracks.add(SpotifyTrackDto(
          id: uri.substring('spotify:track:'.length),
          title: title,
          artists: artists,
          durationMs: (t['duration'] as num?)?.toInt() ?? 0,
          explicit: t['isExplicit'] == true,
        ));
      }

      String? cover;
      final sources = entity['coverArt']?['sources'];
      if (sources is List && sources.isNotEmpty) {
        cover = (sources.last as Map?)?['url'] as String?;
      }

      return SpotifyPlaylistDto(
        id: playlistId,
        name: ((entity['name'] ?? entity['title']) as String? ?? 'Playlist').trim(),
        owner: (entity['subtitle'] as String? ?? '').trim(),
        coverUrl: cover,
        tracks: tracks,
      );
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Matching
  // ---------------------------------------------------------------------------

  /// Previously confirmed YouTube Music song for this Spotify track, if any.
  Future<TrackDto?> cachedMatch(String spotifyTrackId) async {
    final cache = await _loadCache();
    final json = cache[spotifyTrackId];
    if (json == null) return null;
    try {
      return TrackDto.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  /// Searches YouTube Music and scores the results against [sp].
  Future<ImportItemDto> match(SpotifyTrackDto sp) async {
    var scored = await _searchAndScore(sp, SpotifyMatcher.searchQuery(sp));

    // One cheaper retry with every artist, only when nothing looked close.
    if ((scored.isEmpty || scored.first.$2 < SpotifyMatcher.reviewScore) &&
        sp.artists.length > 1) {
      final retry =
          await _searchAndScore(sp, '${sp.title} ${sp.artists.join(' ')}');
      if (retry.isNotEmpty &&
          (scored.isEmpty || retry.first.$2 > scored.first.$2)) {
        scored = retry;
      }
    }

    if (scored.isEmpty) {
      return ImportItemDto(spotify: sp, status: ImportMatchStatus.notFound);
    }
    final best = scored.first;
    final status = SpotifyMatcher.statusFor(best.$2);
    return ImportItemDto(
      spotify: sp,
      status: status,
      candidates: scored.map((e) => e.$1).toList(),
      // Doubtful matches are pre-selected; the user can change or drop them.
      chosen: status == ImportMatchStatus.notFound ? null : best.$1,
      score: best.$2,
    );
  }

  Future<List<(TrackDto, double)>> _searchAndScore(
    SpotifyTrackDto sp,
    String query,
  ) async {
    final results = await _ytm.searchTracks(query);
    final scored = <(TrackDto, double)>[];
    for (final t in results.take(8)) {
      if (t.id.isEmpty) continue;
      scored.add((t, SpotifyMatcher.score(sp, t)));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return scored.take(_maxCandidates).toList();
  }

  // ---------------------------------------------------------------------------
  // Match cache
  // ---------------------------------------------------------------------------

  Future<void> remember(String spotifyTrackId, TrackDto? track) async {
    final cache = await _loadCache();
    cache.remove(spotifyTrackId);
    if (track != null) {
      cache[spotifyTrackId] = _compact(track);
      while (cache.length > _maxCacheEntries) {
        cache.remove(cache.keys.first);
      }
    }
    _cacheDirty = true;
  }

  Future<void> flushCache() async {
    final cache = _cache;
    if (cache == null || !_cacheDirty) return;
    _cacheDirty = false;
    try {
      final file = await _cacheFile();
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(cache), flush: true);
      await tmp.rename(file.path);
    } catch (_) {
      _cacheDirty = true;
    }
  }

  /// Only what the playlist needs: drops plays, track numbers, extra thumbs.
  static Map<String, dynamic> _compact(TrackDto t) {
    final thumbs = [...t.thumbs]..sort((a, b) => a.width.compareTo(b.width));
    return TrackDto(
      id: t.id,
      title: t.title,
      artists: t.artists,
      album: t.album,
      durationSeconds: t.durationSeconds,
      thumbs: thumbs.isEmpty ? const [] : [thumbs.last],
      musicVideo: t.musicVideo,
      video: t.video,
      explicit: t.explicit,
    ).toJson();
  }

  Future<LinkedHashMap<String, Map<String, dynamic>>> _loadCache() async {
    final existing = _cache;
    if (existing != null) return existing;
    final LinkedHashMap<String, Map<String, dynamic>> map = LinkedHashMap();
    try {
      final file = await _cacheFile();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is Map<String, dynamic>) map[k] = v;
          });
        }
      }
    } catch (_) {}
    return _cache = map;
  }

  Future<File> _cacheFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/spotify_matches.json');
  }

  void dispose() => _http.close();
}

class SpotifyImportException implements Exception {
  final String message;
  const SpotifyImportException(this.message);
  @override
  String toString() => message;
}

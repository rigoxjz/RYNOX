import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;

import '../dto/spotify_import_dto.dart';
import '../dto/track_dto.dart';
import 'spotify_import_dao.dart';
import 'spotify_matcher.dart';
import 'ytm_dao.dart';

/// Song info TikTok attaches to a video.
class TikTokMusicDto {
  final String title;
  final String author;
  final bool original;
  final String? album;
  final String? coverUrl;
  final String? spotifyTrackId;
  final String? videoDescription;

  const TikTokMusicDto({
    required this.title,
    required this.author,
    required this.original,
    this.album,
    this.coverUrl,
    this.spotifyTrackId,
    this.videoDescription,
  });
}

/// What Apolo found for a shared link.
class LinkSongResultDto {
  final TikTokMusicDto music;

  /// Best YouTube Music candidates, best first (may be empty).
  final List<TrackDto> candidates;

  /// True when the first candidate is very likely the right song.
  final bool confident;

  /// "Sonido original" with no song TikTok could recognize.
  bool get originalSound => music.original && candidates.isEmpty;

  const LinkSongResultDto({
    required this.music,
    required this.candidates,
    required this.confident,
  });
}

class LinkSongException implements Exception {
  final String message;
  const LinkSongException(this.message);
  @override
  String toString() => message;
}

/// "Pega un link de TikTok": reads the song TikTok attached to the video
/// (title, author and, when TikTok recognized it, its Spotify id) and finds
/// it on YouTube Music with the same matcher as the Spotify importer.
class LinkSongDao {
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/130.0 Safari/537.36';

  static final RegExp _url = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);
  static final RegExp _originalTitle = RegExp(
    r'^(original sound|sonido original|som original|son original|suono originale|'
    r'originalton|original audio|audio original|оригинальный звук)\b',
    caseSensitive: false,
  );

  final YtmDao _ytm;
  final http.Client _http;

  LinkSongDao(this._ytm, {http.Client? client}) : _http = client ?? http.Client();

  /// TikTok link inside [text] (TikTok's share text adds words around it).
  static String? extractTikTokUrl(String text) {
    for (final m in _url.allMatches(text)) {
      final raw = m.group(0)!.replaceAll(RegExp(r'[).,;!?]+$'), '');
      final uri = Uri.tryParse(raw);
      if (uri == null) continue;
      final host = uri.host.toLowerCase();
      if (host == 'tiktok.com' || host.endsWith('.tiktok.com')) return raw;
    }
    return null;
  }

  static bool isTikTokLink(String text) => extractTikTokUrl(text) != null;

  Future<LinkSongResultDto> resolve(String text) async {
    final url = extractTikTokUrl(text);
    if (url == null) {
      throw const LinkSongException('Ese no parece un link de TikTok.');
    }

    final music = await _fetchTikTokMusic(url);
    final spotify = SpotifyImportDao(_ytm, client: _http);

    // 1. TikTok recognized the song and linked it to Spotify: exact metadata.
    SpotifyTrackDto? target;
    if (music.spotifyTrackId != null) {
      target = await spotify.fetchTrack(music.spotifyTrackId!);
    }
    // 2. A named song (not "sonido original"): its title and author.
    if (target == null && !music.original) {
      target = SpotifyTrackDto(
        id: 'tiktok',
        title: music.title,
        artists: music.author.isEmpty ? const [] : [music.author],
        durationMs: 0,
      );
    }
    if (target == null) {
      return LinkSongResultDto(music: music, candidates: const [], confident: false);
    }

    final item = await spotify.match(target);
    var candidates = item.candidates;
    if (candidates.isEmpty) {
      // Nothing scored well: still show the plain search results.
      candidates = (await _ytm.searchTracks(SpotifyMatcher.searchQuery(target)))
          .where((t) => t.id.isNotEmpty)
          .take(5)
          .toList();
    }
    return LinkSongResultDto(
      music: music,
      candidates: candidates,
      confident: item.status == ImportMatchStatus.matched,
    );
  }

  Future<TikTokMusicDto> _fetchTikTokMusic(String url) async {
    http.Response resp;
    try {
      resp = await _http.get(Uri.parse(url), headers: {
        'User-Agent': _ua,
        'Accept-Language': 'es-MX,es;q=0.9,en;q=0.8',
        'Accept': 'text/html,application/xhtml+xml',
      }).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw const LinkSongException('No hay conexión o TikTok no respondió. Intenta de nuevo.');
    }
    if (resp.statusCode == 404) {
      throw const LinkSongException('Ese video no existe o ya fue borrado.');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw LinkSongException('TikTok respondió con un error (${resp.statusCode}).');
    }
    final html = resp.body;
    final music = await Isolate.run(() => _parse(html));
    if (music == null) {
      throw const LinkSongException(
        'No pudimos leer ese TikTok. Revisa que el video sea público.',
      );
    }
    return music;
  }

  /// Runs in an isolate: the page is ~500 KB.
  static TikTokMusicDto? _parse(String html) {
    Map? musicJson;
    String? desc;

    const marker = 'id="__UNIVERSAL_DATA_FOR_REHYDRATION__"';
    final i = html.indexOf(marker);
    if (i >= 0) {
      final start = html.indexOf('>', i);
      final end = html.indexOf('</script>', start);
      if (start > 0 && end > start) {
        try {
          final root = jsonDecode(html.substring(start + 1, end));
          final item = root['__DEFAULT_SCOPE__']?['webapp.video-detail']?['itemInfo']?['itemStruct'];
          if (item is Map) {
            musicJson = item['music'] as Map?;
            desc = item['desc'] as String?;
          }
        } catch (_) {}
      }
    }
    // Other page layouts (mobile "reflow"): find the first "music" object.
    musicJson ??= _firstObjectAfter(html, '"music":{');
    if (musicJson == null) return null;

    final title = ((musicJson['title'] as String?) ?? '').trim();
    final author = ((musicJson['authorName'] as String?) ?? '').trim();
    if (title.isEmpty && author.isEmpty) return null;

    String? spotifyId;
    final infos = musicJson['tt2dsp']?['tt_to_dsp_song_infos'];
    if (infos is List) {
      for (final s in infos) {
        // Platform 3 = Spotify (1 = Apple Music).
        if (s is Map && s['Platform'] == 3 && s['SongId'] is String) {
          spotifyId = s['SongId'] as String;
          break;
        }
      }
    }

    return TikTokMusicDto(
      title: title,
      author: author,
      original: musicJson['original'] == true || _originalTitle.hasMatch(title),
      album: (musicJson['album'] as String?)?.trim(),
      coverUrl: (musicJson['coverLarge'] ?? musicJson['coverMedium']) as String?,
      spotifyTrackId: spotifyId,
      videoDescription: desc?.trim(),
    );
  }

  /// Decodes the JSON object that starts right after [key] in [text].
  static Map? _firstObjectAfter(String text, String key) {
    final k = text.indexOf(key);
    if (k < 0) return null;
    final start = k + key.length - 1; // at '{'
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var j = start; j < text.length && j < start + 200000; j++) {
      final c = text.codeUnitAt(j);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == 0x5C) {
          escaped = true;
        } else if (c == 0x22) {
          inString = false;
        }
        continue;
      }
      if (c == 0x22) {
        inString = true;
      } else if (c == 0x7B) {
        depth++;
      } else if (c == 0x7D) {
        depth--;
        if (depth == 0) {
          try {
            return jsonDecode(text.substring(start, j + 1)) as Map?;
          } catch (_) {
            return null;
          }
        }
      }
    }
    return null;
  }

  void dispose() => _http.close();
}

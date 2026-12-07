import 'dart:convert';
import 'dart:isolate';

import 'package:http/http.dart' as http;

import '../dto/spotify_import_dto.dart';
import 'spotify_import_dao.dart';

/// Reads public Apple Music playlists from their web page (no keys, no
/// login): `music.apple.com` embeds the playlist as JSON in
/// `<script id="serialized-server-data">`. The songs then go through the same
/// YouTube Music matching as a Spotify import.
class AppleMusicImportDao {
  static const String _ua =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/130.0 Mobile Safari/537.36';

  /// Track ids get this prefix so they never collide with Spotify ids in the
  /// shared match cache.
  static const String trackIdPrefix = 'am:';

  static final RegExp _playlist = RegExp(
      r'music\.apple\.com/([a-z]{2})/playlist/(?:[^/?#\s]+/)?(pl\.[A-Za-z0-9_.-]+)',
      caseSensitive: false);

  static bool isAppleMusicLink(String input) =>
      input.toLowerCase().contains('music.apple.com');

  /// (storefront, playlist id) of a share link, or null.
  static (String, String)? parsePlaylist(String input) {
    final m = _playlist.firstMatch(input);
    if (m == null) return null;
    return (m.group(1)!.toLowerCase(), m.group(2)!);
  }

  final http.Client _http;

  AppleMusicImportDao(this._http);

  Future<SpotifyPlaylistDto> fetchPlaylist(String storefront, String playlistId) async {
    final uri = Uri.parse('https://music.apple.com/$storefront/playlist/$playlistId');
    final resp = await _http.get(uri, headers: {
      'User-Agent': _ua,
      'Accept-Language': 'es-MX,es;q=0.9,en;q=0.8',
    }).timeout(const Duration(seconds: 15));

    if (resp.statusCode == 404) {
      throw const SpotifyImportException(
          'No encontramos esa playlist. Revisa que esté compartida como pública '
          'en Apple Music (en la playlist: ••• › Compartir).');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SpotifyImportException(
          'Apple Music respondió con un error (${resp.statusCode}). Intenta más tarde.');
    }
    final html = resp.body;
    final playlist = await Isolate.run(() => parsePage(html, playlistId));
    if (playlist == null) {
      throw const SpotifyImportException(
          'No pudimos leer la playlist. Apple Music pudo haber cambiado su página.');
    }
    if (playlist.tracks.isEmpty) {
      throw const SpotifyImportException(
          'La playlist está vacía o es privada. Revisa que sea pública en Apple Music.');
    }
    return playlist;
  }

  /// Pulls name, curator, cover and songs out of the page. Public for tests.
  static SpotifyPlaylistDto? parsePage(String html, String playlistId) {
    const marker = 'id="serialized-server-data">';
    final start = html.indexOf(marker);
    if (start < 0) return null;
    final end = html.indexOf('</script>', start + marker.length);
    if (end < 0) return null;
    try {
      final root = jsonDecode(html.substring(start + marker.length, end));
      final pages = root is Map ? root['data'] : root;
      if (pages is! List || pages.isEmpty) return null;
      final sections = (pages.first as Map?)?['data']?['sections'];
      if (sections is! List) return null;

      Map? header;
      final tracks = <SpotifyTrackDto>[];
      for (final sec in sections) {
        if (sec is! Map) continue;
        final kind = sec['itemKind'];
        final items = sec['items'];
        if (items is! List) continue;
        if (kind == 'containerDetailHeaderLockup' && items.isNotEmpty) {
          header = items.first as Map?;
        } else if (kind == 'trackLockup') {
          for (final t in items) {
            if (t is! Map) continue;
            final title = ((t['title'] as String?) ?? '').trim();
            if (title.isEmpty) continue;
            var artists = <String>[
              for (final l in (t['subtitleLinks'] as List? ?? const []))
                if (l is Map && ((l['title'] as String?) ?? '').trim().isNotEmpty)
                  (l['title'] as String).trim(),
            ];
            if (artists.isEmpty) {
              artists = ((t['artistName'] as String?) ?? '')
                  .split(RegExp(r',\s*|\s+&\s+'))
                  .map((a) => a.trim())
                  .where((a) => a.isNotEmpty)
                  .toList();
            }
            final adamId = t['contentDescriptor']?['identifiers']?['storeAdamID']?.toString() ??
                '$title|${artists.join(',')}';
            tracks.add(SpotifyTrackDto(
              id: '$trackIdPrefix$adamId',
              title: title,
              artists: artists,
              durationMs: (t['duration'] as num?)?.toInt() ?? 0,
              explicit: t['showExplicitBadge'] == true,
            ));
          }
        }
      }

      String? cover = header?['artwork']?['dictionary']?['url'] as String?;
      cover = cover
          ?.replaceAll('{w}', '600')
          .replaceAll('{h}', '600')
          .replaceAll('{f}', 'jpg');
      final owner = [
        for (final l in (header?['subtitleLinks'] as List? ?? const []))
          if (l is Map) (l['title'] as String? ?? '').trim(),
      ].where((s) => s.isNotEmpty).join(', ');

      return SpotifyPlaylistDto(
        id: playlistId,
        name: ((header?['title'] as String?) ?? 'Playlist de Apple Music').trim(),
        owner: owner,
        coverUrl: cover,
        tracks: tracks,
        source: ImportSource.appleMusic,
        totalTracks: (header?['trackCount'] as num?)?.toInt(),
      );
    } catch (_) {
      return null;
    }
  }
}

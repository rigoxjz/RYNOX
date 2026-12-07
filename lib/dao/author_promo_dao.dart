import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../dto/track_dto.dart';

/// Fetches songs strictly from the Apolo Music author's YouTube channel
/// (`https://www.youtube.com/@hadesmmiii-y9r`, channelId `UCRql9yQMKqCA1jt6EHscBPg`)
/// via its official YouTube Atom RSS feed so no other artist's song is ever
/// recommended. Enforces a daily cap of 3 recommendations with a 2-hour cooldown.
class AuthorPromoDao {
  static const String channelId = 'UCRql9yQMKqCA1jt6EHscBPg';
  static const String rssFeedUrl =
      'https://www.youtube.com/feeds/videos.xml?channel_id=$channelId';
  static const int maxPerDay = 3;
  static const Duration minCooldown = Duration(hours: 2);

  final http.Client _http;
  final Random _rng = Random();

  List<TrackDto>? _cachedTracks;
  bool _fetching = false;

  AuthorPromoDao({http.Client? client}) : _http = client ?? http.Client();

  static String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<File> _stateFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/apolo_author_promo.json');
  }

  Future<bool> canShowPromoToday() async {
    try {
      final f = await _stateFile();
      if (!await f.exists()) return true;
      final map = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      if (map['date'] != _todayKey()) return true;
      final count = (map['count'] as num?)?.toInt() ?? 0;
      if (count >= maxPerDay) return false;
      final lastRaw = map['lastShownAt'] as String?;
      if (lastRaw != null) {
        final last = DateTime.tryParse(lastRaw);
        if (last != null && DateTime.now().difference(last) < minCooldown) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<void> markPromoShown() async {
    try {
      final f = await _stateFile();
      final today = _todayKey();
      var count = 0;
      if (await f.exists()) {
        final map = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        if (map['date'] == today) {
          count = (map['count'] as num?)?.toInt() ?? 0;
        }
      }
      await f.writeAsString(
        jsonEncode({
          'date': today,
          'count': count + 1,
          'lastShownAt': DateTime.now().toIso8601String(),
        }),
        flush: true,
      );
    } catch (_) {}
  }

  Future<TrackDto?> pickRandomAuthorTrack() async {
    final tracks = await _loadChannelTracks();
    if (tracks.isEmpty) return null;
    return tracks[_rng.nextInt(tracks.length)];
  }

  Future<List<TrackDto>> _loadChannelTracks() async {
    if (_cachedTracks != null && _cachedTracks!.isNotEmpty) {
      return _cachedTracks!;
    }
    if (_fetching) return const [];
    _fetching = true;

    try {
      final resp = await _http
          .get(Uri.parse(rssFeedUrl))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return const [];

      final doc = XmlDocument.parse(resp.body);
      final entries = doc.findAllElements('entry');
      final out = <TrackDto>[];
      final seen = <String>{};

      for (final entry in entries) {
        final vid = entry.findElements('yt:videoId').firstOrNull?.innerText.trim() ??
            entry.findAllElements('videoId').firstOrNull?.innerText.trim();
        final title = entry.findElements('title').firstOrNull?.innerText.trim();
        if (vid == null || vid.isEmpty || title == null || title.isEmpty) {
          continue;
        }
        if (!seen.add(vid)) continue;

        final thumbUrl = entry
                .findAllElements('media:thumbnail')
                .firstOrNull
                ?.getAttribute('url') ??
            'https://i.ytimg.com/vi/$vid/hqdefault.jpg';

        out.add(
          TrackDto(
            id: vid,
            title: title,
            artists: const [MediaLinkDto(name: 'Hades Mexa • Autor de Apolo')],
            thumbs: [
              ThumbDto(
                url: 'https://i.ytimg.com/vi/$vid/maxresdefault.jpg',
                width: 1280,
                height: 720,
              ),
              ThumbDto(
                url: thumbUrl,
                width: 480,
                height: 360,
              ),
            ],
          ),
        );
      }

      if (out.isNotEmpty) {
        _cachedTracks = out;
      }
      return out;
    } catch (_) {
      return const [];
    } finally {
      _fetching = false;
    }
  }
}

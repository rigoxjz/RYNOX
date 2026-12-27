import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../dto/track_dto.dart';
import 'together_dao.dart';

class CollabPlaylist {
  final String code;
  final String name;
  final List<({TrackDto track, String by})> tracks;
  const CollabPlaylist(this.code, this.name, this.tracks);

  factory CollabPlaylist.fromJson(Map<String, dynamic> j) => CollabPlaylist(
        j['code'] as String,
        j['name'] as String,
        [
          for (final e in j['tracks'] as List<dynamic>)
            (
              track: TrackDto.fromJson(
                  Map<String, dynamic>.from((e as Map)['track'] as Map)),
              by: e['by'] as String,
            ),
        ],
      );
}

/// Collaborative playlists on Rynox Server; the joined codes stay on the phone.
class CollabDao {
  static const String _base = '${TogetherDao.baseUrl}/l2g/collab';
  static const Map<String, String> _headers = {
    'Content-Type': 'application/json'
  };

  Future<CollabPlaylist> get(String code) =>
      _read(http.get(Uri.parse('$_base/$code')));

  Future<CollabPlaylist> create(
      String name, String by, List<TrackDto> tracks) async {
    var list = await _read(http.post(Uri.parse(_base),
        headers: _headers,
        body: jsonEncode({'name': name, 'by': by, 'tracks': const []})));
    // The server takes 50 songs per request.
    for (var i = 0; i < tracks.length && i < 500; i += 50) {
      list = await add(list.code, by, tracks.skip(i).take(50).toList());
    }
    return list;
  }

  Future<CollabPlaylist> add(String code, String by, List<TrackDto> tracks) =>
      _read(http.post(Uri.parse('$_base/$code/tracks'),
          headers: _headers,
          body: jsonEncode(
              {'by': by, 'tracks': tracks.map((t) => t.toJson()).toList()})));

  Future<CollabPlaylist> remove(String code, String trackId) => _read(
      http.delete(Uri.parse('$_base/$code/tracks/${Uri.encodeComponent(trackId)}')));

  Future<CollabPlaylist> _read(Future<http.Response> request) async {
    final res = await request.timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw HttpException('http_${res.statusCode}');
    }
    return CollabPlaylist.fromJson(
        jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>);
  }

  Future<File> _file() async => File(
      '${(await getApplicationDocumentsDirectory()).path}/rynox_collab.json');

  /// code → name of every playlist this phone joined.
  Future<Map<String, String>> saved() async {
    try {
      return Map<String, String>.from(
          jsonDecode(await (await _file()).readAsString()) as Map);
    } catch (_) {
      return {};
    }
  }

  Future<void> save(Map<String, String> all) async =>
      (await _file()).writeAsString(jsonEncode(all), flush: true);
}

import 'track_dto.dart';

/// Participante de una sala (mensaje `members` / `welcome` del servidor).
class TogetherMember {
  final String id;
  final String name;
  final bool host;
  final bool away;

  TogetherMember.fromJson(Map<String, dynamic> j)
      : id = '${j['id']}',
        name = '${j['name'] ?? 'Invitado'}',
        host = j['host'] == true,
        away = j['away'] == true;
}

final RegExp _youTubeId = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// Canción en el formato del protocolo: `{yt?, title, artists[], ...}`.
Map<String, dynamic> trackToWire(TrackDto t) {
  final thumb = t.thumbs.isEmpty ? null : t.thumbs.last.url;
  return {
    if (_youTubeId.hasMatch(t.id)) 'yt': t.id,
    'title': t.title,
    'artists': [for (final a in t.artists) a.name],
    if (t.album != null) 'album': t.album!.name,
    if ((t.durationSeconds ?? 0) > 0) 'durationMs': t.durationSeconds! * 1000,
    if (thumb != null && thumb.startsWith('https://')) 'thumb': thumb,
  };
}

/// Solo válido cuando la canción trae `yt`.
TrackDto trackFromWire(Map<String, dynamic> j) {
  final ms = (j['durationMs'] as num?)?.toInt();
  final thumb = j['thumb'] as String?;
  return TrackDto(
    id: j['yt'] as String,
    title: '${j['title']}',
    artists: [
      for (final a in (j['artists'] as List? ?? const [])) MediaLinkDto(name: '$a'),
    ],
    durationSeconds: ms == null ? null : ms ~/ 1000,
    thumbs: [if (thumb != null) ThumbDto(url: thumb, width: 544, height: 544)],
  );
}

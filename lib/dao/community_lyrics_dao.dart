import 'dart:convert';

import 'package:http/http.dart' as http;

import '../dto/lyrics_dto.dart';
import '../dto/track_dto.dart';
import 'telemetry_dao.dart';
import 'update_dao.dart';

/// Community lyrics on Software Escobedo's server (`apolo_letras.php`,
/// moderated in admin.php?seccion=letras_apolo).
class CommunityLyricsDao {
  static const String endpointUrl =
      'https://softwarescobedo.com.mx/api_validacion/apolo_letras.php';
  static const String _apiKey = 'APOLO_MUSIC_2026_TEL_#5E2B9D4A7C1F';

  final http.Client _http;
  CommunityLyricsDao({http.Client? client}) : _http = client ?? http.Client();

  Future<Map<String, dynamic>> _post(Map<String, dynamic> body) async {
    final resp = await _http
        .post(
          Uri.parse(endpointUrl),
          headers: const {
            'Content-Type': 'application/json',
            'X-Apolo-Key': _apiKey,
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    Object? data;
    try {
      data = jsonDecode(resp.body);
    } catch (_) {
      data = null;
    }
    if (data is! Map<String, dynamic>) {
      // Server answered with HTML/empty body (PHP error, proxy, 413...).
      throw CommunityLyricsServerException(
        'El servidor respondió HTTP ${resp.statusCode} sin datos válidos.',
        statusCode: resp.statusCode,
        body: resp.body.length > 300 ? resp.body.substring(0, 300) : resp.body,
      );
    }
    if (resp.statusCode != 200 || data['status'] != 'ok') {
      throw CommunityLyricsException(
        (data['mensaje'] as String?) ?? 'No se pudo completar la solicitud.',
      );
    }
    return data;
  }

  /// Best approved lyrics for [track], or the user's own pending/rejected one.
  Future<CommunityLyricsDto?> find(TrackDto track) async {
    // Community lyrics are keyed by YouTube id; local files have none.
    if (track.isLocal) return null;
    final data = await _post({
      'accion': 'buscar',
      'video_id': track.id,
      'titulo': track.title,
      'artista': track.artistLine,
      'duracion_s': track.durationSeconds ?? 0,
      'client_id': await TelemetryDao.loadOrCreateClientId(),
    });
    final letra = data['letra'];
    return letra is Map
        ? CommunityLyricsDto.fromJson(letra.cast<String, dynamic>())
        : null;
  }

  /// Uploads lyrics in LRC format; they stay pending until approved.
  Future<String> upload(TrackDto track, String lrc, {required String userName}) async {
    if (track.isLocal) {
      throw Exception('Compartir letras no está disponible para tu música local.');
    }
    final data = await _post({
      'accion': 'subir',
      'video_id': track.id,
      'titulo': track.title,
      'artista': track.artistLine,
      'duracion_s': track.durationSeconds ?? 0,
      'lrc': lrc,
      'client_id': await TelemetryDao.loadOrCreateClientId(),
      'nombre_usuario': userName,
      'app_version': UpdateDao.currentVersion,
    });
    return (data['mensaje'] as String?) ??
        'Gracias. Tu letra quedó pendiente de revisión.';
  }

  /// The user's lyrics whose status changed (approved / rejected /
  /// withdrawn) and that they haven't been told about yet.
  Future<List<CommunityLyricsNoticeDto>> notices() async {
    final data = await _post({
      'accion': 'novedades',
      'client_id': await TelemetryDao.loadOrCreateClientId(),
    });
    return (data['letras'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .map((m) => CommunityLyricsNoticeDto.fromJson(m.cast<String, dynamic>()))
        .toList();
  }

  /// Confirms these notices were shown so the server doesn't send them again.
  Future<void> markNoticesSeen(List<CommunityLyricsNoticeDto> seen) async {
    if (seen.isEmpty) return;
    await _post({
      'accion': 'novedades_vistas',
      'client_id': await TelemetryDao.loadOrCreateClientId(),
      'letras': [
        for (final n in seen) {'id': n.id, 'estado': n.status},
      ],
    });
  }

  /// Sends a vote (1, -1, or 0 to remove). Returns (up, down, myVote).
  Future<(int, int, int)> vote(int lyricsId, int vote) async {
    final data = await _post({
      'accion': 'votar',
      'letra_id': lyricsId,
      'voto': vote,
      'client_id': await TelemetryDao.loadOrCreateClientId(),
    });
    return (
      (data['votos_pos'] as num?)?.toInt() ?? 0,
      (data['votos_neg'] as num?)?.toInt() ?? 0,
      (data['mi_voto'] as num?)?.toInt() ?? vote,
    );
  }
}

class CommunityLyricsException implements Exception {
  final String message;
  const CommunityLyricsException(this.message);
  @override
  String toString() => message;
}

/// The server's answer wasn't the expected JSON: a bug on the server side,
/// worth reporting (unlike a validation message from the API).
class CommunityLyricsServerException extends CommunityLyricsException {
  final int statusCode;
  final String body;
  const CommunityLyricsServerException(
    super.message, {
    required this.statusCode,
    required this.body,
  });
  @override
  String toString() => 'CommunityLyricsServerException($statusCode): $message $body';
}

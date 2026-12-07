import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'update_dao.dart';

enum FeedbackType {
  recomendacion('recomendacion', 'Recomendación'),
  error('error', 'Reporte de error');

  final String key;
  final String label;
  const FeedbackType(this.key, this.label);
}

/// Sends user recommendations and bug reports to Software Escobedo's
/// API-Validador (`feedback_apolo.php`) backed by SQLite3.
class FeedbackDao {
  static const String endpointUrl =
      'https://softwarescobedo.com.mx/api_validacion/feedback_apolo.php';
  static const String _apiKey = 'APOLO_MUSIC_2026_TEL_#5E2B9D4A7C1F';

  static Future<String> submit({
    required FeedbackType tipo,
    required String correo,
    required String comentario,
  }) async {
    final payload = <String, dynamic>{
      'tipo': tipo.key,
      'correo': correo.trim(),
      'comentario': comentario.trim(),
      'app_version': UpdateDao.currentVersion,
      'plataforma': Platform.operatingSystem,
      'dispositivo': Platform.operatingSystemVersion,
    };

    final resp = await http
        .post(
          Uri.parse(endpointUrl),
          headers: const {
            'Content-Type': 'application/json',
            'X-Apolo-Key': _apiKey,
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 12));

    Map<String, dynamic> body = {};
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic>) body = decoded;
    } catch (_) {}

    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return (body['mensaje'] as String?) ??
          '¡Gracias! Tu mensaje ha sido enviado correctamente.';
    }

    throw Exception(
      (body['mensaje'] as String?) ??
          'No se pudo enviar tu mensaje (HTTP ${resp.statusCode}).',
    );
  }
}


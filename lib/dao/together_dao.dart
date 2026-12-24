import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Acceso a Rynox Server (protocolo `/l2g` v1). Solo coordina: no hay audio.
class TogetherDao {
  static const String baseUrl = 'https://rinox-server.r1gox.workers.dev';

  /// `POST /l2g/rooms` → `{code, hostKey, socket}`.
  Future<Map<String, dynamic>> createRoom() => _decode(http.post(
        Uri.parse('$baseUrl/l2g/rooms'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({'size': 6, 'roomBased': false}),
      ));

  /// `GET /l2g/rooms/<code>` → datos de la sala y `socket`.
  Future<Map<String, dynamic>> roomInfo(String code) =>
      _decode(http.get(Uri.parse('$baseUrl/l2g/rooms/$code')));

  Future<WebSocket> connect(String url) =>
      WebSocket.connect(url).timeout(const Duration(seconds: 10));

  Future<Map<String, dynamic>> _decode(Future<http.Response> request) async {
    final res = await request.timeout(const Duration(seconds: 12));
    if (res.statusCode == 404) throw const TogetherException('no_room');
    if (res.statusCode >= 300) {
      throw TogetherException('http_${res.statusCode}');
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }
}

class TogetherException implements Exception {
  final String code;
  const TogetherException(this.code);
}

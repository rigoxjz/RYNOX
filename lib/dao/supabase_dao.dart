import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Error devuelto por Supabase (Auth o REST).
class SupabaseException implements Exception {
  final int status;
  final String code;
  final String message;

  const SupabaseException(this.status, this.code, this.message);

  /// La sesión ya no sirve (token vencido / revocado): hay que iniciar sesión.
  bool get isAuthError =>
      status == 401 ||
      code == 'invalid_grant' ||
      code == 'session_not_found' ||
      code.startsWith('refresh_token');

  @override
  String toString() => 'SupabaseException($status, $code, $message)';
}

class SupabaseSession {
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  final String userId;
  final String email;

  const SupabaseSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.userId,
    required this.email,
  });

  factory SupabaseSession.fromAuthJson(Map<String, dynamic> json) {
    final user = (json['user'] as Map?)?.cast<String, dynamic>() ?? const {};
    final expiresAtSec = (json['expires_at'] as num?)?.toInt();
    final expiresIn = (json['expires_in'] as num?)?.toInt() ?? 3600;
    return SupabaseSession(
      accessToken: json['access_token'] as String,
      refreshToken: (json['refresh_token'] as String?) ?? '',
      expiresAt: expiresAtSec != null
          ? DateTime.fromMillisecondsSinceEpoch(expiresAtSec * 1000)
          : DateTime.now().add(Duration(seconds: expiresIn)),
      userId: (user['id'] as String?) ?? '',
      email: (user['email'] as String?) ?? '',
    );
  }

  factory SupabaseSession.fromJson(Map<String, dynamic> json) =>
      SupabaseSession(
        accessToken: json['accessToken'] as String,
        refreshToken: json['refreshToken'] as String,
        expiresAt: DateTime.parse(json['expiresAt'] as String),
        userId: json['userId'] as String,
        email: json['email'] as String,
      );

  Map<String, dynamic> toJson() => {
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAt': expiresAt.toIso8601String(),
        'userId': userId,
        'email': email,
      };
}

class CloudRow {
  final String kind;
  final Map<String, dynamic> payload;
  final DateTime updatedAt;

  const CloudRow(this.kind, this.payload, this.updatedAt);
}

/// Cliente mínimo de Supabase sobre `http` (Auth/GoTrue + PostgREST), sin
/// dependencias extra. Solo usa la clave pública (publishable/anon): la
/// seguridad real la dan las políticas RLS de `supabase/schema.sql`.
class SupabaseDao {
  static const String url = 'https://lptdjetvxkcbzaciebke.supabase.co';
  static const String anonKey = 'sb_publishable_eQwBFdOiFBFnM9sejrFr6Q_hitJSzj6';

  static const Duration _timeout = Duration(seconds: 25);

  static Map<String, String> _headers({String? token}) => {
        'apikey': anonKey,
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  static dynamic _decode(http.Response res) {
    final body = utf8.decode(res.bodyBytes);
    dynamic data;
    if (body.trim().isNotEmpty) {
      try {
        data = jsonDecode(body);
      } catch (_) {
        data = null;
      }
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return data;

    var code = '';
    var message = body;
    if (data is Map) {
      code = (data['error_code'] ?? data['error'] ?? data['code'] ?? '')
          .toString();
      message = (data['msg'] ??
              data['message'] ??
              data['error_description'] ??
              data['hint'] ??
              body)
          .toString();
    }
    throw SupabaseException(res.statusCode, code, message);
  }

  // ───────────────────────── Auth ─────────────────────────

  /// Crea la cuenta. Devuelve la sesión si Supabase la inicia de inmediato
  /// (confirmación de correo desactivada) o `null` si falta confirmar el
  /// correo.
  static Future<SupabaseSession?> signUp({
    required String email,
    required String password,
    String? name,
  }) async {
    final res = await http
        .post(
          Uri.parse('$url/auth/v1/signup'),
          headers: _headers(),
          body: jsonEncode({
            'email': email,
            'password': password,
            if (name != null && name.isNotEmpty) 'data': {'name': name},
          }),
        )
        .timeout(_timeout);
    final data = _decode(res);
    if (data is Map && data['access_token'] != null) {
      return SupabaseSession.fromAuthJson(Map<String, dynamic>.from(data));
    }
    return null;
  }

  static Future<SupabaseSession> signIn({
    required String email,
    required String password,
  }) async {
    final res = await http
        .post(
          Uri.parse('$url/auth/v1/token?grant_type=password'),
          headers: _headers(),
          body: jsonEncode({'email': email, 'password': password}),
        )
        .timeout(_timeout);
    final data = _decode(res) as Map;
    return SupabaseSession.fromAuthJson(Map<String, dynamic>.from(data));
  }

  static Future<SupabaseSession> refresh(String refreshToken) async {
    final res = await http
        .post(
          Uri.parse('$url/auth/v1/token?grant_type=refresh_token'),
          headers: _headers(),
          body: jsonEncode({'refresh_token': refreshToken}),
        )
        .timeout(_timeout);
    final data = _decode(res) as Map;
    return SupabaseSession.fromAuthJson(Map<String, dynamic>.from(data));
  }

  static Future<void> resendConfirmation(String email) async {
    final res = await http
        .post(
          Uri.parse('$url/auth/v1/resend'),
          headers: _headers(),
          body: jsonEncode({'type': 'signup', 'email': email}),
        )
        .timeout(_timeout);
    _decode(res);
  }

  static Future<void> signOut(String accessToken) async {
    try {
      await http
          .post(
            Uri.parse('$url/auth/v1/logout'),
            headers: _headers(token: accessToken),
          )
          .timeout(_timeout);
    } catch (_) {}
  }

  // ───────────────────────── Datos ─────────────────────────

  static Future<Map<String, CloudRow>> fetchAll(SupabaseSession s) async {
    final uri = Uri.parse('$url/rest/v1/cloud_data').replace(
      queryParameters: {
        'select': 'kind,payload,updated_at',
        'user_id': 'eq.${s.userId}',
      },
    );
    final res = await http
        .get(uri, headers: _headers(token: s.accessToken))
        .timeout(_timeout);
    final data = _decode(res);
    final out = <String, CloudRow>{};
    if (data is List) {
      for (final r in data.whereType<Map>()) {
        final kind = r['kind'] as String?;
        final updated = DateTime.tryParse((r['updated_at'] as String?) ?? '');
        if (kind == null || updated == null) continue;
        final payload = r['payload'];
        out[kind] = CloudRow(
          kind,
          payload is Map ? Map<String, dynamic>.from(payload) : {},
          updated,
        );
      }
    }
    return out;
  }

  /// Crea o reemplaza el bloque [kind]. Devuelve la hora del servidor.
  static Future<DateTime> upsert(
    SupabaseSession s,
    String kind,
    Map<String, dynamic> payload,
  ) async {
    final uri = Uri.parse('$url/rest/v1/cloud_data').replace(
      queryParameters: {'on_conflict': 'user_id,kind', 'select': 'updated_at'},
    );
    final res = await http
        .post(
          uri,
          headers: {
            ..._headers(token: s.accessToken),
            'Prefer': 'resolution=merge-duplicates,return=representation',
          },
          body: jsonEncode({
            'user_id': s.userId,
            'kind': kind,
            'payload': payload,
          }),
        )
        .timeout(_timeout);
    final data = _decode(res);
    if (data is List && data.isNotEmpty && data.first is Map) {
      final t = DateTime.tryParse(
        ((data.first as Map)['updated_at'] as String?) ?? '',
      );
      if (t != null) return t;
    }
    return DateTime.now().toUtc();
  }
}

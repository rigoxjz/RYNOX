import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../dao/playlist_dao.dart';
import '../dao/supabase_dao.dart';
import '../dto/playlist_dto.dart';
import 'play_history_controller.dart';
import 'playlist_controller.dart';
import 'profile_controller.dart';

/// Cuenta opcional en Supabase: inicia sesión y respalda en la nube el nombre
/// y la foto del perfil, los Favoritos y demás playlists, y el historial.
///
/// La cuenta queda ligada al perfil local que estaba activo al iniciar sesión
/// (solo ese perfil se sincroniza). La app funciona igual sin cuenta.
class CloudSyncController extends ChangeNotifier {
  CloudSyncController._();
  static final CloudSyncController instance = CloudSyncController._();

  static const String _sessionFile = 'rynox_cloud_session.json';
  static const List<String> _kinds = ['profile', 'playlists', 'history'];
  static const int _maxHistory = 150;

  PlaylistController? _playlists;
  PlayHistoryController? _history;
  ProfileController? _profiles;

  bool _attached = false;
  SupabaseSession? _session;
  String? _linkedProfileId;
  final Map<String, String> _lastSync = {};
  final Set<String> _dirty = {};

  bool _syncing = false;
  bool _applying = false;
  String? _lastError;
  DateTime? _lastSyncedAt;
  DateTime? _lastAttempt;
  String? _profileSig;
  Timer? _pushTimer;

  // ───────────────────────── Estado público ─────────────────────────

  bool get signedIn => _session != null;
  String? get email => _session?.email;
  bool get syncing => _syncing;
  String? get lastError => _lastError;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  String get activeProfileName => _profiles?.activeProfile.name ?? '';

  String get linkedProfileName {
    final id = _linkedProfileId;
    final profiles = _profiles;
    if (id == null || profiles == null) return '';
    for (final p in profiles.profiles) {
      if (p.id == id) return p.name;
    }
    return '';
  }

  bool get linkedIsActive =>
      _profiles != null && _profiles!.activeProfileId == _linkedProfileId;

  // ───────────────────────── Arranque ─────────────────────────

  Future<void> attach({
    required PlaylistController playlists,
    required PlayHistoryController history,
    required ProfileController profiles,
  }) async {
    if (_attached) return;
    _attached = true;
    _playlists = playlists;
    _history = history;
    _profiles = profiles;

    await _loadSession();

    PlaylistDao.onChanged = () => _markDirty('playlists');
    PlayHistoryController.onChanged = () => _markDirty('history');
    profiles.addListener(_onProfiles);
    _profileSig = await _currentProfileSig();

    if (signedIn) unawaited(sync());
  }

  void onAppResumed() {
    if (!signedIn) return;
    final last = _lastAttempt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 60)) {
      return;
    }
    unawaited(sync());
  }

  // ───────────────────────── Cuenta ─────────────────────────

  /// `true` si la cuenta quedó con sesión iniciada; `false` si falta confirmar
  /// el correo.
  Future<bool> signUp({
    required String email,
    required String password,
    required String name,
  }) async {
    final profiles = _profiles;
    if (profiles != null &&
        name.isNotEmpty &&
        name != profiles.activeProfile.name) {
      await profiles.renameProfile(profiles.activeProfileId, name);
    }
    final session = await SupabaseDao.signUp(
      email: email,
      password: password,
      name: name,
    );
    if (session == null) return false;
    await _startSession(session);
    return true;
  }

  Future<void> signIn({required String email, required String password}) async {
    final session = await SupabaseDao.signIn(email: email, password: password);
    await _startSession(session);
  }

  Future<void> resendConfirmation(String email) =>
      SupabaseDao.resendConfirmation(email);

  Future<void> signOut() async {
    final token = _session?.accessToken;
    _pushTimer?.cancel();
    _session = null;
    _linkedProfileId = null;
    _lastSync.clear();
    _dirty.clear();
    _lastError = null;
    _lastSyncedAt = null;
    await _deleteSessionFile();
    notifyListeners();
    if (token != null) unawaited(SupabaseDao.signOut(token));
  }

  Future<void> _startSession(SupabaseSession session) async {
    _session = session;
    _linkedProfileId = _profiles?.activeProfileId;
    _lastSync.clear();
    _dirty.clear();
    _lastError = null;
    _profileSig = await _currentProfileSig();
    await _persist();
    notifyListeners();
    unawaited(sync());
  }

  // ───────────────────────── Sincronización ─────────────────────────

  void _onProfiles() {
    if (!signedIn || _applying || !linkedIsActive) return;
    unawaited(() async {
      final sig = await _currentProfileSig();
      if (sig != _profileSig) {
        _profileSig = sig;
        _markDirty('profile');
      }
    }());
  }

  void _markDirty(String kind) {
    if (_applying || !signedIn || !linkedIsActive) return;
    _dirty.add(kind);
    unawaited(_persist());
    _schedulePush();
  }

  void _schedulePush() {
    _pushTimer?.cancel();
    _pushTimer = Timer(const Duration(seconds: 4), () => unawaited(sync()));
  }

  Future<void> sync() async {
    if (!signedIn || _syncing || !linkedIsActive) return;
    _syncing = true;
    _lastAttempt = DateTime.now();
    _lastError = null;
    notifyListeners();
    try {
      final session = await _validSession();
      final rows = await SupabaseDao.fetchAll(session);
      for (final kind in _kinds) {
        await _syncKind(kind, rows[kind], session);
      }
      _lastSyncedAt = DateTime.now();
    } catch (e) {
      if (e is SupabaseException && e.isAuthError) {
        _lastError = 'Tu sesión expiró. Inicia sesión de nuevo.';
        await _expireSession();
      } else {
        _lastError = friendlyError(e);
      }
    } finally {
      _applying = false;
      _syncing = false;
      notifyListeners();
    }
    // Cambios hechos mientras sincronizaba.
    if (_lastError == null && _dirty.isNotEmpty && signedIn) _schedulePush();
  }

  Future<SupabaseSession> _validSession() async {
    var s = _session!;
    if (s.expiresAt.isBefore(DateTime.now().add(const Duration(seconds: 60)))) {
      s = await SupabaseDao.refresh(s.refreshToken);
      _session = s;
      await _persist();
    }
    return s;
  }

  /// Sesión inválida: se cierra solo en este teléfono. Los datos locales
  /// (favoritos, playlists, historial) NO se borran.
  Future<void> _expireSession() async {
    _pushTimer?.cancel();
    _session = null;
    _linkedProfileId = null;
    _lastSync.clear();
    _dirty.clear();
    await _deleteSessionFile();
  }

  Future<void> _syncKind(String kind, CloudRow? row, SupabaseSession s) async {
    final last = DateTime.tryParse(_lastSync[kind] ?? '');
    final isDirty = _dirty.contains(kind);

    // Nada en la nube todavía: sube lo local (si hay algo que valga la pena).
    if (row == null) {
      final local = await _localPayload(kind);
      if (_hasContent(kind, local)) await _push(kind, local, s);
      return;
    }

    final cloudChanged = last == null || row.updatedAt.isAfter(last);

    if (!cloudChanged) {
      if (isDirty) await _push(kind, await _localPayload(kind), s);
      return;
    }

    if (kind == 'profile') {
      if (isDirty && last != null) {
        await _push(kind, await _localPayload(kind), s);
      } else {
        await _applyRemote(kind, row.payload);
        _lastSync[kind] = row.updatedAt.toIso8601String();
        _dirty.remove(kind);
        await _persist();
      }
      return;
    }

    if (last == null || isDirty) {
      // Primera vez en este teléfono, o cambió en ambos lados: se unen.
      final local = await _localPayload(kind);
      final merged = _merge(kind, local, row.payload);
      await _applyRemote(kind, merged);
      await _push(kind, merged, s);
    } else {
      // Solo cambió en la nube (otro teléfono): se copia tal cual.
      await _applyRemote(kind, row.payload);
      _lastSync[kind] = row.updatedAt.toIso8601String();
      _dirty.remove(kind);
      await _persist();
    }
  }

  Future<void> _push(
    String kind,
    Map<String, dynamic> payload,
    SupabaseSession s,
  ) async {
    final updated = await SupabaseDao.upsert(s, kind, payload);
    _lastSync[kind] = updated.toIso8601String();
    _dirty.remove(kind);
    await _persist();
  }

  // ───────────────────────── Datos locales ↔ nube ─────────────────────────

  Future<Map<String, dynamic>> _localPayload(String kind) async {
    switch (kind) {
      case 'playlists':
        return {
          'playlists': [
            for (final p in _playlists?.playlists ?? const <LocalPlaylistDto>[])
              p.toJson(),
          ],
        };
      case 'history':
        return {
          'entries': [
            for (final e in _history?.entries ?? const <PlayHistoryEntry>[])
              e.toJson(),
          ],
        };
      default:
        final p = _profiles!.activeProfile;
        String? avatar;
        final path = p.avatarPath;
        if (path != null && path.isNotEmpty) {
          try {
            final f = File(path);
            if (await f.exists()) avatar = base64Encode(await f.readAsBytes());
          } catch (_) {}
        }
        return {'name': p.name, if (avatar != null) 'avatar': avatar};
    }
  }

  bool _hasContent(String kind, Map<String, dynamic> payload) {
    switch (kind) {
      case 'playlists':
        return (payload['playlists'] as List?)?.isNotEmpty ?? false;
      case 'history':
        return (payload['entries'] as List?)?.isNotEmpty ?? false;
      default:
        final name = (payload['name'] as String?)?.trim() ?? '';
        return (name.isNotEmpty && name != 'Principal') ||
            payload['avatar'] != null;
    }
  }

  Future<void> _applyRemote(String kind, Map<String, dynamic> payload) async {
    _applying = true;
    try {
      switch (kind) {
        case 'playlists':
          await _playlists?.replaceAll(_parsePlaylists(payload));
          break;
        case 'history':
          await _history?.replaceEntries(_parseHistory(payload));
          break;
        default:
          final name = (payload['name'] as String?)?.trim() ?? '';
          final b64 = payload['avatar'] as String?;
          Uint8List? bytes;
          if (b64 != null && b64.isNotEmpty) {
            try {
              bytes = base64Decode(b64);
            } catch (_) {}
          }
          if (name.isNotEmpty) {
            await _profiles?.saveOnboardingProfile(
              name: name,
              avatarBytes: bytes,
            );
            _profileSig = await _currentProfileSig();
          }
      }
    } finally {
      _applying = false;
    }
  }

  List<LocalPlaylistDto> _parsePlaylists(Map<String, dynamic> payload) => [
        for (final m in (payload['playlists'] as List? ?? const []))
          if (m is Map)
            LocalPlaylistDto.fromJson(Map<String, dynamic>.from(m)),
      ];

  List<PlayHistoryEntry> _parseHistory(Map<String, dynamic> payload) => [
        for (final m in (payload['entries'] as List? ?? const []))
          if (m is Map)
            ?PlayHistoryEntry.fromJson(Map<String, dynamic>.from(m)),
      ];

  Map<String, dynamic> _merge(
    String kind,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    if (kind == 'playlists') {
      final merged = _mergePlaylists(
        _parsePlaylists(local),
        _parsePlaylists(remote),
      );
      return {'playlists': merged.map((p) => p.toJson()).toList()};
    }
    final merged = _mergeHistory(_parseHistory(local), _parseHistory(remote));
    return {'entries': merged.map((e) => e.toJson()).toList()};
  }

  List<LocalPlaylistDto> _mergePlaylists(
    List<LocalPlaylistDto> local,
    List<LocalPlaylistDto> remote,
  ) {
    final remoteById = {for (final p in remote) p.id: p};
    final seen = <String>{};
    final out = <LocalPlaylistDto>[];
    for (final l in local) {
      if (l.id.isEmpty) continue;
      seen.add(l.id);
      final r = remoteById[l.id];
      if (r == null) {
        out.add(l);
        continue;
      }
      final ids = l.tracks.map((t) => t.id).toSet();
      final extra = r.tracks.where((t) => !ids.contains(t.id));
      final newer = r.updatedAt.isAfter(l.updatedAt) ? r : l;
      out.add(
        LocalPlaylistDto(
          id: l.id,
          name: newer.name,
          tracks: [...l.tracks, ...extra],
          createdAt: l.createdAt.isBefore(r.createdAt) ? l.createdAt : r.createdAt,
          updatedAt: newer.updatedAt,
          sourceId: l.sourceId ?? r.sourceId,
          thumbs: l.thumbs.isNotEmpty ? l.thumbs : r.thumbs,
          coverData: newer.coverData,
        ),
      );
    }
    for (final r in remote) {
      if (r.id.isNotEmpty && !seen.contains(r.id)) out.add(r);
    }
    return out;
  }

  List<PlayHistoryEntry> _mergeHistory(
    List<PlayHistoryEntry> local,
    List<PlayHistoryEntry> remote,
  ) {
    final byId = <String, PlayHistoryEntry>{};
    for (final e in [...local, ...remote]) {
      final prev = byId[e.track.id];
      if (prev == null) {
        byId[e.track.id] = e;
        continue;
      }
      final newer = prev.lastPlayed.isAfter(e.lastPlayed) ? prev : e;
      byId[e.track.id] = PlayHistoryEntry(
        track: newer.track,
        lastPlayed: newer.lastPlayed,
        plays: prev.plays > e.plays ? prev.plays : e.plays,
      );
    }
    final out = byId.values.toList()
      ..sort((a, b) => b.lastPlayed.compareTo(a.lastPlayed));
    return out.take(_maxHistory).toList();
  }

  Future<String> _currentProfileSig() async {
    final p = _profiles?.activeProfile;
    if (p == null) return '';
    var stamp = 0;
    final path = p.avatarPath;
    if (path != null && path.isNotEmpty) {
      try {
        final f = File(path);
        if (await f.exists()) {
          stamp = (await f.lastModified()).millisecondsSinceEpoch;
        }
      } catch (_) {}
    }
    return '${p.name}|$stamp';
  }

  // ───────────────────────── Sesión en disco ─────────────────────────
  // Solo en la carpeta privada de la app: NO se incluye en el respaldo de la
  // carpeta pública, para no dejar el token a la vista.

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_sessionFile');
  }

  Future<void> _loadSession() async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final data = jsonDecode(await f.readAsString());
      if (data is! Map) return;
      _session = SupabaseSession.fromJson(
        Map<String, dynamic>.from(data['session'] as Map),
      );
      _linkedProfileId = data['linkedProfileId'] as String?;
      final last = data['lastSync'];
      if (last is Map) {
        _lastSync
          ..clear()
          ..addAll(last.map((k, v) => MapEntry(k.toString(), v.toString())));
      }
      final dirty = data['dirty'];
      if (dirty is List) _dirty.addAll(dirty.map((e) => e.toString()));
    } catch (_) {
      _session = null;
    }
  }

  Future<void> _persist() async {
    final s = _session;
    if (s == null) return;
    try {
      final f = await _file();
      await f.writeAsString(
        jsonEncode({
          'session': s.toJson(),
          'linkedProfileId': _linkedProfileId,
          'lastSync': _lastSync,
          'dirty': _dirty.toList(),
        }),
        flush: true,
      );
    } catch (_) {}
  }

  Future<void> _deleteSessionFile() async {
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  // ───────────────────────── Mensajes ─────────────────────────

  static String friendlyError(Object e) {
    if (e is SupabaseException) {
      switch (e.code) {
        case 'invalid_credentials':
          return 'Correo o contraseña incorrectos.';
        case 'email_not_confirmed':
          return 'Aún no confirmas tu correo. Revisa tu bandeja de entrada (y spam).';
        case 'user_already_exists':
        case 'email_exists':
          return 'Ese correo ya tiene una cuenta. Inicia sesión.';
        case 'weak_password':
          return 'La contraseña es muy débil. Usa al menos 6 caracteres.';
        case 'email_address_invalid':
        case 'validation_failed':
          return 'Revisa que el correo sea válido.';
        case 'over_email_send_rate_limit':
        case 'over_request_rate_limit':
          return 'Demasiados intentos. Espera un momento e inténtalo de nuevo.';
        case 'signup_disabled':
          return 'El registro de cuentas nuevas está desactivado.';
      }
      if (e.status == 429) {
        return 'Demasiados intentos. Espera un momento e inténtalo de nuevo.';
      }
      if (e.status == 404 && e.message.contains('cloud_data')) {
        return 'Falta crear la tabla en Supabase (ejecuta supabase/schema.sql).';
      }
      return 'Error del servidor (${e.status}). ${e.message}';
    }
    if (e is TimeoutException) {
      return 'La conexión tardó demasiado. Inténtalo de nuevo.';
    }
    if (e is SocketException || e is http.ClientException) {
      return 'Sin conexión a internet.';
    }
    return 'No se pudo completar la operación.';
  }
}

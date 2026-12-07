import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'telemetry_dao.dart';
import 'update_dao.dart';

/// Automatic error & crash reporting to Software Escobedo's server
/// (`apolo_errores.php`, panel: admin.php?seccion=errores_apolo).
///
/// - Flutter framework errors (broken screens) → tipo `error`.
/// - Uncaught async/platform errors → tipo `crash`.
/// - Native Android crashes (written by NativeCrashRecorder.kt) → tipo `crash`,
///   fatal, sent the next time the app opens.
/// - Playback failures reported by PlayerController → tipo `reproduccion`.
///
/// Events are queued on disk and sent in batches, so reports made offline
/// arrive later. The same error is sent at most [_maxPerFingerprint] times per
/// session to avoid flooding the server from a loop.
class ErrorReportDao {
  ErrorReportDao._();

  static const String endpointUrl =
      'https://softwarescobedo.com.mx/api_validacion/apolo_errores.php';
  static const String _apiKey = 'APOLO_MUSIC_2026_TEL_#5E2B9D4A7C1F';
  static const String _queueFile = 'apolo_error_queue.json';
  static const String _nativeCrashFile = 'apolo_native_crash.txt';
  static const int _maxQueue = 60;
  static const int _maxPerFingerprint = 3;

  static final List<Map<String, dynamic>> _queue = [];
  static final Map<String, int> _sentThisSession = {};
  static bool _installed = false;
  static bool _sending = false;
  static Timer? _flushTimer;
  static String? _clientId;

  /// Who is using the app; filled in by the app once profiles load.
  static String Function()? userName;

  /// Song playing when the error happened ("Title - Artist").
  static String? Function()? currentSong;

  /// Screen the user is on (set by RootShell / NowPlaying).
  static String currentScreen = 'Inicio';

  /// Hooks the global error handlers. Call first thing in main().
  static void install() {
    if (_installed) return;
    _installed = true;

    final previousFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      previousFlutter?.call(details);
      if (details.silent) return;
      report(
        details.exception,
        details.stack,
        tipo: 'error',
        extra: {
          if (details.library != null) 'libreria': details.library,
          if (details.context != null) 'donde': details.context.toString(),
        },
      );
    };

    final previousPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      report(error, stack, tipo: 'crash');
      return previousPlatform?.call(error, stack) ?? true;
    };

    unawaited(_bootstrap());
  }

  static Future<void> _bootstrap() async {
    await _loadQueue();
    await _collectNativeCrash();
    // Give startup (backup restore, profile load) a moment before sending.
    _scheduleFlush(const Duration(seconds: 12));
  }

  /// Reports an error. Safe to call from anywhere; never throws.
  static void report(
    Object error,
    StackTrace? stack, {
    String tipo = 'error',
    bool fatal = false,
    Map<String, dynamic>? extra,
  }) {
    try {
      if (_isHarmless(error)) return;
      final stackText = (stack ?? StackTrace.current).toString();
      final errorType = error.runtimeType.toString();
      final message = _clip(error.toString(), 2000);
      final fp = '$tipo|$errorType|${_firstAppFrame(stackText) ?? message}';
      final count = (_sentThisSession[fp] ?? 0) + 1;
      _sentThisSession[fp] = count;
      if (count > _maxPerFingerprint) return;

      if (kDebugMode) {
        debugPrint('[ErrorReport] $tipo $errorType: $message');
      }

      _enqueue({
        'tipo': tipo,
        'fatal': fatal,
        'error_tipo': errorType,
        'mensaje': message,
        'stack': _clip(stackText, 12000),
        'contexto': _context(extra),
        'ocurrido_en': DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  /// Noise that doesn't affect the user, e.g. Flutter's EventChannel
  /// complaining when a subscription is cancelled after the native side
  /// was already torn down (activity recreated).
  static bool _isHarmless(Object error) {
    final msg = error.toString();
    if (msg.contains('No active stream to cancel')) return true;
    // No internet / DNS down: expected on mobile, not an app failure.
    if (error is SocketException || msg.contains('SocketException')) {
      return msg.contains('Failed host lookup') ||
          msg.contains('Network is unreachable') ||
          msg.contains('No address associated with hostname') ||
          msg.contains('Connection reset by peer') ||
          msg.contains('Software caused connection abort');
    }
    return false;
  }

  static Map<String, dynamic> _context(Map<String, dynamic>? extra) {
    String? song;
    try {
      song = currentSong?.call();
    } catch (_) {}
    return {'pantalla': currentScreen, 'cancion': ?song, ...?extra};
  }

  static void _enqueue(Map<String, dynamic> event) {
    _queue.add(event);
    if (_queue.length > _maxQueue) {
      _queue.removeRange(0, _queue.length - _maxQueue);
    }
    unawaited(_saveQueue());
    _scheduleFlush(
      event['fatal'] == true ? Duration.zero : const Duration(seconds: 20),
    );
  }

  static void _scheduleFlush(Duration delay) {
    if (_flushTimer?.isActive ?? false) {
      if (delay != Duration.zero) return;
      _flushTimer!.cancel();
    }
    _flushTimer = Timer(delay, () => unawaited(flush()));
  }

  /// Sends queued events. Keeps them on disk if the server can't be reached.
  static Future<void> flush() async {
    if (_sending || _queue.isEmpty) return;
    _sending = true;
    final batch = List<Map<String, dynamic>>.from(_queue.take(20));
    try {
      _clientId ??= await TelemetryDao.loadOrCreateClientId();
      String? name;
      try {
        name = userName?.call();
      } catch (_) {}
      final payload = {
        'client_id': _clientId,
        'nombre_usuario': ?name,
        'perfil_activo': ?name,
        'app_version': UpdateDao.currentVersion,
        'plataforma': Platform.operatingSystem,
        'os_version': Platform.operatingSystemVersion,
        'dispositivo': _deviceLabel(),
        'eventos': batch,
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
      // 4xx other than rate limiting means the batch is bad: drop it.
      final delivered =
          resp.statusCode == 200 ||
          (resp.statusCode >= 400 &&
              resp.statusCode < 500 &&
              resp.statusCode != 429);
      if (delivered) {
        _queue.removeRange(0, batch.length.clamp(0, _queue.length));
        await _saveQueue();
      }
    } catch (_) {
      // Offline: retry later.
    } finally {
      _sending = false;
    }
    if (_queue.isNotEmpty) {
      _scheduleFlush(const Duration(minutes: 2));
    }
  }

  /// Picks up a native crash recorded by NativeCrashRecorder.kt.
  static Future<void> _collectNativeCrash() async {
    if (!Platform.isAndroid) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}/$_nativeCrashFile');
      if (!await f.exists()) return;
      final text = await f.readAsString();
      await f.delete();
      final split = text.indexOf('\n---\n');
      final header = split >= 0 ? text.substring(0, split) : '';
      final stack = split >= 0 ? text.substring(split + 5) : text;
      final fields = <String, String>{};
      for (final line in header.split('\n')) {
        final i = line.indexOf('=');
        if (i > 0) fields[line.substring(0, i)] = line.substring(i + 1);
      }
      _enqueue({
        'tipo': 'crash',
        'fatal': true,
        'error_tipo': fields['type'] ?? 'NativeCrash',
        'mensaje': fields['message']?.isNotEmpty == true
            ? fields['message']
            : 'La app se cerró inesperadamente',
        'stack': _clip(stack, 12000),
        'contexto': {
          'origen': 'android_nativo',
          'hilo': ?fields['thread'],
          'modelo': ?fields['device'],
        },
        'ocurrido_en': fields['date'] ?? DateTime.now().toIso8601String(),
      });
    } catch (_) {}
  }

  static Future<File?> _file() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}/$_queueFile');
    } catch (_) {
      return null;
    }
  }

  static Future<void> _loadQueue() async {
    try {
      final f = await _file();
      if (f == null || !await f.exists()) return;
      final data = jsonDecode(await f.readAsString());
      if (data is List) {
        _queue.insertAll(
          0,
          data.whereType<Map>().map((m) => Map<String, dynamic>.from(m)),
        );
      }
    } catch (_) {}
  }

  static Future<void> _saveQueue() async {
    try {
      final f = await _file();
      if (f == null) return;
      await f.writeAsString(jsonEncode(_queue), flush: true);
    } catch (_) {}
  }

  static String? _firstAppFrame(String stack) {
    for (final line in stack.split('\n')) {
      if (line.contains('package:apple_ytm/')) {
        return line.replaceAll(RegExp(r':\d+(:\d+)?'), '').trim();
      }
    }
    return null;
  }

  static String _clip(String s, int max) =>
      s.length <= max ? s : s.substring(0, max);

  static String _deviceLabel() {
    final model = UpdateDao.deviceModel;
    if (model != null && model.isNotEmpty) return model;
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty && host != 'localhost') {
        return '${Platform.operatingSystem} ($host)';
      }
    } catch (_) {}
    return Platform.operatingSystem;
  }
}

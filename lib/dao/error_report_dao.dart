import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Local-only error log. Nothing is sent over the network.
///
/// Keeps the same API the rest of the app already calls (`report`, `userName`,
/// `currentSong`, `currentScreen`) so no call site changes; errors are only
/// printed in debug builds.
class ErrorReportDao {
  ErrorReportDao._();

  static const String _nativeCrashFile = 'apolo_native_crash.txt';
  static bool _installed = false;

  static String Function()? userName;
  static String? Function()? currentSong;
  static String currentScreen = 'Inicio';

  /// Hooks the global handlers (they only log in debug) and discards any
  /// native crash file left by NativeCrashRecorder.kt.
  static void install() {
    if (_installed) return;
    _installed = true;

    final previousFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      previousFlutter?.call(details);
      if (details.silent) return;
      report(details.exception, details.stack, tipo: 'error');
    };

    final previousPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      report(error, stack, tipo: 'crash');
      return previousPlatform?.call(error, stack) ?? true;
    };

    unawaited(_discardNativeCrash());
  }

  static void report(
    Object error,
    StackTrace? stack, {
    String tipo = 'error',
    bool fatal = false,
    Map<String, dynamic>? extra,
  }) {
    if (kDebugMode) {
      debugPrint('[Error:$tipo] ${error.runtimeType}: $error');
    }
  }

  static Future<void> _discardNativeCrash() async {
    if (!Platform.isAndroid) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}/$_nativeCrashFile');
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

import 'dart:io';

import 'package:flutter/services.dart';

/// Progress bars in the notification shade (`apolo/progress`, see
/// ProgressNotifier.kt): song downloads (kept alive by a foreground service)
/// and app updates. Android only; elsewhere every call is a no-op.
class ProgressNotificationDao {
  static const MethodChannel _channel = MethodChannel('apolo/progress');

  /// "Detener" tapped on the download notification.
  static set onCancelDownloads(void Function()? handler) {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'cancelDownloads') handler?.call();
    });
  }

  static Future<void> _invoke(String method, Map<String, Object?> args) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method, args);
    } catch (_) {}
  }

  /// [progress] 0..1, or null for an indeterminate bar.
  static Future<void> downloadProgress({
    required String title,
    required String text,
    double? progress,
  }) =>
      _invoke('downloadProgress', {'title': title, 'text': text, 'progress': progress});

  /// Removes the progress bar; shows a dismissible summary when [title] is set.
  static Future<void> downloadDone({String? title, String? text}) =>
      _invoke('downloadDone', {'title': title, 'text': text});

  static Future<void> updateProgress({
    required String title,
    required String text,
    double? progress,
  }) =>
      _invoke('updateProgress', {'title': title, 'text': text, 'progress': progress});

  static Future<void> updateDone() => _invoke('updateDone', const {});
}

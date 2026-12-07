import 'dart:io';

import 'package:flutter/services.dart';

/// Text shared to Apolo from other apps (`apolo/share`, ACTION_SEND), e.g.
/// TikTok → Compartir → Apolo. Android only.
class ShareIntentDao {
  static const MethodChannel _channel = MethodChannel('apolo/share');

  /// Called when something is shared while Apolo is already open.
  static set onShared(void Function(String text)? handler) {
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShared' && call.arguments is String) {
        handler?.call(call.arguments as String);
      }
    });
  }

  /// Text that launched Apolo (cold start), if any. Returned only once.
  static Future<String?> takeSharedText() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('takeSharedText');
    } catch (_) {
      return null;
    }
  }
}

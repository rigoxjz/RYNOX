import 'dart:io';

import 'package:flutter/services.dart';

/// Song carried by a tapped notification.
class NotificationTapDto {
  final String videoId;
  final String? title;
  final String? artist;
  final int? durationSeconds;

  const NotificationTapDto({
    required this.videoId,
    this.title,
    this.artist,
    this.durationSeconds,
  });

  static NotificationTapDto? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['videoId'];
    if (id is! String || id.isEmpty) return null;
    final dur = raw['durationSeconds'];
    return NotificationTapDto(
      videoId: id,
      title: raw['title'] as String?,
      artist: raw['artist'] as String?,
      durationSeconds: dur is int && dur > 0 ? dur : null,
    );
  }
}

/// Native local notifications (`rynox/notifications`, see CommunityNotifier.kt).
/// Android only; elsewhere every call is a no-op.
class NotificationDao {
  static const MethodChannel _channel = MethodChannel('rynox/notifications');

  static void Function(NotificationTapDto tap)? _onTap;

  /// Called when the user taps a notification while Rynox is open.
  static set onTap(void Function(NotificationTapDto tap)? handler) {
    _onTap = handler;
    if (!Platform.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTap') {
        final tap = NotificationTapDto.fromMap(call.arguments);
        if (tap != null) _onTap?.call(tap);
      }
    });
  }

  static Future<bool> hasPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('hasPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Shows Android 13's permission dialog if needed. Returns whether
  /// notifications are allowed afterwards.
  static Future<bool> requestPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Asks (once) to exempt Rynox from battery optimization so the system does
  /// not kill music playback or hide its notification (Huawei, Xiaomi...).
  static Future<void> requestIgnoreBatteryOptimizations() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }

  static Future<bool> show({
    required int id,
    required String title,
    required String body,
    NotificationTapDto? song,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('show', {
            'id': id,
            'title': title,
            'body': body,
            'videoId': song?.videoId,
            'songTitle': song?.title,
            'artist': song?.artist,
            'durationSeconds': song?.durationSeconds,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Song from the notification that launched Rynox (cold start), if any.
  static Future<NotificationTapDto?> takeLaunchPayload() async {
    if (!Platform.isAndroid) return null;
    try {
      return NotificationTapDto.fromMap(
        await _channel.invokeMethod<Object?>('takeLaunchPayload'),
      );
    } catch (_) {
      return null;
    }
  }
}

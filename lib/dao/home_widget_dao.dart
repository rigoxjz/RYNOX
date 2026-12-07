import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Keeps the Android home-screen widget (ApoloWidgetProvider) in sync with
/// the audio handler: title, artist, play/pause state and artwork.
class HomeWidgetDao {
  static const MethodChannel _channel = MethodChannel('apolo/widget');

  final BaseAudioHandler _handler;
  final List<StreamSubscription<dynamic>> _subs = [];

  MediaItem? _item;
  bool _playing = false;
  String? _artPath;
  String? _artForId;

  HomeWidgetDao(this._handler);

  void start() {
    if (!Platform.isAndroid) return;
    _subs.add(_handler.mediaItem.listen((item) {
      _item = item;
      unawaited(_push());
      if (item != null && item.id != _artForId) unawaited(_loadArt(item));
    }));
    _subs.add(
      _handler.playbackState
          .map((s) => s.playing)
          .distinct()
          .listen((playing) {
        _playing = playing;
        unawaited(_push());
      }),
    );
  }

  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
  }

  Future<void> _push() async {
    try {
      await _channel.invokeMethod<void>('update', {
        'title': _item?.title,
        'artist': _item?.artist,
        'playing': _playing,
        'artPath': _artPath,
      });
    } catch (_) {}
  }

  /// Resolves the artwork to a local file (downloads remote covers once).
  Future<void> _loadArt(MediaItem item) async {
    _artForId = item.id;
    final uri = item.artUri;
    String? path;
    try {
      if (uri == null) {
        path = null;
      } else if (uri.scheme == 'file') {
        path = uri.toFilePath();
      } else if (uri.scheme == 'http' || uri.scheme == 'https') {
        final dir = Directory('${(await getTemporaryDirectory()).path}/widget_art');
        await dir.create(recursive: true);
        final file = File('${dir.path}/${item.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.jpg');
        if (!await file.exists()) {
          final resp = await http.get(uri).timeout(const Duration(seconds: 10));
          if (resp.statusCode != 200) return;
          // Keep only the current cover around.
          await for (final f in dir.list()) {
            if (f is File) await f.delete();
          }
          await file.writeAsBytes(resp.bodyBytes, flush: true);
        }
        path = file.path;
      }
    } catch (_) {
      path = null;
    }
    if (_artForId != item.id) return; // track changed meanwhile
    _artPath = path;
    await _push();
  }
}

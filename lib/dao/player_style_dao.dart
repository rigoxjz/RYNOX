import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Look of the Now Playing screen.
enum PlayerStyle {
  classic('Predeterminado'),
  image('Como en la imagen');

  final String label;
  const PlayerStyle(this.label);
}

/// Stores the Now Playing style in its own file (`rynox_player_style.json`)
/// so it does not touch the rest of the playback settings.
class PlayerStyleStore {
  static const String fileName = 'rynox_player_style.json';

  static final ValueNotifier<PlayerStyle> style =
      ValueNotifier<PlayerStyle>(PlayerStyle.classic);
  static bool _loaded = false;

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$fileName');
  }

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      style.value = PlayerStyle.values.firstWhere(
        (e) => e.name == j['style'],
        orElse: () => PlayerStyle.classic,
      );
    } catch (_) {}
  }

  static Future<void> set(PlayerStyle value) async {
    style.value = value;
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode({'style': value.name}), flush: true);
    } catch (_) {}
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'backup_dao.dart';

/// Hidden extras: whether Apolo's Olympus (7 taps on the logo) was already
/// discovered. Saved in `apolo_easter_eggs.json` (part of the backup).
class EasterEggDao {
  EasterEggDao._();

  static const String fileName = 'apolo_easter_eggs.json';

  /// Times the Olympus animation was opened.
  static int olympusVisits = 0;

  static Future<File?> _file() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      return File('${dir.path}/$fileName');
    } catch (_) {
      return null;
    }
  }

  static Future<void> load() async {
    try {
      final f = await _file();
      if (f == null || !await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map) return;
      olympusVisits = (j['olympus_visits'] as num?)?.toInt() ?? 0;
    } catch (_) {}
  }

  static Future<void> _save() async {
    try {
      final f = await _file();
      if (f == null) return;
      await f.writeAsString(
        jsonEncode({'olympus_visits': olympusVisits}),
        flush: true,
      );
      BackupDao.scheduleBackup(reason: 'easter_egg');
    } catch (_) {}
  }

  static Future<void> markOlympusVisit() async {
    olympusVisits++;
    await _save();
  }

  // ------------------------------------------------------------ sound fx

  /// A few players in turn, so quick effects (lyre strings)
  /// overlap instead of cutting each other off.
  static final List<AudioPlayer> _fx = [];
  static int _nextFx = 0;

  /// Plays a short effect from `assets/sfx/` over the music, without taking
  /// the audio focus (the song keeps playing).
  static Future<void> playFx(String name, {double volume = 1}) async {
    try {
      if (_fx.length < 3) {
        _fx.add(
          AudioPlayer(
            handleInterruptions: false,
            handleAudioSessionActivation: false,
          ),
        );
      }
      final fx = _fx[_nextFx % _fx.length];
      _nextFx++;
      await fx.setAsset('assets/sfx/$name');
      await fx.setVolume(volume);
      await fx.play();
    } catch (_) {}
  }
}

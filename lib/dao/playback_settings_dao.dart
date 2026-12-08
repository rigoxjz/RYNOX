import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../dto/stream_dto.dart';
import 'backup_dao.dart';

/// When the Canvas (muted looping video behind Now Playing) plays.
enum CanvasMode {
  off('Apagado'),
  wifi('Solo con Wi-Fi'),
  always('Siempre');

  final String label;
  const CanvasMode(this.label);
}

/// How the cover looks in Now Playing.
enum CoverStyle {
  square('Cuadro', 'Portada en un cuadro, como Spotify'),
  disc('Disco giratorio', 'Gira como un vinilo mientras suena'),
  video('Video', 'Video de fondo si la canción tiene; si no, portada grande'),
  full('Portada grande', 'La portada a pantalla completa');

  final String label;
  final String hint;
  const CoverStyle(this.label, this.hint);
}

/// Playback preferences (`rynox_playback.json`, included in the backup).
class PlaybackSettings {
  /// Fade between songs, in seconds (0 = off).
  final int crossfadeSeconds;
  final StreamQuality wifiQuality;
  final StreamQuality mobileQuality;

  /// With no connection, skip songs that aren't downloaded instead of
  /// stopping on an error.
  final bool offlineSkip;
  final bool autoplayRadio;
  final CanvasMode canvas;

  /// How the cover is drawn in Now Playing.
  final CoverStyle coverStyle;

  const PlaybackSettings({
    this.crossfadeSeconds = 0,
    this.wifiQuality = StreamQuality.high,
    this.mobileQuality = StreamQuality.high,
    this.offlineSkip = true,
    this.autoplayRadio = true,
    this.canvas = CanvasMode.wifi,
    this.coverStyle = CoverStyle.square,
  });

  PlaybackSettings copyWith({
    int? crossfadeSeconds,
    StreamQuality? wifiQuality,
    StreamQuality? mobileQuality,
    bool? offlineSkip,
    bool? autoplayRadio,
    CanvasMode? canvas,
    CoverStyle? coverStyle,
  }) =>
      PlaybackSettings(
        crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
        wifiQuality: wifiQuality ?? this.wifiQuality,
        mobileQuality: mobileQuality ?? this.mobileQuality,
        offlineSkip: offlineSkip ?? this.offlineSkip,
        autoplayRadio: autoplayRadio ?? this.autoplayRadio,
        canvas: canvas ?? this.canvas,
        coverStyle: coverStyle ?? this.coverStyle,
      );

  Map<String, dynamic> toJson() => {
        'crossfade': crossfadeSeconds,
        'wifi_quality': wifiQuality.name,
        'mobile_quality': mobileQuality.name,
        'offline_skip': offlineSkip,
        'autoplay_radio': autoplayRadio,
        'canvas': canvas.name,
        'cover_style': coverStyle.name,
      };

  static PlaybackSettings fromJson(Map<String, dynamic> j) {
    StreamQuality q(Object? v) => StreamQuality.values
        .firstWhere((e) => e.name == v, orElse: () => StreamQuality.high);
    return PlaybackSettings(
      crossfadeSeconds: ((j['crossfade'] as num?)?.toInt() ?? 0).clamp(0, 12),
      wifiQuality: q(j['wifi_quality']),
      mobileQuality: q(j['mobile_quality']),
      offlineSkip: j['offline_skip'] as bool? ?? true,
      autoplayRadio: j['autoplay_radio'] as bool? ?? true,
      canvas: CanvasMode.values.firstWhere(
        (e) => e.name == j['canvas'],
        orElse: () => CanvasMode.wifi,
      ),
      // Older files only had the vinyl switch.
      coverStyle: CoverStyle.values.firstWhere(
        (e) => e.name == j['cover_style'],
        orElse: () =>
            j['vinyl'] == true ? CoverStyle.disc : CoverStyle.square,
      ),
    );
  }
}

class PlaybackSettingsDao {
  static const String fileName = 'rynox_playback.json';

  static Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$fileName');
  }

  static Future<PlaybackSettings> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return const PlaybackSettings();
      return PlaybackSettings.fromJson(
          jsonDecode(await f.readAsString()) as Map<String, dynamic>);
    } catch (_) {
      return const PlaybackSettings();
    }
  }

  static Future<void> save(PlaybackSettings s) async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(s.toJson()), flush: true);
      BackupDao.scheduleBackup(reason: 'playback_settings');
    } catch (_) {}
  }
}

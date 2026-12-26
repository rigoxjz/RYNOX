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

/// How the cover is shown on the Now Playing screen.
enum CoverStyle {
  cover('Portada', 'Carátula en tarjeta'),
  disc('Disco', 'Gira como un vinilo'),
  video('Video cuadro', 'El video de la canción en un cuadro'),
  wide('Fondo grande', 'La portada ocupa toda la pantalla');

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

  /// Lower loud songs so every song sounds at a similar level.
  final bool normalizeVolume;
  final CanvasMode canvas;

  /// Now Playing shows the cover as a spinning vinyl record.
  final bool vinyl;

  /// Shape of the cover.
  final CoverStyle coverStyle;

  const PlaybackSettings({
    this.crossfadeSeconds = 0,
    this.wifiQuality = StreamQuality.high,
    this.mobileQuality = StreamQuality.high,
    this.offlineSkip = true,
    this.autoplayRadio = true,
    this.normalizeVolume = true,
    this.canvas = CanvasMode.wifi,
    this.vinyl = false,
    this.coverStyle = CoverStyle.cover,
  });

  PlaybackSettings copyWith({
    int? crossfadeSeconds,
    StreamQuality? wifiQuality,
    StreamQuality? mobileQuality,
    bool? offlineSkip,
    bool? autoplayRadio,
    bool? normalizeVolume,
    CanvasMode? canvas,
    bool? vinyl,
    CoverStyle? coverStyle,
  }) =>
      PlaybackSettings(
        crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
        wifiQuality: wifiQuality ?? this.wifiQuality,
        mobileQuality: mobileQuality ?? this.mobileQuality,
        offlineSkip: offlineSkip ?? this.offlineSkip,
        autoplayRadio: autoplayRadio ?? this.autoplayRadio,
        normalizeVolume: normalizeVolume ?? this.normalizeVolume,
        canvas: canvas ?? this.canvas,
        vinyl: vinyl ?? this.vinyl,
        coverStyle: coverStyle ?? this.coverStyle,
      );

  Map<String, dynamic> toJson() => {
        'crossfade': crossfadeSeconds,
        'wifi_quality': wifiQuality.name,
        'mobile_quality': mobileQuality.name,
        'offline_skip': offlineSkip,
        'autoplay_radio': autoplayRadio,
        'normalize_volume': normalizeVolume,
        'canvas': canvas.name,
        'vinyl': vinyl,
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
      normalizeVolume: j['normalize_volume'] as bool? ?? true,
      canvas: CanvasMode.values.firstWhere(
        (e) => e.name == j['canvas'],
        orElse: () => CanvasMode.wifi,
      ),
      vinyl: j['vinyl'] as bool? ?? false,
      coverStyle: CoverStyle.values.firstWhere(
        (e) => e.name == j['cover_style'],
        orElse: () => CoverStyle.cover,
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

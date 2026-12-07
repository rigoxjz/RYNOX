import 'dart:ui';

import 'track_dto.dart';

/// Offline download entry stored in downloads.json (ported from ytm-rs/src/downloads.rs).
class DownloadEntryDto {
  final String videoId;
  final String audioPath;
  final String? coverPath;
  final int durationMs;
  final double? loudnessDb;
  final TrackDto track;
  final DateTime downloadedAt;

  const DownloadEntryDto({
    required this.videoId,
    required this.audioPath,
    this.coverPath,
    required this.durationMs,
    this.loudnessDb,
    required this.track,
    required this.downloadedAt,
  });

  factory DownloadEntryDto.fromJson(Map<String, dynamic> json) =>
      DownloadEntryDto(
        videoId: (json['video_id'] as String?) ?? '',
        audioPath: (json['audio_path'] as String?) ?? '',
        coverPath: json['cover_path'] as String?,
        durationMs: (json['duration_ms'] as num?)?.toInt() ?? 0,
        loudnessDb: (json['loudness_db'] as num?)?.toDouble(),
        track: TrackDto.fromJson(json['track'] as Map<String, dynamic>),
        downloadedAt: DateTime.tryParse((json['downloaded_at'] as String?) ?? '') ??
            DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'video_id': videoId,
        'audio_path': audioPath,
        if (coverPath != null) 'cover_path': coverPath,
        'duration_ms': durationMs,
        if (loudnessDb != null) 'loudness_db': loudnessDb,
        'track': track.toJson(),
        'downloaded_at': downloadedAt.toIso8601String(),
      };
}

enum DownloadStatus { queued, downloading, completed, failed }

class DownloadTaskDto {
  final TrackDto track;
  final DownloadStatus status;
  final double progress; // 0.0 .. 1.0
  final String? error;

  const DownloadTaskDto({
    required this.track,
    required this.status,
    this.progress = 0.0,
    this.error,
  });

  DownloadTaskDto copyWith({
    DownloadStatus? status,
    double? progress,
    String? error,
  }) =>
      DownloadTaskDto(
        track: track,
        status: status ?? this.status,
        progress: progress ?? this.progress,
        error: error ?? this.error,
      );
}

/// Extracted cover palette for Apple Music-style Now Playing backdrop (ported from ytm-rs/src/art.rs).
class ArtPaletteDto {
  final Color accent;
  final Color backdropTop;
  final Color backdropBottom;
  final double brightness;

  const ArtPaletteDto({
    required this.accent,
    required this.backdropTop,
    required this.backdropBottom,
    required this.brightness,
  });

  static const ArtPaletteDto fallback = ArtPaletteDto(
    accent: Color(0xFFFA243C),
    backdropTop: Color(0xFF2C1628),
    backdropBottom: Color(0xFF120C14),
    brightness: 0.15,
  );

  static ArtPaletteDto lerp(ArtPaletteDto a, ArtPaletteDto b, double t) =>
      ArtPaletteDto(
        accent: Color.lerp(a.accent, b.accent, t)!,
        backdropTop: Color.lerp(a.backdropTop, b.backdropTop, t)!,
        backdropBottom: Color.lerp(a.backdropBottom, b.backdropBottom, t)!,
        brightness: a.brightness + (b.brightness - a.brightness) * t,
      );
}


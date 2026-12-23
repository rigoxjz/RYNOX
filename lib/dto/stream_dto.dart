// Audio stream DTOs (ported from ytm-rs/src/innertube.rs & backend.rs).

enum AudioSourceType {
  localFile,
  visionOsProgressive,
  visionOsHls,
}

class ResolvedAudioDto {
  final AudioSourceType sourceType;
  final String urlOrPath;
  final Map<String, String> headers;
  final int sizeBytes;
  final int durationMs;
  final double? loudnessDb;
  final bool isOpus;
  final int? itag;

  /// InnerTube client that resolved this stream (VISIONOS, IOS, ANDROID_VR).
  final String? client;

  /// Set for non-audio streams (the Canvas video), e.g. `video/mp4`.
  final String? mimeType;

  /// YouTube video this stream belongs to, to ask for its URL again when
  /// googlevideo cuts it with 403 (see `StreamDao.fetchRenewing`).
  final String? videoId;

  const ResolvedAudioDto({
    required this.sourceType,
    required this.urlOrPath,
    this.headers = const {},
    this.sizeBytes = 0,
    this.durationMs = 0,
    this.loudnessDb,
    this.isOpus = false,
    this.itag,
    this.client,
    this.mimeType,
    this.videoId,
  });

  bool get isLocal => sourceType == AudioSourceType.localFile;
  bool get isHls => sourceType == AudioSourceType.visionOsHls;
}

/// Streaming quality the user picked for Wi-Fi or mobile data.
enum StreamQuality {
  /// 256k AAC / 160k Opus (best available).
  high('Alta', 'Hasta 256 kbps'),

  /// ~128 kbps.
  normal('Normal', '128 kbps'),

  /// ~50–70 kbps: about a quarter of the data.
  saver('Ahorro de datos', '≈ 64 kbps');

  final String label;
  final String detail;
  const StreamQuality(this.label, this.detail);
}

class StreamRefusedException implements Exception {
  final String status;
  final String reason;

  const StreamRefusedException(this.status, this.reason);

  /// YouTube's "Sign in to confirm you're not a bot" check. Usually tied to
  /// the client + visitorData pair, so another client often still works.
  bool get isBotCheck => status == 'LOGIN_REQUIRED' && !isAgeGate;

  /// "Sign in to confirm your age": no anonymous client can play it, so the
  /// caller has to look for another upload of the same song.
  bool get isAgeGate =>
      status.startsWith('AGE_') ||
      RegExp(r'confirm your age|age[- ]restricted|inappropriate for some users',
              caseSensitive: false)
          .hasMatch(reason);

  @override
  String toString() => '$status: $reason';
}

import 'track_dto.dart';

/// A YouTube video as shown in the Videos section (search results, related
/// videos, favorites).
class VideoDto {
  final String id;
  final String title;
  final String channel;
  final String? channelId;
  final int? durationSeconds;

  /// Already formatted by YouTube, e.g. "1,8 M de visualizaciones".
  final String? views;

  /// Already formatted by YouTube, e.g. "hace 6 años".
  final String? published;

  const VideoDto({
    required this.id,
    required this.title,
    required this.channel,
    this.channelId,
    this.durationSeconds,
    this.views,
    this.published,
  });

  /// 16:9 thumbnail (480×270 with letterbox cropped by `BoxFit.cover`).
  String get thumbUrl => 'https://i.ytimg.com/vi/$id/hqdefault.jpg';

  /// Bigger 16:9 thumbnail for the player header and saved covers.
  String get bigThumbUrl => 'https://i.ytimg.com/vi/$id/maxresdefault.jpg';

  String get durationFormatted {
    final s = durationSeconds;
    if (s == null || s <= 0) return '';
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = (s % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
  }

  /// "Canal · 1,8 M de visualizaciones · hace 6 años"
  String get subtitle => [
    channel,
    if (views != null && views!.isNotEmpty) views!,
    if (published != null && published!.isNotEmpty) published!,
  ].join(' · ');

  /// The same video as a song, for the music player and the "Favoritos"
  /// playlist. Auto-generated "Artista - Topic" channels lose the suffix.
  TrackDto toTrack() => TrackDto(
    id: id,
    title: title,
    artists: [
      MediaLinkDto(name: channel.replaceFirst(RegExp(r'\s+-\s+Topic$'), '')),
    ],
    durationSeconds: durationSeconds,
    // hq720 has no black bars (hqdefault is 4:3 letterboxed), so the
    // square cover crops cleanly.
    thumbs: [
      ThumbDto(
        url: 'https://i.ytimg.com/vi/$id/hq720.jpg',
        width: 1280,
        height: 720,
      ),
    ],
    video: true,
  );

  factory VideoDto.fromTrack(TrackDto t) => VideoDto(
    id: t.id,
    title: t.title,
    channel: t.artistLine,
    durationSeconds: t.durationSeconds,
  );

  factory VideoDto.fromJson(Map<String, dynamic> json) => VideoDto(
    id: (json['id'] as String?) ?? '',
    title: (json['title'] as String?) ?? '',
    channel: (json['channel'] as String?) ?? '',
    channelId: json['channel_id'] as String?,
    durationSeconds: (json['duration'] as num?)?.toInt(),
    views: json['views'] as String?,
    published: json['published'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'channel': channel,
    if (channelId != null) 'channel_id': channelId,
    if (durationSeconds != null) 'duration': durationSeconds,
    if (views != null) 'views': views,
    if (published != null) 'published': published,
  };
}

/// What the watch page adds to a [VideoDto]: description and up-next list.
class VideoDetailsDto {
  final VideoDto video;
  final String description;
  final String? subscribers;
  final List<VideoDto> related;

  const VideoDetailsDto({
    required this.video,
    this.description = '',
    this.subscribers,
    this.related = const [],
  });
}

/// Quality of a saved video.
enum VideoQuality {
  /// 720p H.264 + AAC, joined on the phone (see `Mp4Muxer`).
  hd('HD 720p', 720),

  /// YouTube's own 360p MP4 with sound: small and quick.
  light('Ligero 360p', 360);

  final String label;
  final int height;
  const VideoQuality(this.label, this.height);

  static VideoQuality fromName(String? name) =>
      VideoQuality.values.where((q) => q.name == name).firstOrNull ??
      VideoQuality.hd;
}

/// A video saved on the phone. Paths are stored as file names, relative to
/// the profile's video folder, so moving the music folder keeps them.
class SavedVideoDto {
  final VideoDto video;
  final String fileName;
  final String? thumbFileName;
  final VideoQuality quality;
  final int sizeBytes;
  final DateTime savedAt;

  const SavedVideoDto({
    required this.video,
    required this.fileName,
    this.thumbFileName,
    required this.quality,
    required this.sizeBytes,
    required this.savedAt,
  });

  factory SavedVideoDto.fromJson(Map<String, dynamic> json) => SavedVideoDto(
    video: VideoDto.fromJson(json['video'] as Map<String, dynamic>),
    fileName: (json['file'] as String?) ?? '',
    thumbFileName: json['thumb'] as String?,
    quality: VideoQuality.fromName(json['quality'] as String?),
    sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
    savedAt:
        DateTime.tryParse((json['saved_at'] as String?) ?? '') ??
        DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'video': video.toJson(),
    'file': fileName,
    if (thumbFileName != null) 'thumb': thumbFileName,
    'quality': quality.name,
    'size': sizeBytes,
    'saved_at': savedAt.toIso8601String(),
  };
}

/// A video download in progress.
class VideoTaskDto {
  final VideoDto video;
  final VideoQuality quality;
  final double progress;

  /// Short label of the current step ("Descargando video", "Uniendo…").
  final String stage;
  final String? error;

  const VideoTaskDto({
    required this.video,
    required this.quality,
    this.progress = 0,
    this.stage = 'En cola',
    this.error,
  });

  bool get failed => error != null;

  VideoTaskDto copyWith({double? progress, String? stage, String? error}) =>
      VideoTaskDto(
        video: video,
        quality: quality,
        progress: progress ?? this.progress,
        stage: stage ?? this.stage,
        error: error,
      );
}

/// Where the player gets a video from.
class VideoSourceDto {
  final String url;
  final Map<String, String> headers;
  final bool isHls;
  final bool isFile;

  const VideoSourceDto({
    required this.url,
    this.headers = const {},
    this.isHls = false,
    this.isFile = false,
  });
}

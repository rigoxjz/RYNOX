import 'track_dto.dart';

/// Local user-created playlist scoped to a single Rynox profile.
class LocalPlaylistDto {
  final String id;
  final String name;
  final List<TrackDto> tracks;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// YouTube Music playlist this one was downloaded from (null = made by
  /// the user). Downloading the same playlist again updates it.
  final String? sourceId;

  /// Original cover of a downloaded playlist.
  final List<ThumbDto> thumbs;

  /// Cover chosen by the user (base64 image); null = automatic.
  final String? coverData;

  const LocalPlaylistDto({
    required this.id,
    required this.name,
    this.tracks = const [],
    required this.createdAt,
    required this.updatedAt,
    this.sourceId,
    this.thumbs = const [],
    this.coverData,
  });

  static const String favoritesId = 'pl_favorites';

  bool get isFavorites => id == favoritesId;

  /// `sourceId` prefix of playlists imported from Spotify.
  static const String spotifySourcePrefix = 'spotify:playlist:';

  /// `sourceId` prefix of playlists imported from Apple Music.
  static const String appleMusicSourcePrefix = 'applemusic:playlist:';

  bool get isSpotifyImport => sourceId?.startsWith(spotifySourcePrefix) ?? false;

  bool get isAppleMusicImport => sourceId?.startsWith(appleMusicSourcePrefix) ?? false;

  /// Imported from another service (its songs were matched on YouTube Music).
  bool get isExternalImport => isSpotifyImport || isAppleMusicImport;

  bool get isDownloadedCollection => sourceId != null && !isExternalImport;

  /// Cover to show: the playlist's own, else its first song's.
  List<ThumbDto> get coverThumbs =>
      thumbs.isNotEmpty ? thumbs : (tracks.isNotEmpty ? tracks.first.thumbs : const []);

  LocalPlaylistDto copyWith({
    String? name,
    List<TrackDto>? tracks,
    DateTime? updatedAt,
    List<ThumbDto>? thumbs,
    String? coverData,
    bool clearCover = false,
  }) =>
      LocalPlaylistDto(
        id: id,
        name: name ?? this.name,
        tracks: tracks ?? this.tracks,
        createdAt: createdAt,
        updatedAt: updatedAt ?? DateTime.now(),
        sourceId: sourceId,
        thumbs: thumbs ?? this.thumbs,
        coverData: clearCover ? null : coverData ?? this.coverData,
      );

  factory LocalPlaylistDto.fromJson(Map<String, dynamic> json) =>
      LocalPlaylistDto(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? 'Playlist',
        tracks: (json['tracks'] as List<dynamic>? ?? const [])
            .map((e) => TrackDto.fromJson(e as Map<String, dynamic>))
            .toList(),
        createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
            DateTime.now(),
        updatedAt: DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
            DateTime.now(),
        sourceId: json['sourceId'] as String?,
        thumbs: (json['thumbs'] as List<dynamic>? ?? const [])
            .map((e) => ThumbDto.fromJson(e as Map<String, dynamic>))
            .toList(),
        coverData: json['coverData'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'tracks': tracks.map((t) => t.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        if (sourceId != null) 'sourceId': sourceId,
        if (coverData != null) 'coverData': coverData,
        if (thumbs.isNotEmpty) 'thumbs': thumbs.map((t) => t.toJson()).toList(),
      };
}


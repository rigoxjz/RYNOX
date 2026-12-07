// Data Transfer Objects for YouTube Music catalog entities (ported from ytm-rs/src/model.rs).

class ThumbDto {
  final String url;
  final int width;
  final int height;

  const ThumbDto({
    required this.url,
    required this.width,
    required this.height,
  });

  double get aspectRatio => height > 0 ? width / height : 1.0;

  factory ThumbDto.fromJson(Map<String, dynamic> json) => ThumbDto(
        url: (json['url'] as String?) ?? '',
        width: (json['width'] as num?)?.toInt() ?? 0,
        height: (json['height'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'url': url,
        'width': width,
        'height': height,
      };
}

class MediaLinkDto {
  final String name;
  final String? id;

  const MediaLinkDto({required this.name, this.id});

  factory MediaLinkDto.fromJson(Map<String, dynamic> json) => MediaLinkDto(
        name: (json['name'] as String?) ?? '',
        id: json['id'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        if (id != null) 'id': id,
      };
}

class TrackDto {
  final String id;
  final String title;
  final List<MediaLinkDto> artists;
  final MediaLinkDto? album;
  final int? durationSeconds;
  final List<ThumbDto> thumbs;
  final int? trackNr;
  final int? plays;
  final bool musicVideo;
  final bool video;
  final bool explicit;
  final String? standsFor;

  const TrackDto({
    required this.id,
    required this.title,
    this.artists = const [],
    this.album,
    this.durationSeconds,
    this.thumbs = const [],
    this.trackNr,
    this.plays,
    this.musicVideo = false,
    this.video = false,
    this.explicit = false,
    this.standsFor,
  });

  /// Prefix of songs from "Música local" (`local:/storage/…/song.mp3`).
  static const String localPrefix = 'local:';

  /// True for a file from the user's own music folders (not YouTube Music).
  bool get isLocal => id.startsWith(localPrefix);

  /// Absolute path of a local song, or null.
  String? get localPath => isLocal ? id.substring(localPrefix.length) : null;

  String get artistLine => artists.map((a) => a.name).join(', ');
  String? get firstArtistId =>
      artists.where((a) => a.id != null && a.id!.isNotEmpty).firstOrNull?.id;
  bool get hasVideo => video || musicVideo;

  String get durationFormatted {
    final s = durationSeconds;
    if (s == null || s <= 0) return '';
    final m = s ~/ 60;
    final rem = s % 60;
    return '$m:${rem.toString().padLeft(2, '0')}';
  }

  TrackDto copyWith({
    String? id,
    String? title,
    List<MediaLinkDto>? artists,
    MediaLinkDto? album,
    int? durationSeconds,
    List<ThumbDto>? thumbs,
    int? trackNr,
    int? plays,
    bool? musicVideo,
    bool? video,
    bool? explicit,
    String? standsFor,
  }) {
    return TrackDto(
      id: id ?? this.id,
      title: title ?? this.title,
      artists: artists ?? this.artists,
      album: album ?? this.album,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      thumbs: thumbs ?? this.thumbs,
      trackNr: trackNr ?? this.trackNr,
      plays: plays ?? this.plays,
      musicVideo: musicVideo ?? this.musicVideo,
      video: video ?? this.video,
      explicit: explicit ?? this.explicit,
      standsFor: standsFor ?? this.standsFor,
    );
  }

  factory TrackDto.fromJson(Map<String, dynamic> json) => TrackDto(
        id: (json['id'] as String?) ?? '',
        title: (json['title'] as String?) ?? '',
        artists: (json['artists'] as List<dynamic>? ?? const [])
            .map((e) => MediaLinkDto.fromJson(e as Map<String, dynamic>))
            .toList(),
        album: json['album'] != null
            ? MediaLinkDto.fromJson(json['album'] as Map<String, dynamic>)
            : null,
        durationSeconds: (json['duration'] as num?)?.toInt(),
        thumbs: (json['thumbs'] as List<dynamic>? ?? const [])
            .map((e) => ThumbDto.fromJson(e as Map<String, dynamic>))
            .toList(),
        trackNr: (json['track_nr'] as num?)?.toInt(),
        plays: (json['plays'] as num?)?.toInt(),
        musicVideo: (json['music_video'] as bool?) ?? false,
        video: (json['video'] as bool?) ?? false,
        explicit: (json['explicit'] as bool?) ?? false,
        standsFor: json['stands_for'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artists': artists.map((a) => a.toJson()).toList(),
        if (album != null) 'album': album!.toJson(),
        if (durationSeconds != null) 'duration': durationSeconds,
        'thumbs': thumbs.map((t) => t.toJson()).toList(),
        if (trackNr != null) 'track_nr': trackNr,
        if (plays != null) 'plays': plays,
        if (musicVideo) 'music_video': true,
        if (video) 'video': true,
        if (explicit) 'explicit': true,
        if (standsFor != null) 'stands_for': standsFor,
      };
}

enum TargetKind { song, album, playlist, artist }

class TargetDto {
  final TargetKind kind;
  final String? id;
  final TrackDto? song;

  TargetDto.song(TrackDto track)
      : kind = TargetKind.song,
        id = track.id,
        song = track;

  const TargetDto.album(String browseId)
      : kind = TargetKind.album,
        id = browseId,
        song = null;

  const TargetDto.playlist(String browseId)
      : kind = TargetKind.playlist,
        id = browseId,
        song = null;

  const TargetDto.artist(String browseId)
      : kind = TargetKind.artist,
        id = browseId,
        song = null;
}

class CardDto {
  final String title;
  final String subtitle;
  final List<ThumbDto> thumbs;
  final TargetDto target;
  final bool round;
  final List<MediaLinkDto> links;

  const CardDto({
    required this.title,
    required this.subtitle,
    required this.thumbs,
    required this.target,
    this.round = false,
    this.links = const [],
  });
}

enum ShelfKind { cards, songs }

class ShelfDto {
  final String title;
  final String? strapline;
  final ShelfKind kind;
  final List<CardDto> cards;
  final List<TrackDto> tracks;
  final int rows;

  const ShelfDto.cards({
    required this.title,
    this.strapline,
    required this.cards,
  })  : kind = ShelfKind.cards,
        tracks = const [],
        rows = 1;

  const ShelfDto.songs({
    required this.title,
    this.strapline,
    required this.tracks,
    this.rows = 4,
  })  : kind = ShelfKind.songs,
        cards = const [];
}

class ChipDto {
  final String title;
  final String? params;
  final bool selected;

  const ChipDto({
    required this.title,
    this.params,
    this.selected = false,
  });
}

class HomePageDto {
  final List<ChipDto> chips;
  final List<ShelfDto> shelves;
  final String? continuation;

  const HomePageDto({
    this.chips = const [],
    this.shelves = const [],
    this.continuation,
  });
}

class SearchSuggestionDto {
  final String text;

  const SearchSuggestionDto({required this.text});
}

class SearchResultsDto {
  final String query;
  final List<TrackDto> tracks;
  final List<TrackDto> videos;
  final List<CardDto> albums;
  final List<CardDto> artists;
  final List<CardDto> playlists;
  final List<CardDto> unfilteredCards;
  final List<TrackDto> unfilteredTracks;
  final String? tracksContinuation;
  final String? videosContinuation;
  final String? albumsContinuation;
  final String? artistsContinuation;
  final String? playlistsContinuation;

  const SearchResultsDto({
    required this.query,
    this.tracks = const [],
    this.videos = const [],
    this.albums = const [],
    this.artists = const [],
    this.playlists = const [],
    this.unfilteredCards = const [],
    this.unfilteredTracks = const [],
    this.tracksContinuation,
    this.videosContinuation,
    this.albumsContinuation,
    this.artistsContinuation,
    this.playlistsContinuation,
  });

  SearchResultsDto copyWith({
    List<TrackDto>? tracks,
    List<TrackDto>? videos,
    List<CardDto>? albums,
    List<CardDto>? artists,
    List<CardDto>? playlists,
    String? tracksContinuation,
    bool clearTracksCont = false,
    String? videosContinuation,
    bool clearVideosCont = false,
    String? albumsContinuation,
    bool clearAlbumsCont = false,
    String? artistsContinuation,
    bool clearArtistsCont = false,
    String? playlistsContinuation,
    bool clearPlaylistsCont = false,
  }) =>
      SearchResultsDto(
        query: query,
        tracks: tracks ?? this.tracks,
        videos: videos ?? this.videos,
        albums: albums ?? this.albums,
        artists: artists ?? this.artists,
        playlists: playlists ?? this.playlists,
        unfilteredCards: unfilteredCards,
        unfilteredTracks: unfilteredTracks,
        tracksContinuation: clearTracksCont
            ? null
            : (tracksContinuation ?? this.tracksContinuation),
        videosContinuation: clearVideosCont
            ? null
            : (videosContinuation ?? this.videosContinuation),
        albumsContinuation: clearAlbumsCont
            ? null
            : (albumsContinuation ?? this.albumsContinuation),
        artistsContinuation: clearArtistsCont
            ? null
            : (artistsContinuation ?? this.artistsContinuation),
        playlistsContinuation: clearPlaylistsCont
            ? null
            : (playlistsContinuation ?? this.playlistsContinuation),
      );
}

class CollectionDto {
  final String id;
  final bool isAlbum;
  final String title;
  final String subtitle;
  final List<MediaLinkDto> artists;
  final String? description;
  final List<ThumbDto> thumbs;
  final List<TrackDto> tracks;
  final int? count;

  const CollectionDto({
    required this.id,
    required this.isAlbum,
    required this.title,
    required this.subtitle,
    this.artists = const [],
    this.description,
    this.thumbs = const [],
    this.tracks = const [],
    this.count,
  });
}

class ArtistPageDto {
  final String id;
  final String name;
  final List<ThumbDto> banner;
  final String? subscribersText;
  final String? description;
  final List<TrackDto> topSongs;
  final List<CardDto> albums;
  final List<CardDto> singles;
  final List<CardDto> playlists;
  final List<CardDto> similar;

  const ArtistPageDto({
    required this.id,
    required this.name,
    this.banner = const [],
    this.subscribersText,
    this.description,
    this.topSongs = const [],
    this.albums = const [],
    this.singles = const [],
    this.playlists = const [],
    this.similar = const [],
  });
}

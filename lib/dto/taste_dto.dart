import 'track_dto.dart';

/// One genre of the first-run artist picker. [query] is what's searched on
/// YouTube Music to pull songs of that genre into "Mix global".
class TasteGenreDto {
  final String id;
  final String label;
  final String query;
  final List<String> artists;

  const TasteGenreDto({
    required this.id,
    required this.label,
    required this.query,
    required this.artists,
  });
}

/// An artist the user picked in the artist picker, with the genres it came
/// from (the genre chip it was found under, or the artist it's similar to).
class TasteArtistDto {
  final String id;
  final String name;
  final List<ThumbDto> thumbs;
  final List<String> genres;

  /// Browse id of the picked artist this one was suggested from, if any.
  final String? similarTo;

  const TasteArtistDto({
    required this.id,
    required this.name,
    required this.thumbs,
    this.genres = const [],
    this.similarTo,
  });

  TasteArtistDto copyWith({List<String>? genres}) => TasteArtistDto(
    id: id,
    name: name,
    thumbs: thumbs,
    genres: genres ?? this.genres,
    similarTo: similarTo,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'thumbs': thumbs.map((t) => t.toJson()).toList(),
    'genres': genres,
    if (similarTo != null) 'similar_to': similarTo,
  };

  static TasteArtistDto fromJson(Map<String, dynamic> j) => TasteArtistDto(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    thumbs: ((j['thumbs'] as List?) ?? const [])
        .map((e) => ThumbDto.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
    genres: ((j['genres'] as List?) ?? const []).cast<String>(),
    similarTo: j['similar_to'] as String?,
  );
}

/// What the profile told us it likes: picked artists and the weight of each
/// genre (how many picked artists belong to it). Feeds "Mix global".
class TasteProfileDto {
  final List<TasteArtistDto> artists;

  /// Similar artists of the picks (not picked themselves), from YouTube Music.
  final List<TasteArtistDto> related;

  /// Second-degree circle: similar to at least two picked/related artists.
  final List<TasteArtistDto> extended;
  final Map<String, int> genres;
  final DateTime updatedAt;

  const TasteProfileDto({
    required this.artists,
    this.related = const [],
    this.extended = const [],
    required this.genres,
    required this.updatedAt,
  });

  bool get isEmpty => artists.isEmpty;

  /// The circle (related artists) was built; tastes saved by older versions
  /// don't have it yet.
  bool get hasCircle => related.isNotEmpty;

  TasteCircle get circle => TasteCircle([...artists, ...related, ...extended]);

  /// The circle limited to artists tagged with [genreId].
  TasteCircle circleOf(String genreId) => TasteCircle([
    for (final a in [...artists, ...related, ...extended])
      if (a.genres.contains(genreId)) a,
  ]);

  TasteProfileDto withCircle(
    List<TasteArtistDto> related,
    List<TasteArtistDto> extended,
  ) => TasteProfileDto(
    artists: artists,
    related: related,
    extended: extended,
    genres: genres,
    updatedAt: updatedAt,
  );

  /// Genre ids, heaviest first.
  List<String> get topGenres {
    final e = genres.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return e.map((x) => x.key).toList();
  }

  static TasteProfileDto fromArtists(
    List<TasteArtistDto> artists, {
    List<TasteArtistDto> related = const [],
    List<TasteArtistDto> extended = const [],
  }) {
    final weights = <String, int>{};
    for (final a in artists) {
      for (final g in a.genres) {
        weights[g] = (weights[g] ?? 0) + 1;
      }
    }
    return TasteProfileDto(
      artists: artists,
      related: related,
      extended: extended,
      genres: weights,
      updatedAt: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'updated_at': updatedAt.toIso8601String(),
    'genres': genres,
    'artists': artists.map((a) => a.toJson()).toList(),
    'related': related.map((a) => a.toJson()).toList(),
    'extended': extended.map((a) => a.toJson()).toList(),
  };

  static TasteProfileDto fromJson(Map<String, dynamic> j) => TasteProfileDto(
    artists: ((j['artists'] as List?) ?? const [])
        .map(
          (e) => TasteArtistDto.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList(),
    extended: ((j['extended'] as List?) ?? const [])
        .map(
          (e) => TasteArtistDto.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList(),
    related: ((j['related'] as List?) ?? const [])
        .map(
          (e) => TasteArtistDto.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList(),
    genres: Map<String, dynamic>.from((j['genres'] as Map?) ?? const {})
        .map((k, v) => MapEntry(k, (v as num).toInt())),
    updatedAt:
        DateTime.tryParse(j['updated_at'] as String? ?? '') ?? DateTime.now(),
  );
}

/// The artists a profile's music should stay within: picks, their similar
/// artists and the second-degree ones. Matches by browse id or by name.
class TasteCircle {
  final Set<String> _ids;
  final Set<String> _names;

  TasteCircle(Iterable<TasteArtistDto> artists)
    : _ids = {for (final a in artists) a.id},
      _names = {for (final a in artists) norm(a.name)};

  bool get isEmpty => _ids.isEmpty;

  bool containsArtist(MediaLinkDto a) =>
      (a.id != null && _ids.contains(a.id)) || _names.contains(norm(a.name));

  /// Every credited artist is in the circle (a collab with someone outside
  /// it doesn't count).
  bool containsTrack(TrackDto t) {
    final credited = t.artists.where((x) => x.name.trim().isNotEmpty);
    return credited.isNotEmpty && credited.every(containsArtist);
  }

  /// Lowercase, no accents or punctuation: "Iván Cornejo" == "ivan cornejo".
  static String norm(String s) {
    const from = 'áàäâãéèëêíìïîóòöôõúùüûñç';
    const to = 'aaaaaeeeeiiiiooooouuuunc';
    final b = StringBuffer();
    for (final ch in s.toLowerCase().trim().split('')) {
      final i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }
}

// Lyrics DTOs (ported from ytm-rs/src/lyrics.rs & translate.rs).

enum LyricsSyncType {
  none,
  line,
  word,
}

/// Visual presentation of synced lyrics inside the Now Playing sheet.
enum LyricsDisplayStyle {
  appleMusic(
    'Apple Music',
    'Lista con desenfoque, brillo y palabras que se elevan',
  ),
  cinematic(
    'Cinemático',
    'Video lyric: una línea a pantalla completa con revelado y transiciones',
  ),
  kinetic(
    'Neón Kinetic',
    'Tipografía cinética: palabras que explotan con neón y pulso',
  ),
  wave(
    'Onda Karaoke',
    'Ola de color y pulso suave que recorre cada palabra al cantar',
  ),
  spotlight(
    'Spotlight',
    'Enfoque tipo estudio con barrido de luz y líneas de contexto',
  );

  final String displayName;
  final String description;
  const LyricsDisplayStyle(this.displayName, this.description);

  static LyricsDisplayStyle fromName(String? name) {
    for (final s in values) {
      if (s.name == name) return s;
    }
    return LyricsDisplayStyle.appleMusic;
  }
}

enum LyricsProvider {
  custom('custom-user', 'Letra propia'),
  community('apolo-community', 'Comunidad Apolo'),
  unisonRich('unison-richsynced', 'Unison (Sílaba)'),
  unisonWord('unison-wordsynced', 'Unison (Palabra)'),
  unisonSynced('unison-synced', 'Unison (Línea)'),
  lrclibSynced('lrclib-synced', 'LRCLib (Línea)'),
  unisonPlain('unison-plain', 'Unison (Texto)'),
  lrclibPlain('lrclib-plain', 'LRCLib (Texto)'),
  youtubePlain('yt-lyrics', 'YouTube Music');

  final String key;
  final String displayName;
  const LyricsProvider(this.key, this.displayName);

  static LyricsProvider? fromKey(String key) {
    for (final p in values) {
      if (p.key == key) return p;
    }
    return null;
  }
}

class LyricPartDto {
  final int startMs;
  final int durMs;
  final String text;
  final bool isBackground;

  const LyricPartDto({
    required this.startMs,
    required this.durMs,
    required this.text,
    this.isBackground = false,
  });

  int get endMs => startMs + durMs;

  factory LyricPartDto.fromJson(Map<String, dynamic> json) => LyricPartDto(
        startMs: (json['start'] as num?)?.toInt() ?? 0,
        durMs: (json['dur'] as num?)?.toInt() ?? 0,
        text: (json['text'] as String?) ?? '',
        isBackground: (json['bg'] as bool?) ?? false,
      );

  Map<String, dynamic> toJson() => {
        'start': startMs,
        'dur': durMs,
        'text': text,
        'bg': isBackground,
      };
}

class LyricLineDto {
  final int startMs;
  final int durMs;
  final String text;
  final List<LyricPartDto> parts;
  final String? agent; // v1, v2, v1000
  final bool instrumental;
  final Map<String, String> translations;
  final String? romanization;

  const LyricLineDto({
    required this.startMs,
    required this.durMs,
    required this.text,
    this.parts = const [],
    this.agent,
    this.instrumental = false,
    this.translations = const {},
    this.romanization,
  });

  int get endMs => startMs + durMs;

  LyricLineDto copyWith({
    int? startMs,
    int? durMs,
    String? text,
    List<LyricPartDto>? parts,
    String? agent,
    bool? instrumental,
    Map<String, String>? translations,
    String? romanization,
  }) =>
      LyricLineDto(
        startMs: startMs ?? this.startMs,
        durMs: durMs ?? this.durMs,
        text: text ?? this.text,
        parts: parts ?? this.parts,
        agent: agent ?? this.agent,
        instrumental: instrumental ?? this.instrumental,
        translations: translations ?? this.translations,
        romanization: romanization ?? this.romanization,
      );

  factory LyricLineDto.fromJson(Map<String, dynamic> json) => LyricLineDto(
        startMs: (json['start'] as num?)?.toInt() ?? 0,
        durMs: (json['dur'] as num?)?.toInt() ?? 0,
        text: (json['text'] as String?) ?? '',
        parts: (json['parts'] as List<dynamic>? ?? const [])
            .map((e) => LyricPartDto.fromJson(e as Map<String, dynamic>))
            .toList(),
        agent: json['agent'] as String?,
        instrumental: (json['instrumental'] as bool?) ?? false,
        translations: (json['translations'] as Map<String, dynamic>? ?? const {})
            .map((k, v) => MapEntry(k, v.toString())),
        romanization: json['romanization'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'start': startMs,
        'dur': durMs,
        'text': text,
        'parts': parts.map((p) => p.toJson()).toList(),
        if (agent != null) 'agent': agent,
        'instrumental': instrumental,
        if (translations.isNotEmpty) 'translations': translations,
        if (romanization != null) 'romanization': romanization,
      };
}

class LyricsDto {
  final List<LyricLineDto> lines;
  final LyricsSyncType sync;
  final LyricsProvider provider;
  final String? language;
  final List<String> songwriters;
  final String? unisonSubmitter;

  const LyricsDto({
    required this.lines,
    required this.sync,
    required this.provider,
    this.language,
    this.songwriters = const [],
    this.unisonSubmitter,
  });

  bool get isUsable =>
      lines.any((l) => !l.instrumental && l.text.trim().isNotEmpty);

  factory LyricsDto.fromJson(Map<String, dynamic> json) => LyricsDto(
        lines: (json['lines'] as List<dynamic>? ?? const [])
            .map((e) => LyricLineDto.fromJson(e as Map<String, dynamic>))
            .toList(),
        sync: LyricsSyncType.values.firstWhere(
          (s) => s.name == json['sync'],
          orElse: () => LyricsSyncType.none,
        ),
        provider: LyricsProvider.fromKey((json['provider'] as String?) ?? '') ??
            LyricsProvider.youtubePlain,
        language: json['language'] as String?,
        songwriters: (json['songwriters'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        unisonSubmitter: json['unisonSubmitter'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'lines': lines.map((l) => l.toJson()).toList(),
        'sync': sync.name,
        'provider': provider.key,
        if (language != null) 'language': language,
        'songwriters': songwriters,
        if (unisonSubmitter != null) 'unisonSubmitter': unisonSubmitter,
      };
}

class LyricsSetDto {
  final List<LyricsDto> sources;

  const LyricsSetDto({this.sources = const []});

  bool get isEmpty => sources.isEmpty;

  LyricsDto? getByProvider(LyricsProvider provider) {
    for (final s in sources) {
      if (s.provider == provider) return s;
    }
    return null;
  }

  factory LyricsSetDto.fromJson(Map<String, dynamic> json) => LyricsSetDto(
        sources: (json['sources'] as List<dynamic>? ?? const [])
            .map((e) => LyricsDto.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'sources': sources.map((s) => s.toJson()).toList(),
      };
}

class LyricsExtrasDto {
  final List<String?> romanized;
  final List<String?> translated;

  const LyricsExtrasDto({
    required this.romanized,
    required this.translated,
  });
}

/// Lyrics uploaded by an Apolo user (apolo_letras.php). Shown only for songs
/// that have no lyrics from any other source.
class CommunityLyricsDto {
  final int id;
  final String lrc;
  final bool synced;

  /// pendiente | aprobada | rechazada | en_revision
  final String status;
  final String? rejectReason;
  final bool isMine;
  final String authorName;
  final String? authorAvatarUrl;
  final int votesUp;
  final int votesDown;

  /// 1, -1 or 0 (no vote).
  final int myVote;

  const CommunityLyricsDto({
    required this.id,
    required this.lrc,
    required this.synced,
    required this.status,
    this.rejectReason,
    required this.isMine,
    required this.authorName,
    this.authorAvatarUrl,
    required this.votesUp,
    required this.votesDown,
    required this.myVote,
  });

  bool get isApproved => status == 'aprobada';
  bool get canVote => isApproved && !isMine;

  CommunityLyricsDto copyWith({int? votesUp, int? votesDown, int? myVote}) =>
      CommunityLyricsDto(
        id: id,
        lrc: lrc,
        synced: synced,
        status: status,
        rejectReason: rejectReason,
        isMine: isMine,
        authorName: authorName,
        authorAvatarUrl: authorAvatarUrl,
        votesUp: votesUp ?? this.votesUp,
        votesDown: votesDown ?? this.votesDown,
        myVote: myVote ?? this.myVote,
      );

  static CommunityLyricsDto? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final lrc = (json['lrc'] as String?) ?? '';
    if (lrc.trim().isEmpty) return null;
    final author = (json['autor'] as Map?)?.cast<String, dynamic>() ?? const {};
    return CommunityLyricsDto(
      id: (json['id'] as num?)?.toInt() ?? 0,
      lrc: lrc,
      synced: json['sincronizada'] == true,
      status: (json['estado'] as String?) ?? 'aprobada',
      rejectReason: json['motivo'] as String?,
      isMine: json['es_mia'] == true,
      authorName: ((author['nombre'] as String?) ?? '').trim().isEmpty
          ? 'Usuario de Apolo'
          : (author['nombre'] as String).trim(),
      authorAvatarUrl: author['avatar_url'] as String?,
      votesUp: (json['votos_pos'] as num?)?.toInt() ?? 0,
      votesDown: (json['votos_neg'] as num?)?.toInt() ?? 0,
      myVote: (json['mi_voto'] as num?)?.toInt() ?? 0,
    );
  }
}

/// A status change of one of the user's community lyrics, to notify them.
class CommunityLyricsNoticeDto {
  final int id;
  final String videoId;
  final String title;
  final String? artist;
  final int? durationSeconds;

  /// aprobada | rechazada | en_revision
  final String status;
  final String? rejectReason;

  const CommunityLyricsNoticeDto({
    required this.id,
    required this.videoId,
    required this.title,
    this.artist,
    this.durationSeconds,
    required this.status,
    this.rejectReason,
  });

  factory CommunityLyricsNoticeDto.fromJson(Map<String, dynamic> json) =>
      CommunityLyricsNoticeDto(
        id: (json['id'] as num?)?.toInt() ?? 0,
        videoId: (json['video_id'] as String?) ?? '',
        title: (json['titulo'] as String?) ?? '',
        artist: json['artista'] as String?,
        durationSeconds: (json['duracion_s'] as num?)?.toInt(),
        status: (json['estado'] as String?) ?? '',
        rejectReason: json['motivo'] as String?,
      );
}

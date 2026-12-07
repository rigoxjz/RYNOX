import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../dto/taste_dto.dart';
import '../dto/track_dto.dart';
import 'backup_dao.dart';
import 'ytm_dao.dart';

/// Stores each profile's music taste (artists picked on first run and the
/// genres they map to) in `ytm_profiles/<id>/taste.json`, and holds the
/// genre catalogue the artist picker starts from.
class TasteDao {
  TasteDao._();

  /// Bumps whenever a profile's taste is saved, so "Mix global" rebuilds.
  static final ValueNotifier<int> revision = ValueNotifier(0);

  /// Taste of the profile in use (null: none picked). The player filters its
  /// endless radio with it.
  static final ValueNotifier<TasteProfileDto?> active = ValueNotifier(null);
  static String? _activeProfileId;

  /// Loads [profileId]'s taste into [active] (call on start and on switch).
  static Future<void> loadActive(String profileId) async {
    _activeProfileId = profileId;
    final t = await load(profileId);
    if (_activeProfileId == profileId) active.value = t;
  }

  /// The picker asks for at least this many artists.
  static const int minArtists = 10;

  static const String _flagName = 'apolo_taste_setup.flag';

  static const List<TasteGenreDto> genres = [
    TasteGenreDto(
      id: 'rap_mx',
      label: 'Rap mexicano',
      query: 'rap mexicano',
      artists: [
        'C-Kan',
        'MC Davo',
        'Cartel de Santa',
        'Santa Fe Klan',
        'Gera MX',
        'Alemán',
        'Dharius',
        'Lefty SM',
        'Remik González',
        'Neto Peña',
        'Yoss Bones',
        'Millonario',
      ],
    ),
    TasteGenreDto(
      id: 'urbano',
      label: 'Reggaetón',
      query: 'reggaeton exitos',
      artists: [
        'Bad Bunny',
        'Feid',
        'Karol G',
        'J Balvin',
        'Daddy Yankee',
        'Rauw Alejandro',
        'Ozuna',
        'Myke Towers',
        'Anuel AA',
        'Young Miko',
        'Bryant Myers',
        'Arcángel',
      ],
    ),
    TasteGenreDto(
      id: 'corridos',
      label: 'Corridos',
      query: 'corridos tumbados',
      artists: [
        'Peso Pluma',
        'Natanael Cano',
        'Junior H',
        'Fuerza Regida',
        'Grupo Frontera',
        'Eslabon Armado',
        'Xavi',
        'Gabito Ballesteros',
        'Iván Cornejo',
        'Carín León',
        'Luis R Conriquez',
        'Chino Pacas',
      ],
    ),
    TasteGenreDto(
      id: 'regional',
      label: 'Banda y norteño',
      query: 'banda norteño exitos',
      artists: [
        'Banda MS',
        'Calibre 50',
        'Los Tigres del Norte',
        'Julión Álvarez',
        'Christian Nodal',
        'La Arrolladora Banda El Limón',
        'Grupo Firme',
        'Banda El Recodo',
        'Los Tucanes de Tijuana',
        'Gerardo Ortiz',
        'Alfredo Olivas',
        'Edén Muñoz',
      ],
    ),
    TasteGenreDto(
      id: 'pop_latino',
      label: 'Pop latino',
      query: 'pop latino exitos',
      artists: [
        'Shakira',
        'Danna',
        'Sebastián Yatra',
        'Camilo',
        'Morat',
        'Reik',
        'Ha*Ash',
        'Kenia Os',
        'Belinda',
        'Luis Fonsi',
        'Jesse & Joy',
        'Carlos Rivera',
      ],
    ),
    TasteGenreDto(
      id: 'rock_es',
      label: 'Rock en español',
      query: 'rock en español',
      artists: [
        'Café Tacvba',
        'Caifanes',
        'Maná',
        'Soda Stereo',
        'Zoé',
        'Molotov',
        'El Tri',
        'Enanitos Verdes',
        'Los Bunkers',
        'Hombres G',
        'Héroes del Silencio',
        'División Minúscula',
      ],
    ),
    TasteGenreDto(
      id: 'indie',
      label: 'Indie',
      query: 'indie en español',
      artists: [
        'Little Jesus',
        'Enjambre',
        'Carla Morrison',
        'Siddhartha',
        'Mon Laferte',
        'Cuco',
        'The Marías',
        'Kevin Kaarl',
        'Bratty',
        'Natalia Lafourcade',
        'Porter',
        'Hello Seahorse!',
      ],
    ),
    TasteGenreDto(
      id: 'cumbia',
      label: 'Cumbia',
      query: 'cumbia exitos',
      artists: [
        'Los Ángeles Azules',
        'Celso Piña',
        'La Sonora Dinamita',
        'Grupo Cañaveral',
        'Los Askis',
        'Rayito Colombiano',
        'A.B. Quintanilla III y Los Kumbia Kings',
        'Grupo Quintanna',
        'Aarón y su Grupo Ilusión',
        'Super Grupo Colombia',
        'Los Acosta',
        'Grupo Soñador',
      ],
    ),
    TasteGenreDto(
      id: 'baladas',
      label: 'Clásicos y baladas',
      query: 'baladas romanticas en español',
      artists: [
        'Luis Miguel',
        'Juan Gabriel',
        'José José',
        'Vicente Fernández',
        'Rocío Dúrcal',
        'Alejandro Fernández',
        'Marco Antonio Solís',
        'Alejandro Sanz',
        'Laura Pausini',
        'Ricardo Arjona',
        'Camilo Sesto',
        'Pedro Infante',
      ],
    ),
    TasteGenreDto(
      id: 'pop',
      label: 'Pop en inglés',
      query: 'pop hits',
      artists: [
        'Taylor Swift',
        'The Weeknd',
        'Dua Lipa',
        'Billie Eilish',
        'Ariana Grande',
        'Harry Styles',
        'Bruno Mars',
        'Olivia Rodrigo',
        'Ed Sheeran',
        'Sabrina Carpenter',
        'Lady Gaga',
        'Coldplay',
      ],
    ),
    TasteGenreDto(
      id: 'hiphop',
      label: 'Hip-hop',
      query: 'hip hop hits',
      artists: [
        'Eminem',
        'Kendrick Lamar',
        'Drake',
        'Travis Scott',
        'Kanye West',
        'J. Cole',
        'Tyler, The Creator',
        '50 Cent',
        'Post Malone',
        'Future',
        'Lil Wayne',
        'Snoop Dogg',
      ],
    ),
    TasteGenreDto(
      id: 'rock',
      label: 'Rock',
      query: 'rock clasico',
      artists: [
        'Queen',
        "Guns N' Roses",
        'AC/DC',
        'Metallica',
        'Nirvana',
        'Linkin Park',
        'Red Hot Chili Peppers',
        'Arctic Monkeys',
        'The Beatles',
        'Pink Floyd',
        'Bon Jovi',
        'System Of A Down',
      ],
    ),
    TasteGenreDto(
      id: 'electronica',
      label: 'Electrónica',
      query: 'electronic dance hits',
      artists: [
        'David Guetta',
        'Calvin Harris',
        'Avicii',
        'Martin Garrix',
        'Marshmello',
        'Daft Punk',
        'Skrillex',
        'Tiësto',
        'Alan Walker',
        'Kygo',
        'Fred again..',
        'Swedish House Mafia',
      ],
    ),
  ];

  static TasteGenreDto? genreById(String id) {
    for (final g in genres) {
      if (g.id == id) return g;
    }
    return null;
  }

  static Future<File?> _file(String profileId) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final safe = profileId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final folder = Directory('${dir.path}/ytm_profiles/$safe');
      await folder.create(recursive: true);
      return File('${folder.path}/taste.json');
    } catch (_) {
      return null;
    }
  }

  static Future<TasteProfileDto?> load(String profileId) async {
    try {
      final f = await _file(profileId);
      if (f == null || !await f.exists()) return null;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final taste = TasteProfileDto.fromJson(j);
      return taste.isEmpty ? null : taste;
    } catch (_) {
      return null;
    }
  }

  /// [notify] false: saved quietly (the circle filled in while building a
  /// mix), so the mixes don't rebuild again.
  static Future<void> save(
    String profileId,
    TasteProfileDto taste, {
    bool notify = true,
  }) async {
    final f = await _file(profileId);
    if (f == null) return;
    await f.writeAsString(jsonEncode(taste.toJson()), flush: true);
    await markSetupDone();
    if (profileId == _activeProfileId) active.value = taste;
    if (notify) revision.value++;
    BackupDao.scheduleBackup(reason: 'taste');
  }

  /// Builds the profile's circle from YouTube Music alone, no genre lists:
  /// related = the similar artists of every pick; extended = similar artists
  /// of those that are similar to at least two of the picks/related (one
  /// mention alone is how rap mexicano drifts into corridos).
  /// [known] holds similar-artist lists already fetched, by browse id.
  static Future<({List<TasteArtistDto> related, List<TasteArtistDto> extended})>
  buildCircle(
    YtmDao ytm,
    List<TasteArtistDto> picked, {
    Map<String, List<TasteArtistDto>> known = const {},
  }) async {
    final lists = <String, List<TasteArtistDto>>{...known};
    final byId = <String, TasteArtistDto>{};

    Future<void> fetchAll(List<TasteArtistDto> who, List<String> genres) async {
      var next = 0;
      Future<void> worker() async {
        while (next < who.length) {
          final a = who[next++];
          if (lists.containsKey(a.id)) continue;
          try {
            final page = await ytm.fetchArtist(a.id);
            lists[a.id] = [
              for (final c in page.similar)
                if (c.target.kind == TargetKind.artist &&
                    (c.target.id ?? '').isNotEmpty &&
                    c.target.id != a.id)
                  TasteArtistDto(
                    id: c.target.id!,
                    name: c.title,
                    thumbs: const [],
                    genres: a.genres.isNotEmpty ? a.genres : genres,
                  ),
            ];
          } catch (_) {
            lists[a.id] = const [];
          }
        }
      }

      await Future.wait(List.generate(6, (_) => worker()));
    }

    final pickedIds = {for (final a in picked) a.id};
    await fetchAll(picked, const []);

    // First degree, ranked by how many picks list them.
    final count = <String, int>{};
    for (final p in picked) {
      for (final s in lists[p.id] ?? const <TasteArtistDto>[]) {
        if (pickedIds.contains(s.id)) continue;
        byId.putIfAbsent(s.id, () => s);
        count[s.id] = (count[s.id] ?? 0) + 1;
      }
    }
    final related = count.keys.map((id) => byId[id]!).toList()
      ..sort((a, b) => count[b.id]!.compareTo(count[a.id]!));

    // Second degree, from the most shared related artists.
    await fetchAll(related.take(24).toList(), const []);
    final mentions = <String, int>{};
    for (final entry in lists.entries) {
      for (final s in entry.value) {
        byId.putIfAbsent(s.id, () => s);
        mentions[s.id] = (mentions[s.id] ?? 0) + 1;
      }
    }
    final relatedIds = {for (final a in related) a.id};
    final extended = [
      for (final e in mentions.entries)
        if (e.value >= 2 &&
            !pickedIds.contains(e.key) &&
            !relatedIds.contains(e.key))
          byId[e.key]!,
    ]..sort((a, b) => mentions[b.id]!.compareTo(mentions[a.id]!));

    return (related: related, extended: extended);
  }

  /// The picker was completed (or skipped) once on this install.
  static Future<bool> setupDone() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      return await File('${dir.path}/$_flagName').exists();
    } catch (_) {
      return true;
    }
  }

  static Future<void> markSetupDone() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      await File('${dir.path}/$_flagName')
          .writeAsString(DateTime.now().toIso8601String(), flush: true);
    } catch (_) {}
  }
}

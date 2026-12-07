import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../dao/taste_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/taste_dto.dart';
import '../dto/track_dto.dart';
import 'play_history_controller.dart';
import 'profile_controller.dart';

/// One automatically built mix ("Mix diario 1", "Descubrimiento").
class DailyMixDto {
  final String id;
  final String title;
  final String subtitle;
  final List<TrackDto> tracks;

  /// Only songs the user hasn't played yet.
  final bool discovery;

  const DailyMixDto({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.tracks,
    this.discovery = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'discovery': discovery,
        'tracks': tracks.map((t) => t.toJson()).toList(),
      };

  static DailyMixDto fromJson(Map<String, dynamic> j) => DailyMixDto(
        id: j['id'] as String,
        title: j['title'] as String,
        subtitle: j['subtitle'] as String? ?? '',
        discovery: j['discovery'] as bool? ?? false,
        tracks: (j['tracks'] as List)
            .map((e) => TrackDto.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// Builds up to three "Mix diario" from the artists the profile listens to
/// most (familiar songs mixed with YouTube Music radio), plus a
/// "Descubrimiento" of songs never played. Built once a day per profile and
/// cached in `ytm_profiles/<id>/daily_mixes.json`, so they stay the same all
/// day and cost no requests after the first build.
class DailyMixController extends ChangeNotifier {
  final YtmDao _ytm;
  final PlayHistoryController _history;
  final ProfileController _profiles;

  static const int _mixSize = 25;
  static const int _minHistoryTracks = 6;

  /// Bump when the mix recipe changes so today's cache is rebuilt.
  static const int _cacheVersion = 4;

  List<DailyMixDto> _mixes = const [];
  String? _builtKey;
  bool _building = false;
  DateTime? _lastAttempt;

  /// Tastes changed mid-build: build again when this one finishes.
  bool _rebuildAfter = false;

  String _profileId;

  DailyMixController(this._ytm, this._history, this._profiles)
      : _profileId = _profiles.activeProfileId {
    _profiles.addListener(_onProfile);
    TasteDao.revision.addListener(_onTaste);
  }

  List<DailyMixDto> get mixes => _mixes;
  bool get building => _building;

  DailyMixDto? byId(String id) {
    for (final m in _mixes) {
      if (m.id == id) return m;
    }
    return null;
  }

  static String _today() {
    final d = DateTime.now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  /// The artist picker saved new tastes: rebuild today's mixes with them.
  void _onTaste() {
    _builtKey = null;
    _lastAttempt = null;
    unawaited(ensureFresh(force: true));
  }

  void _onProfile() {
    if (_profiles.activeProfileId == _profileId) return;
    _profileId = _profiles.activeProfileId;
    _mixes = const [];
    _builtKey = null;
    _lastAttempt = null;
    notifyListeners();
    unawaited(ensureFresh());
  }

  Future<File?> _file(String profileId) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final safe = profileId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final folder = Directory('${dir.path}/ytm_profiles/$safe');
      await folder.create(recursive: true);
      return File('${folder.path}/daily_mixes.json');
    } catch (_) {
      return null;
    }
  }

  /// Loads today's mixes from disk, or builds them (needs internet).
  /// With [force], today's cached mixes are rebuilt (tastes changed).
  Future<void> ensureFresh({bool force = false}) async {
    final profileId = _profiles.activeProfileId;
    final key = '$profileId|${_today()}';
    if (_building) {
      if (force) _rebuildAfter = true;
      return;
    }
    if (_builtKey == key) return;
    // Wait for the history: building without it would cache a partial day.
    if (!_history.loaded) return;
    // A failed build (offline, little history) waits a while before retrying.
    final last = _lastAttempt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 10)) {
      return;
    }
    _lastAttempt = DateTime.now();
    _building = true;
    try {
      final file = await _file(profileId);
      if (file != null && await file.exists()) {
        try {
          final j = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
          final cached = (j['mixes'] as List)
              .map((e) => DailyMixDto.fromJson(Map<String, dynamic>.from(e as Map)))
              .toList();
          if (j['date'] == _today() && j['v'] == _cacheVersion && !force) {
            _mixes = cached;
            _builtKey = key;
            notifyListeners();
            return;
          }
          // Yesterday's mixes are better than nothing while today's build.
          if (_mixes.isEmpty) {
            _mixes = cached;
            notifyListeners();
          }
        } catch (_) {}
      }

      final built = await _build();
      if (_profiles.activeProfileId != profileId) return;
      if (built.isEmpty) return; // offline or not enough history: retry later
      _mixes = built;
      _builtKey = key;
      notifyListeners();
      try {
        await file?.writeAsString(
          jsonEncode({
            'date': _today(),
            'v': _cacheVersion,
            'mixes': built.map((m) => m.toJson()).toList(),
          }),
        );
      } catch (_) {}
    } finally {
      _building = false;
      // The profile changed while building: build for the new one.
      if (_profiles.activeProfileId != profileId) {
        _lastAttempt = null;
        unawaited(ensureFresh());
      } else if (_rebuildAfter) {
        _rebuildAfter = false;
        _builtKey = null;
        _lastAttempt = null;
        unawaited(ensureFresh(force: true));
      }
    }
  }

  Future<List<DailyMixDto>> _build() async {
    final since = DateTime.now().subtract(const Duration(days: 60));
    final history = _history.entries
        .where((e) => !e.track.isLocal && e.lastPlayed.isAfter(since))
        .toList();
    var taste = await TasteDao.load(_profiles.activeProfileId);
    // Tastes saved before the circle existed: build it once and keep it.
    if (taste != null && !taste.hasCircle) {
      try {
        final circle = await TasteDao.buildCircle(_ytm, taste.artists);
        if (circle.related.isNotEmpty) {
          taste = taste.withCircle(circle.related, circle.extended);
          await TasteDao.save(_profiles.activeProfileId, taste, notify: false);
        }
      } catch (_) {}
    }

    // Same order all day, different every day.
    final rng = Random(_today().hashCode ^ _profiles.activeProfileId.hashCode);
    _searchMemo.clear();
    _radioMemo.clear();

    final tasteMixes = <DailyMixDto>[];
    if (taste != null) {
      final global = await _buildGlobal(taste, rng);
      if (global != null) tasteMixes.add(global);
      tasteMixes.addAll(await _buildGenreMixes(
        taste,
        rng,
        {for (final t in global?.tracks ?? const <TrackDto>[]) t.id},
      ));
    }
    if (history.length < _minHistoryTracks) {
      return tasteMixes;
    }
    final heard = {for (final e in _history.entries) e.track.id};

    // Artists ranked by plays (main artist of each song).
    final byArtist = <String, List<PlayHistoryEntry>>{};
    for (final e in history) {
      if (e.track.artists.isEmpty) continue;
      final name = e.track.artists.first.name.trim();
      if (name.length < 2) continue;
      byArtist.putIfAbsent(name, () => []).add(e);
    }
    int score(List<PlayHistoryEntry> l) => l.fold(0, (s, e) => s + e.plays);
    final artists = byArtist.entries.toList()
      ..sort((a, b) => score(b.value).compareTo(score(a.value)));

    final used = <String>{};
    final mixes = <DailyMixDto>[...tasteMixes];

    for (final artist in artists.take(3)) {
      final own = [...artist.value]..sort((a, b) => b.plays.compareTo(a.plays));
      final seeds = own.take(2).map((e) => e.track).toList();
      final radio = await _radios(seeds);
      if (radio.isEmpty) continue;

      // ~30% songs you already love, the rest new from the radio.
      final familiar = own.map((e) => e.track).where((t) => !used.contains(t.id)).take(7).toList();
      final fresh = radio.where((t) => !used.contains(t.id)).toList()..shuffle(rng);
      final tracks = <TrackDto>[];
      final seen = <String>{};
      var fi = 0, ri = 0;
      while (tracks.length < _mixSize && (fi < familiar.length || ri < fresh.length)) {
        // One familiar song every three.
        final takeFamiliar = fi < familiar.length && (tracks.length % 3 == 0 || ri >= fresh.length);
        final t = takeFamiliar ? familiar[fi++] : fresh[ri++];
        if (seen.add(t.id)) tracks.add(t);
      }
      if (tracks.length < 8) continue;
      used.addAll(seen);
      final n = mixes.where((m) => m.id.startsWith('mix')).length + 1;
      mixes.add(
        DailyMixDto(
          id: 'mix$n',
          title: 'Mix diario $n',
          subtitle: _subtitle(tracks),
          tracks: tracks,
        ),
      );
    }

    // Discovery: radio from a few favorites, only songs never played.
    final favs = [...history]..sort((a, b) => b.plays.compareTo(a.plays));
    final pool = favs.take(12).map((e) => e.track).toList()..shuffle(rng);
    final discovery = (await _radios(pool.take(3).toList()))
        .where((t) => !heard.contains(t.id) && !used.contains(t.id))
        .toList()
      ..shuffle(rng);
    if (discovery.length >= 8) {
      final tracks = discovery.take(_mixSize).toList();
      mixes.add(DailyMixDto(
        id: 'discovery',
        title: 'Descubrimiento',
        subtitle: 'Canciones nuevas para ti · ${_subtitle(tracks)}',
        tracks: tracks,
        discovery: true,
      ));
    }
    return mixes;
  }

  /// Search results per artist and radios per song, shared by every mix of
  /// one build so Mix global and the genre mixes don't repeat requests.
  final Map<String, Future<List<TrackDto>>> _searchMemo = {};
  final Map<String, Future<List<TrackDto>>> _radioMemo = {};

  /// The artist's own songs (search results that are really theirs).
  Future<List<TrackDto>> _songsOf(String name) {
    return _searchMemo.putIfAbsent(TasteCircle.norm(name), () async {
      try {
        final n = _norm(name);
        return (await _ytm.searchTracks(name))
            .where((t) => t.artists.any((x) => _norm(x.name) == n))
            .take(8)
            .toList();
      } catch (_) {
        return const [];
      }
    });
  }

  Future<List<TrackDto>> _radioOf(TrackDto seed) =>
      _radioMemo.putIfAbsent(seed.id, () => _radios([seed]));

  Future<List<TrackDto>> _searchQuery(String q) {
    return _searchMemo.putIfAbsent('q:$q', () async {
      try {
        return await _ytm.searchTracks(q);
      } catch (_) {
        return const [];
      }
    });
  }

  /// Songs from a circle: picked artists' own hits, radios of a few of
  /// them, hits of related artists and of a genre search, every song
  /// checked against [circle] (radio drifts: rap mexicano → corridos), then
  /// interleaved so no artist dominates.
  Future<List<TrackDto>> _fromCircle({
    required TasteCircle circle,
    required List<TasteArtistDto> picked,
    required List<TasteArtistDto> related,
    required List<String> genreQueries,
    required Random rng,
    required int size,
    int radios = 5,
    Set<String> avoid = const {},
  }) async {
    bool ok(TrackDto t) => circle.containsTrack(t) && !avoid.contains(t.id);

    Future<List<List<TrackDto>>> fromPicked(TasteArtistDto a, bool radio) async {
      final songs = (await _songsOf(a.name)).where(ok).toList();
      if (songs.isEmpty) return const [];
      final hits = [...songs]..shuffle(rng);
      if (!radio) return [hits.take(3).toList()];
      final seed = songs[rng.nextInt(min(3, songs.length))];
      final mix = (await _radioOf(seed))
          .where((t) => t.id != seed.id)
          .where(ok)
          .toList()
        ..shuffle(rng);
      return [hits.take(3).toList(), mix.take(8).toList()];
    }

    Future<List<List<TrackDto>>> fromRelated(TasteArtistDto a) async {
      final songs = (await _songsOf(a.name)).where(ok).toList()..shuffle(rng);
      return [songs.take(2).toList()];
    }

    Future<List<List<TrackDto>>> fromQuery(String q) async {
      final songs = (await _searchQuery(q)).where(ok).toList()..shuffle(rng);
      return [songs.take(8).toList()];
    }

    final batches = await Future.wait([
      for (var i = 0; i < picked.length && i < 12; i++)
        fromPicked(picked[i], i < radios),
      for (final a in related) fromRelated(a),
      for (final q in genreQueries) fromQuery(q),
    ]);
    final sources = [for (final b in batches) ...b]
        .where((l) => l.isNotEmpty)
        .toList();

    // Round-robin across sources, at most 3 songs per artist.
    final tracks = <TrackDto>[];
    final seen = <String>{};
    final perArtist = <String, int>{};
    var round = 0;
    var added = true;
    while (tracks.length < size && added) {
      added = false;
      for (final src in sources) {
        if (round >= src.length || tracks.length >= size) continue;
        added = true;
        final t = src[round];
        final artist = t.artists.isEmpty ? '' : _norm(t.artists.first.name);
        if ((perArtist[artist] ?? 0) >= 3 || !seen.add(t.id)) continue;
        perArtist[artist] = (perArtist[artist] ?? 0) + 1;
        tracks.add(t);
      }
      round++;
    }
    return tracks;
  }

  /// "Mix global": the whole circle (picks, their similar artists and the
  /// ones similar to several of those, all from YouTube Music).
  Future<DailyMixDto?> _buildGlobal(TasteProfileDto taste, Random rng) async {
    final topGenres = taste.topGenres
        .take(2)
        .map(TasteDao.genreById)
        .whereType<TasteGenreDto>()
        .toList();
    final tracks = await _fromCircle(
      circle: taste.circle,
      picked: [...taste.artists]..shuffle(rng),
      related: [
        ...([...taste.related]..shuffle(rng)).take(8),
        ...([...taste.extended]..shuffle(rng)).take(4),
      ],
      genreQueries: [for (final g in topGenres) g.query],
      rng: rng,
      size: 50,
    );
    if (tracks.length < 8) return null;
    final labels = [for (final g in topGenres) g.label];
    return DailyMixDto(
      id: 'global',
      title: 'Mix global',
      subtitle: labels.isEmpty
          ? 'Según tus gustos · ${_subtitle(tracks)}'
          : 'Según tus gustos · ${labels.join(', ')}',
      tracks: tracks,
    );
  }

  /// "Mix Rap mexicano", "Mix Corridos"…: one per genre with at least two
  /// picked artists, from the part of the circle tagged with that genre.
  Future<List<DailyMixDto>> _buildGenreMixes(
    TasteProfileDto taste,
    Random rng,
    Set<String> avoid,
  ) async {
    final genres = taste.topGenres
        .where((g) => (taste.genres[g] ?? 0) >= 2)
        .take(4)
        .map(TasteDao.genreById)
        .whereType<TasteGenreDto>()
        .toList();
    final built = await Future.wait(genres.map((g) async {
      final picked = [
        for (final a in taste.artists)
          if (a.genres.contains(g.id)) a,
      ]..shuffle(rng);
      final related = [
        for (final a in [...taste.related, ...taste.extended])
          if (a.genres.contains(g.id)) a,
      ]..shuffle(rng);
      final tracks = await _fromCircle(
        circle: taste.circleOf(g.id),
        picked: picked,
        related: related.take(8).toList(),
        genreQueries: [g.query],
        rng: rng,
        size: 30,
        radios: 3,
        avoid: avoid,
      );
      if (tracks.length < 8) return null;
      return DailyMixDto(
        id: 'genre_${g.id}',
        title: 'Mix ${g.label}',
        subtitle: _subtitle(tracks),
        tracks: tracks,
      );
    }));
    return built.whereType<DailyMixDto>().toList();
  }

  static String _norm(String s) => TasteCircle.norm(s);


  Future<List<TrackDto>> _radios(List<TrackDto> seeds) async {
    final batches = await Future.wait(seeds.map(
      (s) => _ytm.fetchRadio(s.id, limit: 25).catchError((_) => const <TrackDto>[]),
    ));
    final out = <TrackDto>[];
    final seen = <String>{};
    for (final b in batches) {
      for (final t in b) {
        if (!t.isLocal && seen.add(t.id)) out.add(t);
      }
    }
    return out;
  }

  /// "Bad Bunny, Karol G, Feid y más".
  static String _subtitle(List<TrackDto> tracks) {
    final names = <String>[];
    for (final t in tracks) {
      if (t.artists.isEmpty) continue;
      final n = t.artists.first.name;
      if (!names.contains(n)) names.add(n);
      if (names.length == 3) break;
    }
    if (names.isEmpty) return '';
    return names.length < 3 ? names.join(', ') : '${names.join(', ')} y más';
  }

  @override
  void dispose() {
    _profiles.removeListener(_onProfile);
    TasteDao.revision.removeListener(_onTaste);
    super.dispose();
  }
}

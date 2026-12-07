import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../dao/taste_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/taste_dto.dart';
import '../dto/track_dto.dart';
import 'profile_controller.dart';

/// One new single or album of an artist in the profile's circle.
class RadarReleaseDto {
  final String browseId;
  final String title;
  final String subtitle;
  final String artist;
  final List<ThumbDto> thumbs;
  final List<TrackDto> tracks;

  const RadarReleaseDto({
    required this.browseId,
    required this.title,
    required this.subtitle,
    required this.artist,
    required this.thumbs,
    required this.tracks,
  });

  Map<String, dynamic> toJson() => {
    'id': browseId,
    'title': title,
    'subtitle': subtitle,
    'artist': artist,
    'thumbs': thumbs.map((t) => t.toJson()).toList(),
    'tracks': tracks.map((t) => t.toJson()).toList(),
  };

  static RadarReleaseDto fromJson(Map<String, dynamic> j) => RadarReleaseDto(
    browseId: j['id'] as String,
    title: j['title'] as String? ?? '',
    subtitle: j['subtitle'] as String? ?? '',
    artist: j['artist'] as String? ?? '',
    thumbs: ((j['thumbs'] as List?) ?? const [])
        .map((e) => ThumbDto.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
    tracks: ((j['tracks'] as List?) ?? const [])
        .map((e) => TrackDto.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
  );
}

/// "Radar de novedades": this year's singles and albums of the picked
/// artists and their closest similar ones, newest first. Rebuilt once a week
/// (on Friday, when music comes out) and cached in
/// `ytm_profiles/<id>/radar.json`.
class RadarController extends ChangeNotifier {
  final YtmDao _ytm;
  final ProfileController _profiles;

  static const int _maxReleases = 30;
  static const int _cacheVersion = 1;

  List<RadarReleaseDto> _releases = const [];
  String? _builtKey;
  bool _building = false;
  DateTime? _lastAttempt;
  bool _rebuildAfter = false;

  RadarController(this._ytm, this._profiles) {
    _profiles.addListener(_onProfile);
    TasteDao.revision.addListener(_onTaste);
  }

  List<RadarReleaseDto> get releases => _releases;
  bool get building => _building;

  /// Every new song, one release after another (for "Reproducir").
  List<TrackDto> get tracks => [for (final r in _releases) ...r.tracks];

  String _profileId = '';

  /// The Friday that starts the current radar week.
  static String _weekKey() {
    final now = DateTime.now();
    final back = (now.weekday - DateTime.friday) % 7;
    final f = DateTime(now.year, now.month, now.day - back);
    return '${f.year}-${f.month.toString().padLeft(2, '0')}-${f.day.toString().padLeft(2, '0')}';
  }

  void _onProfile() {
    if (_profiles.activeProfileId == _profileId) return;
    _releases = const [];
    _builtKey = null;
    _lastAttempt = null;
    notifyListeners();
    unawaited(ensureFresh());
  }

  void _onTaste() {
    _builtKey = null;
    _lastAttempt = null;
    unawaited(ensureFresh(force: true));
  }

  Future<File?> _file(String profileId) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final safe = profileId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final folder = Directory('${dir.path}/ytm_profiles/$safe');
      await folder.create(recursive: true);
      return File('${folder.path}/radar.json');
    } catch (_) {
      return null;
    }
  }

  Future<void> ensureFresh({bool force = false}) async {
    final profileId = _profiles.activeProfileId;
    _profileId = profileId;
    final key = '$profileId|${_weekKey()}';
    if (_building) {
      if (force) _rebuildAfter = true;
      return;
    }
    if (_builtKey == key) return;
    final last = _lastAttempt;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 10)) {
      return;
    }
    _lastAttempt = DateTime.now();
    _building = true;
    notifyListeners();
    try {
      final file = await _file(profileId);
      if (file != null && await file.exists()) {
        try {
          final j =
              jsonDecode(await file.readAsString()) as Map<String, dynamic>;
          final cached = ((j['releases'] as List?) ?? const [])
              .map(
                (e) => RadarReleaseDto.fromJson(
                  Map<String, dynamic>.from(e as Map),
                ),
              )
              .toList();
          if (_releases.isEmpty) _releases = cached;
          if (j['week'] == _weekKey() && j['v'] == _cacheVersion && !force) {
            _builtKey = key;
            return;
          }
        } catch (_) {}
      }

      final taste = await TasteDao.load(profileId);
      if (taste == null) {
        _releases = const [];
        return;
      }
      final built = await _build(taste);
      if (_profiles.activeProfileId != profileId || built.isEmpty) return;
      _releases = built;
      _builtKey = key;
      try {
        await file?.writeAsString(
          jsonEncode({
            'week': _weekKey(),
            'v': _cacheVersion,
            'releases': built.map((r) => r.toJson()).toList(),
          }),
        );
      } catch (_) {}
    } finally {
      _building = false;
      notifyListeners();
      if (_profiles.activeProfileId != profileId) {
        _lastAttempt = null;
        unawaited(ensureFresh());
      } else if (_rebuildAfter) {
        _rebuildAfter = false;
        _builtKey = null;
        unawaited(ensureFresh(force: true));
      }
    }
  }

  static final RegExp _year = RegExp(r'\b(19|20)\d{2}\b');

  Future<List<RadarReleaseDto>> _build(TasteProfileDto taste) async {
    final circle = taste.circle;
    final thisYear = DateTime.now().year;
    // January: last year's December releases still count as new.
    final minYear = DateTime.now().month == 1 ? thisYear - 1 : thisYear;
    final who = [...taste.artists, ...taste.related.take(10)];

    // Newest releases of each artist (the artist page lists newest first).
    final perArtist = List<List<CardDto>>.filled(who.length, const []);
    var next = 0;
    Future<void> worker() async {
      while (next < who.length) {
        final i = next++;
        try {
          final page = await _ytm.fetchArtist(who[i].id);
          bool fresh(CardDto c) {
            final m = _year.firstMatch(c.subtitle);
            return m != null && int.parse(m.group(0)!) >= minYear;
          }

          perArtist[i] = [
            ...page.singles.where(fresh).take(2),
            ...page.albums.where(fresh).take(1),
          ].where((c) => (c.target.id ?? '').isNotEmpty).toList();
        } catch (_) {}
      }
    }

    await Future.wait(List.generate(6, (_) => worker()));

    // Interleave artists: everyone's newest first, then the second ones.
    final picked = <(CardDto, String)>[];
    final seen = <String>{};
    for (var round = 0; round < 3; round++) {
      for (var i = 0; i < who.length; i++) {
        if (round < perArtist[i].length) {
          final c = perArtist[i][round];
          if (seen.add(c.target.id!)) picked.add((c, who[i].name));
        }
      }
    }

    // Songs of each release; collabs with artists outside the circle go.
    final out = List<RadarReleaseDto?>.filled(picked.length, null);
    next = 0;
    Future<void> trackWorker() async {
      while (next < picked.length) {
        final i = next++;
        final (card, artist) = picked[i];
        try {
          final col = await _ytm.fetchCollection(
            card.target.id!,
            isAlbum: true,
          );
          final songs = col.tracks.where(circle.containsTrack).take(3).toList();
          if (songs.isEmpty) continue;
          out[i] = RadarReleaseDto(
            browseId: card.target.id!,
            title: card.title,
            subtitle: card.subtitle,
            artist: artist,
            thumbs: card.thumbs.isNotEmpty ? card.thumbs : songs.first.thumbs,
            tracks: songs,
          );
        } catch (_) {}
      }
    }

    await Future.wait(List.generate(6, (_) => trackWorker()));
    return out.whereType<RadarReleaseDto>().take(_maxReleases).toList();
  }

  @override
  void dispose() {
    _profiles.removeListener(_onProfile);
    TasteDao.revision.removeListener(_onTaste);
    super.dispose();
  }
}

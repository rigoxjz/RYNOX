import 'dart:math';

import 'package:flutter/foundation.dart';

import '../dao/ytm_dao.dart';
import '../dto/download_dto.dart';
import '../dto/playlist_dto.dart';
import '../dto/track_dto.dart';

class HomeController extends ChangeNotifier {
  final YtmDao _ytmDao;

  HomePageDto _page = const HomePageDto();
  List<ShelfDto> _personalizedShelves = const [];
  bool _loading = false;
  bool _loadingMore = false;
  bool _isOfflineMode = false;
  String? _error;
  String? _activeChipParams;

  HomeController(this._ytmDao);

  HomePageDto get page => _page;
  List<ShelfDto> get personalizedShelves => _personalizedShelves;
  bool get loading => _loading;
  bool get loadingMore => _loadingMore;
  bool get isOfflineMode => _isOfflineMode;
  String? get error => _error;
  String? get activeChipParams => _activeChipParams;

  /// Loads YouTube Music Home and, when online with no mood filter active,
  /// injects personalized recommendation shelves computed from the active
  /// profile's saved downloads and custom playlists.
  /// Falls back cleanly to Offline Mode when there is no internet connection.
  Future<void> load({
    String? chipParams,
    String? profileName,
    List<DownloadEntryDto> profileDownloads = const [],
    List<LocalPlaylistDto> profilePlaylists = const [],
  }) async {
    _loading = true;
    _error = null;
    _isOfflineMode = false;
    _activeChipParams = chipParams;
    notifyListeners();

    try {
      final homeFuture = _ytmDao.fetchHome(params: chipParams);
      final recFuture = (chipParams == null)
          ? _buildPersonalizedShelves(
              profileName: profileName ?? 'ti',
              downloads: profileDownloads,
              playlists: profilePlaylists,
            )
          : Future.value(const <ShelfDto>[]);

      final results = await Future.wait([homeFuture, recFuture]);
      _page = results[0] as HomePageDto;
      _personalizedShelves = results[1] as List<ShelfDto>;
      _isOfflineMode = false;
    } catch (e) {
      final msg = e.toString();
      final isNetworkError = msg.contains('SocketException') ||
          msg.contains('Failed host lookup') ||
          msg.contains('ClientException') ||
          msg.contains('TimeoutException') ||
          msg.contains('HandshakeException');

      if (isNetworkError) {
        _isOfflineMode = true;
        _personalizedShelves = const [];
        _error = 'Sin conexión a internet.';
      } else {
        _error = 'No se pudo cargar el inicio. Toca Reintentar.';
      }
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Refreshes only the personalized recommendation shelves (e.g. after
  /// switching profiles or downloading new tracks) without blocking the feed.
  Future<void> refreshRecommendations({
    required String profileName,
    required List<DownloadEntryDto> profileDownloads,
    required List<LocalPlaylistDto> profilePlaylists,
  }) async {
    if (_isOfflineMode || _activeChipParams != null) return;
    try {
      _personalizedShelves = await _buildPersonalizedShelves(
        profileName: profileName,
        downloads: profileDownloads,
        playlists: profilePlaylists,
      );
      notifyListeners();
    } catch (_) {}
  }

  Future<List<ShelfDto>> _buildPersonalizedShelves({
    required String profileName,
    required List<DownloadEntryDto> downloads,
    required List<LocalPlaylistDto> playlists,
  }) async {
    // Aggregate all tracks belonging to this isolated profile
    final profileTracks = <TrackDto>[
      for (final d in downloads) d.track,
      for (final pl in playlists) ...pl.tracks,
    ];
    if (profileTracks.isEmpty) return const [];

    final ownedIds = profileTracks.map((t) => t.id).toSet();

    // Rank top artists by frequency in this profile
    final artistCounts = <String, int>{};
    for (final t in profileTracks) {
      for (final a in t.artists) {
        final name = a.name.trim();
        if (name.length >= 2) {
          artistCounts[name] = (artistCounts[name] ?? 0) + 1;
        }
      }
    }
    final rankedArtists = artistCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // Pick up to 2 diverse seed tracks for YouTube Music Radio recommendations
    final rng = Random();
    final uniqueTracks = <TrackDto>[];
    final seenSeed = <String>{};
    for (final t in profileTracks) {
      // Local files can't seed a YouTube Music radio (their id is a path).
      if (!t.isLocal && seenSeed.add(t.id)) uniqueTracks.add(t);
    }
    uniqueTracks.shuffle(rng);
    final seeds = uniqueTracks.take(2).toList();

    final shelves = <ShelfDto>[];

    // 1. "Recomendado para <Perfil>" — Radio-based fresh track recommendations
    final recommendedTracks = <TrackDto>[];
    final recSeen = <String>{...ownedIds};
    try {
      final radioBatches = await Future.wait(
        seeds.map((s) => _ytmDao.fetchRadio(s.id, limit: 14).catchError((_) => const <TrackDto>[])),
      );
      for (final batch in radioBatches) {
        for (final t in batch) {
          if (recSeen.add(t.id)) {
            recommendedTracks.add(t);
          }
        }
      }
      if (recommendedTracks.isNotEmpty) {
        recommendedTracks.shuffle(rng);
        shelves.add(
          ShelfDto.songs(
            title: 'Recomendado para $profileName',
            strapline: 'SEGÚN TU BIBLIOTECA',
            tracks: recommendedTracks.take(10).toList(),
          ),
        );
      }
    } catch (_) {}

    // 2. "Porque escuchas a <Top Artist>" — Albums / Playlists / Related Artists
    if (rankedArtists.isNotEmpty) {
      final topArtist = rankedArtists.first.key;
      try {
        final albums = await _ytmDao.searchCards(
          topArtist,
          filter: SearchFilter.albums,
        );
        final unfiltered = await _ytmDao.searchUnfiltered(topArtist);
        final cards = <CardDto>[];
        final seenCard = <String>{};
        for (final c in [...albums, ...unfiltered.cards]) {
          final k = c.target.id ?? c.title;
          if (seenCard.add(k)) cards.add(c);
        }
        if (cards.isNotEmpty) {
          shelves.add(
            ShelfDto.cards(
              title: 'Porque escuchas a $topArtist',
              strapline: 'BASADO EN TUS GUSTOS',
              cards: cards.take(12).toList(),
            ),
          );
        }
      } catch (_) {}
    }

    return shelves;
  }

  Future<void> loadMore() async {
    final token = _page.continuation;
    if (_loadingMore || token == null || token.isEmpty) return;
    _loadingMore = true;
    notifyListeners();
    try {
      final more = await _ytmDao.fetchHomeMore(token);
      _page = HomePageDto(
        chips: _page.chips,
        shelves: [..._page.shelves, ...more.shelves],
        continuation: more.continuation,
      );
    } catch (_) {
    } finally {
      _loadingMore = false;
      notifyListeners();
    }
  }
}

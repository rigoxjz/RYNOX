import '../dto/track_dto.dart';
import 'innertube_dao.dart';

enum SearchFilter {
  songs('EgWKAQIIAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D'),
  videos('EgWKAQIQAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D'),
  albums('EgWKAQIYAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D'),
  artists('EgWKAQIgAWoQEAMQBBAJEAoQBRAREBAQFQ%3D%3D'),
  playlists('EgeKAQQoADgBahIQAxAEEAkQDhAKEAUQERAQEBU%3D');

  final String params;
  const SearchFilter(this.params);
}

/// YouTube Music pages, search, radio, and lyrics tab DAO (ported from ytm-rs/src/ytm.rs).
class YtmDao {
  final InnerTubeDao _api;

  YtmDao(this._api);

  // ------------------------------------------------------------------ Home

  Future<HomePageDto> fetchHome({String? params}) async {
    final body = <String, dynamic>{'browseId': 'FEmusic_home'};
    if (params != null && params.isNotEmpty) {
      body['params'] = params;
    }
    final resp = await _api.call('browse', body);
    return _parseHome(resp);
  }

  Future<HomePageDto> fetchHomeMore(String continuation) async {
    final resp = await _api.call('browse', {'continuation': continuation});
    final sec = _map(resp['continuationContents']?['sectionListContinuation']);
    return HomePageDto(
      shelves: _parseShelves(_list(sec['contents'])),
      continuation: _continuation(sec),
    );
  }

  HomePageDto _parseHome(Map<String, dynamic> v) {
    final tabs = _list(v['contents']?['singleColumnBrowseResultsRenderer']?['tabs']);
    final sec = tabs.isNotEmpty
        ? _map(tabs[0]['tabRenderer']?['content']?['sectionListRenderer'])
        : <String, dynamic>{};

    final rawChips = _list(sec['header']?['chipCloudRenderer']?['chips']);
    final chips = <ChipDto>[];
    for (final c in rawChips) {
      final r = _map(c['chipCloudChipRenderer']);
      final title = _text(r['text']);
      if (title == null || title.isEmpty) continue;
      final selected = r['isSelected'] == true;
      final ep = selected ? _map(r['onDeselectedCommand']) : _map(r['navigationEndpoint']);
      final params = ep['browseEndpoint']?['params'] as String?;
      chips.add(ChipDto(title: title, params: params, selected: selected));
    }

    return HomePageDto(
      chips: chips,
      shelves: _parseShelves(_list(sec['contents'])),
      continuation: _continuation(sec),
    );
  }

  // ------------------------------------------------------------------ Search

  Future<SearchResultsDto> searchAll(String query) async {
    final results = await Future.wait([
      searchUnfiltered(query),
      searchTracksPaged(query, filter: SearchFilter.songs, maxPages: 2),
      searchTracksPaged(query, filter: SearchFilter.videos, maxPages: 2),
      searchCardsPaged(query, filter: SearchFilter.albums),
      searchCardsPaged(query, filter: SearchFilter.artists),
      searchCardsPaged(query, filter: SearchFilter.playlists),
    ]);

    final unfiltered = results[0] as ({List<CardDto> cards, List<TrackDto> tracks});
    final songsPage = results[1] as ({List<TrackDto> items, String? continuation});
    final videosPage = results[2] as ({List<TrackDto> items, String? continuation});
    final albumsPage = results[3] as ({List<CardDto> items, String? continuation});
    final artistsPage = results[4] as ({List<CardDto> items, String? continuation});
    final playlistsPage = results[5] as ({List<CardDto> items, String? continuation});

    // Merge any artist discovered in unfiltered Top Result / shelves into Artists tab too
    final seenArtistIds = artistsPage.items.map((a) => a.target.id).toSet();
    final mergedArtists = [
      ...artistsPage.items,
      for (final c in unfiltered.cards)
        if (c.target.kind == TargetKind.artist &&
            c.target.id != null &&
            seenArtistIds.add(c.target.id))
          c,
    ];

    // Also enrich unfiltered tracks with songs + videos so "Sin filtros" is never capped at ~10
    final seenUnfTracks = <String>{};
    final mergedUnfilteredTracks = <TrackDto>[];
    for (final t in [...unfiltered.tracks, ...songsPage.items, ...videosPage.items]) {
      if (seenUnfTracks.add(t.id)) mergedUnfilteredTracks.add(t);
    }

    return SearchResultsDto(
      query: query,
      tracks: songsPage.items,
      videos: videosPage.items,
      albums: albumsPage.items,
      artists: mergedArtists,
      playlists: playlistsPage.items,
      unfilteredCards: unfiltered.cards,
      unfilteredTracks: mergedUnfilteredTracks,
      tracksContinuation: songsPage.continuation,
      videosContinuation: videosPage.continuation,
      albumsContinuation: albumsPage.continuation,
      artistsContinuation: artistsPage.continuation,
      playlistsContinuation: playlistsPage.continuation,
    );
  }

  /// Fetches up to [maxPages] pages of filtered track search results + continuation token.
  Future<({List<TrackDto> items, String? continuation})> searchTracksPaged(
    String query, {
    SearchFilter filter = SearchFilter.songs,
    int maxPages = 1,
  }) async {
    final resp = await _api.call('search', {
      'query': query,
      'params': filter.params,
    });
    final all = <TrackDto>[];
    final seen = <String>{};
    void addFromRows(List<Map<String, dynamic>> rows) {
      for (final r in rows) {
        final t = _parseListItem(_map(r['musicResponsiveListItemRenderer']));
        if (t != null && seen.add(t.id)) all.add(t);
      }
    }

    addFromRows(_searchRows(resp));
    var cont = _searchContinuation(resp);

    var page = 1;
    while (page < maxPages && cont != null && cont.isNotEmpty) {
      try {
        final nextResp = await _api.call('search', {'continuation': cont});
        addFromRows(_searchContinuationRows(nextResp));
        cont = _searchContinuationFromCont(nextResp);
        page++;
      } catch (_) {
        break;
      }
    }
    return (items: all, continuation: cont);
  }

  Future<({List<TrackDto> items, String? continuation})> searchTracksMore(
    String continuation,
  ) async {
    final resp = await _api.call('search', {'continuation': continuation});
    final items = _searchContinuationRows(resp)
        .map((r) => _parseListItem(_map(r['musicResponsiveListItemRenderer'])))
        .whereType<TrackDto>()
        .toList();
    return (items: items, continuation: _searchContinuationFromCont(resp));
  }

  Future<({List<CardDto> items, String? continuation})> searchCardsPaged(
    String query, {
    required SearchFilter filter,
  }) async {
    final resp = await _api.call('search', {
      'query': query,
      'params': filter.params,
    });
    final items = _searchRows(resp)
        .map((r) => _parseListCard(_map(r['musicResponsiveListItemRenderer'])))
        .whereType<CardDto>()
        .toList();
    return (items: items, continuation: _searchContinuation(resp));
  }

  Future<({List<CardDto> items, String? continuation})> searchCardsMore(
    String continuation,
  ) async {
    final resp = await _api.call('search', {'continuation': continuation});
    final items = _searchContinuationRows(resp)
        .map((r) => _parseListCard(_map(r['musicResponsiveListItemRenderer'])))
        .whereType<CardDto>()
        .toList();
    return (items: items, continuation: _searchContinuationFromCont(resp));
  }

  /// Unfiltered YouTube Music search (no `params`) that captures Top Result
  /// (`musicCardShelfRenderer`) and all general shelves so independent/emerging
  /// artists and channels are always discoverable.
  Future<({List<CardDto> cards, List<TrackDto> tracks})> searchUnfiltered(
    String query,
  ) async {
    try {
      final resp = await _api.call('search', {'query': query});
      final tabs = _list(resp['contents']?['tabbedSearchResultsRenderer']?['tabs']);
      if (tabs.isEmpty) return (cards: const <CardDto>[], tracks: const <TrackDto>[]);
      final sections = _list(
        tabs[0]['tabRenderer']?['content']?['sectionListRenderer']?['contents'],
      );

      final cards = <CardDto>[];
      final tracks = <TrackDto>[];
      final seenCardIds = <String>{};
      final seenTrackIds = <String>{};

      for (final s in sections) {
        final cardShelf = _map(s['musicCardShelfRenderer']);
        if (cardShelf.isNotEmpty) {
          final topCard = _parseTopResultCard(cardShelf);
          if (topCard != null) {
            final key = topCard.target.id ?? topCard.target.song?.id ?? topCard.title;
            if (seenCardIds.add(key)) cards.add(topCard);
          }
          for (final item in _list(cardShelf['contents'])) {
            final r = _map(item['musicResponsiveListItemRenderer']);
            final t = _parseListItem(r);
            if (t != null && seenTrackIds.add(t.id)) {
              tracks.add(t);
            } else {
              final c = _parseListCard(r);
              if (c != null && seenCardIds.add(c.target.id ?? c.title)) {
                cards.add(c);
              }
            }
          }
        }

        final shelf = _map(s['musicShelfRenderer']);
        if (shelf.isNotEmpty) {
          for (final item in _list(shelf['contents'])) {
            final r = _map(item['musicResponsiveListItemRenderer']);
            final c = _parseListCard(r);
            if (c != null) {
              if (seenCardIds.add(c.target.id ?? c.title)) cards.add(c);
            } else {
              final t = _parseListItem(r);
              if (t != null && seenTrackIds.add(t.id)) tracks.add(t);
            }
          }
        }
      }

      return (cards: cards, tracks: tracks);
    } catch (_) {
      return (cards: const <CardDto>[], tracks: const <TrackDto>[]);
    }
  }

  CardDto? _parseTopResultCard(Map<String, dynamic> cardShelf) {
    final titleObj = _map(cardShelf['title']);
    final title = _text(titleObj);
    if (title == null || title.isEmpty) return null;
    final subtitle = _text(cardShelf['subtitle']) ?? '';
    final thumbs = _parseThumbs(
      cardShelf['thumbnail']?['musicThumbnailRenderer']?['thumbnail'],
    );

    Map<String, dynamic> nav = _map(cardShelf['onTap']);
    if (nav.isEmpty) {
      final runs = _list(titleObj['runs']);
      if (runs.isNotEmpty) {
        nav = _map(runs.first['navigationEndpoint']);
      }
    }

    final watchId = nav['watchEndpoint']?['videoId'] as String?;
    if (watchId != null && watchId.isNotEmpty) {
      final track = TrackDto(
        id: watchId,
        title: title,
        artists: _parseLinks(cardShelf['subtitle']),
        thumbs: thumbs,
      );
      return CardDto(
        title: title,
        subtitle: subtitle,
        thumbs: thumbs,
        target: TargetDto.song(track),
      );
    }

    final browseId = nav['browseEndpoint']?['browseId'] as String?;
    if (browseId == null || browseId.isEmpty) return null;
    final target = _targetFromBrowseId(browseId, nav);
    if (target == null) return null;

    return CardDto(
      title: title,
      subtitle: subtitle,
      thumbs: thumbs,
      target: target,
      round: target.kind == TargetKind.artist,
    );
  }

  Future<List<TrackDto>> searchTracks(
    String query, {
    SearchFilter filter = SearchFilter.songs,
  }) async {
    final resp = await _api.call('search', {
      'query': query,
      'params': filter.params,
    });
    final rows = _searchRows(resp);
    return rows
        .map((r) => _parseListItem(_map(r['musicResponsiveListItemRenderer'])))
        .whereType<TrackDto>()
        .toList();
  }

  Future<List<CardDto>> searchCards(
    String query, {
    required SearchFilter filter,
  }) async {
    final resp = await _api.call('search', {
      'query': query,
      'params': filter.params,
    });
    final rows = _searchRows(resp);
    return rows
        .map((r) => _parseListCard(_map(r['musicResponsiveListItemRenderer'])))
        .whereType<CardDto>()
        .toList();
  }

  Future<List<SearchSuggestionDto>> suggestions(String input) async =>
      (await suggestionsFull(input)).texts;

  /// Autocomplete for [input]: ways to finish the query, plus YouTube
  /// Music's quick results for what's typed so far (the artist, an album,
  /// a few songs) to open without searching.
  Future<({List<SearchSuggestionDto> texts, List<CardDto> cards})>
      suggestionsFull(String input) async {
    if (input.trim().isEmpty) return (texts: const <SearchSuggestionDto>[], cards: const <CardDto>[]);
    final resp = await _api.call('music/get_search_suggestions', {'input': input});
    final texts = <SearchSuggestionDto>[];
    final cards = <CardDto>[];
    // YouTube ships two layouts (searchSuggestionsSectionRenderer, or a
    // sectionListRenderer of musicShelfRenderers): take the items wherever
    // they are, in order.
    final items = <Map<String, dynamic>>[];
    void collect(Object? node) {
      if (node is List) {
        node.forEach(collect);
      } else if (node is Map<String, dynamic>) {
        if (node.containsKey('searchSuggestionRenderer') ||
            node.containsKey('historySuggestionRenderer') ||
            node.containsKey('musicResponsiveListItemRenderer')) {
          items.add(node);
        } else {
          node.values.forEach(collect);
        }
      }
    }

    collect(resp['contents']);
    for (final item in items) {
      final hist = _map(item['historySuggestionRenderer']);
      final r = hist.isNotEmpty ? hist : _map(item['searchSuggestionRenderer']);
      final txt = _text(r['suggestion']);
      if (txt != null && txt.isNotEmpty) {
        texts.add(SearchSuggestionDto(text: txt));
        continue;
      }
      final row = _map(item['musicResponsiveListItemRenderer']);
      if (row.isEmpty) continue;
      final card = _parseListCard(row);
      if (card != null) {
        cards.add(card);
        continue;
      }
      final track = _parseListItem(row);
      if (track == null) continue;
      final flex = _list(row['flexColumns']);
      cards.add(CardDto(
        title: track.title,
        subtitle: flex.length > 1
            ? (_text(flex[1]['musicResponsiveListItemFlexColumnRenderer']?['text']) ?? '')
            : track.artistLine,
        thumbs: track.thumbs,
        target: TargetDto.song(track),
      ));
    }
    return (texts: texts, cards: cards);
  }

  List<Map<String, dynamic>> _searchRows(Map<String, dynamic> v) {
    final tabs = _list(v['contents']?['tabbedSearchResultsRenderer']?['tabs']);
    if (tabs.isEmpty) return const [];
    final sections = _list(
      tabs[0]['tabRenderer']?['content']?['sectionListRenderer']?['contents'],
    );
    final rows = <Map<String, dynamic>>[];
    for (final s in sections) {
      for (final item in _list(s['musicShelfRenderer']?['contents'])) {
        rows.add(_map(item));
      }
    }
    return rows;
  }

  String? _searchContinuation(Map<String, dynamic> v) {
    final tabs = _list(v['contents']?['tabbedSearchResultsRenderer']?['tabs']);
    if (tabs.isEmpty) return null;
    final sections = _list(
      tabs[0]['tabRenderer']?['content']?['sectionListRenderer']?['contents'],
    );
    for (final s in sections) {
      final shelf = _map(s['musicShelfRenderer']);
      if (shelf.isNotEmpty) {
        final c = _continuation(shelf);
        if (c != null && c.isNotEmpty) return c;
      }
    }
    return null;
  }

  List<Map<String, dynamic>> _searchContinuationRows(Map<String, dynamic> v) {
    final shelf = _map(v['continuationContents']?['musicShelfContinuation']);
    return _list(shelf['contents']).map(_map).toList();
  }

  String? _searchContinuationFromCont(Map<String, dynamic> v) {
    final shelf = _map(v['continuationContents']?['musicShelfContinuation']);
    return _continuation(shelf);
  }

  // ------------------------------------------------------------------ Album / Playlist

  Future<CollectionDto> fetchCollection(String browseId, {required bool isAlbum}) async {
    final id = (!isAlbum && !browseId.startsWith('VL') && !browseId.startsWith('MPRE'))
        ? 'VL$browseId'
        : browseId;
    final resp = await _api.call('browse', {'browseId': id});

    // Two-column or single-column layout
    final twoCol = _map(resp['contents']?['twoColumnBrowseResultsRenderer']);
    Map<String, dynamic> header = {};
    List<dynamic> trackItems = [];

    if (twoCol.isNotEmpty) {
      final leftTabs = _list(twoCol['tabs']);
      if (leftTabs.isNotEmpty) {
        final leftContents = _list(
          leftTabs[0]['tabRenderer']?['content']?['sectionListRenderer']?['contents'],
        );
        if (leftContents.isNotEmpty) {
          header = _map(leftContents[0]['musicResponsiveHeaderRenderer']);
        }
      }
      final rightSections = _list(
        twoCol['secondaryContents']?['sectionListRenderer']?['contents'],
      );
      for (final sec in rightSections) {
        final shelf = _map(sec['musicShelfRenderer']);
        final plShelf = _map(sec['musicPlaylistShelfRenderer']);
        if (shelf.isNotEmpty) {
          trackItems.addAll(_list(shelf['contents']));
        } else if (plShelf.isNotEmpty) {
          trackItems.addAll(_list(plShelf['contents']));
        }
      }
    } else {
      header = _map(resp['header']?['musicDetailHeaderRenderer']);
      final tabs = _list(resp['contents']?['singleColumnBrowseResultsRenderer']?['tabs']);
      if (tabs.isNotEmpty) {
        final secs = _list(
          tabs[0]['tabRenderer']?['content']?['sectionListRenderer']?['contents'],
        );
        for (final sec in secs) {
          trackItems.addAll(_list(sec['musicShelfRenderer']?['contents']));
          trackItems.addAll(_list(sec['musicPlaylistShelfRenderer']?['contents']));
        }
      }
    }

    // Long playlists come in pages of 100: follow the continuation tokens.
    if (!isAlbum) await _appendPlaylistPages(trackItems);

    final title = _text(header['title']) ?? '';
    final subtitle = _text(header['subtitle']) ?? '';
    final description = _text(header['description']?['musicDescriptionShelfRenderer']?['description']) ??
        _text(header['description']);
    final thumbs = _parseThumbs(
      header['thumbnail']?['musicThumbnailRenderer']?['thumbnail'] ??
          header['thumbnail']?['croppedSquareThumbnailRenderer']?['thumbnail'],
    );
    final headerArtists = _parseLinks(header['straplineTextOne'] ?? header['subtitle']);

    final tracks = <TrackDto>[];
    var trackNum = 1;
    for (final raw in trackItems) {
      final r = _map(raw['musicResponsiveListItemRenderer']);
      final t = _parseListItem(
        r,
        fallbackAlbum: isAlbum && title.isNotEmpty
            ? MediaLinkDto(name: title, id: browseId)
            : null,
        fallbackArtists: headerArtists,
        fallbackThumbs: thumbs,
        fallbackTrackNr: isAlbum ? trackNum : null,
      );
      if (t != null) {
        tracks.add(t);
        trackNum++;
      }
    }

    return CollectionDto(
      id: browseId,
      isAlbum: isAlbum,
      title: title,
      subtitle: subtitle,
      artists: headerArtists,
      description: description,
      thumbs: thumbs,
      tracks: tracks,
      count: tracks.length,
    );
  }

  /// Replaces a trailing `continuationItemRenderer` in [items] with the
  /// following pages (up to [maxPages], ~100 songs each).
  Future<void> _appendPlaylistPages(List<dynamic> items, {int maxPages = 30}) async {
    for (var page = 0; page < maxPages && items.isNotEmpty; page++) {
      final last = _map(items.last);
      final token = last['continuationItemRenderer']?['continuationEndpoint']
          ?['continuationCommand']?['token'] as String?;
      if (token == null) return;
      items.removeLast();
      try {
        final resp = await _api.call('browse', {'continuation': token});
        final actions = _list(resp['onResponseReceivedActions']);
        final more = actions.isNotEmpty
            ? _list(actions[0]['appendContinuationItemsAction']?['continuationItems'])
            : _list(resp['continuationContents']?['musicPlaylistShelfContinuation']
                ?['contents']);
        if (more.isEmpty) return;
        items.addAll(more);
      } catch (_) {
        return; // keep what we already have
      }
    }
  }

  // ------------------------------------------------------------------ Artist

  Future<ArtistPageDto> fetchArtist(String browseId) async {
    final resp = await _api.call('browse', {'browseId': browseId});
    final header = _map(resp['header']?['musicImmersiveHeaderRenderer']).isNotEmpty
        ? _map(resp['header']?['musicImmersiveHeaderRenderer'])
        : _map(resp['header']?['musicVisualHeaderRenderer']);

    final name = _text(header['title']) ?? '';
    final description = _text(header['description']);
    final banner = _parseThumbs(
      header['foregroundThumbnail']?['musicThumbnailRenderer']?['thumbnail'] ??
          header['thumbnail']?['musicThumbnailRenderer']?['thumbnail'],
    );
    final subs = _text(
      header['subscriptionButton']?['subscribeButtonRenderer']?['subscriberCountText'],
    );

    final tabs = _list(resp['contents']?['singleColumnBrowseResultsRenderer']?['tabs']);
    final sections = tabs.isNotEmpty
        ? _list(tabs[0]['tabRenderer']?['content']?['sectionListRenderer']?['contents'])
        : const [];

    final topSongs = <TrackDto>[];
    final albums = <CardDto>[];
    final singles = <CardDto>[];
    final playlists = <CardDto>[];
    final similar = <CardDto>[];

    for (final sec in sections) {
      final musicShelf = _map(sec['musicShelfRenderer']);
      if (musicShelf.isNotEmpty) {
        for (final item in _list(musicShelf['contents'])) {
          final t = _parseListItem(_map(item['musicResponsiveListItemRenderer']));
          if (t != null) topSongs.add(t);
        }
        continue;
      }

      final carousel = _map(sec['musicCarouselShelfRenderer']);
      if (carousel.isNotEmpty) {
        final shelfTitle = (_text(
                  carousel['header']?['musicCarouselShelfBasicHeaderRenderer']?['title'],
                ) ??
                '')
            .toLowerCase();
        final cards = _list(carousel['contents'])
            .map((e) => _parseTwoRowCard(_map(e['musicTwoRowItemRenderer'])))
            .whereType<CardDto>()
            .toList();
        final songCards = cards
            .where((c) => c.target.kind == TargetKind.song && c.target.song != null)
            .toList();
        if (songCards.isNotEmpty &&
            (shelfTitle.contains('video') ||
                shelfTitle.contains('vídeo') ||
                shelfTitle.contains('canci') ||
                shelfTitle.contains('song') ||
                topSongs.isEmpty)) {
          for (final c in songCards) {
            topSongs.add(c.target.song!);
          }
        } else if (shelfTitle.contains('album') || shelfTitle.contains('álbum')) {
          albums.addAll(cards);
        } else if (shelfTitle.contains('single') || shelfTitle.contains('sencillo')) {
          singles.addAll(cards);
        } else if (shelfTitle.contains('similar') ||
            shelfTitle.contains('fans') ||
            shelfTitle.contains('parecido') ||
            shelfTitle.contains('te guste') || // "Puede que también te guste"
            shelfTitle.contains('also like') ||
            // Any shelf made only of artists is the related-artists one.
            (cards.isNotEmpty &&
                cards.every((c) => c.target.kind == TargetKind.artist))) {
          similar.addAll(cards);
        } else {
          playlists.addAll(cards);
        }
      }
    }

    // For non-OAC / independent YouTube channels (UC...), fetch YouTube's built-in
    // complete channel uploads playlist (`VLUU...`) so ALL songs/videos uploaded
    // by the channel appear as a full playlist.
    if (browseId.startsWith('UC') &&
        (albums.isEmpty && singles.isEmpty || topSongs.length < 10)) {
      try {
        final uploadsPlaylistId = 'UU${browseId.substring(2)}';
        final uploads = await fetchCollection(uploadsPlaylistId, isAlbum: false);
        if (uploads.tracks.isNotEmpty) {
          final seen = topSongs.map((t) => t.id).toSet();
          for (final t in uploads.tracks) {
            if (seen.add(t.id)) {
              topSongs.add(t);
            }
          }
        }
      } catch (_) {}
    }

    // Secondary fallback if uploads playlist was unavailable
    if (topSongs.isEmpty &&
        albums.isEmpty &&
        singles.isEmpty &&
        playlists.isEmpty &&
        name.isNotEmpty) {
      try {
        final fallbackVideos = await searchTracks(name, filter: SearchFilter.videos);
        final lowerName = name.toLowerCase();
        final matching = fallbackVideos.where((t) {
          return t.title.toLowerCase().contains(lowerName) ||
              t.artistLine.toLowerCase().contains(lowerName);
        }).toList();
        topSongs.addAll(matching.isNotEmpty ? matching : fallbackVideos.take(15));
      } catch (_) {}
    }

    return ArtistPageDto(
      id: browseId,
      name: name,
      banner: banner,
      subscribersText: subs,
      description: description,
      topSongs: topSongs,
      albums: albums,
      singles: singles,
      playlists: playlists,
      similar: similar,
    );
  }

  // ----------------------------------------------------------------- Canvas

  /// Video id to use as the song's Canvas: the song itself when it already
  /// is a music video, otherwise its official video (a music-video search
  /// result with the same title and artist). Null when there's none.
  Future<String?> fetchVideoCounterpart(TrackDto track) async {
    if (track.musicVideo) return track.id;
    String norm(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
    final title = norm(track.title);
    final artist = track.artists.isEmpty ? '' : norm(track.artists.first.name);
    if (title.isEmpty) return null;
    final found = await searchTracks(
      '${track.title} ${track.artists.isEmpty ? '' : track.artists.first.name}',
      filter: SearchFilter.videos,
    );
    for (final v in found.take(5)) {
      if (!v.musicVideo) continue;
      final vt = norm(v.title);
      if (!(vt == title || vt.contains(title))) continue;
      if (artist.isNotEmpty &&
          !v.artists.any((a) => norm(a.name).contains(artist)) &&
          !vt.contains(artist)) {
        continue;
      }
      return v.id;
    }
    return null;
  }

  // ------------------------------------------------------------------ Radio

  Future<List<TrackDto>> fetchRadio(String videoId, {int limit = 25}) async {
    final resp = await _api.call('next', {
      'playlistId': 'RDAMVM$videoId',
      'params': 'wAEB8gECeAE%3D',
      'enablePersistentPlaylistPanel': true,
      'isAudioOnly': true,
      'tunerSettingValue': 'AUTOMIX_SETTING_NORMAL',
    });

    final panel = _map(
      resp['contents']?['singleColumnMusicWatchNextResultsRenderer']?['tabbedRenderer']
          ?['watchNextTabbedResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']
          ?['musicQueueRenderer']?['content']?['playlistPanelRenderer'],
    );
    final items = _list(panel['contents']);
    final tracks = <TrackDto>[];
    for (final raw in items) {
      var r = _map(raw['playlistPanelVideoRenderer']);
      if (r.isEmpty) {
        r = _map(
          raw['playlistPanelVideoWrapperRenderer']?['primaryRenderer']
              ?['playlistPanelVideoRenderer'],
        );
      }
      final t = _parsePanelItem(r);
      if (t != null && t.id != videoId) {
        tracks.add(t);
        if (tracks.length >= limit) break;
      }
    }
    return tracks;
  }

  /// Songs of a YouTube Mix (`RD…` list, e.g. `RD<videoId>`), the seed song
  /// first. Mixes aren't browsable playlists, so they're read from the
  /// watch queue and its continuations (up to [limit] songs).
  Future<List<TrackDto>> fetchMix(String playlistId, {String? videoId, int limit = 100}) async {
    final tracks = <TrackDto>[];
    final seen = <String>{};

    void addAll(List<dynamic> items) {
      for (final raw in items) {
        var r = _map(raw['playlistPanelVideoRenderer']);
        if (r.isEmpty) {
          r = _map(
            raw['playlistPanelVideoWrapperRenderer']?['primaryRenderer']
                ?['playlistPanelVideoRenderer'],
          );
        }
        final t = _parsePanelItem(r);
        if (t != null && seen.add(t.id) && tracks.length < limit) tracks.add(t);
      }
    }

    String? tokenOf(Map<String, dynamic> panel) {
      final conts = _list(panel['continuations']);
      if (conts.isEmpty) return null;
      final c = _map(conts.first);
      return (c['nextRadioContinuationData']?['continuation'] ??
          c['nextContinuationData']?['continuation']) as String?;
    }

    final resp = await _api.call('next', {
      'playlistId': playlistId,
      'videoId': ?videoId,
      'enablePersistentPlaylistPanel': true,
      'isAudioOnly': true,
    });
    var panel = _map(
      resp['contents']?['singleColumnMusicWatchNextResultsRenderer']?['tabbedRenderer']
          ?['watchNextTabbedResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']
          ?['musicQueueRenderer']?['content']?['playlistPanelRenderer'],
    );
    addAll(_list(panel['contents']));

    for (var page = 0; page < 3 && tracks.length < limit; page++) {
      final token = tokenOf(panel);
      if (token == null) break;
      try {
        final more = await _api.call('next', {
          'playlistId': playlistId,
          'continuation': token,
          'enablePersistentPlaylistPanel': true,
          'isAudioOnly': true,
        });
        panel = _map(more['continuationContents']?['playlistPanelContinuation']);
        final before = tracks.length;
        addAll(_list(panel['contents']));
        if (tracks.length == before) break;
      } catch (_) {
        break; // keep what we already have
      }
    }
    return tracks;
  }

  /// Title, artists and artwork of one video (for a shared YouTube link).
  Future<TrackDto?> fetchTrack(String videoId) async {
    final resp = await _api.call('next', {
      'videoId': videoId,
      'isAudioOnly': true,
    });
    final panel = _map(
      resp['contents']?['singleColumnMusicWatchNextResultsRenderer']?['tabbedRenderer']
          ?['watchNextTabbedResultsRenderer']?['tabs']?[0]?['tabRenderer']?['content']
          ?['musicQueueRenderer']?['content']?['playlistPanelRenderer'],
    );
    for (final raw in _list(panel['contents'])) {
      var r = _map(raw['playlistPanelVideoRenderer']);
      if (r.isEmpty) {
        r = _map(
          raw['playlistPanelVideoWrapperRenderer']?['primaryRenderer']
              ?['playlistPanelVideoRenderer'],
        );
      }
      final t = _parsePanelItem(r);
      if (t != null && t.id == videoId) return t;
    }
    return null;
  }

  // ------------------------------------------------------------------ YTM Lyrics Tab

  /// Fetches plain lyrics from YouTube Music's own Lyrics tab (`MPLY...`).
  Future<String?> fetchYoutubeLyrics(String videoId) async {
    final watch = await _api.call('next', {'videoId': videoId});
    final tabs = _list(
      watch['contents']?['singleColumnMusicWatchNextResultsRenderer']?['tabbedRenderer']
          ?['watchNextTabbedResultsRenderer']?['tabs'],
    );
    String? lyricsBrowseId;
    for (final t in tabs) {
      final bid =
          t['tabRenderer']?['endpoint']?['browseEndpoint']?['browseId'] as String?;
      if (bid != null && bid.startsWith('MPLY')) {
        lyricsBrowseId = bid;
        break;
      }
    }
    if (lyricsBrowseId == null) return null;

    final page = await _api.call('browse', {'browseId': lyricsBrowseId});
    final contents = _list(page['contents']?['sectionListRenderer']?['contents']);
    final buf = StringBuffer();
    for (final s in contents) {
      final runs = _list(
        s['musicDescriptionShelfRenderer']?['description']?['runs'],
      );
      for (final run in runs) {
        final txt = run['text'] as String?;
        if (txt != null) buf.write(txt);
      }
    }
    final text = buf.toString().trim();
    return text.isEmpty ? null : text;
  }

  /// Cleans track title and picks first artist for name-based lyrics matching (LRCLib).
  static (String bareSong, String mainArtist) lyricsNames(TrackDto t) {
    var title = t.title.trim();
    // Strip "(Official Video)", "[Official Audio]", "(Lyrics)", etc.
    title = title.replaceAll(
      RegExp(
        r'\s*[\(\[]\s*(official\s*(music\s*)?(video|audio|lyric\s*video|visualizer)|lyrics?|audio|hd|4k|remastered\s*\d*)\s*[\)\]]',
        caseSensitive: false,
      ),
      '',
    );
    // Strip "(feat. ...)" / "(ft. ...)"
    title = title.replaceAll(
      RegExp(r'\s*[\(\[]\s*(feat\.?|ft\.?|featuring)\s+[^\)\]]+[\)\]]', caseSensitive: false),
      '',
    );
    // Strip leading "Artist - "
    final firstArtist = t.artists.isNotEmpty ? t.artists.first.name.trim() : '';
    if (firstArtist.isNotEmpty &&
        title.toLowerCase().startsWith('${firstArtist.toLowerCase()} - ')) {
      title = title.substring(firstArtist.length + 3);
    }
    return (title.trim(), firstArtist);
  }

  // ------------------------------------------------------------------ Parsers

  List<ShelfDto> _parseShelves(List<dynamic> contents) {
    final out = <ShelfDto>[];
    for (final item in contents) {
      final carousel = _map(item['musicCarouselShelfRenderer']);
      if (carousel.isEmpty) continue;
      final header =
          _map(carousel['header']?['musicCarouselShelfBasicHeaderRenderer']);
      final title = _text(header['title']) ?? '';
      if (title.isEmpty) continue;
      final strapline = _text(header['strapline']);
      final rawItems = _list(carousel['contents']);
      if (rawItems.isEmpty) continue;

      final hasResponsive = rawItems.any((e) => e['musicResponsiveListItemRenderer'] != null);
      if (hasResponsive) {
        final tracks = rawItems
            .map((e) => _parseListItem(_map(e['musicResponsiveListItemRenderer'])))
            .whereType<TrackDto>()
            .toList();
        if (tracks.isNotEmpty) {
          final rows = (carousel['numItemsPerColumn'] is String)
              ? int.tryParse(carousel['numItemsPerColumn'] as String) ?? 4
              : (carousel['numItemsPerColumn'] as num?)?.toInt() ?? 4;
          out.add(ShelfDto.songs(
            title: title,
            strapline: strapline,
            tracks: tracks,
            rows: rows.clamp(1, 5),
          ));
        }
      } else {
        final cards = rawItems
            .map((e) => _parseTwoRowCard(_map(e['musicTwoRowItemRenderer'])))
            .whereType<CardDto>()
            .toList();
        if (cards.isNotEmpty) {
          out.add(ShelfDto.cards(
            title: title,
            strapline: strapline,
            cards: cards,
          ));
        }
      }
    }
    return out;
  }

  TrackDto? _parseListItem(
    Map<String, dynamic> r, {
    MediaLinkDto? fallbackAlbum,
    List<MediaLinkDto> fallbackArtists = const [],
    List<ThumbDto> fallbackThumbs = const [],
    int? fallbackTrackNr,
  }) {
    if (r.isEmpty) return null;
    final flex = _list(r['flexColumns']);
    if (flex.isEmpty) return null;

    final col0 = _map(flex[0]['musicResponsiveListItemFlexColumnRenderer']?['text']);
    final title = _text(col0);
    if (title == null || title.isEmpty) return null;

    final videoId = _extractVideoId(r, col0);
    if (videoId == null || videoId.isEmpty) return null;

    final artists = <MediaLinkDto>[];
    MediaLinkDto? album = fallbackAlbum;
    int? durationSecs;
    int? plays;

    for (var i = 1; i < flex.length; i++) {
      final colText = _map(flex[i]['musicResponsiveListItemFlexColumnRenderer']?['text']);
      for (final run in _list(colText['runs'])) {
        final txt = (run['text'] as String?)?.trim() ?? '';
        if (txt.isEmpty || txt == '•' || txt == '&' || txt == ',') continue;
        final browseId = run['navigationEndpoint']?['browseEndpoint']?['browseId'] as String?;
        final pageType = run['navigationEndpoint']?['browseEndpoint']
            ?['browseEndpointContextSupportedConfigs']?['browseEndpointContextMusicConfig']
            ?['pageType'] as String?;

        if (pageType == 'MUSIC_PAGE_TYPE_ARTIST' ||
            (browseId != null && browseId.startsWith('UC'))) {
          artists.add(MediaLinkDto(name: txt, id: browseId));
        } else if (pageType == 'MUSIC_PAGE_TYPE_ALBUM' ||
            (browseId != null && browseId.startsWith('MPRE'))) {
          album = MediaLinkDto(name: txt, id: browseId);
        } else {
          final parsedDur = _parseDuration(txt);
          if (parsedDur != null) {
            durationSecs = parsedDur;
          } else if (txt.toLowerCase().contains('play') ||
              txt.toLowerCase().contains('reproduccion') ||
              txt.toLowerCase().contains('reproducción') ||
              txt.toLowerCase().contains('view') ||
              txt.toLowerCase().contains('vista') ||
              txt.toLowerCase().contains('visualizaci')) {
            plays = _parseCompactCount(txt);
          } else if (artists.isEmpty &&
              !_isKindLabel(txt) &&
              browseId == null &&
              i == 1) {
            artists.add(MediaLinkDto(name: txt));
          }
        }
      }
    }

    // Duration may also be in fixedColumns
    for (final fixed in _list(r['fixedColumns'])) {
      final txt = _text(fixed['musicResponsiveListItemFixedColumnRenderer']?['text']);
      if (txt != null) {
        durationSecs ??= _parseDuration(txt);
      }
    }

    final thumbs = _parseThumbs(
      r['thumbnail']?['musicThumbnailRenderer']?['thumbnail'],
    );
    final explicit = _list(r['badges']).any(
      (b) => b['musicInlineBadgeRenderer']?['icon']?['iconType'] == 'MUSIC_EXPLICIT_BADGE',
    );
    final vType = _extractVideoType(r, col0);
    final isMusicVideo = vType == 'MUSIC_VIDEO_TYPE_OMV';
    final isVideo = isMusicVideo || vType == 'MUSIC_VIDEO_TYPE_UGC';

    return TrackDto(
      id: videoId,
      title: title,
      artists: artists.isNotEmpty ? artists : fallbackArtists,
      album: album,
      durationSeconds: durationSecs,
      thumbs: thumbs.isNotEmpty ? thumbs : fallbackThumbs,
      trackNr: fallbackTrackNr,
      plays: plays,
      musicVideo: isMusicVideo,
      video: isVideo,
      explicit: explicit,
    );
  }

  CardDto? _parseListCard(Map<String, dynamic> r) {
    if (r.isEmpty) return null;
    final browseId = r['navigationEndpoint']?['browseEndpoint']?['browseId'] as String?;
    if (browseId == null || browseId.isEmpty) return null;

    final flex = _list(r['flexColumns']);
    if (flex.isEmpty) return null;
    final title = _text(flex[0]['musicResponsiveListItemFlexColumnRenderer']?['text']);
    if (title == null || title.isEmpty) return null;
    final subtitle = flex.length > 1
        ? (_text(flex[1]['musicResponsiveListItemFlexColumnRenderer']?['text']) ?? '')
        : '';
    final thumbs = _parseThumbs(
      r['thumbnail']?['musicThumbnailRenderer']?['thumbnail'],
    );
    final target = _targetFromBrowseId(browseId, r['navigationEndpoint']);
    if (target == null) return null;

    return CardDto(
      title: title,
      subtitle: subtitle,
      thumbs: thumbs,
      target: target,
      round: target.kind == TargetKind.artist,
    );
  }

  CardDto? _parseTwoRowCard(Map<String, dynamic> r) {
    if (r.isEmpty) return null;
    final title = _text(r['title']);
    if (title == null || title.isEmpty) return null;
    final subtitle = _text(r['subtitle']) ?? '';
    final thumbs = _parseThumbs(
      r['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail'],
    );
    final nav = _map(r['navigationEndpoint']);
    final watchId = nav['watchEndpoint']?['videoId'] as String?;
    if (watchId != null && watchId.isNotEmpty) {
      final track = TrackDto(
        id: watchId,
        title: title,
        artists: _parseLinks(r['subtitle']),
        thumbs: thumbs,
      );
      return CardDto(
        title: title,
        subtitle: subtitle,
        thumbs: thumbs,
        target: TargetDto.song(track),
      );
    }
    final browseId = nav['browseEndpoint']?['browseId'] as String?;
    if (browseId == null || browseId.isEmpty) return null;
    final target = _targetFromBrowseId(browseId, nav);
    if (target == null) return null;

    return CardDto(
      title: title,
      subtitle: subtitle,
      thumbs: thumbs,
      target: target,
      round: target.kind == TargetKind.artist,
    );
  }

  TrackDto? _parsePanelItem(Map<String, dynamic> r) {
    if (r.isEmpty) return null;
    final id = r['videoId'] as String?;
    final title = _text(r['title']);
    if (id == null || id.isEmpty || title == null || title.isEmpty) return null;
    final artists = _parseLinks(r['shortBylineText'] ?? r['longBylineText']);
    final dur = _parseDuration(_text(r['lengthText']) ?? '');
    final thumbs = _parseThumbs(r['thumbnail']);
    return TrackDto(
      id: id,
      title: title,
      artists: artists,
      durationSeconds: dur,
      thumbs: thumbs,
    );
  }

  TargetDto? _targetFromBrowseId(String browseId, dynamic nav) {
    final pageType = nav?['browseEndpoint']?['browseEndpointContextSupportedConfigs']
        ?['browseEndpointContextMusicConfig']?['pageType'] as String?;
    if (pageType == 'MUSIC_PAGE_TYPE_ARTIST' || browseId.startsWith('UC')) {
      return TargetDto.artist(browseId);
    }
    if (pageType == 'MUSIC_PAGE_TYPE_ALBUM' || browseId.startsWith('MPRE')) {
      return TargetDto.album(browseId);
    }
    if (pageType == 'MUSIC_PAGE_TYPE_PLAYLIST' ||
        browseId.startsWith('VL') ||
        browseId.startsWith('RD') ||
        browseId.startsWith('PL') ||
        browseId.startsWith('OL')) {
      return TargetDto.playlist(browseId);
    }
    return null;
  }

  String? _extractVideoId(Map<String, dynamic> r, Map<String, dynamic> col0) {
    final overlayId = r['overlay']?['musicItemThumbnailOverlayRenderer']?['content']
        ?['musicPlayButtonRenderer']?['playNavigationEndpoint']?['watchEndpoint']
        ?['videoId'] as String?;
    if (overlayId != null && overlayId.isNotEmpty) return overlayId;

    for (final run in _list(col0['runs'])) {
      final id = run['navigationEndpoint']?['watchEndpoint']?['videoId'] as String?;
      if (id != null && id.isNotEmpty) return id;
    }
    return r['playlistItemData']?['videoId'] as String?;
  }

  String? _extractVideoType(Map<String, dynamic> r, Map<String, dynamic> col0) {
    final ep = r['overlay']?['musicItemThumbnailOverlayRenderer']?['content']
        ?['musicPlayButtonRenderer']?['playNavigationEndpoint'];
    final t1 = ep?['watchEndpoint']?['watchEndpointMusicSupportedConfigs']
        ?['watchEndpointMusicConfig']?['musicVideoType'] as String?;
    if (t1 != null) return t1;
    for (final run in _list(col0['runs'])) {
      final t2 = run['navigationEndpoint']?['watchEndpoint']
          ?['watchEndpointMusicSupportedConfigs']?['watchEndpointMusicConfig']
          ?['musicVideoType'] as String?;
      if (t2 != null) return t2;
    }
    return null;
  }

  List<MediaLinkDto> _parseLinks(dynamic obj) {
    final out = <MediaLinkDto>[];
    for (final run in _list(_map(obj)['runs'])) {
      final txt = (run['text'] as String?)?.trim() ?? '';
      // Separators between artists ("A, B y C", "A & B", "A and B").
      if (txt.isEmpty ||
          const {'•', '&', ',', 'y', 'and', 'e', 'x'}.contains(txt.toLowerCase()) ||
          _isKindLabel(txt)) {
        continue;
      }
      final bid = run['navigationEndpoint']?['browseEndpoint']?['browseId'] as String?;
      if (bid != null && bid.startsWith('MPRE')) continue;
      if (_parseDuration(txt) != null) continue;
      if (RegExp(r'^\d{4}$').hasMatch(txt)) continue;
      final low = txt.toLowerCase();
      if (low.contains('visualizaci') ||
          low.contains('reproduccion') ||
          low.contains('reproducción') ||
          low.contains('view') ||
          low.contains('vista') ||
          low.contains('play')) {
        continue;
      }
      out.add(MediaLinkDto(name: txt, id: bid));
    }
    return out;
  }

  List<ThumbDto> _parseThumbs(dynamic obj) {
    final thumbs = _list(_map(obj)['thumbnails']);
    return thumbs
        .map((e) => ThumbDto.fromJson(_map(e)))
        .where((t) => t.url.isNotEmpty)
        .toList();
  }

  String? _continuation(Map<String, dynamic> sec) {
    final conts = _list(sec['continuations']);
    if (conts.isEmpty) return null;
    return conts[0]['nextContinuationData']?['continuation'] as String?;
  }

  static bool _isKindLabel(String s) {
    final low = s.toLowerCase();
    return low == 'song' ||
        low == 'canción' ||
        low == 'cancion' ||
        low == 'video' ||
        low == 'vídeo' ||
        low == 'album' ||
        low == 'álbum' ||
        low == 'single' ||
        low == 'sencillo' ||
        low == 'ep' ||
        low == 'playlist';
  }

  static int? _parseDuration(String s) {
    final parts = s.trim().split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    final nums = parts.map(int.tryParse).toList();
    if (nums.any((n) => n == null)) return null;
    if (nums.length == 2) return nums[0]! * 60 + nums[1]!;
    return nums[0]! * 3600 + nums[1]! * 60 + nums[2]!;
  }

  static int? _parseCompactCount(String s) {
    final m = RegExp(r'([\d.,]+)\s*([KMBkmb])?').firstMatch(s);
    if (m == null) return null;
    final val = double.tryParse(m.group(1)!.replaceAll(',', '.'));
    if (val == null) return null;
    final suffix = (m.group(2) ?? '').toUpperCase();
    final mul = switch (suffix) {
      'K' => 1e3,
      'M' => 1e6,
      'B' => 1e9,
      _ => 1.0,
    };
    return (val * mul).round();
  }

  static String? _text(dynamic obj) {
    if (obj is String) return obj;
    if (obj is! Map) return null;
    if (obj['simpleText'] is String) return obj['simpleText'] as String;
    final runs = obj['runs'];
    if (runs is List) {
      return runs.map((r) => (r is Map ? r['text']?.toString() ?? '' : '')).join();
    }
    return null;
  }

  static Map<String, dynamic> _map(dynamic v) =>
      v is Map<String, dynamic> ? v : const <String, dynamic>{};

  static List<dynamic> _list(dynamic v) => v is List ? v : const [];
}


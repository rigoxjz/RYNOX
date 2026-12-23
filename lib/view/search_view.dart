import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/search_controller.dart';
import '../controller/video_controller.dart';
import '../dao/link_song_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/track_dto.dart';
import '../dto/video_dto.dart';
import 'artist_view.dart';
import 'collection_view.dart';
import 'link_song_sheet.dart';
import 'video_player_view.dart';
import 'youtube_link_opener.dart';
import '../dao/youtube_link.dart';
import 'widgets/artwork_image.dart';
import 'widgets/search_suggestion_row.dart';
import 'widgets/track_tile.dart';
import 'widgets/video_tiles.dart';

/// Apple Music-style "Buscar" tab with CupertinoSearchTextField, live suggestions,
/// segmented filter control (Canciones, Videos, Álbumes, Artistas, Playlists), and results.
///
/// The app's only search box: with [videos] the "Videos" filter searches
/// YouTube and opens the video player, so music and videos are found in
/// the same place.
class SearchView extends StatefulWidget {
  final MusicSearchController controller;
  final YtmDao ytmDao;
  final PlayerController player;
  final DownloadController downloads;

  /// Null where the platform doesn't play videos: "Videos" then lists
  /// YouTube Music's videos as songs.
  final VideoController? videos;

  const SearchView({
    super.key,
    required this.controller,
    required this.ytmDao,
    required this.player,
    required this.downloads,
    this.videos,
  });

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  String? _lastLinkOpened;

  /// The "Videos" filter is on and shows real YouTube videos.
  bool get _videoMode =>
      widget.videos != null && widget.controller.tab == SearchTab.videos;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onSearchChanged);
    _scrollController.addListener(_maybeLoadMoreVideos);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onSearchChanged());
  }

  void _onSearchChanged() {
    if (!mounted) return;
    if (widget.controller.takeFocusRequest()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    }
    _syncVideos();
  }

  /// The "Videos" filter shows YouTube's videos for what was last searched
  /// (also when the search came from elsewhere, like a shared text).
  void _syncVideos() {
    final v = widget.videos;
    final r = widget.controller.results;
    if (!_videoMode || v == null || r == null || v.searching) return;
    final q = r.query.trim();
    if (q.isEmpty || v.query.toLowerCase() == q.toLowerCase()) return;
    unawaited(v.search(q));
  }

  void _maybeLoadMoreVideos() {
    final v = widget.videos;
    if (!_videoMode || v == null || v.query.isEmpty || !v.canLoadMore) return;
    if (_scrollController.position.extentAfter < 900) {
      unawaited(v.loadMore());
    }
  }

  /// Searches [raw]: the songs, albums and artists, and the videos.
  void _search(String raw) {
    final q = raw.trim();
    if (q.isEmpty) return;
    _dismissKeyboard();
    if (_textController.text != raw) _textController.text = q;
    unawaited(widget.controller.submitSearch(q));
    final v = widget.videos;
    if (v != null) unawaited(v.search(q));
  }

  void _setTab(SearchTab tab) {
    widget.controller.setTab(tab);
    final v = widget.videos;
    final text = _textController.text;
    if (tab != SearchTab.videos || v == null || v.searching) return;
    // Typing something not searched yet: YouTube's autocomplete for it.
    if (text.trim().isNotEmpty &&
        text.trim().toLowerCase() != v.query.toLowerCase()) {
      v.typing(text);
    }
  }

  void _openVideo(VideoDto video) {
    _dismissKeyboard();
    final v = widget.videos;
    if (v == null) return;
    unawaited(
      VideoPlayerView.open(
        context,
        video: video,
        videos: v,
        player: widget.player,
        downloads: widget.downloads,
      ),
    );
  }

  void _videoActions(VideoDto video) {
    final v = widget.videos;
    if (v == null) return;
    showVideoSaveSheet(
      context,
      video: video,
      videos: v,
      downloads: widget.downloads,
      favorite: true,
    );
  }

  /// A YouTube or TikTok link in the search box opens "Canción del TikTok" instead of
  /// a regular search. Returns true when it did.
  bool _maybeOpenLink(String text) {
    // In "Videos" a video link opens the video itself.
    final videoId = _videoMode ? YoutubeLink.videoId(text) : null;
    if (videoId != null) {
      _lastLinkOpened = text.trim();
      _openVideo(VideoDto(id: videoId, title: '', channel: ''));
      return true;
    }
    if (YoutubeLink.isYoutubeLink(text)) {
      _dismissKeyboard();
      _lastLinkOpened = text.trim();
      return YoutubeLinkOpener.open(
        context,
        text,
        ytmDao: widget.ytmDao,
        player: widget.player,
        downloads: widget.downloads,
      );
    }
    final url = LinkSongDao.extractTikTokUrl(text);
    if (url == null) return false;
    _dismissKeyboard();
    _lastLinkOpened = url;
    LinkSongSheet.show(
      context,
      text: text,
      ytmDao: widget.ytmDao,
      player: widget.player,
      downloads: widget.downloads,
      onSearch: _search,
    );
    return true;
  }

  void _dismissKeyboard() {
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onSearchChanged);
    _textController.dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      child: ListenableBuilder(
        listenable: Listenable.merge([
          widget.controller,
          widget.player,
          widget.downloads,
          ?widget.videos,
        ]),
        builder: (context, _) {
          final results = widget.controller.results;
          final suggestions = widget.controller.suggestions;

          return CustomScrollView(
            key: const PageStorageKey<String>('search_results_scroll'),
            controller: _scrollController,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              const CupertinoSliverNavigationBar(
                largeTitle: Text('Buscar'),
                border: null,
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: CupertinoSearchTextField(
                    controller: _textController,
                    focusNode: _searchFocusNode,
                    placeholder: _videoMode
                        ? 'Videos de YouTube o un link'
                        : 'Canciones, artistas o un link',
                    onChanged: (q) {
                      // Pasting a YouTube or TikTok link opens it right away.
                      if (YoutubeLink.isYoutubeLink(q)) {
                        if (q.trim() != _lastLinkOpened) _maybeOpenLink(q);
                        return;
                      }
                      final url = LinkSongDao.extractTikTokUrl(q);
                      if (url != null && url != _lastLinkOpened) {
                        _maybeOpenLink(q);
                        return;
                      }
                      if (url == null) widget.controller.onQueryChanged(q);
                      if (_videoMode) widget.videos!.typing(q);
                    },
                    onSubmitted: (q) {
                      if (_maybeOpenLink(q)) return;
                      _search(q);
                    },
                    onSuffixTap: () {
                      _textController.clear();
                      widget.controller.clear();
                      final v = widget.videos;
                      if (v != null) {
                        v.typing('');
                        unawaited(v.search(''));
                      }
                    },
                  ),
                ),
              ),
              // Videos supported: the filters are always there, so
              // "Videos" can be picked before searching.
              if (widget.videos != null ||
                  (results != null &&
                      !widget.controller.searching &&
                      !widget.controller.showingSuggestions &&
                      widget.controller.offlineTracks == null &&
                      widget.controller.error == null))
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                      children: [
                        for (final entry in const [
                          (SearchTab.all, 'Sin filtros'),
                          (SearchTab.songs, 'Canciones'),
                          (SearchTab.videos, 'Videos'),
                          (SearchTab.artists, 'Artistas'),
                          (SearchTab.albums, 'Álbumes'),
                          (SearchTab.playlists, 'Playlists'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: GestureDetector(
                              onTap: () => _setTab(entry.$1),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: widget.controller.tab == entry.$1
                                      ? AppleMusicTheme.accent
                                      : AppleMusicTheme.surface(context),
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Center(
                                  child: Text(
                                    entry.$2,
                                    style: TextStyle(
                                      color: CupertinoColors.white,
                                      fontSize: 13,
                                      fontWeight: widget.controller.tab == entry.$1
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (_videoMode)
                ..._buildVideoSlivers(context)
              else if (widget.controller.searching)
                SliverFillRemaining(
                  child: Center(child: CupertinoActivityIndicator(radius: 14)),
                )
              else if (widget.controller.showingSuggestions &&
                  (suggestions.isNotEmpty ||
                      widget.controller.quickResults.isNotEmpty ||
                      widget.controller.historyMatches.isNotEmpty))
                ..._buildSuggestionSlivers(context)
              else if (widget.controller.offlineTracks != null)
                ..._buildOfflineSlivers(
                  context,
                  widget.controller.offlineTracks!,
                )
              else if (widget.controller.error != null)
                SliverFillRemaining(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        widget.controller.error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppleMusicTheme.labelSecondary(context),
                        ),
                      ),
                    ),
                  ),
                )
              else if (results != null) ...[
                ..._buildResultSlivers(context, results),
                if (widget.controller.canLoadMoreForCurrentTab)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: widget.controller.loadingMore
                            ? const CupertinoActivityIndicator(radius: 12)
                            : CupertinoButton(
                                color: AppleMusicTheme.surface(context),
                                borderRadius: BorderRadius.circular(14),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 10,
                                ),
                                onPressed: widget.controller.loadMoreForCurrentTab,
                                child: const Text(
                                  'Cargar más resultados',
                                  style: TextStyle(
                                    color: AppleMusicTheme.accent,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: 140)),
              ] else if (widget.controller.history.isNotEmpty)
                ..._buildHistorySlivers(context)
 else
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.music_note_2,
                          size: 46,
                          color: AppleMusicTheme.labelTertiary(context),
                        ),
                        SizedBox(height: 12),
                        Text(
                          widget.videos != null
                              ? 'Busca canciones, artistas o videos\n'
                              : 'Busca canciones, álbumes o artistas\n',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppleMusicTheme.labelSecondary(context),
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// The "Videos" filter: YouTube's autocomplete while typing, then the
  /// videos found; before searching, the past searches.
  List<Widget> _buildVideoSlivers(BuildContext context) {
    final v = widget.videos!;
    final c = widget.controller;
    final typed = _textController.text;
    final matches = c.historyMatches;
    final bottom = SliverToBoxAdapter(
      child: SizedBox(height: 140 + MediaQuery.of(context).padding.bottom),
    );

    if (v.showingCompletions &&
        typed.trim().isNotEmpty &&
        (v.completions.isNotEmpty || matches.isNotEmpty)) {
      void fill(String q) {
        final text = '$q ';
        _textController.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
        c.onQueryChanged(text);
        v.typing(text);
        _searchFocusNode.requestFocus();
      }

      final mine = matches.map((m) => m.toLowerCase()).toSet();
      return [
        SliverList.list(
          children: [
            for (final h in matches)
              SearchSuggestionRow(
                text: h,
                query: typed,
                icon: CupertinoIcons.clock,
                onTap: () => _search(h),
                onFill: () => fill(h),
              ),
            for (final q in v.completions.take(10))
              if (!mine.contains(q.toLowerCase()))
                SearchSuggestionRow(
                  text: q,
                  query: typed,
                  onTap: () => _search(q),
                  onFill: () => fill(q),
                ),
          ],
        ),
        bottom,
      ];
    }

    if (v.query.isEmpty) {
      if (c.history.isNotEmpty) return _buildHistorySlivers(context);
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _centerMessage(
            CupertinoIcons.play_rectangle,
            'Busca cualquier video de YouTube\no pega su link',
          ),
        ),
      ];
    }

    if (v.searching) {
      return const [
        SliverFillRemaining(
          child: Center(child: CupertinoActivityIndicator(radius: 14)),
        ),
      ];
    }
    final error = v.searchError;
    if (error != null || v.results.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _centerMessage(
            CupertinoIcons.search,
            error ?? 'Sin videos para “${v.query}”.',
          ),
        ),
      ];
    }
    final results = v.results;
    return [
      SliverList.builder(
        itemCount: results.length,
        itemBuilder: (context, i) => _videoCard(results[i]),
      ),
      if (v.loadingMore)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CupertinoActivityIndicator(),
          ),
        ),
      bottom,
    ];
  }

  Widget _videoCard(VideoDto video) {
    final v = widget.videos!;
    final saved = v.savedEntry(video.id);
    return VideoCard(
      video: video,
      saved: saved != null,
      favorite: v.isFavorite(video.id),
      localThumbPath: saved == null ? null : v.thumbPathOf(saved),
      onTap: () => _openVideo(video),
      onLongPress: () => _videoActions(video),
    );
  }

  /// "Sin filtros": the first videos found, with a way to see them all.
  List<Widget> _buildVideoShelf(BuildContext context, String query) {
    final v = widget.videos;
    if (v == null ||
        v.query.toLowerCase() != query.trim().toLowerCase() ||
        v.results.isEmpty) {
      return const [];
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Videos',
                  style: TextStyle(
                    color: AppleMusicTheme.labelPrimary(context),
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                onPressed: () => _setTab(SearchTab.videos),
                child: const Text(
                  'Ver todos',
                  style: TextStyle(
                    color: AppleMusicTheme.accent,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: VideoCarousel(
          videos: v.results.take(10).toList(),
          onTap: _openVideo,
          onLongPress: _videoActions,
        ),
      ),
    ];
  }

  Widget _centerMessage(IconData icon, String text) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 0, 32, 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 46, color: AppleMusicTheme.labelTertiary(context)),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppleMusicTheme.labelSecondary(context),
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Past searches, to search again with a tap.
  List<Widget> _buildHistorySlivers(BuildContext context) {
    return [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Búsquedas recientes',
                          style: TextStyle(
                            color: AppleMusicTheme.labelPrimary(context),
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: Size.zero,
                          onPressed: widget.controller.clearHistory,
                          child: Text(
                            'Borrar',
                            style: TextStyle(
                              color: AppleMusicTheme.accent,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) {
                      final q = widget.controller.history[i];
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _search(q),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 11,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                CupertinoIcons.clock,
                                size: 18,
                                color: AppleMusicTheme.labelSecondary(context),
                              ),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  q,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppleMusicTheme.labelPrimary(context),
                                    fontSize: 15.5,
                                  ),
                                ),
                              ),
                              CupertinoButton(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(28, 28),
                                onPressed: () =>
                                    widget.controller.removeHistoryItem(q),
                                child: Icon(
                                  CupertinoIcons.xmark,
                                  size: 15,
                                  color: AppleMusicTheme.labelTertiary(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                    childCount: widget.controller.history.length,
                  ),
                ),
                SliverToBoxAdapter(child: SizedBox(height: 140)),
    ];
  }

  /// No internet: matches among the downloaded and local songs.
  List<Widget> _buildOfflineSlivers(
    BuildContext context,
    List<TrackDto> tracks,
  ) {
    return [
      SliverToBoxAdapter(
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 2, 16, 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppleMusicTheme.surface(context),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.wifi_slash,
                size: 18,
                color: AppleMusicTheme.labelSecondary(context),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Sin conexión: buscando en tu música descargada y local',
                  style: TextStyle(
                    color: AppleMusicTheme.labelSecondary(context),
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      if (tracks.isEmpty)
        _emptySliver(
          'No tienes descargada ninguna canción que coincida.\n'
          'Conéctate a internet para buscar en todo el catálogo.',
        )
      else
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, i) => TrackTile(
              track: tracks[i],
              playerController: widget.player,
              downloadController: widget.downloads,
              onTap: () {
                _dismissKeyboard();
                widget.player.playQueue(tracks, startIndex: i);
              },
            ),
            childCount: tracks.length,
          ),
        ),
      const SliverToBoxAdapter(child: SizedBox(height: 140)),
    ];
  }

  List<Widget> _buildResultSlivers(
    BuildContext context,
    SearchResultsDto results,
  ) {
    switch (widget.controller.tab) {
      case SearchTab.all:
        final cards = results.unfilteredCards;
        final tracks = results.unfilteredTracks.isNotEmpty
            ? results.unfilteredTracks
            : results.tracks;
        if (cards.isEmpty && tracks.isEmpty) {
          return [_emptySliver('Sin resultados encontrados')];
        }
        return [
          if (cards.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  'Mejores resultados y perfiles',
                  style: TextStyle(
                    color: AppleMusicTheme.labelPrimary(context),
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            _buildCardsSliver(context, cards, ''),
          ],
          ..._buildVideoShelf(context, results.query),
          if (tracks.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text(
                  // Real videos have their own row above.
                  widget.videos != null ? 'Canciones' : 'Canciones y videos',
                  style: TextStyle(
                    color: AppleMusicTheme.labelPrimary(context),
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) => TrackTile(
                  track: tracks[i],
                  playerController: widget.player,
                  downloadController: widget.downloads,
                  onTap: () {
                    _dismissKeyboard();
                    widget.player.playTrack(tracks[i]);
                  },
                ),
                childCount: tracks.length,
              ),
            ),
          ],
        ];
      case SearchTab.songs:
        final list = results.tracks;
        if (list.isEmpty) return [_emptySliver('Sin canciones encontradas')];
        return [
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) => TrackTile(
                track: list[i],
                playerController: widget.player,
                downloadController: widget.downloads,
                onTap: () {
                  _dismissKeyboard();
                  widget.player.playTrack(list[i]);
                },
              ),
              childCount: list.length,
            ),
          ),
        ];
      case SearchTab.videos:
        final list = results.videos;
        if (list.isEmpty) return [_emptySliver('Sin videos encontrados')];
        return [
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) => TrackTile(
                track: list[i],
                playerController: widget.player,
                downloadController: widget.downloads,
                onTap: () {
                  _dismissKeyboard();
                  widget.player.playTrack(list[i]);
                },
              ),
              childCount: list.length,
            ),
          ),
        ];
      case SearchTab.albums:
        return [_buildCardsSliver(context, results.albums, 'Sin álbumes encontrados')];
      case SearchTab.artists:
        return [_buildCardsSliver(context, results.artists, 'Sin artistas encontrados')];
      case SearchTab.playlists:
        return [_buildCardsSliver(context, results.playlists, 'Sin playlists encontradas')];
    }
  }

  Widget _buildCardsSliver(
    BuildContext context,
    List<CardDto> cards,
    String emptyMsg,
  ) {
    if (cards.isEmpty) return _emptySliver(emptyMsg);
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, i) {
          final c = cards[i];
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openCard(context, c),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  ArtworkImage(
                    thumbs: c.thumbs,
                    size: 56,
                    borderRadius: 8,
                    round: c.round,
                    cdnPx: 226,
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppleMusicTheme.labelPrimary(context),
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (c.subtitle.isNotEmpty) ...[
                          SizedBox(height: 2),
                          Text(
                            c.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppleMusicTheme.labelSecondary(context),
                              fontSize: 13.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    CupertinoIcons.chevron_forward,
                    size: 16,
                    color: AppleMusicTheme.labelTertiary(context),
                  ),
                ],
              ),
            ),
          );
        },
        childCount: cards.length,
      ),
    );
  }

  Widget _emptySliver(String text) => SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: AppleMusicTheme.labelSecondary(context)),
          ),
        ),
      );

  /// Autocomplete while typing: past searches that match, ways to finish
  /// the query, and quick results (artist, album, songs) to open directly.
  List<Widget> _buildSuggestionSlivers(BuildContext context) {
    final c = widget.controller;
    final query = c.query;
    void search(String q) => _search(q);

    void fill(String q) {
      final text = '$q ';
      _textController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      c.onQueryChanged(text);
      _searchFocusNode.requestFocus();
    }

    return [
      SliverList.list(
        children: [
          for (final h in c.historyMatches)
            SearchSuggestionRow(
              text: h,
              query: query,
              icon: CupertinoIcons.clock,
              onTap: () => search(h),
              onFill: () => fill(h),
            ),
          for (final s in c.suggestions.take(8))
            SearchSuggestionRow(
              text: s.text,
              query: query,
              onTap: () => search(s.text),
              onFill: () => fill(s.text),
            ),
          if (c.quickResults.isNotEmpty) ...[
            const SuggestionHeader('Resultados rápidos'),
            for (final card in c.quickResults)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _dismissKeyboard();
                  _openCard(context, card);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      ArtworkImage(
                        thumbs: card.thumbs,
                        size: 48,
                        borderRadius: 6,
                        round: card.round,
                        cdnPx: 226,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              card.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppleMusicTheme.labelPrimary(context),
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (card.subtitle.isNotEmpty)
                              Text(
                                card.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: AppleMusicTheme.labelSecondary(
                                    context,
                                  ),
                                  fontSize: 13,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (card.target.kind == TargetKind.song)
                        Icon(
                          CupertinoIcons.play_fill,
                          size: 16,
                          color: AppleMusicTheme.accent,
                        )
                      else
                        Icon(
                          CupertinoIcons.chevron_right,
                          size: 15,
                          color: AppleMusicTheme.labelTertiary(context),
                        ),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: 140),
        ],
      ),
    ];
  }

  void _openCard(BuildContext context, CardDto card) {
    _dismissKeyboard();
    final t = card.target;
    if (t.kind == TargetKind.album || t.kind == TargetKind.playlist) {
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => CollectionView(
            browseId: t.id!,
            isAlbum: t.kind == TargetKind.album,
            initialTitle: card.title,
            ytmDao: widget.ytmDao,
            player: widget.player,
            downloads: widget.downloads,
          ),
        ),
      );
    } else if (t.kind == TargetKind.artist) {
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => ArtistView(
            browseId: t.id!,
            initialName: card.title,
            ytmDao: widget.ytmDao,
            player: widget.player,
            downloads: widget.downloads,
          ),
        ),
      );
    } else if (t.song != null) {
      widget.player.playTrack(t.song!);
    }
  }
}


import 'package:flutter/cupertino.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/search_controller.dart';
import '../dao/link_song_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/track_dto.dart';
import 'artist_view.dart';
import 'collection_view.dart';
import 'link_song_sheet.dart';
import 'youtube_link_opener.dart';
import '../dao/youtube_link.dart';
import 'widgets/artwork_image.dart';
import 'widgets/track_tile.dart';

/// Apple Music-style "Buscar" tab with CupertinoSearchTextField, live suggestions,
/// segmented filter control (Canciones, Álbumes, Artistas, Playlists), and results.
class SearchView extends StatefulWidget {
  final MusicSearchController controller;
  final YtmDao ytmDao;
  final PlayerController player;
  final DownloadController downloads;

  const SearchView({
    super.key,
    required this.controller,
    required this.ytmDao,
    required this.player,
    required this.downloads,
  });

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  String? _lastLinkOpened;

  /// A YouTube or TikTok link in the search box opens "Canción del TikTok" instead of
  /// a regular search. Returns true when it did.
  bool _maybeOpenLink(String text) {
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
      onSearch: (q) {
        _textController.text = q;
        widget.controller.submitSearch(q);
      },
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
                    placeholder: 'Canciones, artistas o un link',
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
                    },
                    onSubmitted: (q) {
                      if (_maybeOpenLink(q)) return;
                      _dismissKeyboard();
                      widget.controller.submitSearch(q);
                    },
                    onSuffixTap: () {
                      _textController.clear();
                      widget.controller.clear();
                    },
                  ),
                ),
              ),
              if (widget.controller.searching)
                SliverFillRemaining(
                  child: Center(child: CupertinoActivityIndicator(radius: 14)),
                )
              else if (suggestions.isNotEmpty && results == null)
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) {
                      final s = suggestions[i];
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _dismissKeyboard();
                          _textController.text = s.text;
                          widget.controller.submitSearch(s.text);
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                CupertinoIcons.search,
                                size: 18,
                                color: AppleMusicTheme.labelSecondary(context),
                              ),
                              SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  s.text,
                                  style: TextStyle(
                                    color: AppleMusicTheme.labelPrimary(context),
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                    childCount: suggestions.length,
                  ),
                )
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
                          (SearchTab.artists, 'Artistas'),
                          (SearchTab.albums, 'Álbumes'),
                          (SearchTab.playlists, 'Playlists'),
                          (SearchTab.videos, 'Videos'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: GestureDetector(
                              onTap: () => widget.controller.setTab(entry.$1),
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
              ] else if (widget.controller.history.isNotEmpty) ...[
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
                        onTap: () {
                          _dismissKeyboard();
                          _textController.text = q;
                          widget.controller.submitSearch(q);
                        },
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
              ] else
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
                          'Busca canciones, álbumes o artistas\n',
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
          if (tracks.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Text(
                  'Canciones y videos',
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


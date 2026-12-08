import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/collection_controller.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../dao/art_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/track_dto.dart';
import 'collection_view.dart';
import 'widgets/artwork_image.dart';
import 'widgets/track_tile.dart';

/// Apple Music-style Artist page with banner, Top Songs, Albums & Singles.
class ArtistView extends StatefulWidget {
  final String browseId;
  final String initialName;
  final YtmDao ytmDao;
  final PlayerController player;
  final DownloadController downloads;

  const ArtistView({
    super.key,
    required this.browseId,
    required this.initialName,
    required this.ytmDao,
    required this.player,
    required this.downloads,
  });

  @override
  State<ArtistView> createState() => _ArtistViewState();
}

class _ArtistViewState extends State<ArtistView> {
  late final CollectionController _controller;

  @override
  void initState() {
    super.initState();
    _controller = CollectionController(widget.ytmDao)
      ..loadArtist(widget.browseId);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;

    return CupertinoPageScaffold(
      backgroundColor: AppleMusicTheme.backgroundDark,
      child: ListenableBuilder(
        listenable: Listenable.merge([_controller, widget.player, widget.downloads]),
        builder: (context, _) {
          if (_controller.loading) {
            return Stack(
              children: [
                const Center(child: CupertinoActivityIndicator(radius: 14)),
                _floatingBackButton(context, topPad),
              ],
            );
          }
          final artist = _controller.artist;
          if (artist == null) {
            // Offline fallback: show downloaded tracks matching this artist
            final lowerName = widget.initialName.toLowerCase().trim();
            final offlineMatches = widget.downloads.downloads.where((d) {
              return d.track.artistLine.toLowerCase().contains(lowerName) ||
                  d.track.artists.any(
                    (a) =>
                        a.id == widget.browseId ||
                        a.name.toLowerCase() == lowerName,
                  );
            }).toList();

            if (offlineMatches.isNotEmpty) {
              final offlineTracks = offlineMatches.map((d) => d.track).toList();
              return Stack(
                children: [
                  CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(20, topPad + 64, 20, 16),
                          child: Column(
                            children: [
                              ArtworkImage(
                                thumbs: offlineMatches.first.track.thumbs,
                                localCoverPath: offlineMatches.first.coverPath,
                                size: 140,
                                round: true,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                widget.initialName,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: CupertinoColors.white,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Modo sin conexión · ${offlineMatches.length} descargadas',
                                style: const TextStyle(
                                  color: AppleMusicTheme.labelSecondaryDark,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => TrackTile(
                            track: offlineMatches[i].track,
                            localCoverPath: offlineMatches[i].coverPath,
                            playerController: widget.player,
                            downloadController: widget.downloads,
                            onTap: () => widget.player.playQueue(
                              offlineTracks,
                              startIndex: i,
                            ),
                          ),
                          childCount: offlineMatches.length,
                        ),
                      ),
                      const SliverToBoxAdapter(child: SizedBox(height: 140)),
                    ],
                  ),
                  _floatingBackButton(context, topPad),
                ],
              );
            }

            return Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          CupertinoIcons.wifi_slash,
                          size: 42,
                          color: AppleMusicTheme.labelSecondaryDark,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _controller.error ?? 'No se pudo cargar el artista',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppleMusicTheme.labelSecondaryDark,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 14),
                        CupertinoButton.filled(
                          onPressed: () => _controller.loadArtist(widget.browseId),
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                ),
                _floatingBackButton(context, topPad),
              ],
            );
          }

          final heroUrl = ArtDao.bestCoverUrl(artist.banner, px: 1000);

          return Stack(
            children: [
              CustomScrollView(
                slivers: [
                  // Apple Music full-bleed Hero Header
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 360 + topPad,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (heroUrl != null && heroUrl.isNotEmpty)
                            CachedNetworkImage(
                              imageUrl: heroUrl,
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              errorWidget: (_, _, _) => Container(
                                color: AppleMusicTheme.surfaceDark,
                                child: const Icon(
                                  CupertinoIcons.music_mic,
                                  size: 80,
                                  color: AppleMusicTheme.labelTertiaryDark,
                                ),
                              ),
                            )
                          else
                            Container(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0xFF2C2C32),
                                    Color(0xFF000000),
                                  ],
                                ),
                              ),
                              child: const Center(
                                child: Icon(
                                  CupertinoIcons.music_mic,
                                  size: 84,
                                  color: AppleMusicTheme.labelTertiaryDark,
                                ),
                              ),
                            ),
                          // Top subtle scrim for status bar & back button legibility
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0x88000000),
                                  Color(0x00000000),
                                  Color(0x66000000),
                                  Color(0xFF000000),
                                ],
                                stops: [0.0, 0.28, 0.68, 1.0],
                              ),
                            ),
                          ),
                          // Artist name + subscribers + crimson circular Play button
                          Positioned(
                            left: 20,
                            right: 20,
                            bottom: 18,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        artist.name.isNotEmpty
                                            ? artist.name
                                            : widget.initialName,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: CupertinoColors.white,
                                          fontSize: 34,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.7,
                                          height: 1.08,
                                        ),
                                      ),
                                      if (artist.subscribersText != null &&
                                          artist.subscribersText!.isNotEmpty) ...[
                                        const SizedBox(height: 5),
                                        Text(
                                          '${artist.subscribersText!} suscriptores',
                                          style: const TextStyle(
                                            color: Color(0xCCFFFFFF),
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                if (artist.topSongs.isNotEmpty) ...[
                                  const SizedBox(width: 14),
                                  GestureDetector(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      widget.player.playQueue(
                                        artist.topSongs,
                                        shuffled: true,
                                      );
                                    },
                                    child: Container(
                                      width: 44,
                                      height: 44,
                                      decoration: const BoxDecoration(
                                        color: Color(0x40FFFFFF),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        CupertinoIcons.shuffle,
                                        color: CupertinoColors.white,
                                        size: 21,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  GestureDetector(
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      widget.player.playQueue(artist.topSongs);
                                    },
                                    child: Container(
                                      width: 50,
                                      height: 50,
                                      decoration: const BoxDecoration(
                                        color: AppleMusicTheme.accent,
                                        shape: BoxShape.circle,
                                        boxShadow: [
                                          BoxShadow(
                                            color: Color(0x66FA243C),
                                            blurRadius: 18,
                                            offset: Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: const Icon(
                                        CupertinoIcons.play_fill,
                                        color: CupertinoColors.white,
                                        size: 24,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (artist.topSongs.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              artist.albums.isEmpty && artist.singles.isEmpty
                                  ? 'Todas las canciones (${artist.topSongs.length})'
                                  : 'Canciones populares',
                              style: const TextStyle(
                                color: CupertinoColors.white,
                                fontSize: 21,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => TrackTile(
                          track: artist.topSongs[i],
                          playerController: widget.player,
                          downloadController: widget.downloads,
                          onTap: () => widget.player.playQueue(
                            artist.topSongs,
                            startIndex: i,
                          ),
                        ),
                        childCount: artist.topSongs.length,
                      ),
                    ),
                  ],
                  if (artist.albums.isNotEmpty)
                    _buildCardShelf(context, 'Álbumes', artist.albums),
                  if (artist.singles.isNotEmpty)
                    _buildCardShelf(context, 'Sencillos y EP', artist.singles),
                  if (artist.playlists.isNotEmpty)
                    _buildCardShelf(context, 'Playlists', artist.playlists),
                  if (artist.similar.isNotEmpty)
                    _buildCardShelf(context, 'Artistas similares', artist.similar),
                  const SliverToBoxAdapter(child: SizedBox(height: 140)),
                ],
              ),
              _floatingBackButton(context, topPad),
            ],
          );
        },
      ),
    );
  }

  Widget _floatingBackButton(BuildContext context, double topPad) {
    return Positioned(
      top: topPad + 10,
      left: 14,
      child: GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: Container(
          width: 36,
          height: 36,
          decoration: const BoxDecoration(
            color: Color(0x881C1C1E),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            CupertinoIcons.back,
            color: CupertinoColors.white,
            size: 20,
          ),
        ),
      ),
    );
  }

  Widget _buildCardShelf(BuildContext context, String title, List<CardDto> cards) {
    return SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
            child: Text(
              title,
              style: const TextStyle(
                color: CupertinoColors.white,
                fontSize: 21,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SizedBox(
            height: 204,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: cards.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, i) {
                final c = cards[i];
                return GestureDetector(
                  onTap: () => _openCard(context, c),
                  child: SizedBox(
                    width: 146,
                    child: Column(
                      crossAxisAlignment: c.round
                          ? CrossAxisAlignment.center
                          : CrossAxisAlignment.start,
                      children: [
                        ArtworkImage(
                          thumbs: c.thumbs,
                          size: 146,
                          borderRadius: 10,
                          round: c.round,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (c.subtitle.isNotEmpty)
                          Text(
                            c.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppleMusicTheme.labelSecondaryDark,
                              fontSize: 12.5,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _openCard(BuildContext context, CardDto card) {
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


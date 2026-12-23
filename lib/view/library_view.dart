import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/play_history_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../controller/profile_controller.dart';
import '../controller/video_controller.dart';
import '../dao/link_song_dao.dart';
import '../dao/spotify_matcher.dart';
import '../dao/ytm_dao.dart';
import '../dto/download_dto.dart';
import '../dto/playlist_dto.dart';
import '../dto/spotify_import_dto.dart';
import 'link_song_sheet.dart';
import 'youtube_link_opener.dart';
import '../dao/youtube_link.dart';
import 'local_music_view.dart';
import 'local_playlist_view.dart';
import 'offline_album_view.dart';
import 'profile_view.dart';
import 'settings_view.dart';
import 'spotify_import_view.dart';
import 'video_player_view.dart';
import 'saved_videos_view.dart';
import 'youtube_import_view.dart';
import 'widgets/artwork_image.dart';
import 'widgets/download_indicator.dart';
import 'widgets/library_item_actions.dart';
import 'widgets/playlist_artwork.dart';
import 'widgets/profile_switcher_sheet.dart';
import 'widgets/track_context_menu.dart';
import 'widgets/track_tile.dart';

/// What the Library shows, worked out once per build from downloads and
/// playlists of the active profile.
class _LibraryData {
  final List<LocalPlaylistDto> playlists;
  final List<DownloadEntryDto> entries;

  /// Downloaded albums (2+ songs of the same album that aren't part of a
  /// downloaded playlist), biggest first.
  final List<MapEntry<String, List<DownloadEntryDto>>> albums;

  _LibraryData._(this.playlists, this.entries, this.albums);

  /// "Favoritos" (always there once playlists load).
  LocalPlaylistDto? get favorites {
    for (final pl in playlists) {
      if (pl.isFavorites) return pl;
    }
    return null;
  }

  factory _LibraryData.of(DownloadController downloads, PlaylistController? playlistCtrl) {
    final playlists = playlistCtrl?.playlists ?? const <LocalPlaylistDto>[];
    final entries = downloads.downloads;
    final inDownloadedPlaylists = <String>{
      for (final pl in playlists)
        if (pl.isDownloadedCollection) ...pl.tracks.map((t) => t.id),
    };
    final groups = <String, List<DownloadEntryDto>>{};
    for (final e in entries) {
      if (inDownloadedPlaylists.contains(e.videoId)) continue;
      final alb = e.track.album?.name.trim() ?? '';
      if (alb.isNotEmpty) groups.putIfAbsent(alb, () => []).add(e);
    }
    final albums = groups.entries.where((g) => g.value.length >= 2).toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    return _LibraryData._(playlists, entries, albums);
  }

  /// Newest playlists and albums together, most recent first.
  List<_RecentItem> recent({int max = 12}) {
    final items = <_RecentItem>[
      for (final pl in playlists)
        if (!pl.isFavorites) _RecentItem.playlist(pl),
      for (final a in albums) _RecentItem.album(a.key, a.value),
    ]..sort((a, b) => b.date.compareTo(a.date));
    return items.take(max).toList();
  }
}

class _RecentItem {
  final DateTime date;
  final LocalPlaylistDto? playlist;
  final String? albumName;
  final List<DownloadEntryDto> albumEntries;

  _RecentItem.playlist(LocalPlaylistDto pl)
      : date = pl.updatedAt,
        playlist = pl,
        albumName = null,
        albumEntries = const [];

  _RecentItem.album(String name, List<DownloadEntryDto> entries)
      : date = entries
            .map((e) => e.downloadedAt)
            .reduce((a, b) => a.isAfter(b) ? a : b),
        playlist = null,
        albumName = name,
        albumEntries = entries;
}

/// Apple Music-style "Biblioteca" tab: a short list of categories (Playlists,
/// Álbumes, Canciones, Música local), what's downloading, and what was added
/// recently. Adding or importing music lives behind the "+" button.
class LibraryView extends StatefulWidget {
  final DownloadController downloads;
  final PlayerController player;
  final ProfileController profiles;
  final PlayHistoryController history;
  final YtmDao ytmDao;

  const LibraryView({
    super.key,
    required this.downloads,
    required this.player,
    required this.profiles,
    required this.history,
    required this.ytmDao,
  });

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  @override
  Widget build(BuildContext context) {
    final downloads = widget.downloads;
    final player = widget.player;
    final profiles = widget.profiles;
    final playlistCtrl = PlaylistScope.maybeOf(context);
    final videos = VideoScope.maybeOf(context);

    return CupertinoPageScaffold(
      child: ListenableBuilder(
        listenable: Listenable.merge([downloads, profiles]),
        builder: (context, _) {
          final data = _LibraryData.of(downloads, playlistCtrl);
          // Songs waiting in a playlist download are summarised by the job row.
          final tasks = downloads.activeTasks.values
              .where((t) => t.status != DownloadStatus.queued)
              .toList();
          final jobs = downloads.collectionJobs;
          final recent = data.recent();
          final isEmpty = data.playlists.isEmpty && data.entries.isEmpty;

          return CustomScrollView(
            slivers: [
              CupertinoSliverNavigationBar(
                largeTitle: const Text('Biblioteca'),
                border: null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (playlistCtrl != null)
                      _NavIconButton(
                        icon: CupertinoIcons.plus,
                        onPressed: () => showLibraryAddSheet(
                          context,
                          playlists: playlistCtrl,
                          ytmDao: widget.ytmDao,
                          player: player,
                          downloads: downloads,
                        ),
                      ),
                    _NavIconButton(
                      icon: CupertinoIcons.gear_alt,
                      onPressed: () => SettingsView.open(
                        context,
                        profiles: profiles,
                        downloads: downloads,
                        equalizer: player.equalizer,
                        player: player,
                        ytmDao: widget.ytmDao,
                        history: widget.history,
                      ),
                    ),
                    const SizedBox(width: 6),
                    ProfileAvatarButton(
                      profiles: profiles,
                      onTap: () => ProfileView.open(
                        context,
                        profiles: profiles,
                        history: widget.history,
                        downloads: downloads,
                        player: player,
                        ytmDao: widget.ytmDao,
                      ),
                    ),
                  ],
                ),
              ),
              if (data.favorites != null && playlistCtrl != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: _FavoritesBanner(
                      playlist: data.favorites!,
                      player: player,
                      onTap: () => _push(context, LocalPlaylistView(
                            playlistId: data.favorites!.id,
                            playlists: playlistCtrl,
                            player: player,
                            downloads: downloads,
                            ytmDao: widget.ytmDao,
                          )),
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 0, 0),
                  child: Column(
                    children: [
                      _CategoryRow(
                        icon: CupertinoIcons.music_note_list,
                        title: 'Playlists',
                        count: data.playlists.length,
                        onTap: playlistCtrl == null
                            ? null
                            : () => _push(context, _PlaylistsPage(
                                  playlists: playlistCtrl,
                                  ytmDao: widget.ytmDao,
                                  player: player,
                                  downloads: downloads,
                                )),
                      ),
                      _CategoryRow(
                        icon: CupertinoIcons.music_albums,
                        title: 'Álbumes',
                        count: data.albums.length,
                        onTap: () => _push(context, _AlbumsPage(
                              playlists: playlistCtrl,
                              player: player,
                              downloads: downloads,
                            )),
                      ),
                      _CategoryRow(
                        icon: CupertinoIcons.music_note,
                        title: 'Canciones',
                        count: data.entries.length,
                        onTap: () => _push(context, _SongsPage(
                              player: player,
                              downloads: downloads,
                            )),
                      ),
                      if (videos != null && videosSupported)
                        _CategoryRow(
                          icon: CupertinoIcons.play_rectangle,
                          title: 'Videos',
                          count: videos.saved.length,
                          onTap: () => _push(context, SavedVideosView(
                                videos: videos,
                                player: player,
                                downloads: downloads,
                              )),
                        ),
                      _CategoryRow(
                        icon: CupertinoIcons.folder,
                        title: 'Música local',
                        showDivider: false,
                        onTap: () => _push(context, LocalMusicView(
                              player: player,
                              downloads: downloads,
                            )),
                      ),
                    ],
                  ),
                ),
              ),
              if (tasks.isNotEmpty || jobs.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _SectionTitle('Descargando'),
                        const SizedBox(height: 10),
                        for (final j in jobs) _buildJobTile(j),
                        for (final t in tasks) _buildActiveTaskTile(t),
                      ],
                    ),
                  ),
                ),
              if (isEmpty && playlistCtrl != null)
                SliverToBoxAdapter(
                  child: _EmptyLibrary(
                    onAdd: () => showLibraryAddSheet(
                      context,
                      playlists: playlistCtrl,
                      ytmDao: widget.ytmDao,
                      player: player,
                      downloads: downloads,
                    ),
                  ),
                ),
              if (recent.isNotEmpty) ...[
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 26, 16, 12),
                    child: _SectionTitle('Agregado recientemente'),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverGrid(
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 18,
                      crossAxisSpacing: 14,
                      childAspectRatio: 0.78,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final item = recent[i];
                        final pl = item.playlist;
                        if (pl != null) {
                          return _PlaylistCard(
                            playlist: pl,
                            downloads: downloads,
                            onTap: () => _push(context, LocalPlaylistView(
                                  playlistId: pl.id,
                                  playlists: playlistCtrl!,
                                  player: player,
                                  downloads: downloads,
                                  ytmDao: widget.ytmDao,
                                )),
                            onLongPress: () => showPlaylistActions(
                              context,
                              playlist: pl,
                              playlists: playlistCtrl!,
                              downloads: downloads,
                              player: player,
                            ),
                          );
                        }
                        return _AlbumCard(
                          name: item.albumName!,
                          entries: item.albumEntries,
                          onTap: () => _push(context, OfflineAlbumView(
                                albumTitle: item.albumName!,
                                entries: item.albumEntries,
                                player: player,
                                downloads: downloads,
                              )),
                          onLongPress: () => showAlbumActions(
                            context,
                            name: item.albumName!,
                            entries: item.albumEntries,
                            downloads: downloads,
                            player: player,
                            playlists: playlistCtrl,
                          ),
                        );
                      },
                      childCount: recent.length,
                    ),
                  ),
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 150)),
            ],
          );
        },
      ),
    );
  }

  Widget _buildJobTile(CollectionDownloadJob job) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppleMusicTheme.surface(context),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          DownloadProgressRing(progress: job.progress, size: 26, stopping: job.cancelled),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  job.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppleMusicTheme.labelPrimary(context),
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  job.cancelled
                      ? 'Deteniendo…'
                      : '${job.finished} de ${job.total} canciones${job.failed > 0 ? ' · ${job.failed} con error' : ''}',
                  style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 12.5),
                ),
              ],
            ),
          ),
          if (!job.cancelled)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(32, 32),
              onPressed: () => widget.downloads.cancelCollection(job.id),
              child: Icon(
                CupertinoIcons.stop_circle,
                color: AppleMusicTheme.labelSecondary(context),
                size: 22,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActiveTaskTile(DownloadTaskDto task) {
    final pct = (task.progress * 100).round();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppleMusicTheme.surface(context),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppleMusicTheme.labelPrimary(context),
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                if (task.status == DownloadStatus.failed)
                  Text(
                    task.error ?? 'Error al descargar',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: CupertinoColors.systemRed, fontSize: 12),
                  )
                else
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: SizedBox(
                      height: 4,
                      child: Stack(
                        children: [
                          Container(color: AppleMusicTheme.surfaceElevated(context)),
                          FractionallySizedBox(
                            widthFactor: task.progress.clamp(0.0, 1.0),
                            child: Container(color: AppleMusicTheme.accent),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            task.status == DownloadStatus.failed ? 'Error' : '$pct%',
            style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}

void _push(BuildContext context, Widget page) {
  Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => page));
}

// -----------------------------------------------------------------------------
// Adding music
// -----------------------------------------------------------------------------

/// "+" of the Library: new playlist, imports and the TikTok song.
void showLibraryAddSheet(
  BuildContext context, {
  required PlaylistController playlists,
  required YtmDao ytmDao,
  required PlayerController player,
  required DownloadController downloads,
}) {
  void openImport(ImportSource source) => _push(
        context,
        SpotifyImportView(
          ytmDao: ytmDao,
          playlists: playlists,
          player: player,
          downloads: downloads,
          source: source,
        ),
      );

  Widget row(String label, {bool beta = false}) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label),
          if (beta) ...[const SizedBox(width: 8), const BetaBadge()],
        ],
      );

  showCupertinoModalPopup<void>(
    context: context,
    builder: (ctx) => CupertinoActionSheet(
      title: const Text('Agregar a tu Biblioteca'),
      actions: [
        CupertinoActionSheetAction(
          onPressed: () {
            Navigator.pop(ctx);
            _showCreatePlaylistDialog(context, playlists);
          },
          child: const Text('Nueva playlist'),
        ),
        CupertinoActionSheetAction(
          onPressed: () {
            Navigator.pop(ctx);
            _push(context, YoutubeImportView(
              ytmDao: ytmDao,
              playlists: playlists,
              player: player,
              downloads: downloads,
            ));
          },
          child: const Text('Importar de YouTube'),
        ),
        CupertinoActionSheetAction(
          onPressed: () {
            Navigator.pop(ctx);
            openImport(ImportSource.spotify);
          },
          child: row('Importar de Spotify', beta: true),
        ),
        CupertinoActionSheetAction(
          onPressed: () {
            Navigator.pop(ctx);
            openImport(ImportSource.appleMusic);
          },
          child: row('Importar de Apple Music', beta: true),
        ),
        CupertinoActionSheetAction(
          onPressed: () {
            Navigator.pop(ctx);
            _openTikTokFromClipboard(context, ytmDao: ytmDao, player: player, downloads: downloads);
          },
          child: const Text('Canción de un TikTok'),
        ),
      ],
      cancelButton: CupertinoActionSheetAction(
        onPressed: () => Navigator.pop(ctx),
        child: const Text('Cancelar'),
      ),
    ),
  );
}

Future<void> _openTikTokFromClipboard(
  BuildContext context, {
  required YtmDao ytmDao,
  required PlayerController player,
  required DownloadController downloads,
}) async {
  final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
  if (!context.mounted) return;
  if (LinkSongDao.isTikTokLink(text)) {
    await LinkSongSheet.show(
      context,
      text: text,
      ytmDao: ytmDao,
      player: player,
      downloads: downloads,
    );
    return;
  }
  if (YoutubeLink.isYoutubeLink(text)) {
    YoutubeLinkOpener.open(
      context,
      text,
      ytmDao: ytmDao,
      player: player,
      downloads: downloads,
    );
    return;
  }
  await showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Canción de un TikTok'),
      content: const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text(
          'En TikTok toca Compartir → Copiar enlace y vuelve a tocar aquí. '
          'También puedes elegir Compartir → Rynox, o pegar el link en Buscar.',
        ),
      ),
      actions: [
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Entendido'),
        ),
      ],
    ),
  );
}

void _showCreatePlaylistDialog(BuildContext context, PlaylistController playlistCtrl) {
  final ctrl = TextEditingController();
  showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Nueva playlist'),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          controller: ctrl,
          placeholder: 'Ej. Gym, C-Kan, Viaje…',
          autofocus: true,
          style: TextStyle(color: AppleMusicTheme.labelPrimary(context)),
          decoration: BoxDecoration(
            color: const Color(0xFF2C2C2E),
            borderRadius: BorderRadius.circular(8),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () async {
            final name = ctrl.text.trim();
            if (name.isEmpty) return;
            Navigator.pop(ctx);
            await playlistCtrl.createPlaylist(name);
          },
          child: const Text('Crear'),
        ),
      ],
    ),
  );
}

// -----------------------------------------------------------------------------
// Category pages
// -----------------------------------------------------------------------------

class _PlaylistsPage extends StatelessWidget {
  final PlaylistController playlists;
  final YtmDao ytmDao;
  final PlayerController player;
  final DownloadController downloads;

  const _PlaylistsPage({
    required this.playlists,
    required this.ytmDao,
    required this.player,
    required this.downloads,
  });

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      child: ListenableBuilder(
        listenable: Listenable.merge([playlists, downloads]),
        builder: (context, _) {
          // Favoritos pinned first, then the most recently changed.
          final list = [...playlists.playlists]
            ..sort((a, b) {
              if (a.isFavorites != b.isFavorites) return a.isFavorites ? -1 : 1;
              return b.updatedAt.compareTo(a.updatedAt);
            });
          return CustomScrollView(
            slivers: [
              CupertinoSliverNavigationBar(
                largeTitle: const Text('Playlists'),
                previousPageTitle: 'Biblioteca',
                border: null,
                trailing: _NavIconButton(
                  icon: CupertinoIcons.plus,
                  onPressed: () => showLibraryAddSheet(
                    context,
                    playlists: playlists,
                    ytmDao: ytmDao,
                    player: player,
                    downloads: downloads,
                  ),
                ),
              ),
              if (list.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyMessage(
                    icon: CupertinoIcons.music_note_list,
                    title: 'Sin playlists',
                    body: 'Toca "+" para crear una o importarla de YouTube, Spotify o Apple Music.',
                  ),
                )
              else
                _cardGrid(
                  itemCount: list.length,
                  builder: (context, i) => _PlaylistCard(
                    playlist: list[i],
                    downloads: downloads,
                    onTap: () => _push(context, LocalPlaylistView(
                          playlistId: list[i].id,
                          playlists: playlists,
                          player: player,
                          downloads: downloads,
                          ytmDao: ytmDao,
                        )),
                    onLongPress: () => showPlaylistActions(
                      context,
                      playlist: list[i],
                      playlists: playlists,
                      downloads: downloads,
                      player: player,
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 150)),
            ],
          );
        },
      ),
    );
  }
}

class _AlbumsPage extends StatefulWidget {
  final PlaylistController? playlists;
  final PlayerController player;
  final DownloadController downloads;

  const _AlbumsPage({
    required this.playlists,
    required this.player,
    required this.downloads,
  });

  @override
  State<_AlbumsPage> createState() => _AlbumsPageState();
}

class _AlbumsPageState extends State<_AlbumsPage> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static String _norm(String s) => SpotifyMatcher.normalizeName(s);

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final downloads = widget.downloads;
    return CupertinoPageScaffold(
      child: ListenableBuilder(
        listenable: Listenable.merge([downloads, ?widget.playlists]),
        builder: (context, _) {
          final albums = _LibraryData.of(downloads, widget.playlists).albums;
          final q = _norm(_query);
          final searching = q.isNotEmpty;
          // Albums whose name or artist matches, and songs inside any
          // downloaded album whose title or artist matches.
          final shownAlbums = !searching
              ? albums
              : albums.where((a) {
                  final artist = a.value.first.track.artistLine;
                  return _norm('${a.key} $artist').contains(q);
                }).toList();
          final songs = <({DownloadEntryDto entry, String album, List<DownloadEntryDto> all})>[];
          if (searching) {
            for (final a in albums) {
              for (final e in a.value) {
                if (_norm('${e.track.title} ${e.track.artistLine}').contains(q)) {
                  songs.add((entry: e, album: a.key, all: a.value));
                }
              }
            }
          }
          return CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              const CupertinoSliverNavigationBar(
                largeTitle: Text('Álbumes'),
                previousPageTitle: 'Biblioteca',
                border: null,
              ),
              if (albums.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: CupertinoSearchTextField(
                      controller: _search,
                      placeholder: 'Buscar álbumes y canciones',
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                ),
              if (albums.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyMessage(
                    icon: CupertinoIcons.music_albums,
                    title: 'Sin álbumes descargados',
                    body: 'Cuando descargues 2 o más canciones de un mismo álbum aparecerá aquí.',
                  ),
                )
              else if (searching && shownAlbums.isEmpty && songs.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyMessage(
                    icon: CupertinoIcons.search,
                    title: 'Sin resultados',
                    body: 'No hay álbumes ni canciones descargadas que coincidan.',
                  ),
                )
              else ...[
                if (searching && songs.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: _searchHeader(context, 'Canciones'),
                  ),
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final s = songs[i];
                        return TrackTile(
                          track: s.entry.track,
                          localCoverPath: s.entry.coverPath,
                          playerController: player,
                          downloadController: downloads,
                          showDownloadedMark: false,
                          onTap: () {
                            // Play inside its album, starting at this song.
                            final ordered = OfflineAlbumView.sortEntries(s.all);
                            final start = ordered.indexOf(s.entry);
                            player.playQueue(
                              ordered.map((e) => e.track).toList(),
                              startIndex: start < 0 ? 0 : start,
                            );
                          },
                        );
                      },
                      childCount: songs.length,
                    ),
                  ),
                ],
                if (searching && shownAlbums.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _searchHeader(context, 'Álbumes'),
                  ),
                _cardGrid(
                  itemCount: shownAlbums.length,
                  builder: (context, i) => _AlbumCard(
                    name: shownAlbums[i].key,
                    entries: shownAlbums[i].value,
                    onTap: () => _push(context, OfflineAlbumView(
                          albumTitle: shownAlbums[i].key,
                          entries: shownAlbums[i].value,
                          player: player,
                          downloads: downloads,
                        )),
                    onLongPress: () => showAlbumActions(
                      context,
                      name: shownAlbums[i].key,
                      entries: shownAlbums[i].value,
                      downloads: downloads,
                      player: player,
                      playlists: widget.playlists,
                    ),
                  ),
                ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 150)),
            ],
          );
        },
      ),
    );
  }

  Widget _searchHeader(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Text(
          text,
          style: TextStyle(
            color: AppleMusicTheme.labelPrimary(context),
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
        ),
      );
}

/// Every downloaded song, newest first.
class _SongsPage extends StatefulWidget {
  final PlayerController player;
  final DownloadController downloads;

  const _SongsPage({required this.player, required this.downloads});

  @override
  State<_SongsPage> createState() => _SongsPageState();
}

class _SongsPageState extends State<_SongsPage> {
  bool _grid = false;

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final downloads = widget.downloads;
    return CupertinoPageScaffold(
      child: ListenableBuilder(
        listenable: Listenable.merge([downloads, player]),
        builder: (context, _) {
          final entries = [...downloads.downloads]
            ..sort((a, b) => b.downloadedAt.compareTo(a.downloadedAt));
          final tracks = entries.map((e) => e.track).toList();
          return CustomScrollView(
            slivers: [
              CupertinoSliverNavigationBar(
                largeTitle: const Text('Canciones'),
                previousPageTitle: 'Biblioteca',
                border: null,
                trailing: entries.isEmpty
                    ? null
                    : _NavIconButton(
                        icon: _grid ? CupertinoIcons.list_bullet : CupertinoIcons.square_grid_2x2,
                        onPressed: () => setState(() => _grid = !_grid),
                      ),
              ),
              if (entries.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyMessage(
                    icon: CupertinoIcons.cloud_download,
                    title: 'Sin descargas todavía',
                    body: 'Toca "•••" en cualquier canción para guardarla con su portada '
                        'y letras y escucharla sin conexión.',
                  ),
                )
              else ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: _PillButton(
                            icon: CupertinoIcons.play_fill,
                            label: 'Reproducir',
                            onPressed: () => player.playQueue(tracks),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _PillButton(
                            icon: CupertinoIcons.shuffle,
                            label: 'Aleatorio',
                            onPressed: () => player.playQueue(tracks, shuffled: true),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_grid)
                  _cardGrid(
                    itemCount: entries.length,
                    builder: (context, i) {
                      final e = entries[i];
                      return _Card(
                        artwork: (size) => ArtworkImage(
                          thumbs: e.track.thumbs,
                          localCoverPath: e.coverPath,
                          size: size,
                          borderRadius: 10,
                        ),
                        title: e.track.title,
                        subtitle: e.track.artistLine,
                        highlighted: player.currentTrack?.id == e.track.id,
                        onTap: () => player.playQueue(tracks, startIndex: i),
                        onLongPress: () => showTrackContextMenu(
                          context,
                          track: e.track,
                          playerController: player,
                          downloadController: downloads,
                          localCoverPath: e.coverPath,
                        ),
                      );
                    },
                  )
                else
                  SliverList.builder(
                    itemCount: entries.length,
                    itemBuilder: (context, i) => TrackTile(
                      track: entries[i].track,
                      localCoverPath: entries[i].coverPath,
                      playerController: player,
                      downloadController: downloads,
                      showDownloadedMark: false,
                      onTap: () => player.playQueue(tracks, startIndex: i),
                    ),
                  ),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 150)),
            ],
          );
        },
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Building blocks
// -----------------------------------------------------------------------------

Widget _cardGrid({
  required int itemCount,
  required Widget Function(BuildContext, int) builder,
}) {
  return SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: SliverGrid(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 18,
        crossAxisSpacing: 14,
        childAspectRatio: 0.78,
      ),
      delegate: SliverChildBuilderDelegate(builder, childCount: itemCount),
    ),
  );
}

class _NavIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onPressed;

  const _NavIconButton({required this.icon, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      minimumSize: const Size(36, 36),
      onPressed: onPressed,
      child: Icon(icon, color: AppleMusicTheme.accent, size: 24),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: AppleMusicTheme.labelPrimary(context),
        fontSize: 22,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

/// One line of the category list, like Apple Music's Library.
class _CategoryRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final int? count;
  final VoidCallback? onTap;
  final bool showDivider;

  const _CategoryRow({
    required this.icon,
    required this.title,
    this.count,
    required this.onTap,
    this.showDivider = true,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        children: [
          SizedBox(
            height: 52,
            child: Row(
              children: [
                SizedBox(
                  width: 30,
                  child: Icon(icon, size: 24, color: AppleMusicTheme.accent),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 20,
                    ),
                  ),
                ),
                if (count != null && count! > 0)
                  Text(
                    '$count',
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 16,
                    ),
                  ),
                const SizedBox(width: 8),
                Icon(CupertinoIcons.chevron_right,
                    size: 15, color: AppleMusicTheme.labelTertiary(context)),
                const SizedBox(width: 16),
              ],
            ),
          ),
          if (showDivider)
            Container(
              margin: const EdgeInsets.only(left: 44),
              height: 0.5,
              color: AppleMusicTheme.separator(context),
            ),
        ],
      ),
    );
  }
}

/// Square artwork with a title and subtitle under it. Shrinks a little while
/// pressed so the long press (actions sheet) feels physical.
class _Card extends StatefulWidget {
  final Widget Function(double size) artwork;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool highlighted;

  const _Card({
    required this.artwork,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
    this.highlighted = false,
  });

  @override
  State<_Card> createState() => _CardState();
}

class _CardState extends State<_Card> {
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final artwork = widget.artwork;
    final title = widget.title;
    final subtitle = widget.subtitle;
    final highlighted = widget.highlighted;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _setPressed(false);
              widget.onLongPress!();
            },
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: LayoutBuilder(builder: (_, c) => artwork(c.maxWidth))),
          const SizedBox(height: 7),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: highlighted ? AppleMusicTheme.accent : AppleMusicTheme.labelPrimary(context),
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 13),
          ),
        ],
      ),
      ),
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  final LocalPlaylistDto playlist;
  final DownloadController downloads;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _PlaylistCard({
    required this.playlist,
    required this.downloads,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final pl = playlist;
    final String subtitle;
    if (pl.isFavorites) {
      subtitle = pl.tracks.length == 1 ? '1 canción' : '${pl.tracks.length} canciones';
    } else if (pl.isSpotifyImport) {
      subtitle = 'De Spotify · ${pl.tracks.length}';
    } else if (pl.isAppleMusicImport) {
      subtitle = 'De Apple Music · ${pl.tracks.length}';
    } else if (pl.isDownloadedCollection) {
      final done = pl.tracks.where((t) => downloads.isDownloaded(t.id)).length;
      subtitle = done == 0
          ? 'Playlist · ${pl.tracks.length}'
          : '$done de ${pl.tracks.length} descargadas';
    } else {
      subtitle = '${pl.tracks.length} canciones';
    }
    return _Card(
      title: pl.name,
      subtitle: subtitle,
      onTap: onTap,
      onLongPress: onLongPress,
      artwork: (size) => PlaylistArtwork(playlist: pl, size: size),
    );
  }
}

class _AlbumCard extends StatelessWidget {
  final String name;
  final List<DownloadEntryDto> entries;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _AlbumCard({
    required this.name,
    required this.entries,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final first = entries.first;
    final artist = first.track.artistLine;
    return _Card(
      title: name,
      subtitle: artist.isNotEmpty ? artist : '${entries.length} canciones',
      onTap: onTap,
      onLongPress: onLongPress,
      artwork: (size) => ArtworkImage(
        thumbs: first.track.thumbs,
        localCoverPath: first.coverPath,
        size: size,
        borderRadius: 10,
      ),
    );
  }
}

/// Pinned "Favoritos" row at the top of the Library (like Spotify's
/// "Tus me gusta"): gradient cover, count and a play button.
class _FavoritesBanner extends StatelessWidget {
  final LocalPlaylistDto playlist;
  final PlayerController player;
  final VoidCallback onTap;

  const _FavoritesBanner({
    required this.playlist,
    required this.player,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final count = playlist.tracks.length;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              FavoritesCover.gradient.first.withValues(alpha: 0.55),
              AppleMusicTheme.surface(context),
            ],
          ),
        ),
        child: Row(
          children: [
            const FavoritesCover(size: 58, borderRadius: 9),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Favoritos',
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    count == 0
                        ? 'Toca ★ en una canción para guardarla aquí'
                        : '$count ${count == 1 ? 'canción' : 'canciones'} · se guardan sin conexión',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            if (count > 0)
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 44),
                onPressed: () => player.playQueue(playlist.tracks),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                    color: AppleMusicTheme.accent,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    CupertinoIcons.play_fill,
                    color: CupertinoColors.white,
                    size: 18,
                  ),
                ),
              )
            else
              Icon(CupertinoIcons.chevron_right,
                  size: 15, color: AppleMusicTheme.labelTertiary(context)),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  const _PillButton({required this.icon, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(vertical: 12),
      color: AppleMusicTheme.surface(context),
      borderRadius: BorderRadius.circular(10),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: AppleMusicTheme.accent),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              color: AppleMusicTheme.accent,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  final VoidCallback onAdd;
  const _EmptyLibrary({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 0),
      child: Column(
        children: [
          Icon(CupertinoIcons.music_albums, size: 52, color: AppleMusicTheme.labelTertiary(context)),
          const SizedBox(height: 12),
          Text(
            'Tu Biblioteca está vacía',
            style: TextStyle(
              color: AppleMusicTheme.labelPrimary(context),
              fontSize: 19,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Descarga canciones o trae tus playlists de YouTube, Spotify o Apple Music.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 14),
          ),
          const SizedBox(height: 16),
          CupertinoButton.filled(
            onPressed: onAdd,
            child: const Text('Agregar música'),
          ),
        ],
      ),
    );
  }
}

class _EmptyMessage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;

  const _EmptyMessage({required this.icon, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: AppleMusicTheme.labelTertiary(context)),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                color: AppleMusicTheme.labelPrimary(context),
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}

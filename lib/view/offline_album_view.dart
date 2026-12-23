import 'package:flutter/cupertino.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../dao/spotify_matcher.dart';
import '../dto/download_dto.dart';
import 'widgets/artwork_image.dart';
import 'widgets/library_item_actions.dart';
import 'widgets/track_tile.dart';

/// 100% Offline Apple Music-style album view for downloaded tracks grouped by album.
class OfflineAlbumView extends StatefulWidget {
  final String albumTitle;
  final List<DownloadEntryDto> entries;
  final PlayerController player;
  final DownloadController downloads;

  const OfflineAlbumView({
    super.key,
    required this.albumTitle,
    required this.entries,
    required this.player,
    required this.downloads,
  });

  /// Album order: track number, then title.
  static List<DownloadEntryDto> sortEntries(List<DownloadEntryDto> entries) =>
      List<DownloadEntryDto>.from(entries)
        ..sort((a, b) {
          final na = a.track.trackNr ?? 9999;
          final nb = b.track.trackNr ?? 9999;
          if (na != nb) return na.compareTo(nb);
          return a.track.title.compareTo(b.track.title);
        });

  @override
  State<OfflineAlbumView> createState() => _OfflineAlbumViewState();
}

class _OfflineAlbumViewState extends State<OfflineAlbumView> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final albumTitle = widget.albumTitle;
    final player = widget.player;
    final downloads = widget.downloads;
    final sorted = OfflineAlbumView.sortEntries(widget.entries);
    final q = SpotifyMatcher.normalizeName(_query);
    // Indexes into [sorted] of the songs that match the search.
    final shown = [
      for (var i = 0; i < sorted.length; i++)
        if (q.isEmpty ||
            SpotifyMatcher.normalizeName(
                    '${sorted[i].track.title} ${sorted[i].track.artistLine}')
                .contains(q))
          i,
    ];

    final tracks = sorted.map((e) => e.track).toList();
    final first = sorted.isNotEmpty ? sorted.first : null;
    final artistLine = first?.track.artistLine ?? '';

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(
          albumTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: sorted.isEmpty
            ? null
            : CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => showAlbumActions(
                  context,
                  name: albumTitle,
                  entries: sorted,
                  downloads: downloads,
                  player: player,
                  playlists: PlaylistScope.maybeOf(context),
                  onDeleted: () {
                    if (context.mounted) Navigator.of(context).pop();
                  },
                ),
                child: const Icon(CupertinoIcons.ellipsis_circle, size: 22),
              ),
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([player, downloads]),
        builder: (context, _) {
          return CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 102, 24, 18),
                  child: Column(
                    children: [
                      if (first != null)
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x66000000),
                                blurRadius: 24,
                                offset: Offset(0, 12),
                              ),
                            ],
                          ),
                          child: ArtworkImage(
                            thumbs: first.track.thumbs,
                            localCoverPath: first.coverPath,
                            size: 220,
                            borderRadius: 14,
                            cdnPx: 800,
                          ),
                        ),
                      SizedBox(height: 16),
                      Text(
                        albumTitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppleMusicTheme.labelPrimary(context),
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                      if (artistLine.isNotEmpty) ...[
                        SizedBox(height: 4),
                        Text(
                          artistLine,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppleMusicTheme.accent,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      SizedBox(height: 4),
                      Text(
                        '${sorted.length} ${sorted.length == 1 ? 'canción descargada' : 'canciones descargadas'}',
                        style: TextStyle(
                          color: AppleMusicTheme.labelSecondary(context),
                          fontSize: 13,
                        ),
                      ),
                      SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                            child: CupertinoButton(
                              color: AppleMusicTheme.surface(context),
                              borderRadius: BorderRadius.circular(12),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              onPressed: tracks.isEmpty
                                  ? null
                                  : () => player.playQueue(tracks),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(CupertinoIcons.play_fill,
                                      size: 18, color: AppleMusicTheme.accent),
                                  SizedBox(width: 8),
                                  Text(
                                    'Reproducir',
                                    style: TextStyle(
                                      color: AppleMusicTheme.accent,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 15.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(width: 12),
                          Expanded(
                            child: CupertinoButton(
                              color: AppleMusicTheme.surface(context),
                              borderRadius: BorderRadius.circular(12),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              onPressed: tracks.isEmpty
                                  ? null
                                  : () => player.playQueue(
                                        tracks,
                                        shuffled: true,
                                      ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(CupertinoIcons.shuffle,
                                      size: 18, color: AppleMusicTheme.accent),
                                  SizedBox(width: 8),
                                  Text(
                                    'Aleatorio',
                                    style: TextStyle(
                                      color: AppleMusicTheme.accent,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 15.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (sorted.length > 4) ...[
                        SizedBox(height: 16),
                        CupertinoSearchTextField(
                          controller: _search,
                          placeholder: 'Buscar en este álbum',
                          onChanged: (v) => setState(() => _query = v),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (shown.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Ninguna canción coincide con "$_query".',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppleMusicTheme.labelSecondary(context),
                      ),
                    ),
                  ),
                ),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, j) {
                    final i = shown[j];
                    final e = sorted[i];
                    return TrackTile(
                      track: e.track,
                      trackNumber: e.track.trackNr ?? (i + 1),
                      localCoverPath: e.coverPath,
                      playerController: player,
                      downloadController: downloads,
                      showDownloadedMark: false,
                      onTap: () => player.playQueue(
                        tracks,
                        startIndex: i,
                      ),
                    );
                  },
                  childCount: shown.length,
                ),
              ),
              SliverToBoxAdapter(child: SizedBox(height: 140)),
            ],
          );
        },
      ),
    );
  }
}


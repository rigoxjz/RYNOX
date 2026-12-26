import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../dao/ytm_dao.dart';
import 'widgets/add_songs_sheet.dart';
import 'widgets/track_selection_sheet.dart';
import 'widgets/artwork_image.dart';
import 'widgets/playlist_artwork.dart';
import 'widgets/track_context_menu.dart';
import 'widgets/track_tile.dart';
import 'widgets/playlist_cover.dart';

/// Detail page for a local profile-scoped custom playlist with List/Grid toggle
/// and Apple-style right-to-left swipe actions (Subir / Bajar / Eliminar).
class LocalPlaylistView extends StatefulWidget {
  final String playlistId;
  final PlaylistController playlists;
  final PlayerController player;
  final DownloadController downloads;

  /// Enables "Agregar canciones" (search inside the playlist).
  final YtmDao? ytmDao;

  const LocalPlaylistView({
    super.key,
    required this.playlistId,
    required this.playlists,
    required this.player,
    required this.downloads,
    this.ytmDao,
  });

  @override
  State<LocalPlaylistView> createState() => _LocalPlaylistViewState();
}

class _LocalPlaylistViewState extends State<LocalPlaylistView> {
  bool _isGridView = false;
  String? _openSwipeTrackId;

  @override
  Widget build(BuildContext context) {
    final playlists = widget.playlists;
    final player = widget.player;
    final downloads = widget.downloads;

    return ListenableBuilder(
      listenable: Listenable.merge([playlists, player, downloads]),
      builder: (context, _) {
        final pl = playlists.byId(widget.playlistId);
        if (pl == null) {
          return CupertinoPageScaffold(
            navigationBar: const CupertinoNavigationBar(middle: Text('Playlist')),
            child: Center(
              child: Text(
                'Esta playlist ya no existe.',
                style: TextStyle(color: AppleMusicTheme.labelSecondary(context)),
              ),
            ),
          );
        }

        return CupertinoPageScaffold(
          navigationBar: CupertinoNavigationBar(
            middle: Text(pl.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: () => _showPlaylistOptions(context, pl.name),
              child: Icon(CupertinoIcons.ellipsis_circle, size: 22),
            ),
          ),
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 102, 24, 16),
                  child: Column(
                    children: [
                      Container(
                        width: 200,
                        height: 200,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          color: AppleMusicTheme.surface(context),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x66000000),
                              blurRadius: 24,
                              offset: Offset(0, 12),
                            ),
                          ],
                        ),
                        child: GestureDetector(
                          onTap: pl.isFavorites
                              ? null
                              : () => pickPlaylistCover(
                                  widget.playlists,
                                  widget.playlistId,
                                ),
                          child: PlaylistArtwork(
                            playlist: pl,
                            size: 200,
                            borderRadius: 14,
                            cdnPx: 800,
                          ),
                        ),
                      ),
                      if (!pl.isFavorites)
                        CupertinoButton(
                          onPressed: () => pickPlaylistCover(
                            widget.playlists,
                            widget.playlistId,
                          ),
                          child: const Text('Cambiar portada'),
                        ),
                      SizedBox(height: 16),
                      Text(
                        pl.name,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppleMusicTheme.labelPrimary(context),
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        '${pl.tracks.length} ${pl.tracks.length == 1 ? 'canción' : 'canciones'}',
                        style: TextStyle(
                          color: AppleMusicTheme.labelSecondary(context),
                          fontSize: 13.5,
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
                              onPressed: pl.tracks.isEmpty
                                  ? null
                                  : () => player.playQueue(pl.tracks),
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
                              onPressed: pl.tracks.isEmpty
                                  ? null
                                  : () => player.playQueue(
                                        pl.tracks,
                                        shuffled: true,
                                      ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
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
                      if (widget.ytmDao != null) ...[
                        SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: CupertinoButton(
                            color: AppleMusicTheme.surface(context),
                            borderRadius: BorderRadius.circular(12),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            onPressed: _addSongs,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(CupertinoIcons.add,
                                    size: 18, color: AppleMusicTheme.accent),
                                SizedBox(width: 6),
                                Text(
                                  'Agregar canciones',
                                  style: TextStyle(
                                    color: AppleMusicTheme.accent,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                      if (pl.tracks.isNotEmpty) ...[
                        SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Desliza ← en una canción para moverla',
                              style: TextStyle(
                                color: AppleMusicTheme.labelTertiary(context),
                                fontSize: 12,
                              ),
                            ),
                            CupertinoButton(
                              padding: const EdgeInsets.all(6),
                              minimumSize: Size.zero,
                              color: AppleMusicTheme.surface(context),
                              borderRadius: BorderRadius.circular(10),
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _isGridView = !_isGridView;
                                  _openSwipeTrackId = null;
                                });
                              },
                              child: Icon(
                                _isGridView
                                    ? CupertinoIcons.list_bullet
                                    : CupertinoIcons.square_grid_2x2,
                                size: 16,
                                color: AppleMusicTheme.labelPrimary(context),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (pl.tracks.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        widget.ytmDao != null
                            ? 'Toca "Agregar canciones" para buscar, o mantén presionada cualquier canción en la app.'
                            : 'Mantén presionada cualquier canción o toca "•••" para agregarla a esta playlist.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppleMusicTheme.labelSecondary(context),
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                )
              else if (_isGridView) ...[
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 14,
                      childAspectRatio: 0.76,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final t = pl.tracks[i];
                        final isCurrent = player.currentTrack?.id == t.id;
                        return GestureDetector(
                          onTap: () => player.playQueue(
                            pl.tracks,
                            startIndex: i,
                          ),
                          onLongPress: () => showTrackContextMenu(
                            context,
                            track: t,
                            playerController: player,
                            downloadController: downloads,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (_, c) => Stack(
                                    children: [
                                      ArtworkImage(
                                        thumbs: t.thumbs,
                                        size: c.maxWidth,
                                        borderRadius: 12,
                                      ),
                                      if (isCurrent)
                                        Positioned(
                                          right: 8,
                                          bottom: 8,
                                          child: Container(
                                            padding: const EdgeInsets.all(6),
                                            decoration: BoxDecoration(
                                              color: AppleMusicTheme.accent,
                                              shape: BoxShape.circle,
                                            ),
                                            child: Icon(
                                              CupertinoIcons.waveform,
                                              color: CupertinoColors.white,
                                              size: 14,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              SizedBox(height: 6),
                              Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isCurrent
                                      ? AppleMusicTheme.accent
                                      : AppleMusicTheme.labelPrimary(context),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                t.artistLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: AppleMusicTheme.labelSecondary(context),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                      childCount: pl.tracks.length,
                    ),
                  ),
                ),
                SliverToBoxAdapter(child: SizedBox(height: 140)),
              ] else ...[
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) {
                      final t = pl.tracks[i];
                      return _SwipeablePlaylistRow(
                        key: ValueKey('${pl.id}_${t.id}'),
                        isOpen: _openSwipeTrackId == t.id,
                        canMoveUp: i > 0,
                        canMoveDown: i < pl.tracks.length - 1,
                        onOpenChanged: (open) {
                          setState(() {
                            _openSwipeTrackId = open ? t.id : null;
                          });
                        },
                        onMoveUp: () {
                          HapticFeedback.selectionClick();
                          playlists.moveTrack(pl.id, i, i - 1);
                        },
                        onMoveDown: () {
                          HapticFeedback.selectionClick();
                          playlists.moveTrack(pl.id, i, i + 1);
                        },
                        onDelete: () {
                          HapticFeedback.mediumImpact();
                          setState(() => _openSwipeTrackId = null);
                          playlists.removeTrack(pl.id, t.id);
                        },
                        child: TrackTile(
                          track: t,
                          playerController: player,
                          downloadController: downloads,
                          onTap: () {
                            if (_openSwipeTrackId != null) {
                              setState(() => _openSwipeTrackId = null);
                              return;
                            }
                            player.playQueue(
                              pl.tracks,
                              startIndex: i,
                            );
                          },
                        ),
                      );
                    },
                    childCount: pl.tracks.length,
                  ),
                ),
                SliverToBoxAdapter(child: SizedBox(height: 140)),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _downloadSongs(BuildContext context) async {
    final pl = widget.playlists.byId(widget.playlistId);
    if (pl == null) return;
    final remote = pl.tracks.where((t) => !t.isLocal).toList();
    final picked = await TrackSelectionSheet.show(
      context,
      title: pl.name,
      tracks: remote,
      downloads: widget.downloads,
    );
    if (picked == null || picked.isEmpty) return;
    await widget.downloads.downloadCollection(
      id: 'playlist:${pl.id}',
      title: pl.name,
      tracks: picked,
    );
  }

  void _addSongs() {
    final ytm = widget.ytmDao;
    if (ytm == null) return;
    AddSongsSheet.show(
      context,
      playlistId: widget.playlistId,
      playlists: widget.playlists,
      downloads: widget.downloads,
      ytmDao: ytm,
    );
  }

  void _showPlaylistOptions(BuildContext context, String currentName) {
    final pl = widget.playlists.byId(widget.playlistId);
    final missing = pl == null
        ? 0
        : pl.tracks.where((t) => !widget.downloads.isDownloaded(t.id)).length;
    final job = widget.downloads.jobFor('playlist:${widget.playlistId}');
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(currentName),
        actions: [
          if (widget.ytmDao != null)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(ctx);
                _addSongs();
              },
              child: Text('Agregar canciones'),
            ),
          if (job != null)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.pop(ctx);
                widget.downloads.cancelCollection('playlist:${widget.playlistId}');
              },
              child: Text('Detener descarga (${job.finished} de ${job.total})'),
            )
          else if (missing > 0)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(ctx);
                _downloadSongs(context);
              },
              child: Text('Descargar canciones… ($missing sin descargar)'),
            ),
          if (pl != null && !pl.isFavorites) ...[
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(ctx);
                _showRenameDialog(context, currentName);
              },
              child: Text('Renombrar playlist'),
            ),
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () async {
                Navigator.pop(ctx);
              await widget.playlists.deletePlaylist(widget.playlistId);
              if (context.mounted) Navigator.of(context).pop();
              },
              child: Text('Eliminar playlist'),
            ),
          ],
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: Text('Cancelar'),
        ),
      ),
    );
  }

  void _showRenameDialog(BuildContext context, String currentName) {
    final ctrl = TextEditingController(text: currentName);
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('Renombrar playlist'),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(
            controller: ctrl,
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
            child: Text('Cancelar'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () async {
              final n = ctrl.text.trim();
              if (n.isEmpty) return;
              Navigator.pop(ctx);
              await widget.playlists.renamePlaylist(widget.playlistId, n);
            },
            child: Text('Guardar'),
          ),
        ],
      ),
    );
  }
}

/// Apple-style right-to-left swipeable playlist row revealing Subir, Bajar,
/// and Eliminar action buttons neatly tucked behind the track row.
class _SwipeablePlaylistRow extends StatefulWidget {
  final Widget child;
  final bool isOpen;
  final bool canMoveUp;
  final bool canMoveDown;
  final ValueChanged<bool> onOpenChanged;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onDelete;

  const _SwipeablePlaylistRow({
    super.key,
    required this.child,
    required this.isOpen,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onOpenChanged,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onDelete,
  });

  @override
  State<_SwipeablePlaylistRow> createState() => _SwipeablePlaylistRowState();
}

class _SwipeablePlaylistRowState extends State<_SwipeablePlaylistRow> {
  static const double _actionsWidth = 174.0;
  double _dragOffset = 0.0;
  bool _dragging = false;

  @override
  void didUpdateWidget(covariant _SwipeablePlaylistRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isOpen && oldWidget.isOpen && !_dragging) {
      _dragOffset = 0.0;
    }
  }

  double get _effectiveOffset =>
      _dragging ? _dragOffset : (widget.isOpen ? -_actionsWidth : 0.0);

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.centerRight,
      children: [
        // Background Apple-style action tray
        Positioned.fill(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _SwipeActionBtn(
                color: widget.canMoveUp
                    ? CupertinoColors.systemBlue
                    : const Color(0xFF2C2C2E),
                icon: CupertinoIcons.arrow_up,
                label: 'Subir',
                enabled: widget.canMoveUp,
                onTap: widget.canMoveUp ? widget.onMoveUp : null,
              ),
              _SwipeActionBtn(
                color: widget.canMoveDown
                    ? CupertinoColors.systemIndigo
                    : const Color(0xFF2C2C2E),
                icon: CupertinoIcons.arrow_down,
                label: 'Bajar',
                enabled: widget.canMoveDown,
                onTap: widget.canMoveDown ? widget.onMoveDown : null,
              ),
              _SwipeActionBtn(
                color: CupertinoColors.systemRed,
                icon: CupertinoIcons.trash,
                label: 'Quitar',
                enabled: true,
                onTap: widget.onDelete,
              ),
            ],
          ),
        ),
        // Foreground track row sliding smoothly left/right
        GestureDetector(
          onHorizontalDragStart: (_) {
            _dragging = true;
            _dragOffset = widget.isOpen ? -_actionsWidth : 0.0;
          },
          onHorizontalDragUpdate: (d) {
            setState(() {
              _dragOffset = (_dragOffset + d.delta.dx).clamp(-_actionsWidth, 0.0);
            });
          },
          onHorizontalDragEnd: (d) {
            final vx = d.primaryVelocity ?? 0.0;
            final shouldOpen = _dragOffset < -_actionsWidth * 0.35 || vx < -300;
            setState(() {
              _dragging = false;
              _dragOffset = shouldOpen ? -_actionsWidth : 0.0;
            });
            widget.onOpenChanged(shouldOpen);
          },
          child: AnimatedContainer(
            duration: _dragging
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            transform: Matrix4.translationValues(_effectiveOffset, 0, 0),
            color: AppleMusicTheme.bg(context),
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

class _SwipeActionBtn extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback? onTap;

  const _SwipeActionBtn({
    required this.color,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 58,
        height: double.infinity,
        color: color,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: enabled
                  ? AppleMusicTheme.labelPrimary(context)
                  : AppleMusicTheme.labelTertiary(context),
            ),
            SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: enabled
                    ? AppleMusicTheme.labelPrimary(context)
                    : AppleMusicTheme.labelTertiary(context),
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

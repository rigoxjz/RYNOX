import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';
import '../../controller/player_controller.dart';
import '../../controller/playlist_controller.dart';
import '../../dto/download_dto.dart';
import '../../dto/playlist_dto.dart';
import 'artwork_image.dart';
import 'playlist_artwork.dart';
import 'playlist_cover.dart';

// Spotify-style long press on a Library playlist or album: a sheet with its
// cover and quick actions, and deleting it together with its downloaded
// songs (not just the Library entry).

/// Actions sheet for a local playlist. [onDeleted] runs after it is deleted
/// (e.g. to leave the playlist's own page).
Future<void> showPlaylistActions(
  BuildContext context, {
  required LocalPlaylistDto playlist,
  required PlaylistController playlists,
  required DownloadController downloads,
  required PlayerController player,
  VoidCallback? onDeleted,
}) {
  HapticFeedback.mediumImpact();
  final pl = playlist;
  final tracks = pl.tracks;
  final downloaded = tracks.where((t) => downloads.isDownloaded(t.id)).length;
  final subtitle = tracks.isEmpty
      ? 'Sin canciones'
      : '${_songs(tracks.length)}'
            '${downloaded > 0 ? ' · $downloaded descargadas' : ''}';
  return _showSheet(
    context,
    artwork: PlaylistArtwork(playlist: pl, size: 56, borderRadius: 8),
    title: pl.name,
    subtitle: subtitle,
    actions: [
      if (tracks.isNotEmpty) ...[
        _SheetAction(
          icon: CupertinoIcons.play_fill,
          label: 'Reproducir',
          onTap: () => player.playQueue(tracks),
        ),
        _SheetAction(
          icon: CupertinoIcons.shuffle,
          label: 'Aleatorio',
          onTap: () => player.playQueue(tracks, shuffled: true),
        ),
      ],
      if (!pl.isFavorites) ...[
        _SheetAction(
          icon: CupertinoIcons.pencil,
          label: 'Renombrar',
          onTap: () => _renamePlaylist(context, pl, playlists),
        ),
        _SheetAction(
          icon: CupertinoIcons.photo,
          label: 'Cambiar portada',
          onTap: () => pickPlaylistCover(playlists, pl.id),
        ),
        if (pl.coverData != null)
          _SheetAction(
            icon: CupertinoIcons.arrow_uturn_left,
            label: 'Quitar portada',
            onTap: () => playlists.setCover(pl.id, null),
          ),
        _SheetAction(
          icon: CupertinoIcons.trash,
          label: 'Eliminar playlist',
          destructive: true,
          onTap: () async {
            final deleted = await confirmDeletePlaylist(
              context,
              playlist: pl,
              playlists: playlists,
              downloads: downloads,
            );
            if (deleted) onDeleted?.call();
          },
        ),
      ],
    ],
  );
}

/// Actions sheet for a downloaded album (grouped from downloads).
Future<void> showAlbumActions(
  BuildContext context, {
  required String name,
  required List<DownloadEntryDto> entries,
  required DownloadController downloads,
  required PlayerController player,
  PlaylistController? playlists,
  VoidCallback? onDeleted,
}) {
  HapticFeedback.mediumImpact();
  final first = entries.first;
  final tracks = entries.map((e) => e.track).toList();
  final artist = first.track.artistLine;
  return _showSheet(
    context,
    artwork: ArtworkImage(
      thumbs: first.track.thumbs,
      localCoverPath: first.coverPath,
      size: 56,
      borderRadius: 8,
    ),
    title: name,
    subtitle: [
      if (artist.isNotEmpty) artist,
      _songs(entries.length),
    ].join(' · '),
    actions: [
      _SheetAction(
        icon: CupertinoIcons.play_fill,
        label: 'Reproducir',
        onTap: () => player.playQueue(tracks),
      ),
      _SheetAction(
        icon: CupertinoIcons.shuffle,
        label: 'Aleatorio',
        onTap: () => player.playQueue(tracks, shuffled: true),
      ),
      _SheetAction(
        icon: CupertinoIcons.trash,
        label: 'Eliminar álbum',
        destructive: true,
        onTap: () async {
          final deleted = await confirmDeleteAlbum(
            context,
            name: name,
            entries: entries,
            downloads: downloads,
            playlists: playlists,
          );
          if (deleted) onDeleted?.call();
        },
      ),
    ],
  );
}

/// Asks before deleting [playlist]. "Eliminar todo" also deletes its
/// downloaded songs, except those that are in another playlist (or in
/// Favoritos), so nothing else loses its offline copy. Returns true when the
/// playlist was deleted.
Future<bool> confirmDeletePlaylist(
  BuildContext context, {
  required LocalPlaylistDto playlist,
  required PlaylistController playlists,
  required DownloadController downloads,
}) async {
  if (playlist.isFavorites) return false;
  final inOthers = <String>{
    for (final p in playlists.playlists)
      if (p.id != playlist.id) ...p.tracks.map((t) => t.id),
  };
  final downloaded = playlist.tracks
      .where((t) => !t.isLocal && downloads.isDownloaded(t.id))
      .map((t) => t.id)
      .toSet();
  final toDelete = downloaded.where((id) => !inOthers.contains(id)).toList();
  final kept = downloaded.length - toDelete.length;

  final String message;
  if (toDelete.isEmpty && kept == 0) {
    message = 'Se quitará de tu Biblioteca.';
  } else {
    message = [
      if (toDelete.isNotEmpty)
        'Se borrarán la playlist y ${toDelete.length == 1 ? 'su canción descargada' : 'sus ${toDelete.length} canciones descargadas'} del teléfono.',
      if (kept > 0)
        '${kept == 1 ? '1 canción se conserva porque está' : '$kept canciones se conservan porque están'} en otras playlists o en Favoritos.',
    ].join('\n\n');
  }

  final choice = await showCupertinoDialog<_DeleteChoice>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text('¿Eliminar "${playlist.name}"?'),
      content: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(message),
      ),
      actions: [
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(ctx, _DeleteChoice.everything),
          child: Text(toDelete.isEmpty ? 'Eliminar' : 'Eliminar todo'),
        ),
        if (toDelete.isNotEmpty)
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, _DeleteChoice.listOnly),
            child: const Text('Conservar canciones'),
          ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ],
    ),
  );
  if (choice == null) return false;

  // Stop a download of this playlist still in progress.
  downloads.cancelCollection('playlist:${playlist.id}');
  final source = playlist.sourceId;
  if (source != null) downloads.cancelCollection(source);

  await playlists.deletePlaylist(playlist.id);
  var removed = 0;
  if (choice == _DeleteChoice.everything && toDelete.isNotEmpty) {
    removed = await downloads.deleteDownloads(toDelete);
  }
  if (context.mounted) {
    HapticFeedback.mediumImpact();
    showLibraryToast(
      context,
      removed > 0
          ? 'Playlist eliminada · ${_songs(removed)} borradas'
          : 'Playlist eliminada',
    );
  }
  return true;
}

/// Asks before deleting every downloaded song of an album.
Future<bool> confirmDeleteAlbum(
  BuildContext context, {
  required String name,
  required List<DownloadEntryDto> entries,
  required DownloadController downloads,
  PlaylistController? playlists,
}) async {
  final inPlaylists = <String>{
    for (final p in playlists?.playlists ?? const <LocalPlaylistDto>[])
      ...p.tracks.map((t) => t.id),
  };
  final shared = entries.where((e) => inPlaylists.contains(e.videoId)).length;
  final ok = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text('¿Eliminar "$name"?'),
      content: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          'Se borrarán ${entries.length == 1 ? 'su canción descargada' : 'sus ${entries.length} canciones descargadas'} del teléfono.'
          '${shared > 0 ? '\n\n${shared == 1 ? '1 está' : '$shared están'} en tus playlists: ${shared == 1 ? 'seguirá' : 'seguirán'} ahí, pero sin descargar.' : ''}',
        ),
      ),
      actions: [
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancelar'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  final removed = await downloads.deleteDownloads(
    entries.map((e) => e.videoId),
  );
  if (context.mounted) {
    HapticFeedback.mediumImpact();
    showLibraryToast(context, 'Álbum eliminado · ${_songs(removed)} borradas');
  }
  return true;
}

enum _DeleteChoice { everything, listOnly }

String _songs(int n) => n == 1 ? '1 canción' : '$n canciones';

void _renamePlaylist(
  BuildContext context,
  LocalPlaylistDto pl,
  PlaylistController playlists,
) {
  final ctrl = TextEditingController(text: pl.name);
  showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('Renombrar playlist'),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: AppleMusicTheme.labelPrimary(context)),
          decoration: BoxDecoration(
            color: AppleMusicTheme.surfaceElevated(context),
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
          onPressed: () {
            final name = ctrl.text.trim();
            if (name.isEmpty) return;
            Navigator.pop(ctx);
            playlists.renamePlaylist(pl.id, name);
          },
          child: const Text('Guardar'),
        ),
      ],
    ),
  );
}

// ------------------------------------------------------------------ Sheet

class _SheetAction {
  final IconData icon;
  final String label;
  final bool destructive;
  final VoidCallback onTap;

  const _SheetAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });
}

Future<void> _showSheet(
  BuildContext context, {
  required Widget artwork,
  required String title,
  required String subtitle,
  required List<_SheetAction> actions,
}) {
  return showCupertinoModalPopup<void>(
    context: context,
    builder: (ctx) {
      final primary = AppleMusicTheme.labelPrimary(ctx);
      final secondary = AppleMusicTheme.labelSecondary(ctx);
      return SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          decoration: BoxDecoration(
            color: AppleMusicTheme.isDark(ctx)
                ? const Color(0xFF1E1E21)
                : CupertinoColors.white,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppleMusicTheme.labelTertiary(ctx),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Row(
                  children: [
                    artwork,
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: primary,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: secondary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w400,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Container(height: 0.5, color: AppleMusicTheme.separator(ctx)),
              for (final a in actions)
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 15,
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    a.onTap();
                  },
                  child: Row(
                    children: [
                      Icon(
                        a.icon,
                        size: 22,
                        color: a.destructive
                            ? CupertinoColors.systemRed
                            : primary,
                      ),
                      const SizedBox(width: 16),
                      Text(
                        a.label,
                        style: TextStyle(
                          color: a.destructive
                              ? CupertinoColors.systemRed
                              : primary,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
            ],
          ),
        ),
      );
    },
  );
}

// ------------------------------------------------------------------ Toast

/// Small pill at the bottom confirming a Library change.
void showLibraryToast(BuildContext context, String text) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _Toast(text: text, onDone: () => entry.remove()),
  );
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  final String text;
  final VoidCallback onDone;

  const _Toast({required this.text, required this.onDone});

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    await _c.forward();
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    if (!mounted) return;
    await _c.reverse();
    widget.onDone();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom + 130;
    return Positioned(
      left: 24,
      right: 24,
      bottom: bottom,
      child: IgnorePointer(
        child: FadeTransition(
          opacity: _c,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, 0.4),
              end: Offset.zero,
            ).animate(CurvedAnimation(parent: _c, curve: Curves.easeOutCubic)),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xF2303034),
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: const [
                    BoxShadow(color: Color(0x55000000), blurRadius: 16),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      CupertinoIcons.checkmark_circle_fill,
                      color: CupertinoColors.systemGreen,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        widget.text,
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

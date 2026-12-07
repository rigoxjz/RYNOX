import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/collection_controller.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../dao/ytm_dao.dart';
import '../dto/track_dto.dart';
import 'widgets/track_selection_sheet.dart';
import 'widgets/download_indicator.dart' show DownloadProgressRing;
import 'widgets/artwork_image.dart';
import 'widgets/track_tile.dart';

/// Apple Music-style Album / Playlist detail page.
class CollectionView extends StatefulWidget {
  final String browseId;
  final bool isAlbum;
  final String initialTitle;
  final YtmDao ytmDao;
  final PlayerController player;
  final DownloadController downloads;

  const CollectionView({
    super.key,
    required this.browseId,
    required this.isAlbum,
    required this.initialTitle,
    required this.ytmDao,
    required this.player,
    required this.downloads,
  });

  @override
  State<CollectionView> createState() => _CollectionViewState();
}

class _CollectionViewState extends State<CollectionView> {
  late final CollectionController _controller;

  @override
  void initState() {
    super.initState();
    _controller = CollectionController(widget.ytmDao)
      ..loadCollection(widget.browseId, isAlbum: widget.isAlbum);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _titleOf(CollectionDto col) =>
      col.title.isNotEmpty ? col.title : widget.initialTitle;

  /// Downloads every song. A playlist is also saved as a playlist in the
  /// Library (with its name, cover and order); albums are grouped there by
  /// album automatically.
  Future<void> _downloadAll(CollectionDto col) async {
    HapticFeedback.mediumImpact();
    // Let the user pick which songs to download.
    final picked = await TrackSelectionSheet.show(
      context,
      title: _titleOf(col),
      tracks: col.tracks,
      downloads: widget.downloads,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    if (!col.isAlbum) {
      // The library copy keeps the chosen songs plus the ones already saved.
      final keep = picked.map((t) => t.id).toSet();
      final playlists = PlaylistScope.maybeOf(context);
      await playlists?.saveDownloadedCollection(
        sourceId: widget.browseId,
        name: _titleOf(col),
        thumbs: col.thumbs,
        tracks: col.tracks
            .where((t) => keep.contains(t.id) || widget.downloads.isDownloaded(t.id))
            .toList(),
      );
    }
    await widget.downloads.downloadCollection(
      id: widget.browseId,
      title: _titleOf(col),
      tracks: picked,
    );
  }

  /// Saves (or refreshes) the playlist in the Library without downloading.
  Future<void> _saveToLibrary(CollectionDto col) async {
    final playlists = PlaylistScope.maybeOf(context);
    if (playlists == null) return;
    HapticFeedback.mediumImpact();
    final existed = playlists.bySource(widget.browseId) != null;
    await playlists.saveDownloadedCollection(
      sourceId: widget.browseId,
      name: _titleOf(col),
      thumbs: col.thumbs,
      tracks: col.tracks,
    );
    if (!mounted) return;
    await showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(existed ? 'Playlist actualizada' : 'Guardada en tu Biblioteca'),
        content: Text(
            '"${_titleOf(col)}" con ${col.tracks.length} canciones está en '
            'Biblioteca › Playlists. Puedes descargarla cuando quieras.'),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final job = widget.downloads.jobFor(widget.browseId);
    if (job == null) return;
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text('Descargando ${job.finished} de ${job.total}'),
        message: const Text('Las canciones que ya se descargaron se quedan en tu Biblioteca.'),
        actions: [
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(ctx).pop();
              widget.downloads.cancelCollection(widget.browseId);
            },
            child: const Text('Detener descarga'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Seguir descargando'),
        ),
      ),
    );
  }

  void _showSaved(BuildContext context, CollectionDto col) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(col.isAlbum ? 'Álbum descargado' : 'Playlist descargada'),
        content: Text(
          col.isAlbum
              ? 'Lo encuentras en Biblioteca › Álbumes descargados.'
              : 'La encuentras en Biblioteca › Playlists como "${_titleOf(col)}".',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(
          widget.initialTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: ListenableBuilder(
          listenable: Listenable.merge([_controller, widget.downloads]),
          builder: (context, _) {
            final col = _controller.collection;
            if (col == null || col.tracks.isEmpty) return const SizedBox.shrink();
            return _DownloadCollectionButton(
              job: widget.downloads.jobFor(widget.browseId),
              allDownloaded: widget.downloads.allDownloaded(col.tracks),
              onDownload: () => _downloadAll(col),
              onCancel: () => _confirmCancel(context),
              onDone: () => _showSaved(context, col),
            );
          },
        ),
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([_controller, widget.player, widget.downloads]),
        builder: (context, _) {
          if (_controller.loading) {
            return Center(child: CupertinoActivityIndicator(radius: 14));
          }
          if (_controller.error != null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _controller.error!,
                      style: TextStyle(color: AppleMusicTheme.labelSecondary(context)),
                      textAlign: TextAlign.center,
                    ),
                    SizedBox(height: 12),
                    CupertinoButton.filled(
                      onPressed: () => _controller.loadCollection(
                        widget.browseId,
                        isAlbum: widget.isAlbum,
                      ),
                      child: Text('Reintentar'),
                    ),
                  ],
                ),
              ),
            );
          }

          final col = _controller.collection;
          if (col == null) return const SizedBox.shrink();

          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 100, 24, 18),
                  child: Column(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x66000000),
                              blurRadius: 24,
                              offset: Offset(0, 12),
                            ),
                          ],
                        ),
                        child: ArtworkImage(
                          thumbs: col.thumbs,
                          size: 230,
                          borderRadius: 12,
                          cdnPx: 800,
                        ),
                      ),
                      SizedBox(height: 18),
                      Text(
                        col.title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppleMusicTheme.labelPrimary(context),
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                        ),
                      ),
                      if (col.artists.isNotEmpty) ...[
                        SizedBox(height: 4),
                        Text(
                          col.artists.map((a) => a.name).join(', '),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppleMusicTheme.accent,
                            fontSize: 17,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      if (col.subtitle.isNotEmpty) ...[
                        SizedBox(height: 4),
                        Text(
                          col.subtitle,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppleMusicTheme.labelSecondary(context),
                            fontSize: 13,
                          ),
                        ),
                      ],
                      _CollectionDownloadBanner(
                        job: widget.downloads.jobFor(widget.browseId),
                        allDownloaded: widget.downloads.allDownloaded(col.tracks),
                        isAlbum: col.isAlbum,
                      ),
                      SizedBox(height: 18),
                      // Apple Music Play / Shuffle pill buttons
                      Row(
                        children: [
                          Expanded(
                            child: CupertinoButton(
                              color: AppleMusicTheme.surface(context),
                              borderRadius: BorderRadius.circular(12),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              onPressed: col.tracks.isEmpty
                                  ? null
                                  : () => widget.player.playQueue(
                                        col.tracks,
                                        collection: ActiveCollectionContext(
                                          browseId: widget.browseId,
                                          isAlbum: widget.isAlbum,
                                          title: col.title.isNotEmpty
                                              ? col.title
                                              : widget.initialTitle,
                                        ),
                                      ),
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
                              onPressed: col.tracks.isEmpty
                                  ? null
                                  : () => widget.player.playQueue(
                                        col.tracks,
                                        shuffled: true,
                                        collection: ActiveCollectionContext(
                                          browseId: widget.browseId,
                                          isAlbum: widget.isAlbum,
                                          title: col.title.isNotEmpty
                                              ? col.title
                                              : widget.initialTitle,
                                        ),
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
                      if (!col.isAlbum && col.tracks.isNotEmpty)
                        _SaveToLibraryButton(
                          browseId: widget.browseId,
                          onSave: () => _saveToLibrary(col),
                        ),
                    ],
                  ),
                ),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final t = col.tracks[index];
                    return TrackTile(
                      track: t,
                      trackNumber: col.isAlbum ? index + 1 : null,
                      playerController: widget.player,
                      downloadController: widget.downloads,
                      onTap: () => widget.player.playQueue(
                        col.tracks,
                        startIndex: index,
                        collection: ActiveCollectionContext(
                          browseId: widget.browseId,
                          isAlbum: widget.isAlbum,
                          title: col.title.isNotEmpty
                              ? col.title
                              : widget.initialTitle,
                        ),
                      ),
                    );
                  },
                  childCount: col.tracks.length,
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


/// Nav-bar button: download → progress ring (tap to stop) → checkmark.
class _DownloadCollectionButton extends StatelessWidget {
  final CollectionDownloadJob? job;
  final bool allDownloaded;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onDone;

  const _DownloadCollectionButton({
    required this.job,
    required this.allDownloaded,
    required this.onDownload,
    required this.onCancel,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    final Widget icon;
    final VoidCallback onTap;
    final String label;
    if (job != null) {
      icon = DownloadProgressRing(
        key: const ValueKey('ring'),
        progress: job!.progress,
        size: 24,
        stopping: job!.cancelled,
      );
      onTap = onCancel;
      label = 'Descargando ${job!.finished} de ${job!.total}. Toca para detener';
    } else if (allDownloaded) {
      icon = const Icon(
        CupertinoIcons.checkmark_circle_fill,
        key: ValueKey('done'),
        size: 24,
        color: AppleMusicTheme.accent,
      );
      onTap = onDone;
      label = 'Descargada';
    } else {
      icon = const Icon(
        CupertinoIcons.arrow_down_circle,
        key: ValueKey('idle'),
        size: 24,
      );
      onTap = onDownload;
      label = 'Descargar todo';
    }
    return Semantics(
      button: true,
      label: label,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: onTap,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 450),
          transitionBuilder: (c, anim) => ScaleTransition(
            scale: CurvedAnimation(parent: anim, curve: Curves.elasticOut, reverseCurve: Curves.easeIn),
            child: FadeTransition(opacity: anim, child: c),
          ),
          child: icon,
        ),
      ),
    );
  }
}

/// "Descargando 3 de 20" with a progress bar while the collection downloads,
/// and a quiet "Descargada" line once everything is on the phone.
class _CollectionDownloadBanner extends StatelessWidget {
  final CollectionDownloadJob? job;
  final bool allDownloaded;
  final bool isAlbum;

  const _CollectionDownloadBanner({
    required this.job,
    required this.allDownloaded,
    required this.isAlbum,
  });

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (job != null) {
      final j = job!;
      child = Padding(
        key: const ValueKey('job'),
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                DownloadProgressRing(progress: j.progress, size: 16, stopping: j.cancelled),
                const SizedBox(width: 8),
                Text(
                  j.cancelled
                      ? 'Deteniendo…'
                      : 'Descargando ${j.finished + (j.finished < j.total ? 1 : 0)} de ${j.total}',
                  style: TextStyle(
                    color: AppleMusicTheme.labelSecondary(context),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 4,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: j.progress),
                  duration: const Duration(milliseconds: 400),
                  curve: Curves.easeOut,
                  builder: (context, v, _) => Stack(
                    children: [
                      Container(color: AppleMusicTheme.surfaceElevated(context)),
                      FractionallySizedBox(
                        widthFactor: v.clamp(0.0, 1.0),
                        child: Container(color: AppleMusicTheme.accent),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (j.failed > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${j.failed} no se pudieron descargar',
                  style: const TextStyle(color: CupertinoColors.systemRed, fontSize: 12),
                ),
              ),
          ],
        ),
      );
    } else if (allDownloaded) {
      child = Padding(
        key: const ValueKey('done'),
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(CupertinoIcons.arrow_down_circle_fill, size: 15, color: AppleMusicTheme.accent),
            const SizedBox(width: 6),
            Text(
              isAlbum ? 'Álbum descargado' : 'Guardada en tu Biblioteca',
              style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 13),
            ),
          ],
        ),
      );
    } else {
      child = const SizedBox.shrink(key: ValueKey('none'));
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      child: AnimatedSwitcher(duration: const Duration(milliseconds: 280), child: child),
    );
  }
}


/// "Guardar en Biblioteca" for a YouTube Music playlist; once saved it offers
/// to refresh the library copy with the current songs.
class _SaveToLibraryButton extends StatelessWidget {
  final String browseId;
  final VoidCallback onSave;

  const _SaveToLibraryButton({required this.browseId, required this.onSave});

  @override
  Widget build(BuildContext context) {
    final playlists = PlaylistScope.maybeOf(context);
    if (playlists == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: playlists,
      builder: (context, _) {
        final saved = playlists.bySource(browseId) != null;
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: SizedBox(
            width: double.infinity,
            child: CupertinoButton(
              color: AppleMusicTheme.surface(context),
              borderRadius: BorderRadius.circular(12),
              padding: const EdgeInsets.symmetric(vertical: 12),
              onPressed: onSave,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    saved ? CupertinoIcons.arrow_clockwise : CupertinoIcons.add,
                    size: 18,
                    color: AppleMusicTheme.accent,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    saved ? 'En tu Biblioteca · Actualizar' : 'Guardar en Biblioteca',
                    style: const TextStyle(
                      color: AppleMusicTheme.accent,
                      fontWeight: FontWeight.w600,
                      fontSize: 15.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

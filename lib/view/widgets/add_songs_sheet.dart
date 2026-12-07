import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';
import '../../controller/playlist_controller.dart';
import '../../dao/ytm_dao.dart';
import '../../dto/track_dto.dart';
import 'artwork_image.dart';

/// Search YouTube Music (or pick from downloads) and add songs straight into
/// a playlist without leaving it.
class AddSongsSheet extends StatefulWidget {
  final String playlistId;
  final PlaylistController playlists;
  final DownloadController downloads;
  final YtmDao ytmDao;

  const AddSongsSheet({
    super.key,
    required this.playlistId,
    required this.playlists,
    required this.downloads,
    required this.ytmDao,
  });

  static Future<void> show(
    BuildContext context, {
    required String playlistId,
    required PlaylistController playlists,
    required DownloadController downloads,
    required YtmDao ytmDao,
  }) {
    return Navigator.of(context).push(
      CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => AddSongsSheet(
          playlistId: playlistId,
          playlists: playlists,
          downloads: downloads,
          ytmDao: ytmDao,
        ),
      ),
    );
  }

  @override
  State<AddSongsSheet> createState() => _AddSongsSheetState();
}

class _AddSongsSheetState extends State<AddSongsSheet> {
  final _query = TextEditingController();
  Timer? _debounce;
  int _round = 0;
  bool _searching = false;
  String? _error;
  List<TrackDto>? _results;
  int _added = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    if (text.trim().isEmpty) {
      _round++;
      setState(() {
        _results = null;
        _searching = false;
        _error = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(text));
  }

  Future<void> _search(String text) async {
    final q = text.trim();
    if (q.isEmpty) return;
    final round = ++_round;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final found = await widget.ytmDao.searchTracks(q);
      if (!mounted || round != _round) return;
      setState(() {
        _results = found;
        _searching = false;
      });
    } catch (_) {
      if (!mounted || round != _round) return;
      setState(() {
        _searching = false;
        _error = 'No se pudo buscar. Revisa tu conexión.';
      });
    }
  }

  Future<void> _toggle(TrackDto t, bool inPlaylist) async {
    HapticFeedback.selectionClick();
    if (inPlaylist) {
      await widget.playlists.removeTrack(widget.playlistId, t.id);
      if (mounted && _added > 0) setState(() => _added--);
    } else {
      final ok = await widget.playlists.addTrack(widget.playlistId, t);
      if (ok && mounted) setState(() => _added++);
    }
  }

  @override
  Widget build(BuildContext context) {
    final secondary = AppleMusicTheme.labelSecondary(context);
    final downloaded = widget.downloads.downloads.map((e) => e.track).toList();
    final showingDownloads = _results == null;
    final list = _results ?? downloaded;

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('Agregar canciones'),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            _added > 0 ? 'Listo ($_added)' : 'Listo',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: CupertinoSearchTextField(
                controller: _query,
                autofocus: true,
                placeholder: 'Canciones o artistas',
                onChanged: _onChanged,
                onSubmitted: _search,
              ),
            ),
            if (_searching)
              const Padding(
                padding: EdgeInsets.all(16),
                child: CupertinoActivityIndicator(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_error!, style: TextStyle(color: secondary)),
              ),
            if (showingDownloads && downloaded.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'TUS DESCARGAS',
                    style: TextStyle(
                      color: secondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ),
            if (showingDownloads && downloaded.isEmpty)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'Busca una canción y toca ＋ para agregarla.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: secondary, fontSize: 14),
                ),
              ),
            if (!showingDownloads && list.isEmpty && !_searching)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text('Sin resultados',
                    style: TextStyle(color: secondary, fontSize: 14)),
              ),
            Expanded(
              child: ListenableBuilder(
                listenable: widget.playlists,
                builder: (context, _) {
                  final ids = widget.playlists
                          .byId(widget.playlistId)
                          ?.tracks
                          .map((t) => t.id)
                          .toSet() ??
                      const <String>{};
                  return ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.only(bottom: 40),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final t = list[i];
                      return _Row(
                        track: t,
                        inPlaylist: ids.contains(t.id),
                        onToggle: () => _toggle(t, ids.contains(t.id)),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  final TrackDto track;
  final bool inPlaylist;
  final VoidCallback onToggle;

  const _Row({
    required this.track,
    required this.inPlaylist,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        child: Row(
          children: [
            ArtworkImage(thumbs: track.thumbs, size: 48, borderRadius: 6),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    track.artistLine,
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
            Icon(
              inPlaylist
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.add_circled,
              size: 26,
              color: AppleMusicTheme.accent,
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/local_music_controller.dart';
import '../controller/player_controller.dart';
import 'widgets/track_tile.dart';

/// "Música local": plays the songs already saved on the phone, from the
/// folders the user picks.
class LocalMusicView extends StatefulWidget {
  final PlayerController player;
  final DownloadController downloads;

  const LocalMusicView({super.key, required this.player, required this.downloads});

  @override
  State<LocalMusicView> createState() => _LocalMusicViewState();
}

class _LocalMusicViewState extends State<LocalMusicView> {
  final LocalMusicController _ctrl = LocalMusicController.instance;
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _ctrl.init();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _addFolder() async {
    final added = await _ctrl.addFolder();
    if (added) HapticFeedback.mediumImpact();
  }

  static String _shortPath(String path) => path == LocalMusicController.wholePhone
      ? 'todo el teléfono'
      : path.replaceFirst(RegExp(r'^/storage/emulated/0/?'), 'Teléfono/');

  Future<void> _addWholePhone() async {
    final added = await _ctrl.addWholePhone();
    if (added) HapticFeedback.mediumImpact();
  }

  void _showOptions() {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Música local'),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _addFolder();
            },
            child: const Text('Agregar carpeta'),
          ),
          if (!_ctrl.folders.contains(LocalMusicController.wholePhone))
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(ctx);
                _addWholePhone();
              },
              child: const Text('Usar toda la música del teléfono'),
            ),
          if (_ctrl.folders.isNotEmpty)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(ctx);
                _ctrl.rescan();
              },
              child: const Text('Buscar canciones nuevas'),
            ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _showSort();
            },
            child: const Text('Ordenar'),
          ),
          for (final f in _ctrl.folders)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.pop(ctx);
                _ctrl.removeFolder(f);
              },
              child: Text('Quitar ${_shortPath(f)}', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ),
    );
  }

  void _showSort() {
    const labels = {
      LocalMusicSort.title: 'Título',
      LocalMusicSort.artist: 'Artista',
      LocalMusicSort.album: 'Álbum',
    };
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Ordenar por'),
        actions: [
          for (final e in labels.entries)
            CupertinoActionSheetAction(
              isDefaultAction: _ctrl.sort == e.key,
              onPressed: () {
                Navigator.pop(ctx);
                _ctrl.setSort(e.key);
              },
              child: Text(e.value),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: const Text('Música local'),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: _showOptions,
          child: const Icon(CupertinoIcons.ellipsis_circle, size: 22),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([_ctrl, widget.player, widget.downloads]),
          builder: (context, _) {
            if (!_ctrl.loaded) {
              return const Center(child: CupertinoActivityIndicator(radius: 14));
            }
            if (_ctrl.folders.isEmpty) return _empty(context);
            final tracks = _ctrl.filter(_query);
            return CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(child: _header(context, tracks.length)),
                if (_ctrl.tracks.isEmpty && !_ctrl.scanning)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        'No encontramos canciones en esas carpetas. Agrega otra carpeta '
                        'o toca "Buscar canciones nuevas".',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 14),
                      ),
                    ),
                  ),
                SliverList.builder(
                  itemCount: tracks.length,
                  itemBuilder: (context, i) => TrackTile(
                    track: tracks[i],
                    playerController: widget.player,
                    downloadController: widget.downloads,
                    showDownloadedMark: false,
                    onTap: () => widget.player.playTrack(tracks[i], contextQueue: tracks),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 140)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _header(BuildContext context, int shown) {
    final all = _ctrl.tracks;
    final secondary = TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 13);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CupertinoSearchTextField(
            controller: _search,
            placeholder: 'Buscar en tu música',
            onChanged: (q) => setState(() => _query = q),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  [
                    _query.isEmpty ? '${all.length} canciones' : '$shown de ${all.length} canciones',
                    '${_ctrl.folders.length} ${_ctrl.folders.length == 1 ? 'carpeta' : 'carpetas'}',
                  ].join(' · '),
                  style: secondary,
                ),
              ),
              if (_ctrl.scanning) ...[
                const CupertinoActivityIndicator(radius: 7),
                const SizedBox(width: 6),
                Text('Buscando canciones…', style: secondary),
              ],
            ],
          ),
          if (_ctrl.error != null) ...[
            const SizedBox(height: 6),
            Text(_ctrl.error!, style: secondary.copyWith(color: AppleMusicTheme.accent)),
          ],
          if (all.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _bigButton(context, CupertinoIcons.play_fill, 'Reproducir',
                      () => widget.player.playQueue(_ctrl.filter(_query))),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _bigButton(context, CupertinoIcons.shuffle, 'Aleatorio',
                      () => widget.player.playQueue(_ctrl.filter(_query), shuffled: true)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _bigButton(BuildContext context, IconData icon, String label, VoidCallback onPressed) {
    return CupertinoButton(
      color: AppleMusicTheme.surface(context),
      borderRadius: BorderRadius.circular(12),
      padding: const EdgeInsets.symmetric(vertical: 12),
      onPressed: onPressed,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: AppleMusicTheme.accent),
          const SizedBox(width: 8),
          Text(label,
              style: const TextStyle(
                color: AppleMusicTheme.accent,
                fontWeight: FontWeight.w600,
                fontSize: 15.5,
              )),
        ],
      ),
    );
  }

  Widget _empty(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: AppleMusicTheme.accentSoft,
                borderRadius: BorderRadius.circular(22),
              ),
              child: const Icon(CupertinoIcons.folder_fill, size: 40, color: AppleMusicTheme.accent),
            ),
            const SizedBox(height: 18),
            Text(
              'Tu música, en Apolo',
              style: TextStyle(
                color: AppleMusicTheme.labelPrimary(context),
                fontSize: 21,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Elige la carpeta donde guardas tus canciones (MP3, M4A, FLAC…) y '
              'escúchalas aquí con letras, cola y playlists.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 14.5, height: 1.4),
            ),
            if (_ctrl.error != null) ...[
              const SizedBox(height: 10),
              Text(_ctrl.error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppleMusicTheme.accent, fontSize: 13)),
            ],
            const SizedBox(height: 20),
            CupertinoButton.filled(
              onPressed: _addFolder,
              child: const Text('Elegir carpeta'),
            ),
            const SizedBox(height: 8),
            CupertinoButton(
              onPressed: _addWholePhone,
              child: const Text('Usar toda la música del teléfono'),
            ),
          ],
        ),
      ),
    );
  }
}

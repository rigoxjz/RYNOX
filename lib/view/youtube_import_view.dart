import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../dao/youtube_link.dart';
import '../dao/ytm_dao.dart';
import '../dto/track_dto.dart';
import 'local_playlist_view.dart';
import 'widgets/artwork_image.dart';
import 'widgets/track_tile.dart';

/// "Importar de YouTube": paste a playlist, a Mix or a song link. A playlist
/// or Mix is read as is; a single song becomes its Mix. The result can be
/// played, saved to the Library or saved and downloaded.
class YoutubeImportView extends StatefulWidget {
  final YtmDao ytmDao;
  final PlaylistController playlists;
  final PlayerController player;
  final DownloadController downloads;

  /// Link to start with; when null the clipboard is checked on open.
  final String? initialLink;

  const YoutubeImportView({
    super.key,
    required this.ytmDao,
    required this.playlists,
    required this.player,
    required this.downloads,
    this.initialLink,
  });

  @override
  State<YoutubeImportView> createState() => _YoutubeImportViewState();
}

class _Imported {
  final String sourceId;
  final String title;
  final String subtitle;
  final List<ThumbDto> thumbs;
  final List<TrackDto> tracks;
  final bool isMix;

  const _Imported({
    required this.sourceId,
    required this.title,
    required this.subtitle,
    required this.thumbs,
    required this.tracks,
    required this.isMix,
  });
}

class _YoutubeImportViewState extends State<YoutubeImportView> {
  final TextEditingController _link = TextEditingController();
  bool _loading = false;
  bool _saving = false;
  String? _error;
  _Imported? _result;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialLink?.trim();
    if (initial != null && initial.isNotEmpty) {
      _link.text = initial;
      WidgetsBinding.instance.addPostFrameCallback((_) => _start());
    } else {
      unawaited(_prefillFromClipboard());
    }
  }

  @override
  void dispose() {
    _generation++;
    _link.dispose();
    super.dispose();
  }

  Future<void> _prefillFromClipboard() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (!mounted || _link.text.isNotEmpty || !YoutubeLink.isYoutubeLink(text)) return;
    _link.text = text;
    _start();
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _link.text = text;
    if (YoutubeLink.isYoutubeLink(text)) _start();
  }

  Future<void> _start() async {
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    final text = _link.text.trim();
    final gen = ++_generation;

    String? fail;
    if (text.isEmpty) {
      fail = 'Pega el link de una playlist, un Mix o una canción de YouTube.';
    } else if (!YoutubeLink.isYoutubeLink(text)) {
      fail = text.contains('spotify') || text.contains('music.apple.com')
          ? 'Ese link no es de YouTube. Usa "Importar de Spotify" o "Importar de Apple Music" en Biblioteca.'
          : 'Ese no parece un link de YouTube o YouTube Music.';
    } else if (YoutubeLink.isPrivateList(text)) {
      fail = '"Me gusta" y "Ver más tarde" solo los ves con tu cuenta. En YouTube '
          'Music, agrega esas canciones a una playlist pública o no listada y '
          'comparte el link de esa playlist.';
    }
    if (fail != null) {
      setState(() {
        _error = fail;
        _result = null;
        _loading = false;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _result = null;
    });

    _Imported? result;
    String? error;
    try {
      result = await _resolve(text);
      if (result == null) {
        error = 'No encontramos una playlist, Mix o canción en ese link.';
      } else if (result.tracks.isEmpty) {
        result = null;
        error = 'No pudimos leer canciones. Revisa que la playlist sea pública '
            'o no listada (las privadas no se pueden abrir).';
      }
    } catch (_) {
      error = 'No hay conexión o YouTube no respondió. Intenta de nuevo.';
    }
    if (!mounted || gen != _generation) return;
    setState(() {
      _loading = false;
      _result = result;
      _error = error;
    });
  }

  Future<_Imported?> _resolve(String text) async {
    final listId = YoutubeLink.playlistId(text);
    if (listId != null) {
      final col = await widget.ytmDao.fetchCollection('VL$listId', isAlbum: false);
      return _Imported(
        sourceId: 'VL$listId', // same id as "Guardar" from the playlist page
        title: col.title.isNotEmpty ? col.title : 'Playlist de YouTube',
        subtitle: col.subtitle,
        thumbs: col.thumbs,
        tracks: col.tracks,
        isMix: false,
      );
    }

    // A Mix (`list=RD…`) or a single song (YouTube shares Mixes as the song
    // link): both are read as the song's Mix.
    final videoId = YoutubeLink.videoId(text);
    final mixId = YoutubeLink.mixId(text) ?? (videoId != null ? 'RD$videoId' : null);
    if (mixId == null) return null;
    final tracks = await widget.ytmDao.fetchMix(mixId, videoId: videoId);
    final seed = tracks.isEmpty
        ? null
        : tracks.firstWhere((t) => t.id == videoId, orElse: () => tracks.first);
    return _Imported(
      sourceId: 'mix:yt:$mixId',
      title: seed == null ? 'Mix de YouTube' : 'Mix: ${seed.title}',
      subtitle: seed == null ? 'Mix de YouTube' : 'Mix basado en ${seed.artistLine}',
      thumbs: seed?.thumbs ?? const [],
      tracks: tracks,
      isMix: true,
    );
  }

  Future<void> _save({bool download = false}) async {
    final r = _result;
    if (r == null || _saving) return;
    setState(() => _saving = true);
    HapticFeedback.mediumImpact();
    try {
      final saved = await widget.playlists.saveDownloadedCollection(
        sourceId: r.sourceId,
        name: r.title,
        thumbs: r.thumbs,
        tracks: r.tracks,
      );
      if (download) {
        unawaited(widget.downloads.downloadCollection(
          id: r.sourceId,
          title: r.title,
          tracks: r.tracks,
        ));
      }
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        CupertinoPageRoute<void>(
          builder: (_) => LocalPlaylistView(
            playlistId: saved.id,
            playlists: widget.playlists,
            player: widget.player,
            downloads: widget.downloads,
            ytmDao: widget.ytmDao,
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'No se pudo guardar la playlist.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Importar de YouTube'),
      ),
      child: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: _buildInput()),
            if (_error != null) SliverToBoxAdapter(child: _buildMessage(_error!)),
            if (_loading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: CupertinoActivityIndicator(),
                ),
              ),
            if (!_loading && r == null) SliverToBoxAdapter(child: _buildHelp()),
            if (r != null) ...[
              SliverToBoxAdapter(child: _buildHeader(r)),
              SliverToBoxAdapter(child: _buildActions(r)),
              SliverList.builder(
                itemCount: r.tracks.length,
                itemBuilder: (context, i) => TrackTile(
                  track: r.tracks[i],
                  playerController: widget.player,
                  downloadController: widget.downloads,
                  onTap: () => widget.player.playQueue(r.tracks, startIndex: i),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 140)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildInput() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: CupertinoTextField(
              controller: _link,
              enabled: !_loading,
              placeholder: 'Pega el link de YouTube',
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _start(),
              style: TextStyle(color: AppleMusicTheme.labelPrimary(context)),
              decoration: BoxDecoration(
                color: AppleMusicTheme.surface(context),
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              suffix: _loading
                  ? null
                  : CupertinoButton(
                      padding: const EdgeInsets.only(right: 8),
                      minimumSize: Size.zero,
                      onPressed: _paste,
                      child: Icon(CupertinoIcons.doc_on_clipboard,
                          size: 19, color: AppleMusicTheme.accent),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          CupertinoButton.filled(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            minimumSize: Size.zero,
            onPressed: _loading ? null : _start,
            child: const Text('Abrir'),
          ),
        ],
      ),
    );
  }

  Widget _buildHelp() {
    final style = TextStyle(
        color: AppleMusicTheme.labelSecondary(context), fontSize: 14, height: 1.4);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Qué puedes pegar',
              style: TextStyle(
                color: AppleMusicTheme.labelPrimary(context),
                fontSize: 17,
                fontWeight: FontWeight.w700,
              )),
          const SizedBox(height: 8),
          Text('• Una playlist de YouTube o YouTube Music (pública o no listada).', style: style),
          Text('• Un Mix de YouTube.', style: style),
          Text('• El link de una canción: Apolo arma su Mix con canciones parecidas.', style: style),
          const SizedBox(height: 12),
          Text('En YouTube abre la playlist o el Mix → Compartir → Copiar enlace, '
              'y pégalo aquí.', style: style),
          const SizedBox(height: 12),
          Text(
            '"Me gusta" y "Ver más tarde" son privadas: primero pasa esas canciones a una playlist tuya.',
            style: style.copyWith(fontSize: 12.5, color: AppleMusicTheme.labelTertiary(context)),
          ),
        ],
      ),
    );
  }

  Widget _buildMessage(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppleMusicTheme.accentSoft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text,
            style: TextStyle(color: AppleMusicTheme.labelPrimary(context), fontSize: 13.5)),
      ),
    );
  }

  Widget _buildHeader(_Imported r) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          ArtworkImage(thumbs: r.thumbs, size: 76, borderRadius: 8, cdnPx: 300),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    )),
                const SizedBox(height: 3),
                Text(
                  [
                    if (r.subtitle.isNotEmpty) r.subtitle,
                    '${r.tracks.length} canciones',
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActions(_Imported r) {
    final exists = widget.playlists.bySource(r.sourceId) != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity,
            child: CupertinoButton.filled(
              onPressed: _saving ? null : () => _save(),
              child: _saving
                  ? const CupertinoActivityIndicator(color: CupertinoColors.white)
                  : Text(exists ? 'Actualizar en Biblioteca' : 'Guardar en Biblioteca'),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _secondaryButton(
                  icon: CupertinoIcons.arrow_down_circle,
                  label: 'Guardar y descargar',
                  onPressed: _saving ? null : () => _save(download: true),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _secondaryButton(
                  icon: CupertinoIcons.play_fill,
                  label: 'Reproducir',
                  onPressed: () => widget.player.playQueue(r.tracks),
                ),
              ),
            ],
          ),
          if (r.isMix) ...[
            const SizedBox(height: 8),
            Text(
              'Los Mix cambian con el tiempo: al guardarlo se queda como está hoy.',
              style: TextStyle(color: AppleMusicTheme.labelTertiary(context), fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }

  Widget _secondaryButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) {
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(vertical: 11),
      color: AppleMusicTheme.surface(context),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: AppleMusicTheme.accent),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppleMusicTheme.accent,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

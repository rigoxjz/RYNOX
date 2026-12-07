import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../controller/spotify_import_controller.dart';
import '../dao/apple_music_import_dao.dart';
import '../dao/spotify_import_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/spotify_import_dto.dart';
import '../dto/track_dto.dart';
import 'local_playlist_view.dart';
import 'widgets/artwork_image.dart';

/// "Importar de Spotify / Apple Music (Beta)": paste a public playlist link,
/// Apolo finds every song on YouTube Music and saves it as a library playlist.
class SpotifyImportView extends StatefulWidget {
  final YtmDao ytmDao;
  final PlaylistController playlists;
  final PlayerController player;
  final DownloadController downloads;

  /// Which service the screen explains (any supported link still works).
  final ImportSource source;

  /// Link to start with (e.g. shared to Apolo).
  final String? initialLink;

  const SpotifyImportView({
    super.key,
    required this.ytmDao,
    required this.playlists,
    required this.player,
    required this.downloads,
    this.source = ImportSource.spotify,
    this.initialLink,
  });

  @override
  State<SpotifyImportView> createState() => _SpotifyImportViewState();
}

class _SpotifyImportViewState extends State<SpotifyImportView> {
  late final SpotifyImportController _ctrl =
      SpotifyImportController(SpotifyImportDao(widget.ytmDao));
  final TextEditingController _link = TextEditingController();

  bool get _isApple => widget.source == ImportSource.appleMusic;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialLink?.trim();
    if (initial != null && initial.isNotEmpty) {
      _link.text = initial;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _start();
      });
    }
  }

  static bool _looksImportable(String text) =>
      SpotifyImportDao.parsePlaylistId(text) != null ||
      SpotifyImportDao.isShortLink(text) ||
      AppleMusicImportDao.parsePlaylist(text) != null;

  @override
  void dispose() {
    _ctrl.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _link.text = text;
    if (_looksImportable(text)) _start();
  }

  void _start() {
    FocusScope.of(context).unfocus();
    _ctrl.start(_link.text);
  }

  Future<void> _save({bool download = false}) async {
    final tracks = _ctrl.includedTracks;
    final saved = await _ctrl.save(widget.playlists);
    if (!mounted || saved == null) return;
    HapticFeedback.mediumImpact();
    if (download) {
      unawaited(widget.downloads.downloadCollection(
        id: 'playlist:${saved.id}',
        title: saved.name,
        tracks: tracks,
      ));
    }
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
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Importar de ${widget.source.label}'),
            const SizedBox(width: 6),
            const BetaBadge(),
          ],
        ),
      ),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: _ctrl,
          builder: (context, _) {
            final c = _ctrl;
            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: _buildInput(c)),
                if (c.phase == SpotifyImportPhase.error && c.error != null)
                  SliverToBoxAdapter(child: _buildMessage(c.error!, isError: true)),
                if (c.phase == SpotifyImportPhase.loading)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: CupertinoActivityIndicator(),
                    ),
                  ),
                if (c.phase == SpotifyImportPhase.idle) SliverToBoxAdapter(child: _buildHelp()),
                if (c.playlist != null) ...[
                  SliverToBoxAdapter(child: _buildHeader(c)),
                  SliverToBoxAdapter(child: _buildSummary(c)),
                  SliverList.builder(
                    itemCount: c.items.length,
                    itemBuilder: (context, i) => _ImportRow(
                      item: c.items[i],
                      included: c.isIncluded(i),
                      selectable: c.phase != SpotifyImportPhase.matching &&
                          c.items[i].chosen != null,
                      onToggle: () {
                        HapticFeedback.selectionClick();
                        c.toggleIncluded(i);
                      },
                      onTap: c.items[i].status == ImportMatchStatus.pending
                          ? null
                          : () => _openPicker(i),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 120)),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildInput(SpotifyImportController c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: CupertinoTextField(
              controller: _link,
              enabled: !c.isBusy,
              placeholder: 'Pega el link de la playlist',
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _start(),
              style: TextStyle(color: AppleMusicTheme.labelPrimary(context)),
              decoration: BoxDecoration(
                color: AppleMusicTheme.surface(context),
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              suffix: c.isBusy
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
          if (c.phase == SpotifyImportPhase.matching || c.phase == SpotifyImportPhase.loading)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              onPressed: c.cancel,
              child: const Text('Detener'),
            )
          else
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              minimumSize: Size.zero,
              onPressed: c.isBusy ? null : _start,
              child: const Text('Buscar'),
            ),
        ],
      ),
    );
  }

  Widget _buildHelp() {
    final style = TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 14, height: 1.4);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Cómo funciona',
              style: TextStyle(
                color: AppleMusicTheme.labelPrimary(context),
                fontSize: 17,
                fontWeight: FontWeight.w700,
              )),
          const SizedBox(height: 8),
          Text(
              _isApple
                  ? '1. En Apple Music abre la playlist → ••• → Compartir → Copiar.'
                  : '1. En Spotify abre la playlist → ••• → Compartir → Copiar enlace.',
              style: style),
          Text('2. Pégalo aquí. Apolo busca cada canción en su catálogo.', style: style),
          Text('3. Revisa las dudosas y guárdala en tu Biblioteca.', style: style),
          const SizedBox(height: 12),
          Text(
            _isApple
                ? 'Función en prueba: la playlist debe estar compartida (pública). '
                    'Apple Music muestra hasta 100 canciones por playlist. Algunas pueden no encontrarse.'
                : 'Función en prueba: la playlist debe ser pública y por ahora se importan '
                    'hasta 100 canciones. Algunas pueden no encontrarse.',
            style: style.copyWith(fontSize: 12.5, color: AppleMusicTheme.labelTertiary(context)),
          ),
        ],
      ),
    );
  }

  Widget _buildMessage(String text, {bool isError = false}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isError ? AppleMusicTheme.accentSoft : AppleMusicTheme.surface(context),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(text, style: TextStyle(color: AppleMusicTheme.labelPrimary(context), fontSize: 13.5)),
      ),
    );
  }

  Widget _buildHeader(SpotifyImportController c) {
    final pl = c.playlist!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 76,
              height: 76,
              child: pl.coverUrl == null
                  ? ColoredBox(
                      color: AppleMusicTheme.surface(context),
                      child: Icon(CupertinoIcons.music_note_list, color: AppleMusicTheme.accent),
                    )
                  : CachedNetworkImage(
                      imageUrl: pl.coverUrl!,
                      fit: BoxFit.cover,
                      memCacheWidth: (76 * dpr).round(),
                    ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(pl.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    )),
                const SizedBox(height: 3),
                Text(
                  [if (pl.owner.isNotEmpty) pl.owner, '${pl.tracks.length} canciones'].join(' · '),
                  style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummary(SpotifyImportController c) {
    final matching = c.phase == SpotifyImportPhase.matching;
    final secondary = TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 13);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (matching) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 5,
                child: LayoutBuilder(
                  builder: (context, box) => Stack(children: [
                    Container(color: AppleMusicTheme.surface(context)),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: box.maxWidth * c.progress,
                      color: AppleMusicTheme.accent,
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text('Buscando ${c.processed} de ${c.total}…', style: secondary),
            const SizedBox(height: 6),
          ],
          Wrap(
            spacing: 14,
            children: [
              _stat(CupertinoIcons.checkmark_circle_fill, const Color(0xFF34C759), '${c.matchedCount} encontradas'),
              _stat(CupertinoIcons.question_circle_fill, const Color(0xFFFF9F0A), '${c.reviewCount} por revisar'),
              _stat(CupertinoIcons.xmark_circle_fill, AppleMusicTheme.labelTertiary(context), '${c.notFoundCount} sin encontrar'),
            ],
          ),
          if (c.playlist!.maybeTruncated) ...[
            const SizedBox(height: 6),
            Text(
                '${c.playlist!.source.label} solo mostró las primeras ${c.playlist!.tracks.length} '
                'canciones de esta playlist${c.playlist!.totalTracks != null ? ' (tiene ${c.playlist!.totalTracks})' : ''}.',
                style: secondary.copyWith(fontSize: 12)),
          ],
          if (c.reviewCount > 0 && !matching) ...[
            const SizedBox(height: 6),
            Text('Toca una canción para cambiarla o quitarla.', style: secondary.copyWith(fontSize: 12)),
          ],
          if (c.phase == SpotifyImportPhase.ready || c.phase == SpotifyImportPhase.saving) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Marca las canciones que quieres guardar (${c.selectedCount} de ${c.selectableCount}).',
                    style: secondary.copyWith(fontSize: 12),
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  onPressed: c.selectableCount == 0
                      ? null
                      : () => c.setAllIncluded(c.selectedCount < c.selectableCount),
                  child: Text(
                    c.selectedCount < c.selectableCount ? 'Todas' : 'Ninguna',
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: CupertinoButton.filled(
                onPressed: c.selectedCount == 0 || c.phase == SpotifyImportPhase.saving ? null : _save,
                child: c.phase == SpotifyImportPhase.saving
                    ? const CupertinoActivityIndicator(color: CupertinoColors.white)
                    : Text(widget.playlists.bySource(c.playlist!.sourceId) != null
                        ? 'Actualizar playlist (${c.selectedCount})'
                        : 'Guardar en Biblioteca (${c.selectedCount})'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: CupertinoButton(
                color: AppleMusicTheme.surface(context),
                onPressed: c.selectedCount == 0 || c.phase == SpotifyImportPhase.saving
                    ? null
                    : () => _save(download: true),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(CupertinoIcons.arrow_down_circle, size: 18, color: AppleMusicTheme.accent),
                    const SizedBox(width: 6),
                    Text('Guardar y descargar (${c.selectedCount})',
                        style: const TextStyle(color: AppleMusicTheme.accent)),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stat(IconData icon, Color color, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 13)),
        ],
      );

  Future<void> _openPicker(int index) async {
    final item = _ctrl.items[index];
    final picked = await showCupertinoModalPopup<_Pick>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text('${item.spotify.title} — ${item.spotify.artistLine}'),
        message: Text(item.candidates.isEmpty
            ? 'No encontramos esta canción en el catálogo.'
            : 'Elige la versión correcta (${_ctrl.playlist?.source.label ?? 'original'}: ${_fmt(item.spotify.durationSeconds)})'),
        actions: [
          for (final t in item.candidates)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, _Pick(t)),
              child: _CandidateRow(track: t, selected: item.chosen?.id == t.id),
            ),
          if (item.chosen != null)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(ctx, const _Pick(null)),
              child: const Text('No incluir esta canción'),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ),
    );
    if (picked != null) _ctrl.choose(index, picked.track);
  }
}

class _Pick {
  final TrackDto? track;
  const _Pick(this.track);
}

String _fmt(int? seconds) {
  if (seconds == null || seconds <= 0) return '--:--';
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

/// Small red "BETA" pill.
class BetaBadge extends StatelessWidget {
  const BetaBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: AppleMusicTheme.accentSoft,
        borderRadius: BorderRadius.circular(5),
      ),
      child: const Text(
        'BETA',
        style: TextStyle(
          color: AppleMusicTheme.accent,
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

class _ImportRow extends StatelessWidget {
  final ImportItemDto item;
  final bool included;
  final bool selectable;
  final VoidCallback onToggle;
  final VoidCallback? onTap;

  const _ImportRow({
    required this.item,
    required this.included,
    required this.selectable,
    required this.onToggle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final sp = item.spotify;
    final chosen = item.chosen;
    final (IconData icon, Color color) = switch (item.status) {
      ImportMatchStatus.pending => (CupertinoIcons.circle, AppleMusicTheme.labelTertiary(context)),
      ImportMatchStatus.matched => (CupertinoIcons.checkmark_circle_fill, const Color(0xFF34C759)),
      ImportMatchStatus.review => (CupertinoIcons.question_circle_fill, const Color(0xFFFF9F0A)),
      ImportMatchStatus.notFound => (CupertinoIcons.xmark_circle_fill, AppleMusicTheme.labelTertiary(context)),
    };
    final subtitle = chosen != null &&
            (item.status == ImportMatchStatus.review ||
                chosen.title.toLowerCase() != sp.title.toLowerCase())
        ? '→ ${chosen.title} · ${chosen.artistLine}'
        : sp.artistLine;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.fromLTRB(selectable ? 4 : 16, 6, 16, 6),
        child: Row(
          children: [
            if (selectable)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onToggle,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 10, 10, 10),
                  child: Icon(
                    included ? CupertinoIcons.checkmark_square_fill : CupertinoIcons.square,
                    size: 22,
                    color: included ? AppleMusicTheme.accent : AppleMusicTheme.labelTertiary(context),
                  ),
                ),
              ),
            // Only matched rows load artwork, and at thumbnail size.
            chosen != null
                ? ArtworkImage(thumbs: chosen.thumbs, size: 44, borderRadius: 6, cdnPx: 120)
                : Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppleMusicTheme.surface(context),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: item.status == ImportMatchStatus.pending
                        ? const CupertinoActivityIndicator(radius: 8)
                        : Icon(CupertinoIcons.music_note, size: 18, color: AppleMusicTheme.labelTertiary(context)),
                  ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(sp.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: item.status == ImportMatchStatus.notFound || (selectable && !included)
                            ? AppleMusicTheme.labelTertiary(context)
                            : AppleMusicTheme.labelPrimary(context),
                        fontSize: 15,
                      )),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 12.5)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(icon, size: 20, color: color),
          ],
        ),
      ),
    );
  }
}

class _CandidateRow extends StatelessWidget {
  final TrackDto track;
  final bool selected;

  const _CandidateRow({required this.track, required this.selected});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        ArtworkImage(thumbs: track.thumbs, size: 40, borderRadius: 5, cdnPx: 120),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppleMusicTheme.labelPrimary(context), fontSize: 15)),
              Text('${track.artistLine} · ${_fmt(track.durationSeconds)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppleMusicTheme.labelSecondary(context), fontSize: 12.5)),
            ],
          ),
        ),
        if (selected) const Icon(CupertinoIcons.checkmark_alt, color: AppleMusicTheme.accent, size: 18),
      ],
    );
  }
}

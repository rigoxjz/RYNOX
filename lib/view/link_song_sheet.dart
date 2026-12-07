import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../dao/link_song_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/download_dto.dart';
import '../dto/track_dto.dart';
import 'widgets/artwork_image.dart';
import 'widgets/track_tile.dart';

/// Sheet opened from a TikTok link (pasted in Buscar or shared to Apolo):
/// shows the song of the video with Reproducir / Descargar.
class LinkSongSheet extends StatefulWidget {
  final String text;
  final YtmDao ytmDao;
  final PlayerController player;
  final DownloadController downloads;

  /// Runs a regular search (when the video only has an "original sound").
  final void Function(String query)? onSearch;

  const LinkSongSheet({
    super.key,
    required this.text,
    required this.ytmDao,
    required this.player,
    required this.downloads,
    this.onSearch,
  });

  static Future<void> show(
    BuildContext context, {
    required String text,
    required YtmDao ytmDao,
    required PlayerController player,
    required DownloadController downloads,
    void Function(String query)? onSearch,
  }) {
    FocusManager.instance.primaryFocus?.unfocus();
    return showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => LinkSongSheet(
        text: text,
        ytmDao: ytmDao,
        player: player,
        downloads: downloads,
        onSearch: onSearch,
      ),
    );
  }

  @override
  State<LinkSongSheet> createState() => _LinkSongSheetState();
}

class _LinkSongSheetState extends State<LinkSongSheet> {
  late final LinkSongDao _dao = LinkSongDao(widget.ytmDao);
  LinkSongResultDto? _result;
  String? _error;
  bool _loading = true;
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _dao.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _dao.resolve(widget.text);
      if (!mounted) return;
      setState(() {
        _result = r;
        _selected = 0;
        _loading = false;
      });
      if (r.candidates.isNotEmpty) HapticFeedback.lightImpact();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is LinkSongException
            ? e.message
            : 'No pudimos encontrar la canción. Intenta de nuevo.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.86;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: AppleMusicTheme.bg(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(
                color: AppleMusicTheme.labelTertiary(context),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Canción del TikTok',
                      style: TextStyle(
                        color: AppleMusicTheme.labelPrimary(context),
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.all(8),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Icon(
                      CupertinoIcons.xmark_circle_fill,
                      color: AppleMusicTheme.labelTertiary(context),
                      size: 28,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([widget.player, widget.downloads]),
                builder: (context, _) => _body(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CupertinoActivityIndicator(radius: 14),
            const SizedBox(height: 14),
            Text('Buscando la canción del video…', style: _secondary(context)),
          ],
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(CupertinoIcons.exclamationmark_circle,
                  size: 44, color: AppleMusicTheme.labelTertiary(context)),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center, style: _secondary(context)),
              const SizedBox(height: 16),
              CupertinoButton.filled(onPressed: _load, child: const Text('Reintentar')),
            ],
          ),
        ),
      );
    }

    final r = _result!;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _soundCard(context, r.music),
        if (r.candidates.isEmpty)
          _originalSound(context, r)
        else ...[
          _hero(context, r.candidates[_selected], r.confident && _selected == 0),
          if (r.candidates.length > 1) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 4),
              child: Text(
                '¿No es esa? Elige otra versión',
                style: TextStyle(
                  color: AppleMusicTheme.labelPrimary(context),
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            for (var i = 0; i < r.candidates.length; i++)
              if (i != _selected)
                TrackTile(
                  track: r.candidates[i],
                  playerController: widget.player,
                  downloadController: widget.downloads,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _selected = i);
                  },
                ),
          ],
        ],
      ],
    );
  }

  Widget _soundCard(BuildContext context, TikTokMusicDto m) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppleMusicTheme.surface(context),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            ArtworkImage(
              thumbs: [
                if (m.coverUrl != null) ThumbDto(url: m.coverUrl!, width: 720, height: 720),
              ],
              size: 42,
              borderRadius: 6,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Sonido en TikTok',
                      style: _secondary(context).copyWith(fontSize: 11.5)),
                  Text(
                    [m.title, if (m.author.isNotEmpty) m.author].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _originalSound(BuildContext context, LinkSongResultDto r) {
    final query = _fallbackQuery(r.music);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 36, 28, 0),
      child: Column(
        children: [
          Icon(CupertinoIcons.waveform, size: 44, color: AppleMusicTheme.labelTertiary(context)),
          const SizedBox(height: 12),
          Text(
            'Este video usa un sonido original y TikTok no reconoció ninguna canción en él.',
            textAlign: TextAlign.center,
            style: _secondary(context),
          ),
          if (query.isNotEmpty && widget.onSearch != null) ...[
            const SizedBox(height: 18),
            CupertinoButton.filled(
              onPressed: () {
                Navigator.of(context).pop();
                widget.onSearch!(query);
              },
              child: Text('Buscar "$query"', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ],
      ),
    );
  }

  /// Something worth searching for an original sound: the video caption
  /// without hashtags/mentions, else the sound's author.
  static String _fallbackQuery(TikTokMusicDto m) {
    final caption = (m.videoDescription ?? '')
        .replaceAll(RegExp(r'[#@]\S+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (caption.length >= 3) {
      return caption.length > 60 ? caption.substring(0, 60).trim() : caption;
    }
    return m.author;
  }

  Widget _hero(BuildContext context, TrackDto t, bool confident) {
    final downloaded = widget.downloads.isDownloaded(t.id);
    final task = widget.downloads.taskFor(t.id);
    final downloading = task != null &&
        (task.status == DownloadStatus.downloading || task.status == DownloadStatus.queued);
    final isCurrent = widget.player.currentTrack?.id == t.id;

    final String dlLabel;
    if (downloaded) {
      dlLabel = 'Descargada';
    } else if (downloading) {
      dlLabel = 'Descargando ${(task.progress * 100).floor()} %';
    } else if (task?.status == DownloadStatus.failed) {
      dlLabel = 'Reintentar';
    } else {
      dlLabel = 'Descargar';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
      child: Column(
        children: [
          Container(
            decoration: const BoxDecoration(
              boxShadow: [BoxShadow(color: Color(0x66000000), blurRadius: 24, offset: Offset(0, 12))],
            ),
            child: ArtworkImage(thumbs: t.thumbs, size: 180, borderRadius: 12, cdnPx: 544),
          ),
          const SizedBox(height: 16),
          Text(
            t.title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppleMusicTheme.labelPrimary(context),
              fontSize: 21,
              fontWeight: FontWeight.w800,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            [t.artistLine, if (t.durationFormatted.isNotEmpty) t.durationFormatted].join(' · '),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppleMusicTheme.accent,
              fontSize: 15,
              decoration: TextDecoration.none,
            ),
          ),
          if (!confident) ...[
            const SizedBox(height: 6),
            Text('Puede no ser exacta: revisa las otras versiones abajo.',
                textAlign: TextAlign.center,
                style: _secondary(context).copyWith(fontSize: 12.5)),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _actionButton(
                  context,
                  icon: isCurrent && widget.player.isPlaying
                      ? CupertinoIcons.waveform
                      : CupertinoIcons.play_fill,
                  label: isCurrent ? 'Reproduciendo' : 'Reproducir',
                  onPressed: isCurrent ? null : () => widget.player.playTrack(t),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _actionButton(
                  context,
                  icon: downloaded
                      ? CupertinoIcons.checkmark_circle_fill
                      : CupertinoIcons.arrow_down_circle,
                  label: dlLabel,
                  onPressed: downloaded || downloading
                      ? null
                      : () {
                          HapticFeedback.mediumImpact();
                          widget.downloads.downloadTrack(t);
                        },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _actionButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    VoidCallback? onPressed,
  }) {
    return CupertinoButton(
      color: AppleMusicTheme.surface(context),
      disabledColor: AppleMusicTheme.surface(context),
      borderRadius: BorderRadius.circular(12),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      onPressed: onPressed,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: AppleMusicTheme.accent),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppleMusicTheme.accent,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
          ),
        ],
      ),
    );
  }

  TextStyle _secondary(BuildContext context) => TextStyle(
        color: AppleMusicTheme.labelSecondary(context),
        fontSize: 14.5,
        height: 1.35,
        decoration: TextDecoration.none,
      );
}

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../controller/download_controller.dart';
import '../controller/lyrics_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../dto/download_dto.dart';
import '../dao/playback_settings_dao.dart';
import '../dto/track_dto.dart';
import 'lyrics_view.dart';
import 'queue_view.dart';
import 'widgets/canvas_background.dart';
import 'widgets/artwork_image.dart';
import 'widgets/download_indicator.dart';
import 'widgets/equalizer_sheet.dart';
import 'lyrics_fullscreen_view.dart';
import 'widgets/marquee_text.dart';
import 'widgets/sleep_timer_sheet.dart';
import 'widgets/swipe_artwork_carousel.dart';
import 'widgets/track_context_menu.dart';
import 'widgets/favorite_star_button.dart';
import 'widgets/volume_slider.dart';

enum _NowPlayingMode { artwork, lyrics, queue }

/// Bottom sheet of the "Como en la imagen" player.
enum _Panel { none, lyrics, queue }

/// Full-screen Apple Music Now Playing sheet with animated looping gradient backdrop,
/// animated cover art, synced karaoke lyrics, active playlist jump-back, and Up Next queue.
class NowPlayingSheet extends StatefulWidget {
  final PlayerController player;
  final LyricsController lyrics;
  final DownloadController downloads;
  final VoidCallback? onOpenActiveCollection;
  final void Function(MediaLinkDto artist)? onOpenArtist;

  const NowPlayingSheet({
    super.key,
    required this.player,
    required this.lyrics,
    required this.downloads,
    this.onOpenActiveCollection,
    this.onOpenArtist,
  });

  static Future<void> show(
    BuildContext context, {
    required PlayerController player,
    required LyricsController lyrics,
    required DownloadController downloads,
    VoidCallback? onOpenActiveCollection,
    void Function(MediaLinkDto artist)? onOpenArtist,
  }) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: const Color(0x99000000),
        transitionDuration: const Duration(milliseconds: 380),
        reverseTransitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, _, _) => NowPlayingSheet(
          player: player,
          lyrics: lyrics,
          downloads: downloads,
          onOpenActiveCollection: onOpenActiveCollection,
          onOpenArtist: onOpenArtist,
        ),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.22),
              end: Offset.zero,
            ).animate(curved),
            child: FadeTransition(opacity: curved, child: child),
          );
        },
      ),
    );
  }

  @override
  State<NowPlayingSheet> createState() => _NowPlayingSheetState();
}

class _NowPlayingSheetState extends State<NowPlayingSheet>
    with TickerProviderStateMixin {
  _NowPlayingMode _mode = _NowPlayingMode.artwork;
  _Panel _panel = _Panel.none;
  bool _panelTall = false;
  bool _queueEdit = false;
  String? _toast;
  Timer? _toastTimer;

  /// A Canvas video is playing behind: the cover steps aside for it.
  bool _canvasReady = false;
  double? _dragValue;
  String? _lastLyricsTrackId;

  // Interactive swipe-down-to-dismiss state
  double _dismissOffset = 0.0;
  bool _isDraggingSheet = false;
  late final AnimationController _snapBackController;
  Animation<double>? _snapBackAnim;

  // Continuous ambient gradient loop (Apple Music / Canvas-style flowing colors)
  late final AnimationController _ambientController;

  // Background colors blend into the new song's palette instead of jumping.
  late final AnimationController _paletteController;
  late ArtPaletteDto _paletteFrom;
  late ArtPaletteDto _paletteTo;

  ArtPaletteDto get _shownPalette => ArtPaletteDto.lerp(
    _paletteFrom,
    _paletteTo,
    Curves.easeInOut.transform(_paletteController.value),
  );

  @override
  void initState() {
    super.initState();
    _snapBackController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 260),
        )..addListener(() {
          if (_snapBackAnim != null && mounted) {
            setState(() => _dismissOffset = _snapBackAnim!.value);
          }
        });

    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    )..repeat();

    _paletteFrom = _paletteTo = widget.player.palette;
    _paletteController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
      value: 1,
    );

    final t = widget.player.currentTrack;
    if (t != null) {
      _lastLyricsTrackId = t.id;
      widget.lyrics.loadForTrack(t);
    }
    widget.player.addListener(_onPlayerChanged);
  }

  void _onPlayerChanged() {
    final palette = widget.player.palette;
    if (!identical(palette, _paletteTo)) {
      _paletteFrom = _shownPalette;
      _paletteTo = palette;
      _paletteController.forward(from: 0);
    }
    final t = widget.player.currentTrack;
    if (t != null && t.id != _lastLyricsTrackId) {
      _lastLyricsTrackId = t.id;
      widget.lyrics.loadForTrack(t);
    }
  }

  void _handleSheetDragStart(DragStartDetails _) {
    _snapBackController.stop();
    _isDraggingSheet = true;
  }

  void _handleSheetDragUpdate(DragUpdateDetails details) {
    final next = (_dismissOffset + details.delta.dy).clamp(0.0, 900.0);
    if (next != _dismissOffset) {
      setState(() => _dismissOffset = next);
    }
  }

  void _handleSheetDragEnd(DragEndDetails details) {
    _isDraggingSheet = false;
    final velocity = details.primaryVelocity ?? 0.0;
    if (_dismissOffset > 110.0 || velocity > 550.0) {
      Navigator.of(context).pop();
      return;
    }
    _snapBackAnim = Tween<double>(begin: _dismissOffset, end: 0.0).animate(
      CurvedAnimation(parent: _snapBackController, curve: Curves.easeOutCubic),
    );
    _snapBackController.forward(from: 0.0);
  }

  @override
  void dispose() {
    widget.player.removeListener(_onPlayerChanged);
    _toastTimer?.cancel();
    _snapBackController.dispose();
    _ambientController.dispose();
    _paletteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return ListenableBuilder(
      listenable: Listenable.merge([widget.player, widget.downloads]),
      builder: (context, _) {
        final track = widget.player.currentTrack;
        if (track == null) return const SizedBox.shrink();

        final downloaded = widget.downloads.isDownloaded(track.id);
        final dlTask = widget.downloads.taskFor(track.id);
        final playlists = PlaylistScope.maybeOf(context);

        final cornerRadius = (_dismissOffset > 0 ? 28.0 : 0.0);

        return Transform.translate(
          offset: Offset(0, _dismissOffset),
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(cornerRadius),
            ),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragStart: _dismissEnabled
                  ? _handleSheetDragStart
                  : null,
              onVerticalDragUpdate: _dismissEnabled
                  ? _handleSheetDragUpdate
                  : null,
              onVerticalDragEnd: _dismissEnabled
                  ? _handleSheetDragEnd
                  : null,
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  _ambientController,
                  _paletteController,
                ]),
                builder: (context, child) {
                  final palette = _shownPalette;
                  final phase = _ambientController.value * 2 * math.pi;
                  final waveA = 0.5 + 0.5 * math.sin(phase);
                  final waveB = 0.5 + 0.5 * math.cos(phase * 0.8 + 1.1);
                  final deepAccent = Color.lerp(
                    palette.backdropTop,
                    palette.accent,
                    0.22 + 0.16 * waveA,
                  )!;
                  final midGlow = Color.lerp(
                    palette.backdropBottom,
                    palette.accent,
                    0.12 + 0.14 * waveB,
                  )!;
                  final bottomTone = Color.lerp(
                    palette.backdropBottom,
                    const Color(0xFF060608),
                    0.35 + 0.25 * (1.0 - waveA),
                  )!;

                  return Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment(-0.7 + 1.4 * waveA, -1.0),
                        end: Alignment(0.7 - 1.4 * waveB, 1.0),
                        colors: [deepAccent, midGlow, bottomTone],
                        stops: const [0.0, 0.48, 1.0],
                      ),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (!_fullBleed) ...[
                          Positioned.fill(
                            child: ImageFiltered(
                              imageFilter: ImageFilter.blur(
                                sigmaX: 38,
                                sigmaY: 38,
                              ),
                              child: SizedBox.expand(
                                child: FittedBox(
                                  fit: BoxFit.cover,
                                  clipBehavior: Clip.hardEdge,
                                  child: ArtworkImage(
                                    thumbs: track.thumbs,
                                    localCoverPath: null,
                                    size: 420,
                                    borderRadius: 0,
                                    cdnPx: 420,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const Positioned.fill(
                            child: ColoredBox(color: Color(0xB8000000)),
                          ),
                        ],
                        if (_fullBleed)
                          Positioned.fill(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 450),
                              child: SizedBox.expand(
                                key: ValueKey(track.id),
                                child: FittedBox(
                                  fit: BoxFit.cover,
                                  clipBehavior: Clip.hardEdge,
                                  child: ArtworkImage(
                                    thumbs: track.thumbs,
                                    localCoverPath: null,
                                    size: 1000,
                                    borderRadius: 0,
                                    cdnPx: 1000,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (CanvasBackground.supported && _fullBleed)
                          Positioned.fill(
                            child: CanvasBackground(
                              player: widget.player,
                              visible: _mode == _NowPlayingMode.artwork,
                              onReadyChanged: (ready) {
                                if (mounted && ready != _canvasReady) {
                                  setState(() => _canvasReady = ready);
                                }
                              },
                            ),
                          ),
                        if (_fullBleed)
                          const Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0x66000000),
                                    Color(0x00000000),
                                    Color(0x00000000),
                                    Color(0x99000000),
                                    Color(0xE6000000),
                                  ],
                                  stops: [0.0, 0.14, 0.55, 0.8, 1.0],
                                ),
                              ),
                            ),
                          ),
                        child!,
                      ],
                    ),
                  );
                },
                child: CupertinoPageScaffold(
                  backgroundColor: CupertinoColors.transparent,
                  child: _imageStyle
                      ? _buildImageStyleLayout(
                          context,
                          track,
                          downloaded,
                          dlTask,
                          playlists,
                          topPad,
                          bottomPad,
                        )
                      : _mode == _NowPlayingMode.artwork
                      ? _buildArtworkLayout(
                          context,
                          track,
                          downloaded,
                          dlTask,
                          playlists,
                          topPad,
                          bottomPad,
                        )
                      : Padding(
                    padding: EdgeInsets.only(
                      top: topPad + 8,
                      bottom: bottomPad + 12,
                    ),
                    child: Column(
                      children: [
                        // Drag grabber (always supports swipe down in any mode)
                        
                        SizedBox(
                          height: 42,
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: GestureDetector(
                                  onTap: () => Navigator.of(context).pop(),
                                  onVerticalDragStart: _handleSheetDragStart,
                                  onVerticalDragUpdate: _handleSheetDragUpdate,
                                  onVerticalDragEnd: _handleSheetDragEnd,
                                  behavior: HitTestBehavior.opaque,
                                  child: Center(
                                    child: Container(
                                      width: 42,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: const Color(0x66FFFFFF),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Active Playlist / Album jump-back pill
                        if (widget.player.activeCollection != null &&
                            widget.onOpenActiveCollection != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: GestureDetector(
                              onTap: () {
                                Navigator.of(context).pop();
                                widget.onOpenActiveCollection!();
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0x28FFFFFF),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      widget.player.activeCollection!.isAlbum
                                          ? CupertinoIcons.music_albums_fill
                                          : CupertinoIcons.music_note_list,
                                      size: 13,
                                      color: const Color(0xDDFFFFFF),
                                    ),
                                    const SizedBox(width: 6),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 220,
                                      ),
                                      child: Text(
                                        widget.player.activeCollection!.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: CupertinoColors.white,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Icon(
                                      CupertinoIcons.chevron_forward,
                                      size: 12,
                                      color: Color(0xAAFFFFFF),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                        // Compact header when in Lyrics or Queue mode
                        // Tapping artwork/title OR "Carátula" pill returns to artwork view.
                        if (_mode != _NowPlayingMode.artwork)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                setState(() => _mode = _NowPlayingMode.artwork),
                            onVerticalDragStart: _handleSheetDragStart,
                            onVerticalDragUpdate: _handleSheetDragUpdate,
                            onVerticalDragEnd: _handleSheetDragEnd,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                              child: Row(
                                children: [
                                  ArtworkImage(
                                    thumbs: track.thumbs,
                                    size: 48,
                                    borderRadius: 8,
                                    cdnPx: 226,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          track.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: CupertinoColors.white,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        Text(
                                          track.artistLine,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xAAFFFFFF),
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  CupertinoButton(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    minimumSize: Size.zero,
                                    color: const Color(0x2EFFFFFF),
                                    borderRadius: BorderRadius.circular(14),
                                    onPressed: () => setState(
                                      () => _mode = _NowPlayingMode.artwork,
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          CupertinoIcons.photo_fill,
                                          color: CupertinoColors.white,
                                          size: 13,
                                        ),
                                        SizedBox(width: 5),
                                        Text(
                                          'Carátula',
                                          style: TextStyle(
                                            color: CupertinoColors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                        // Main body: Artwork OR Lyrics OR Queue
                        Expanded(
                          child: switch (_mode) {
                            _NowPlayingMode.artwork => const SizedBox.shrink(),
                            _NowPlayingMode.lyrics => LyricsView(
                              player: widget.player,
                              lyrics: widget.lyrics,
                              downloads: widget.downloads,
                            ),
                            _NowPlayingMode.queue => QueueView(
                              player: widget.player,
                            ),
                          },
                        ),

                        // Scrubber + transport controls (always accessible in artwork mode, compact in others)
                        if (_mode == _NowPlayingMode.artwork) ...[
                          _buildScrubber(),
                          const SizedBox(height: 12),
                          _buildTransportControls(),
                          const SizedBox(height: 10),
                          const VolumeSlider(),
                          const SizedBox(height: 14),
                        ] else ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 6, bottom: 4),
                            child: _buildTransportControls(compact: true),
                          ),
                          if (_mode == _NowPlayingMode.lyrics)
                            const Padding(
                              padding: EdgeInsets.only(bottom: 6),
                              child: VolumeSlider(compact: true),
                            )
                          else
                            const SizedBox(height: 4),
                        ],

                        // Bottom Apple Music mode bar (Lyrics, Download, Queue)
                        _buildBottomBar(track, downloaded, dlTask, playlists),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Full-bleed layout for the artwork mode: the cover fills the screen and
  /// every control floats over it on glass buttons.
  Widget _buildArtworkLayout(
    BuildContext context,
    TrackDto track,
    bool downloaded,
    DownloadTaskDto? dlTask,
    PlaylistController? playlists,
    double topPad,
    double bottomPad,
  ) {
    final downloading = dlTask?.status == DownloadStatus.downloading ||
        dlTask?.status == DownloadStatus.queued;
    final stream = widget.player.currentStream;

    return Padding(
      padding: EdgeInsets.only(top: topPad + 10, bottom: bottomPad + 14),
      child: Column(
        children: [
          // Top bar: close (left) · collection pill · more options (right).
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                _GlassCircle(
                  size: 46,
                  onTap: () => Navigator.of(context).pop(),
                  child: const Icon(
                    CupertinoIcons.chevron_down,
                    color: CupertinoColors.white,
                    size: 22,
                  ),
                ),
                Expanded(child: Center(child: _buildCollectionPill(context))),
                _GlassCircle(
                  size: 46,
                  onTap: () => _showBackgroundPicker(context),
                  child: const Icon(
                    CupertinoIcons.photo,
                    color: CupertinoColors.white,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 8),
                _GlassCircle(
                  size: 46,
                  onTap: () => showTrackContextMenu(
                    context,
                    track: track,
                    playerController: widget.player,
                    downloadController: widget.downloads,
                  ),
                  child: const Icon(
                    CupertinoIcons.ellipsis_vertical,
                    color: CupertinoColors.white,
                    size: 20,
                  ),
                ),
              ],
            ),
          ),

          // The cover is the background: this empty area only listens for
          // the swipe left / right that changes the song.
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragEnd: _onCoverSwipe,
              child: const SizedBox.expand(),
            ),
          ),

          _buildStatusBanners(),

          // Title + artist (left) · download + quality (right).
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 0, 18, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 420),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.centerLeft,
                      children: [...previous, ?current],
                    ),
                    transitionBuilder: (child, anim) {
                      final dir = widget.player.lastChangeDirection.toDouble();
                      final incoming = child.key == ValueKey(track.id);
                      final dx = (incoming ? 0.18 : -0.18) * (dir == 0 ? 0 : dir);
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: Offset(dx, dir == 0 ? 0.25 : 0),
                            end: Offset.zero,
                          ).animate(anim),
                          child: child,
                        ),
                      );
                    },
                    child: Column(
                      key: ValueKey(track.id),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 27,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 4),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap:
                              widget.onOpenArtist != null &&
                                  track.artistLine.isNotEmpty
                              ? () => _handleArtistTap(context, track)
                              : null,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  track.artistLine,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xB3FFFFFF),
                                    fontSize: 19,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              if (widget.onOpenArtist != null &&
                                  track.artistLine.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                const Icon(
                                  CupertinoIcons.chevron_forward,
                                  color: Color(0x99FFFFFF),
                                  size: 15,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                _GlassCircle(
                  size: 44,
                  active: downloaded,
                  onTap: () {
                    if (!downloaded && !downloading) {
                      widget.downloads.downloadTrack(track);
                    }
                  },
                  child: downloading && dlTask != null
                      ? DownloadIndicator(
                          task: dlTask,
                          size: 24,
                          color: CupertinoColors.white,
                        )
                      : Icon(
                          downloaded
                              ? CupertinoIcons.checkmark_alt
                              : CupertinoIcons.arrow_down_to_line,
                          color: CupertinoColors.white,
                          size: 20,
                        ),
                ),
                if (stream != null) ...[
                  const SizedBox(width: 8),
                  _GlassPill(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          CupertinoIcons.chart_bar_alt_fill,
                          color: CupertinoColors.white,
                          size: 14,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          stream.isLocal
                              ? 'Offline'
                              : (stream.isHls
                                    ? 'HLS HQ'
                                    : (stream.itag == 141
                                          ? 'AAC 256k'
                                          : (stream.isOpus
                                                ? 'OPUS HQ'
                                                : 'AAC 128k'))),
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          _buildScrubber(),
          const SizedBox(height: 10),
          _buildGlassTransport(),
          const SizedBox(height: 16),
          _buildGlassActionRow(track, downloaded, dlTask, playlists),
        ],
      ),
    );
  }


  /// The layout of the reference photos is the only layout now.
  bool get _imageStyle => true;

  /// "Fondo grande": the cover fills the whole screen behind the controls.
  bool get _fullBleed => widget.player.settings.coverStyle == CoverStyle.wide;
  bool get _dismissEnabled => _panel == _Panel.none;

  void _flashToast(String text) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _togglePanel(_Panel p) => setState(() {
    _panelTall = false;
    _queueEdit = false;
    _panel = _panel == p ? _Panel.none : p;
  });

  void _openFullScreenLyrics(BuildContext context) {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => LyricsFullScreenView(
          player: widget.player,
          lyrics: widget.lyrics,
          downloads: widget.downloads,
        ),
      ),
    );
  }

  void _onPanelDrag(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0.0;
    if (v < -250) {
      setState(() {
        if (_panel == _Panel.none) {
          _panel = _Panel.lyrics;
        } else {
          _panelTall = true;
        }
      });
    } else if (v > 250) {
      setState(() {
        if (_panelTall) {
          _panelTall = false;
        } else {
          _panel = _Panel.none;
        }
      });
    }
  }

  /// Cover style picker: Portada, Disco, Video cuadro or Fondo grande.
  void _showBackgroundPicker(BuildContext context) {
    final current = widget.player.settings.coverStyle;
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Estilo de la portada'),
        actions: [
          for (final s in CoverStyle.values)
            CupertinoActionSheetAction(
              onPressed: () {
                widget.player.setCoverStyle(s);
                Navigator.of(ctx).pop();
              },
              child: Text(
                s == current
                    ? '${s.label} \u00b7 ${s.hint}  \u2713'
                    : '${s.label} \u00b7 ${s.hint}',
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancelar'),
        ),
      ),
    );
  }

  /// "Como en la imagen": blurred background, cover card, lyrics / queue
  /// sheet that rises from the bottom.
  Widget _buildImageStyleLayout(
    BuildContext context,
    TrackDto track,
    bool downloaded,
    DownloadTaskDto? dlTask,
    PlaylistController? playlists,
    double topPad,
    double bottomPad,
  ) {
    final downloading = dlTask?.status == DownloadStatus.downloading ||
        dlTask?.status == DownloadStatus.queued;
    final isFav = playlists != null && playlists.isFavorite(track.id);
    final collection = widget.player.activeCollection;
    final canOpenArtist =
        widget.onOpenArtist != null && track.artistLine.isNotEmpty;

    final queueOpen = _panel == _Panel.queue;
    final column = Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(8, topPad + 6, 8, 0),
          child: Row(
            children: [
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(46, 46),
                onPressed: () => Navigator.of(context).pop(),
                child: const Icon(
                  CupertinoIcons.chevron_down,
                  color: CupertinoColors.white,
                  size: 28,
                ),
              ),
              Expanded(
                child: Center(
                  child: _panel == _Panel.queue && collection != null
                      ? Text(
                          collection.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(46, 46),
                onPressed: () => _showBackgroundPicker(context),
                child: const Icon(
                  CupertinoIcons.photo,
                  color: CupertinoColors.white,
                  size: 26,
                ),
              ),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(46, 46),
                onPressed: () => showTrackContextMenu(
                  context,
                  track: track,
                  playerController: widget.player,
                  downloadController: widget.downloads,
                ),
                child: const Icon(
                  CupertinoIcons.ellipsis_vertical,
                  color: CupertinoColors.white,
                  size: 24,
                ),
              ),
            ],
          ),
        ),

        // Cover area: shrinks by itself when the sheet below grows.
        Expanded(
          child: LayoutBuilder(
            builder: (context, c) {
              final side = math.max(
                80.0,
                math.min(c.maxWidth - 56, c.maxHeight - 8),
              );
              final style = widget.player.settings.coverStyle;
              final carousel =
                  style == CoverStyle.cover || style == CoverStyle.disc;
              final Widget cover = switch (style) {
                CoverStyle.wide => const SizedBox.shrink(),
                CoverStyle.video => SizedBox(
                  width: side,
                  height: side,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x73000000),
                          blurRadius: 36,
                          offset: Offset(0, 16),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(22),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ArtworkImage(
                            thumbs: track.thumbs,
                            size: side,
                            borderRadius: 0,
                            cdnPx: 800,
                          ),
                          if (CanvasBackground.supported)
                            CanvasBackground(
                              player: widget.player,
                              visible: true,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                CoverStyle.cover || CoverStyle.disc => SizedBox(
                  width: side,
                  height: side,
                  child: SwipeArtworkCarousel(
                    player: widget.player,
                    size: side,
                    borderRadius: 22,
                  ),
                ),
              };
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragEnd: carousel ? null : _onCoverSwipe,
                onLongPress: () => _showBackgroundPicker(context),
                child: Center(child: cover),
              );
            },
          ),
        ),

        _buildStatusBanners(),

        Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 18, 0),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MarqueeText(
                      text: track.title,
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: canOpenArtist
                          ? () => _handleArtistTap(context, track)
                          : null,
                      child: Text(
                        track.artistLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xB3FFFFFF),
                          fontSize: 18,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (!downloaded && !downloading) {
                    widget.downloads.downloadTrack(track);
                  }
                },
                child: Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0x80FFFFFF),
                      width: 1.2,
                    ),
                  ),
                  child: downloading && dlTask != null
                      ? DownloadIndicator(
                          task: dlTask,
                          size: 22,
                          color: CupertinoColors.white,
                        )
                      : Icon(
                          downloaded
                              ? CupertinoIcons.checkmark_alt
                              : CupertinoIcons.arrow_down_to_line,
                          color: CupertinoColors.white,
                          size: 20,
                        ),
                ),
              ),
              const SizedBox(width: 8),
              playlists == null
                  ? const SizedBox(width: 44, height: 44)
                  : FavoriteStarButton(
                      isFavorite: isFav,
                      downloading: dlTask?.status == DownloadStatus.downloading,
                      downloadProgress: dlTask?.progress ?? 0.0,
                      onTap: () => _toggleFavorite(track, playlists),
                    ),
              const SizedBox(width: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _togglePanel(_Panel.queue),
                child: Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _panel == _Panel.queue
                        ? const Color(0x55FFFFFF)
                        : const Color(0x26FFFFFF),
                    border: Border.all(
                      color: const Color(0x66FFFFFF),
                      width: 1,
                    ),
                  ),
                  child: const Icon(
                    CupertinoIcons.list_bullet,
                    color: CupertinoColors.white,
                    size: 20,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _buildScrubber(),
        const SizedBox(height: 6),
        _buildGlassTransport(),
        const SizedBox(height: 14),
        queueOpen
            ? SizedBox(height: 64 + bottomPad)
            : _buildImagePanel(context, bottomPad),
      ],
    );
    if (!queueOpen) return column;
    // The queue floats over the player: the cover stays big (dimmed) behind.
    return Stack(
      children: [
        column,
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _togglePanel(_Panel.queue),
            child: const ColoredBox(color: Color(0x80000000)),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _buildImagePanel(context, bottomPad),
        ),
      ],
    );
  }

  /// Bottom sheet: closed strip, "Letras" or "Fila de reproducción".
  Widget _buildImagePanel(BuildContext context, double bottomPad) {
    final h = MediaQuery.of(context).size.height;
    final topInset = MediaQuery.of(context).padding.top;
    final target = switch (_panel) {
      _Panel.none => 64.0,
      _Panel.lyrics => h * (_panelTall ? 0.74 : 0.32),
      // Dragging the queue up makes it full screen.
      _Panel.queue =>
        _panelTall ? h - topInset - 8 - bottomPad : h * 0.62,
    };
    final total = target + bottomPad;

    final Widget body;
    if (_panel == _Panel.none) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 0),
        child: Row(
          children: [
            const Icon(
              CupertinoIcons.music_note,
              color: CupertinoColors.white,
              size: 20,
            ),
            const SizedBox(width: 12),
            const Text(
              'Letras',
              style: TextStyle(
                color: CupertinoColors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            const Icon(
              CupertinoIcons.chevron_up,
              color: Color(0x99FFFFFF),
              size: 18,
            ),
          ],
        ),
      );
    } else if (_panel == _Panel.lyrics) {
      body = Expanded(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 8, 0),
              child: Row(
                children: [
                  const Icon(
                    CupertinoIcons.music_note,
                    color: CupertinoColors.white,
                    size: 22,
                  ),
                  const SizedBox(width: 14),
                  const Text(
                    'Letras',
                    style: TextStyle(
                      color: CupertinoColors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(44, 44),
                    onPressed: () => _openFullScreenLyrics(context),
                    child: const Icon(
                      CupertinoIcons.arrow_up_left_arrow_down_right,
                      color: CupertinoColors.white,
                      size: 20,
                    ),
                  ),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(44, 44),
                    onPressed: () => _togglePanel(_Panel.lyrics),
                    child: const Icon(
                      CupertinoIcons.xmark,
                      color: CupertinoColors.white,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LyricsView(
                player: widget.player,
                lyrics: widget.lyrics,
                downloads: widget.downloads,
              ),
            ),
          ],
        ),
      );
    } else {
      body = Expanded(child: _buildQueuePanel(context));
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragEnd: _onPanelDrag,
      onTap: _panel == _Panel.none ? () => _togglePanel(_Panel.lyrics) : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        height: total,
        child: ClipRRect(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(_panel == _Panel.queue ? 34 : 28),
          ),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: Color(0x8C161616),
                border: Border(
                  top: BorderSide(color: Color(0x26FFFFFF), width: 0.8),
                ),
              ),
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: total,
                  maxHeight: total,
                  child: Column(
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 44,
                        height: 5,
                        decoration: BoxDecoration(
                          color: const Color(0x66FFFFFF),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      const SizedBox(height: 10),
                      body,
                      SizedBox(height: bottomPad),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// "Fila de reproducción": current song, up next (swipe left to remove,
  /// drag the three lines to reorder), quick toggles and sound settings.
  Widget _buildQueuePanel(BuildContext context) {
    final player = widget.player;
    final q = player.queue;
    final cur = player.currentIndex;
    final valid = cur >= 0 && cur < q.length;
    final firstUp = valid ? cur + 1 : 0;
    final upcoming = valid ? q.sublist(cur + 1) : q;
    final current = valid ? q[cur] : null;
    final collection = player.activeCollection;
    final repeat = player.repeat;

    Widget songInfo(TrackDto t) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: CupertinoColors.white,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            t.artistLine,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xB3FFFFFF), fontSize: 14),
          ),
        ],
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 18, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Fila de reproducción',
                          style: TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (collection != null)
                          Text(
                            'Reproduciendo ${collection.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xB3FFFFFF),
                              fontSize: 14,
                            ),
                          ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _queueEdit = !_queueEdit),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: _queueEdit
                            ? const Color(0x55FFFFFF)
                            : const Color(0x2EFFFFFF),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Text(
                        _queueEdit ? 'Listo' : 'Editar',
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (current != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    ArtworkImage(
                      thumbs: current.thumbs,
                      size: 52,
                      borderRadius: 8,
                      cdnPx: 226,
                    ),
                    const SizedBox(width: 14),
                    songInfo(current),
                    Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: CupertinoColors.white,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        player.isPlaying
                            ? CupertinoIcons.waveform
                            : CupertinoIcons.play_fill,
                        color: const Color(0xFF111111),
                        size: 19,
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: upcoming.isEmpty
                  ? const Center(
                      child: Text(
                        'No hay más canciones en la fila',
                        style: TextStyle(color: Color(0x99FFFFFF)),
                      ),
                    )
                  : ReorderableList(
                      padding: EdgeInsets.zero,
                      itemCount: upcoming.length,
                      buildDefaultDragHandles: false,
                      onReorder: (o, n) =>
                          player.moveInQueue(firstUp + o, firstUp + n),
                      itemBuilder: (context, i) {
                        final t = upcoming[i];
                        final idx = firstUp + i;
                        return Dismissible(
                          key: ValueKey('queue_${idx}_${t.id}'),
                          direction: DismissDirection.endToStart,
                          onDismissed: (_) => player.removeFromQueue(idx),
                          background: Container(
                            color: const Color(0xCCFF3B30),
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 26),
                            child: const Icon(
                              CupertinoIcons.trash,
                              color: CupertinoColors.white,
                              size: 24,
                            ),
                          ),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => player.jumpToIndex(idx),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 22,
                                vertical: 7,
                              ),
                              child: Row(
                                children: [
                                  if (_queueEdit)
                                    GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => player.removeFromQueue(idx),
                                      child: const Padding(
                                        padding: EdgeInsets.only(right: 12),
                                        child: Icon(
                                          CupertinoIcons.minus_circle_fill,
                                          color: Color(0xFFFF453A),
                                          size: 24,
                                        ),
                                      ),
                                    ),
                                  ArtworkImage(
                                    thumbs: t.thumbs,
                                    size: 52,
                                    borderRadius: 8,
                                    cdnPx: 226,
                                  ),
                                  const SizedBox(width: 14),
                                  songInfo(t),
                                  ReorderableDragStartListener(
                                    index: i,
                                    child: const Padding(
                                      padding: EdgeInsets.fromLTRB(14, 8, 2, 8),
                                      child: Icon(
                                        CupertinoIcons.line_horizontal_3,
                                        color: Color(0xCCFFFFFF),
                                        size: 26,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 10),
              child: Row(
                children: [
                  _QueueChip(
                    icon: CupertinoIcons.infinite,
                    label: 'Automático',
                    active: player.autoplayRadio,
                    onTap: player.toggleAutoplayRadio,
                  ),
                  const SizedBox(width: 8),
                  _QueueChip(
                    icon: CupertinoIcons.shuffle,
                    label: 'Aleatorio',
                    active: player.shuffle,
                    onTap: () {
                      player.toggleShuffle();
                      _flashToast(
                        player.shuffle ? 'Reorganizado' : 'Orden original',
                      );
                    },
                  ),
                  const SizedBox(width: 8),
                  _QueueChip(
                    icon: repeat.repeatsSong
                        ? CupertinoIcons.repeat_1
                        : CupertinoIcons.repeat,
                    label: 'Repetir',
                    active: repeat != PlaybackRepeatMode.off,
                    onTap: player.cycleRepeat,
                  ),
                  const SizedBox(width: 8),
                  ListenableBuilder(
                    listenable: player.sleepTimer,
                    builder: (context, _) => _QueueChip(
                      icon: CupertinoIcons.timer,
                      label: 'Temporizador',
                      active: player.sleepTimer.isActive,
                      onTap: () =>
                          SleepTimerSheet.show(context, player.sleepTimer),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              height: 0.6,
              margin: const EdgeInsets.symmetric(horizontal: 22),
              color: const Color(0x33FFFFFF),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => EqualizerSheet.show(context, player.equalizer),
              child: const Padding(
                padding: EdgeInsets.fromLTRB(22, 12, 22, 6),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.gear,
                      color: CupertinoColors.white,
                      size: 26,
                    ),
                    SizedBox(width: 16),
                    Expanded(
                      child: Text(
                        'Configuración de sonido',
                        style: TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Icon(
                      CupertinoIcons.chevron_forward,
                      color: CupertinoColors.white,
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_toast != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 150,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xE62A2A2E),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Text(
                  _toast!,
                  style: const TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Swipe on the cover: left = next song, right = previous.
  void _onCoverSwipe(DragEndDetails d) {
    final v = d.velocity.pixelsPerSecond.dx;
    if (v < -350) {
      HapticFeedback.mediumImpact();
      widget.player.skipNext();
    } else if (v > 350) {
      HapticFeedback.mediumImpact();
      widget.player.skipPrevious(restartIfPlayed: false);
    }
  }

  Widget _buildCollectionPill(BuildContext context) {
    final collection = widget.player.activeCollection;
    if (collection == null || widget.onOpenActiveCollection == null) {
      return const SizedBox.shrink();
    }
    return GestureDetector(
      onTap: () {
        Navigator.of(context).pop();
        widget.onOpenActiveCollection!();
      },
      child: _GlassPill(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              collection.isAlbum
                  ? CupertinoIcons.music_albums_fill
                  : CupertinoIcons.music_note_list,
              size: 13,
              color: const Color(0xDDFFFFFF),
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Text(
                collection.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "Buffering…" hint and the playback error with its retry button.
  Widget _buildStatusBanners() {
    final hint = widget.player.statusHint;
    final error = widget.player.error;
    if (hint == null && error == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 0, 26, 10),
      child: error != null
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0x33FF3B30),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0x55FF453A), width: 0.7),
              ),
              child: Row(
                children: [
                  const Icon(
                    CupertinoIcons.wifi_slash,
                    color: Color(0xFFFF6961),
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      error,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: Size.zero,
                    onPressed: widget.player.retryCurrent,
                    child: const Text(
                      'Reintentar',
                      style: TextStyle(
                        color: Color(0xFFFF8A80),
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0x26FFFFFF),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CupertinoActivityIndicator(
                    radius: 8,
                    color: CupertinoColors.white,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      hint!,
                      style: const TextStyle(
                        color: Color(0xEEFFFFFF),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  /// Shuffle · previous · big glass play · next · repeat.
  Widget _buildGlassTransport() {
    final player = widget.player;
    final repeat = player.repeat;
    final busy = player.loadingTrack || player.isBuffering;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _PlaybackModeButton(
            icon: CupertinoIcons.shuffle,
            active: player.shuffle,
            caption: null,
            compact: false,
            onTap: () {
              HapticFeedback.selectionClick();
              player.toggleShuffle();
            },
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.lightImpact();
              player.skipPrevious();
            },
            child: const SizedBox(
              width: 56,
              height: 56,
              child: Icon(
                CupertinoIcons.backward_end_fill,
                color: CupertinoColors.white,
                size: 30,
              ),
            ),
          ),
          _GlassCircle(
            size: 78,
            active: true,
            rim: true,
            onTap: () {
              if (busy) return;
              HapticFeedback.lightImpact();
              player.togglePlayPause();
            },
            child: busy
                ? const CupertinoActivityIndicator(
                    radius: 14,
                    color: CupertinoColors.white,
                  )
                : Icon(
                    player.isPlaying
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    color: CupertinoColors.white,
                    size: 38,
                  ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.lightImpact();
              player.skipNext();
            },
            child: const SizedBox(
              width: 56,
              height: 56,
              child: Icon(
                CupertinoIcons.forward_end_fill,
                color: CupertinoColors.white,
                size: 30,
              ),
            ),
          ),
          _PlaybackModeButton(
            icon: repeat.repeatsSong
                ? CupertinoIcons.repeat_1
                : CupertinoIcons.repeat,
            active: repeat != PlaybackRepeatMode.off,
            caption: switch (repeat) {
              PlaybackRepeatMode.off => null,
              PlaybackRepeatMode.all => 'Todo',
              PlaybackRepeatMode.once => '1 vez',
              PlaybackRepeatMode.one => 'Bucle',
            },
            compact: false,
            onTap: () {
              HapticFeedback.selectionClick();
              player.cycleRepeat();
            },
          ),
        ],
      ),
    );
  }

  /// Row of glass buttons: favorite · lyrics · sleep timer · equalizer ·
  /// offline copy · queue.
  Widget _buildGlassActionRow(
    TrackDto track,
    bool downloaded,
    DownloadTaskDto? dlTask,
    PlaylistController? playlists,
  ) {
    const double s = 48;
    const icon = CupertinoColors.white;
    final downloading = dlTask?.status == DownloadStatus.downloading ||
        dlTask?.status == DownloadStatus.queued;
    final isFav = playlists != null && playlists.isFavorite(track.id);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _GlassCircle(
            size: s,
            active: isFav,
            onTap: playlists == null
                ? null
                : () => _toggleFavorite(track, playlists),
            child: playlists == null
                ? const Icon(CupertinoIcons.heart, color: icon, size: 22)
                : FavoriteStarButton(
                    isFavorite: isFav,
                    downloading: dlTask?.status == DownloadStatus.downloading,
                    downloadProgress: dlTask?.progress ?? 0.0,
                    onTap: () => _toggleFavorite(track, playlists),
                  ),
          ),
          _GlassCircle(
            size: s,
            active: _mode == _NowPlayingMode.lyrics,
            onTap: () => setState(() {
              _mode = _mode == _NowPlayingMode.lyrics
                  ? _NowPlayingMode.artwork
                  : _NowPlayingMode.lyrics;
            }),
            child: const _LyricsBubbleIcon(),
          ),
          ListenableBuilder(
            listenable: widget.player.sleepTimer,
            builder: (context, _) {
              final timer = widget.player.sleepTimer;
              return _GlassCircle(
                size: s,
                active: timer.isActive,
                onTap: () => SleepTimerSheet.show(context, timer),
                child: timer.isActive
                    ? Text(
                        timer.isEndOfTrack ? 'Fin' : timer.label,
                        style: const TextStyle(
                          color: icon,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      )
                    : const Icon(CupertinoIcons.moon_zzz, color: icon, size: 22),
              );
            },
          ),
          ListenableBuilder(
            listenable: widget.player.equalizer,
            builder: (context, _) => _GlassCircle(
              size: s,
              active: widget.player.equalizer.enabled,
              onTap: () => EqualizerSheet.show(context, widget.player.equalizer),
              child: const Icon(
                CupertinoIcons.slider_horizontal_3,
                color: icon,
                size: 22,
              ),
            ),
          ),
          _GlassCircle(
            size: s,
            active: downloaded,
            onTap: () {
              if (!downloaded && !downloading) {
                widget.downloads.downloadTrack(track);
              }
            },
            child: downloading && dlTask != null
                ? DownloadIndicator(task: dlTask, size: 24, color: icon)
                : Icon(
                    downloaded
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.cloud_download,
                    color: icon,
                    size: 22,
                  ),
          ),
          _GlassCircle(
            size: s,
            active: _mode == _NowPlayingMode.queue,
            onTap: () => setState(() {
              _mode = _mode == _NowPlayingMode.queue
                  ? _NowPlayingMode.artwork
                  : _NowPlayingMode.queue;
            }),
            child: const Icon(CupertinoIcons.list_bullet, color: icon, size: 22),
          ),
        ],
      ),
    );
  }

  Widget _buildScrubber() {
    final totalMs = widget.player.duration.inMilliseconds;
    final posMs = _dragValue != null
        ? (_dragValue! * totalMs).round()
        : widget.player.position.inMilliseconds;
    final sliderVal = totalMs > 0 ? (posMs / totalMs).clamp(0.0, 1.0) : 0.0;
    final remainingMs = (totalMs - posMs).clamp(0, totalMs);
    final isScrubbing = _dragValue != null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth.clamp(1.0, double.infinity);

              void updateDrag(double localDx) {
                final v = (localDx / width).clamp(0.0, 1.0);
                setState(() => _dragValue = v);
              }

              void finishDrag() {
                final v = _dragValue;
                setState(() => _dragValue = null);
                HapticFeedback.selectionClick();
                if (v != null && totalMs > 0) {
                  widget.player.seek(
                    Duration(milliseconds: (v * totalMs).round()),
                  );
                }
              }

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) {
                  HapticFeedback.selectionClick();
                  final v = (d.localPosition.dx / width).clamp(0.0, 1.0);
                  if (totalMs > 0) {
                    widget.player.seek(
                      Duration(milliseconds: (v * totalMs).round()),
                    );
                  }
                },
                onHorizontalDragStart: (d) {
                  HapticFeedback.selectionClick();
                  updateDrag(d.localPosition.dx);
                },
                onHorizontalDragUpdate: (d) => updateDrag(d.localPosition.dx),
                onHorizontalDragEnd: (_) => finishDrag(),
                onHorizontalDragCancel: () => setState(() => _dragValue = null),
                child: SizedBox(
                  height: 28,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      height: isScrubbing ? 9.5 : 5.5,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: const Color(0x38FFFFFF),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: sliderVal,
                          child: Container(
                            decoration: BoxDecoration(
                              color: isScrubbing
                                  ? CupertinoColors.white
                                  : const Color(0xD9FFFFFF),
                              borderRadius: BorderRadius.circular(6),
                              boxShadow: isScrubbing
                                  ? const [
                                      BoxShadow(
                                        color: Color(0x66FFFFFF),
                                        blurRadius: 10,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _fmtMs(posMs),
                style: TextStyle(
                  color: isScrubbing
                      ? CupertinoColors.white
                      : const Color(0x99FFFFFF),
                  fontSize: 12,
                  fontWeight: isScrubbing ? FontWeight.w600 : FontWeight.w400,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '-${_fmtMs(remainingMs)}',
                style: TextStyle(
                  color: isScrubbing
                      ? CupertinoColors.white
                      : const Color(0x99FFFFFF),
                  fontSize: 12,
                  fontWeight: isScrubbing ? FontWeight.w600 : FontWeight.w400,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTransportControls({bool compact = false}) {
    final playSize = compact ? 36.0 : 46.0;
    final skipSize = compact ? 26.0 : 32.0;
    final gap = compact ? 2.0 : 6.0;
    final player = widget.player;
    final repeat = player.repeat;

    // Scales down instead of overflowing on narrow phones.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PlaybackModeButton(
            icon: CupertinoIcons.shuffle,
            active: player.shuffle,
            caption: null,
            compact: compact,
            onTap: () {
              HapticFeedback.selectionClick();
              player.toggleShuffle();
            },
          ),
          SizedBox(width: gap),
          CupertinoButton(
            onPressed: () {
              HapticFeedback.lightImpact();
              widget.player.skipPrevious();
            },
            child: Icon(
              CupertinoIcons.backward_fill,
              color: CupertinoColors.white,
              size: skipSize,
            ),
          ),
          SizedBox(width: compact ? 8 : 14),
          if (widget.player.loadingTrack || widget.player.isBuffering)
            SizedBox(
              width: playSize,
              height: playSize,
              child: const Center(
                child: CupertinoActivityIndicator(radius: 14),
              ),
            )
          else
            CupertinoButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                widget.player.togglePlayPause();
              },
              child: Icon(
                widget.player.isPlaying
                    ? CupertinoIcons.pause_fill
                    : CupertinoIcons.play_fill,
                color: CupertinoColors.white,
                size: playSize,
              ),
            ),
          SizedBox(width: compact ? 8 : 14),
          CupertinoButton(
            onPressed: () {
              HapticFeedback.lightImpact();
              widget.player.skipNext();
            },
            child: Icon(
              CupertinoIcons.forward_fill,
              color: CupertinoColors.white,
              size: skipSize,
            ),
          ),
          SizedBox(width: gap),
          _PlaybackModeButton(
            icon: repeat.repeatsSong
                ? CupertinoIcons.repeat_1
                : CupertinoIcons.repeat,
            active: repeat != PlaybackRepeatMode.off,
            caption: switch (repeat) {
              PlaybackRepeatMode.off => null,
              PlaybackRepeatMode.all => 'Todo',
              PlaybackRepeatMode.once => '1 vez',
              PlaybackRepeatMode.one => 'Bucle',
            },
            compact: compact,
            onTap: () {
              HapticFeedback.selectionClick();
              player.cycleRepeat();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(
    dynamic track,
    bool downloaded,
    DownloadTaskDto? dlTask,
    PlaylistController? playlists,
  ) {
    final downloading = dlTask?.status == DownloadStatus.downloading ||
        dlTask?.status == DownloadStatus.queued;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 26),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Favorite star: in the thumb zone, next to the other bottom buttons.
          if (playlists != null)
            FavoriteStarButton(
              isFavorite: playlists.isFavorite(track.id),
              downloading: dlTask?.status == DownloadStatus.downloading,
              downloadProgress: dlTask?.progress ?? 0.0,
              onTap: () => _toggleFavorite(track, playlists),
            ),
          _ModeButton(
            icon: CupertinoIcons.quote_bubble_fill,
            active: _mode == _NowPlayingMode.lyrics,
            onTap: () => setState(() {
              _mode = _mode == _NowPlayingMode.lyrics
                  ? _NowPlayingMode.artwork
                  : _NowPlayingMode.lyrics;
            }),
          ),
          ListenableBuilder(
            listenable: widget.player.sleepTimer,
            builder: (context, _) {
              final timer = widget.player.sleepTimer;
              return Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  _ModeButton(
                    icon: timer.isActive
                        ? CupertinoIcons.moon_zzz_fill
                        : CupertinoIcons.moon_zzz,
                    active: timer.isActive,
                    onTap: () => SleepTimerSheet.show(context, timer),
                  ),
                  if (timer.isActive)
                    Positioned(
                      bottom: -13,
                      child: Text(
                        timer.isEndOfTrack ? 'Fin' : timer.label,
                        style: const TextStyle(
                          color: Color(0xCCFFFFFF),
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          ListenableBuilder(
            listenable: widget.player.equalizer,
            builder: (context, _) => _ModeButton(
              icon: CupertinoIcons.slider_horizontal_3,
              active: widget.player.equalizer.enabled,
              onTap: () => EqualizerSheet.show(context, widget.player.equalizer),
            ),
          ),
          if (downloading && dlTask != null)
            SizedBox(
              width: 42,
              height: 36,
              child: Center(
                child: DownloadIndicator(
                  task: dlTask,
                  size: 24,
                  color: CupertinoColors.white,
                ),
              ),
            )
          else
            _ModeButton(
              icon: downloaded
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.cloud_download,
              active: downloaded,
              onTap: () {
                if (!downloaded) {
                  widget.downloads.downloadTrack(track);
                }
              },
            ),
          _ModeButton(
            icon: CupertinoIcons.list_bullet,
            active: _mode == _NowPlayingMode.queue,
            onTap: () => setState(() {
              _mode = _mode == _NowPlayingMode.queue
                  ? _NowPlayingMode.artwork
                  : _NowPlayingMode.queue;
            }),
          ),
        ],
      ),
    );
  }

  /// Star: adds/removes from "Favoritos"; when marked, the song also
  /// downloads in the background for offline listening.
  Future<void> _toggleFavorite(
    TrackDto track,
    PlaylistController playlists,
  ) async {
    HapticFeedback.mediumImpact();
    final nowFavorite = await playlists.toggleFavorite(track);
    if (nowFavorite && !widget.downloads.isDownloaded(track.id)) {
      // Fire-and-forget: progress is shown as a ring around the star.
      widget.downloads.downloadTrack(track);
    }
  }

  void _handleArtistTap(BuildContext context, TrackDto track) {
    final cb = widget.onOpenArtist;
    if (cb == null) return;
    final artists = track.artists
        .where((a) => a.name.trim().isNotEmpty)
        .toList();
    if (artists.isEmpty) return;

    if (artists.length == 1) {
      Navigator.of(context).pop();
      cb(artists.first);
      return;
    }

    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Ver artista'),
        actions: [
          for (final a in artists)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).pop();
                cb(a);
              },
              child: Text(a.name),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancelar'),
        ),
      ),
    );
  }

  static String _fmtMs(int ms) {
    final totalSecs = (ms / 1000).floor().clamp(0, 86400);
    final m = totalSecs ~/ 60;
    final s = totalSecs % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

/// Shuffle / repeat next to the transport: dimmed when off, white with a
/// dot (or a caption such as "1 vez" / "Bucle") when on.
class _PlaybackModeButton extends StatelessWidget {
  final IconData icon;
  final bool active;
  final String? caption;
  final bool compact;
  final VoidCallback onTap;

  const _PlaybackModeButton({
    required this.icon,
    required this.active,
    required this.caption,
    required this.compact,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? CupertinoColors.white : const Color(0x80FFFFFF);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 160),
              child: Icon(
                icon,
                key: ValueKey(icon),
                color: color,
                size: compact ? 19 : 22,
              ),
            ),
            Positioned(
              bottom: compact ? -2 : -4,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 160),
                child: caption != null
                    ? Text(
                        caption!,
                        key: ValueKey(caption),
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      )
                    : active
                    ? Container(
                        key: const ValueKey('dot'),
                        width: 4,
                        height: 4,
                        decoration: const BoxDecoration(
                          color: CupertinoColors.white,
                          shape: BoxShape.circle,
                        ),
                      )
                    : const SizedBox.shrink(key: ValueKey('none')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeButton extends StatelessWidget {
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  const _ModeButton({
    required this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 42,
        height: 36,
        decoration: BoxDecoration(
          color: active ? const Color(0x33FFFFFF) : CupertinoColors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          icon,
          size: 22,
          color: active ? CupertinoColors.white : const Color(0x99FFFFFF),
        ),
      ),
    );
  }
}

/// Round frosted-glass button used by the full-bleed player.
class _GlassCircle extends StatelessWidget {
  final double size;
  final Widget child;
  final bool active;
  final bool rim;
  final VoidCallback? onTap;

  const _GlassCircle({
    required this.size,
    required this.child,
    this.active = false,
    this.rim = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: active
                    ? const [Color(0x59FFFFFF), Color(0x1FFFFFFF)]
                    : const [Color(0x33FFFFFF), Color(0x0FFFFFFF)],
              ),
              border: Border.all(
                color: rim ? const Color(0x99FFFFFF) : const Color(0x4DFFFFFF),
                width: rim ? 1.4 : 0.9,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Rounded frosted-glass capsule (quality badge, volume bar, collection).
class _GlassPill extends StatelessWidget {
  final double height;
  final EdgeInsetsGeometry padding;
  final Widget child;

  const _GlassPill({
    required this.height,
    required this.padding,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          height: height,
          padding: padding,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0x1FFFFFFF),
            borderRadius: BorderRadius.circular(height / 2),
            border: Border.all(color: const Color(0x38FFFFFF), width: 0.8),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Speech bubble with a music note, for the lyrics button.
class _LyricsBubbleIcon extends StatelessWidget {
  const _LyricsBubbleIcon();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 26,
      height: 26,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(
            CupertinoIcons.chat_bubble,
            color: CupertinoColors.white,
            size: 26,
          ),
          Padding(
            padding: EdgeInsets.only(bottom: 2),
            child: Icon(
              CupertinoIcons.music_note,
              color: CupertinoColors.white,
              size: 12,
            ),
          ),
        ],
      ),
    );
  }
}

/// Square toggle used in the queue sheet (auto-play, shuffle, repeat, timer).
class _QueueChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _QueueChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          height: 70,
          decoration: BoxDecoration(
            color: active ? const Color(0x47FFFFFF) : const Color(0x1FFFFFFF),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: CupertinoColors.white, size: 24),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/scheduler.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';
import '../../controller/lyrics_controller.dart';
import '../../controller/player_controller.dart';
import '../../dto/lyrics_dto.dart';
import 'widgets/community_lyrics_banner.dart';
import 'widgets/custom_lyrics_editor_sheet.dart';
import 'widgets/lyric_video_stage.dart';
import 'widgets/lyrics_share_sheet.dart';

/// Apple Music-style synced Karaoke Lyrics view.
/// Features 60fps interpolated timing, depth-of-field blur on inactive lines,
/// springy scale & glow transitions, word/syllable lift-and-sweep animation,
/// breathing instrumental dots, tap-to-seek, provider switcher, and translation.
class LyricsView extends StatefulWidget {
  final PlayerController player;
  final LyricsController lyrics;
  final DownloadController? downloads;

  const LyricsView({
    super.key,
    required this.player,
    required this.lyrics,
    this.downloads,
  });

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView>
    with SingleTickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _lastActiveIndex = -1;
  DateTime? _userScrolledAt;

  // High-frequency 60fps position interpolation so word-by-word and
  // line-sweep animations stay silky-smooth between just_audio position ticks.
  late final Ticker _ticker;
  Duration _anchorPos = Duration.zero;
  DateTime _anchorTime = DateTime.now();
  Duration _smoothPos = Duration.zero;

  @override
  void initState() {
    super.initState();
    _anchorPos = widget.player.position;
    _smoothPos = _anchorPos;
    _anchorTime = DateTime.now();
    widget.player.addListener(_onPlayerUpdate);
    _ticker = createTicker(_onTick)..start();
  }

  void _onPlayerUpdate() {
    final pos = widget.player.position;
    if (pos != _anchorPos) {
      _anchorPos = pos;
      _anchorTime = DateTime.now();
      _smoothPos = pos;
    }
  }

  void _onTick(Duration _) {
    if (!mounted) return;
    if (!widget.player.isPlaying) return;

    final elapsed = DateTime.now().difference(_anchorTime);
    // Clamp extrapolation to avoid overshooting if audio stalls/buffers.
    final clampedElapsed = elapsed.inMilliseconds.clamp(0, 350);
    var nextPos = _anchorPos + Duration(milliseconds: clampedElapsed);
    final total = widget.player.duration;
    if (total > Duration.zero && nextPos > total) {
      nextPos = total;
    }

    if ((nextPos.inMilliseconds - _smoothPos.inMilliseconds).abs() >= 14) {
      setState(() {
        _smoothPos = nextPos;
      });
    }
  }

  @override
  void dispose() {
    widget.player.removeListener(_onPlayerUpdate);
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _isUserScrolling =>
      _userScrolledAt != null &&
      DateTime.now().difference(_userScrolledAt!) < const Duration(seconds: 5);

  void _maybeAutoScroll(int activeIndex) {
    if (activeIndex < 0 || activeIndex == _lastActiveIndex) return;
    _lastActiveIndex = activeIndex;

    if (_isUserScrolling) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _lineKeys[activeIndex]?.currentContext;
      if (ctx != null && mounted) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.28,
          duration: const Duration(milliseconds: 700),
          curve: const Cubic(0.22, 1.0, 0.36, 1.0),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.player, widget.lyrics]),
      builder: (context, _) {
        if (widget.lyrics.loading) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CupertinoActivityIndicator(radius: 13),
                SizedBox(height: 12),
                Text(
                  'Buscando letras...',
                  style: TextStyle(color: Color(0xBBFFFFFF), fontSize: 15),
                ),
              ],
            ),
          );
        }

        final l = widget.lyrics.activeLyrics;
        if (l == null || l.lines.isEmpty) {
          final track = widget.player.currentTrack;
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'No hay letras disponibles para esta canción.',
                    style: TextStyle(color: Color(0xAAFFFFFF), fontSize: 16),
                    textAlign: TextAlign.center,
                  ),
                  if (track != null) ...[
                    const SizedBox(height: 16),
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 11,
                      ),
                      color: AppleMusicTheme.accent,
                      borderRadius: BorderRadius.circular(18),
                      onPressed: () => CustomLyricsEditorSheet.show(
                        context,
                        track: track,
                        player: widget.player,
                        lyrics: widget.lyrics,
                        downloads: widget.downloads,
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.pencil_ellipsis_rectangle,
                            color: CupertinoColors.white,
                            size: 18,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Agregar letra y sincronizar',
                            style: TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 14,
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
          );
        }

        final pos = widget.player.isPlaying ? _smoothPos : widget.player.position;
        final activeIdx = widget.lyrics.activeLineIndex(pos);
        final effMs = widget.lyrics.effectiveTimeMs(pos);
        final userScrolling = _isUserScrolling;
        final style = widget.lyrics.displayStyle;
        final useVideoStage =
            style != LyricsDisplayStyle.appleMusic && l.sync != LyricsSyncType.none;

        if (useVideoStage) {
          // Force the list to re-center on the active line when returning.
          _lastActiveIndex = -1;
          return Column(
            children: [
              _buildToolbar(context, l),
              CommunityLyricsBanner(
                lyrics: widget.lyrics,
                track: widget.player.currentTrack,
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 420),
                  child: LyricVideoStage(
                    key: ValueKey(style),
                    lyrics: l,
                    style: style,
                    activeIndex: activeIdx,
                    effectiveMs: effMs,
                    accent: widget.player.palette.accent,
                    translations: widget.lyrics.showTranslation
                        ? widget.lyrics.extras?.translated
                        : null,
                    onSeek: (ms) =>
                        widget.player.seek(Duration(milliseconds: ms)),
                  ),
                ),
              ),
            ],
          );
        }

        _maybeAutoScroll(activeIdx);

        return Column(
          children: [
            _buildToolbar(context, l),
            CommunityLyricsBanner(
              lyrics: widget.lyrics,
              track: widget.player.currentTrack,
            ),
            Expanded(
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x00FFFFFF),
                    Color(0xFFFFFFFF),
                    Color(0xFFFFFFFF),
                    Color(0x00FFFFFF),
                  ],
                  stops: [0.0, 0.08, 0.86, 1.0],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: NotificationListener<ScrollStartNotification>(
                  onNotification: (n) {
                    if (n.dragDetails != null) {
                      setState(() => _userScrolledAt = DateTime.now());
                    }
                    return false;
                  },
                  child: ListView.builder(
                    controller: _scroll,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: const EdgeInsets.fromLTRB(26, 44, 26, 180),
                    itemCount: l.lines.length + (l.songwriters.isNotEmpty ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == l.lines.length) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 32),
                          child: Text(
                            'Compositores: ${l.songwriters.join(', ')}',
                            style: const TextStyle(
                              color: Color(0x77FFFFFF),
                              fontSize: 13,
                            ),
                          ),
                        );
                      }

                      final line = l.lines[index];
                      final isSynced = l.sync != LyricsSyncType.none;
                      final isActive = !isSynced || index == activeIdx;
                      final isPast = isSynced && index < activeIdx;
                      final distance = (!isSynced || activeIdx < 0)
                          ? 0
                          : (index - activeIdx).abs();
                      final key = _lineKeys.putIfAbsent(index, () => GlobalKey());

                      final trans = widget.lyrics.showTranslation
                          ? widget.lyrics.extras?.translated.elementAtOrNull(index)
                          : null;
                      final roman = widget.lyrics.showTranslation
                          ? widget.lyrics.extras?.romanized.elementAtOrNull(index)
                          : null;

                      return Container(
                        key: key,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onLongPress: line.instrumental || line.text.trim().isEmpty
                              ? null
                              : () => _openShare(l, index),
                          onTap: () {
                            if (isSynced) {
                              setState(() => _userScrolledAt = null);
                              _lastActiveIndex = -1;
                              widget.player.seek(
                                Duration(milliseconds: line.startMs),
                              );
                            }
                          },
                          child: _AppleMusicLyricLine(
                            line: line,
                            syncType: l.sync,
                            isActive: isActive,
                            isPast: isPast,
                            distance: distance,
                            userScrolling: userScrolling,
                            effectiveMs: effMs,
                            translation: trans,
                            romanization: roman,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// Opens the share-as-image composer starting at lyric line [lineIndex].
  void _openShare(LyricsDto l, int lineIndex) {
    final track = widget.player.currentTrack;
    if (track == null) return;
    final texts = <String>[];
    var start = 0;
    for (var i = 0; i < l.lines.length; i++) {
      final line = l.lines[i];
      final text = line.text.trim();
      if (line.instrumental || text.isEmpty) continue;
      if (i <= lineIndex) start = texts.length;
      texts.add(text);
    }
    if (texts.isEmpty) return;
    String? cover;
    for (final d in widget.downloads?.downloads ?? const []) {
      if (d.videoId == track.id) {
        cover = d.coverPath;
        break;
      }
    }
    LyricsShareSheet.show(
      context,
      track: track,
      lines: texts,
      initialIndex: start,
      palette: widget.player.palette,
      localCoverPath: cover,
    );
  }

  Widget _buildToolbar(BuildContext context, LyricsDto l) {
    final offsetSec = widget.lyrics.currentOffsetMs / 1000.0;
    final style = widget.lyrics.displayStyle;
    final isAnimatedStyle = style != LyricsDisplayStyle.appleMusic;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                minimumSize: Size.zero,
                color: const Color(0x26FFFFFF),
                borderRadius: BorderRadius.circular(14),
                onPressed: widget.lyrics.lyricsSet.sources.length > 1
                    ? () => _showProviderPicker(context)
                    : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l.provider.displayName,
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 12,
                      ),
                    ),
                    if (widget.lyrics.lyricsSet.sources.length > 1) ...[
                      const SizedBox(width: 4),
                      const Icon(
                        CupertinoIcons.chevron_down,
                        size: 12,
                        color: CupertinoColors.white,
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.player.currentTrack != null) ...[
                const SizedBox(width: 6),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  minimumSize: Size.zero,
                  color: const Color(0x26FFFFFF),
                  borderRadius: BorderRadius.circular(14),
                  onPressed: () => CustomLyricsEditorSheet.show(
                    context,
                    track: widget.player.currentTrack!,
                    player: widget.player,
                    lyrics: widget.lyrics,
                    downloads: widget.downloads,
                  ),
                  child: const Icon(
                    CupertinoIcons.pencil,
                    size: 13,
                    color: CupertinoColors.white,
                  ),
                ),
                const SizedBox(width: 6),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  minimumSize: Size.zero,
                  color: const Color(0x26FFFFFF),
                  borderRadius: BorderRadius.circular(14),
                  onPressed: () {
                    final active = widget.lyrics.activeLineIndex(_smoothPos);
                    _openShare(l, active < 0 ? 0 : active);
                  },
                  child: const Icon(
                    CupertinoIcons.share,
                    size: 13,
                    color: CupertinoColors.white,
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Flexible(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: GestureDetector(
                    onTap: () => _showStylePicker(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: isAnimatedStyle
                            ? const Color(0x42FFFFFF)
                            : const Color(0x28FFFFFF),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isAnimatedStyle
                              ? const Color(0x88FFFFFF)
                              : const Color(0x40FFFFFF),
                          width: 0.9,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _styleIcon(style),
                            size: 14,
                            color: CupertinoColors.white,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              'Animación: ${style.displayName}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: CupertinoColors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            CupertinoIcons.chevron_down,
                            size: 11,
                            color: Color(0xCCFFFFFF),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                minimumSize: Size.zero,
                onPressed: widget.lyrics.translating
                    ? null
                    : () => widget.lyrics.toggleTranslation(targetLang: 'es'),
                child: widget.lyrics.translating
                    ? const CupertinoActivityIndicator(radius: 7)
                    : Icon(
                        CupertinoIcons.globe,
                        size: 18,
                        color: widget.lyrics.showTranslation
                            ? CupertinoColors.white
                            : const Color(0x88FFFFFF),
                      ),
              ),
            ],
          ),
          if (l.sync != LyricsSyncType.none)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  const Text(
                    'Sincronía:',
                    style: TextStyle(color: Color(0x88FFFFFF), fontSize: 11),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: Size.zero,
                    onPressed: () => widget.lyrics.adjustOffsetMs(-100),
                    child: const Text(
                      '-0.1s',
                      style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 12),
                    ),
                  ),
                  Text(
                    '${offsetSec >= 0 ? '+' : ''}${offsetSec.toStringAsFixed(1)}s',
                    style: const TextStyle(
                      color: Color(0xAAFFFFFF),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: Size.zero,
                    onPressed: () => widget.lyrics.adjustOffsetMs(100),
                    child: const Text(
                      '+0.1s',
                      style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static IconData _styleIcon(LyricsDisplayStyle style) => switch (style) {
        LyricsDisplayStyle.appleMusic => CupertinoIcons.text_alignleft,
        LyricsDisplayStyle.cinematic => CupertinoIcons.film,
        LyricsDisplayStyle.kinetic => CupertinoIcons.bolt_fill,
        LyricsDisplayStyle.wave => CupertinoIcons.waveform,
        LyricsDisplayStyle.spotlight => CupertinoIcons.sparkles,
      };

  void _showStylePicker(BuildContext context) {
    final current = widget.lyrics.displayStyle;
    final synced = widget.lyrics.activeLyrics?.sync != LyricsSyncType.none;
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Animación de letra'),
        message: synced
            ? const Text('Elige cómo se animan las letras en pantalla')
            : const Text(
                'Esta letra no está sincronizada: se mostrará como texto. '
                'Las animaciones aplican en letras sincronizadas.',
              ),
        actions: [
          for (final s in LyricsDisplayStyle.values)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(ctx);
                widget.lyrics.setDisplayStyle(s);
              },
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(_styleIcon(s), size: 17),
                      const SizedBox(width: 6),
                      Text(
                        s.displayName,
                        style: TextStyle(
                          fontWeight:
                              s == current ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      if (s == current) ...[
                        const SizedBox(width: 6),
                        const Icon(CupertinoIcons.checkmark_alt, size: 18),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    s.description,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: CupertinoColors.systemGrey,
                    ),
                  ),
                ],
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ),
    );
  }

  void _showProviderPicker(BuildContext context) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Fuente de letras'),
        actions: [
          for (final src in widget.lyrics.lyricsSet.sources)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(ctx);
                widget.lyrics.selectProvider(src.provider);
              },
              child: Text(src.provider.displayName),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ),
    );
  }
}

class _AppleMusicLyricLine extends StatelessWidget {
  final LyricLineDto line;
  final LyricsSyncType syncType;
  final bool isActive;
  final bool isPast;
  final int distance;
  final bool userScrolling;
  final int effectiveMs;
  final String? translation;
  final String? romanization;

  const _AppleMusicLyricLine({
    required this.line,
    required this.syncType,
    required this.isActive,
    required this.isPast,
    required this.distance,
    required this.userScrolling,
    required this.effectiveMs,
    this.translation,
    this.romanization,
  });

  @override
  Widget build(BuildContext context) {
    final alignRight = line.agent == 'v2';

    if (line.instrumental) {
      return _buildInstrumentalDots(alignRight);
    }

    final double targetOpacity;
    if (isActive) {
      targetOpacity = 1.0;
    } else if (userScrolling) {
      targetOpacity = 0.56;
    } else if (distance == 1) {
      targetOpacity = isPast ? 0.34 : 0.44;
    } else if (distance == 2) {
      targetOpacity = isPast ? 0.24 : 0.32;
    } else {
      targetOpacity = 0.20;
    }

    final double targetScale;
    if (isActive) {
      targetScale = 1.0;
    } else if (distance == 1) {
      targetScale = 0.94;
    } else {
      targetScale = 0.90;
    }

    final double blurSigma;
    if (isActive || userScrolling || syncType == LyricsSyncType.none) {
      blurSigma = 0.0;
    } else if (distance == 1) {
      blurSigma = 1.1;
    } else if (distance == 2) {
      blurSigma = 2.0;
    } else {
      blurSigma = 2.8;
    }

    Widget content = Column(
      crossAxisAlignment:
          alignRight ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (syncType == LyricsSyncType.word &&
            isActive &&
            line.parts.isNotEmpty)
          _buildWordSyncedLine(alignRight)
        else if (syncType == LyricsSyncType.line && isActive)
          _buildLineSyncedActive(alignRight)
        else
          Text(
            line.text,
            textAlign: alignRight ? TextAlign.right : TextAlign.left,
            style: TextStyle(
              color: CupertinoColors.white,
              fontSize: syncType == LyricsSyncType.none ? 20 : 28,
              height: 1.24,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.45,
              shadows: isActive
                  ? const [
                      Shadow(
                        color: Color(0x55FFFFFF),
                        blurRadius: 16,
                      ),
                    ]
                  : null,
            ),
          ),
        if (romanization != null && romanization!.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            romanization!,
            textAlign: alignRight ? TextAlign.right : TextAlign.left,
            style: const TextStyle(
              color: Color(0xAAFFFFFF),
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
        if (translation != null && translation!.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            translation!,
            textAlign: alignRight ? TextAlign.right : TextAlign.left,
            style: const TextStyle(
              color: Color(0xCCFFFFFF),
              fontSize: 16.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );

    if (blurSigma > 0.05) {
      content = ImageFiltered(
        imageFilter: ImageFilter.blur(
          sigmaX: blurSigma,
          sigmaY: blurSigma,
          tileMode: TileMode.decal,
        ),
        child: content,
      );
    }

    return AnimatedSlide(
      offset: isActive ? const Offset(0, -0.04) : Offset.zero,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      child: AnimatedScale(
        scale: targetScale,
        alignment: alignRight ? Alignment.centerRight : Alignment.centerLeft,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutBack,
        child: AnimatedOpacity(
          opacity: targetOpacity,
          duration: const Duration(milliseconds: 340),
          curve: Curves.easeOutCubic,
          child: content,
        ),
      ),
    );
  }

  Widget _buildInstrumentalDots(bool alignRight) {
    if (!isActive) return const SizedBox(height: 8);
    final progress = line.durMs > 0
        ? ((effectiveMs - line.startMs) / line.durMs).clamp(0.0, 1.0)
        : 0.5;
    final pulsePhase = (effectiveMs / 420.0);

    return Align(
      alignment: alignRight ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final threshold = (i + 0.35) / 3.0;
            final dotProgress = ((progress - threshold) * 3.0).clamp(0.0, 1.0);
            final wave = 0.5 + 0.5 * math.sin(pulsePhase - i * 0.9);
            final scale = 0.85 + 0.32 * wave;
            final alpha = (0.35 + 0.65 * math.max(dotProgress, wave * 0.5))
                .clamp(0.0, 1.0);
            return Transform.scale(
              scale: scale,
              child: Container(
                margin: const EdgeInsets.only(right: 10),
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: CupertinoColors.white.withValues(alpha: alpha),
                  boxShadow: [
                    BoxShadow(
                      color: CupertinoColors.white.withValues(alpha: alpha * 0.5),
                      blurRadius: 10,
                    ),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  /// Line-synced active lyric with smooth Apple Music-style luminous sweep.
  /// Line-synced lyrics (no real word timing): words are timed by an
  /// estimate (syllable-weighted, see buildTimedWords) and animated one by one
  /// exactly like word-synced lyrics.
  Widget _buildLineSyncedActive(bool alignRight) {
    final lineEnd = line.startMs + (line.durMs > 0 ? line.durMs : 3200);
    final words = buildTimedWords(line, lineEnd);
    if (words.isEmpty) {
      return Text(
        line.text,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < words.length; i++)
            _buildWordSpan(
              LyricPartDto(
                startMs: words[i].startMs,
                durMs: words[i].endMs - words[i].startMs,
                text: i < words.length - 1 ? '${words[i].text} ' : words[i].text,
              ),
              28,
            ),
        ],
      ),
      textAlign: alignRight ? TextAlign.right : TextAlign.left,
    );
  }

  /// Word/syllable-synced Apple Music Sing style: each word lifts gently
  /// and glows as it is sung.
  Widget _buildWordSyncedLine(bool alignRight) {
    final mainParts = line.parts.where((p) => !p.isBackground).toList();
    final bgParts = line.parts.where((p) => p.isBackground).toList();

    Widget buildSpans(List<LyricPartDto> parts, double fontSize) {
      return Text.rich(
        TextAlign.start == TextAlign.start
            ? TextSpan(
                children: [
                  for (final p in parts) _buildWordSpan(p, fontSize),
                ],
              )
            : const TextSpan(),
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
      );
    }

    return Column(
      crossAxisAlignment:
          alignRight ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        buildSpans(mainParts, 28),
        if (bgParts.isNotEmpty) ...[
          const SizedBox(height: 5),
          buildSpans(bgParts, 18),
        ],
      ],
    );
  }

  InlineSpan _buildWordSpan(LyricPartDto p, double fontSize) {
    final double progress;
    if (effectiveMs < p.startMs) {
      progress = 0.0;
    } else if (p.durMs <= 0 || effectiveMs >= p.endMs) {
      progress = 1.0;
    } else {
      progress = ((effectiveMs - p.startMs) / p.durMs).clamp(0.0, 1.0);
    }

    final isSinging = progress > 0.0 && progress < 1.0;
    final lift = isSinging ? -3.0 * math.sin(progress * math.pi) : 0.0;
    final glowAlpha = isSinging
        ? 0.72 * math.sin(progress * math.pi)
        : (progress >= 1.0 ? 0.35 : 0.0);
    final color = Color.lerp(
      const Color(0x59FFFFFF),
      CupertinoColors.white,
      Curves.easeOut.transform(progress),
    )!;

    if (!isSinging) {
      return TextSpan(
        text: p.text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          height: 1.24,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.45,
          shadows: glowAlpha > 0
              ? [
                  Shadow(
                    color: CupertinoColors.white.withValues(alpha: glowAlpha),
                    blurRadius: 14,
                  ),
                ]
              : null,
        ),
      );
    }

    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: Transform.translate(
        offset: Offset(0, lift),
        child: Text(
          p.text,
          style: TextStyle(
            color: color,
            fontSize: fontSize,
            height: 1.24,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.45,
            shadows: [
              Shadow(
                color: CupertinoColors.white.withValues(alpha: glowAlpha),
                blurRadius: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

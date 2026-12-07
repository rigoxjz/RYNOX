import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/apple_music_theme.dart';
import '../../dao/error_report_dao.dart';
import '../../dto/download_dto.dart';
import '../../dto/track_dto.dart';
import 'artwork_image.dart';

enum LyricCardStyle { aurora, editorial, vinilo }

extension on LyricCardStyle {
  String get label => switch (this) {
    LyricCardStyle.aurora => 'Aurora',
    LyricCardStyle.editorial => 'Editorial',
    LyricCardStyle.vinilo => 'Vinilo',
  };
}

/// Lets the user pick up to [maxLines] lyric lines and share them as a
/// 1080×1920 image (stories / WhatsApp status size) with the cover art.
class LyricsShareSheet extends StatefulWidget {
  final TrackDto track;
  final List<String> lines;
  final int initialIndex;
  final ArtPaletteDto palette;
  final String? localCoverPath;

  const LyricsShareSheet({
    super.key,
    required this.track,
    required this.lines,
    required this.initialIndex,
    required this.palette,
    this.localCoverPath,
  });

  static const int maxLines = 5;

  static Future<void> show(
    BuildContext context, {
    required TrackDto track,
    required List<String> lines,
    int initialIndex = 0,
    required ArtPaletteDto palette,
    String? localCoverPath,
  }) {
    HapticFeedback.mediumImpact();
    return Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => LyricsShareSheet(
          track: track,
          lines: lines,
          initialIndex: initialIndex,
          palette: palette,
          localCoverPath: localCoverPath,
        ),
      ),
    );
  }

  @override
  State<LyricsShareSheet> createState() => _LyricsShareSheetState();
}

class _LyricsShareSheetState extends State<LyricsShareSheet> {
  static const Size _cardSize = Size(360, 640);
  final GlobalKey _cardKey = GlobalKey();
  final Set<int> _selected = {};
  LyricCardStyle _style = LyricCardStyle.aurora;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    if (widget.lines.isNotEmpty) {
      final i = widget.initialIndex.clamp(0, widget.lines.length - 1);
      _selected.add(i);
      // Pre-select the next line too when it fits, so the card isn't too empty.
      if (i + 1 < widget.lines.length && widget.lines[i].length < 40) {
        _selected.add(i + 1);
      }
    }
  }

  List<String> get _chosen =>
      (_selected.toList()..sort()).map((i) => widget.lines[i]).toList();

  void _toggle(int i) {
    setState(() {
      if (_selected.contains(i)) {
        if (_selected.length > 1) _selected.remove(i);
      } else if (_selected.length < LyricsShareSheet.maxLines) {
        _selected.add(i);
      } else {
        HapticFeedback.heavyImpact();
        return;
      }
      HapticFeedback.selectionClick();
    });
  }

  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      // Let images finish painting before capturing.
      await WidgetsBinding.instance.endOfFrame;
      final boundary =
          _cardKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('No se pudo generar la imagen');
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/apolo_letra_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
      final box = context.findRenderObject() as RenderBox?;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text:
              '${widget.track.title} · ${widget.track.artistLine} — escuchado en Apolo Music',
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (e, st) {
      ErrorReportDao.report(
        e,
        st,
        tipo: 'error',
        extra: {'accion': 'compartir_letra'},
      );
      if (mounted) {
        showCupertinoDialog<void>(
          context: context,
          builder: (ctx) => CupertinoAlertDialog(
            title: const Text('No se pudo compartir'),
            content: const Text('Intenta de nuevo en un momento.'),
            actions: [
              CupertinoDialogAction(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppleMusicTheme.backgroundDark,
      navigationBar: CupertinoNavigationBar(
        middle: const Text('Compartir letra'),
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        trailing: _sharing
            ? const CupertinoActivityIndicator()
            : CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: _share,
                child: const Text(
                  'Compartir',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 14),
            // Card preview, scaled to fit; captured at its real size.
            Expanded(
              flex: 5,
              child: Center(
                child: FittedBox(
                  child: RepaintBoundary(
                    key: _cardKey,
                    child: SizedBox.fromSize(
                      size: _cardSize,
                      child: _LyricCard(
                        style: _style,
                        track: widget.track,
                        lines: _chosen,
                        palette: widget.palette,
                        localCoverPath: widget.localCoverPath,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            CupertinoSlidingSegmentedControl<LyricCardStyle>(
              groupValue: _style,
              onValueChanged: (v) {
                if (v == null) return;
                HapticFeedback.selectionClick();
                setState(() => _style = v);
              },
              children: {
                for (final s in LyricCardStyle.values)
                  s: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    child: Text(s.label),
                  ),
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Row(
                children: [
                  Text(
                    'Elige hasta ${LyricsShareSheet.maxLines} versos',
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondaryDark,
                      fontSize: 13,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${_selected.length}/${LyricsShareSheet.maxLines}',
                    style: const TextStyle(
                      color: AppleMusicTheme.labelSecondaryDark,
                      fontSize: 13,
                      fontFeatures: [ui.FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 3,
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                itemCount: widget.lines.length,
                itemBuilder: (context, i) {
                  final on = _selected.contains(i);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _toggle(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      margin: const EdgeInsets.symmetric(vertical: 2),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: on
                            ? const Color(0x2EFFFFFF)
                            : const Color(0x00000000),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            on
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.circle,
                            size: 20,
                            color: on
                                ? AppleMusicTheme.accent
                                : AppleMusicTheme.labelTertiaryDark,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              widget.lines[i],
                              style: TextStyle(
                                color: on
                                    ? AppleMusicTheme.labelPrimaryDark
                                    : AppleMusicTheme.labelSecondaryDark,
                                fontSize: 16,
                                fontWeight: on
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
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

/// The shareable card itself (360×640 logical, exported at 3×).
class _LyricCard extends StatelessWidget {
  final LyricCardStyle style;
  final TrackDto track;
  final List<String> lines;
  final ArtPaletteDto palette;
  final String? localCoverPath;

  const _LyricCard({
    required this.style,
    required this.track,
    required this.lines,
    required this.palette,
    this.localCoverPath,
  });

  @override
  Widget build(BuildContext context) {
    return DefaultTextStyle(
      style: const TextStyle(
        color: CupertinoColors.white,
        decoration: TextDecoration.none,
      ),
      child: switch (style) {
        LyricCardStyle.aurora => _aurora(),
        LyricCardStyle.editorial => _editorial(),
        LyricCardStyle.vinilo => _vinilo(),
      },
    );
  }

  Widget _art(double size, {double radius = 10, bool round = false}) =>
      ArtworkImage(
        thumbs: track.thumbs,
        localCoverPath: localCoverPath,
        size: size,
        borderRadius: radius,
        round: round,
        cdnPx: 1200,
      );

  Widget _brand({Color color = const Color(0xE6FFFFFF)}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      // The source icon is near-black; tint it like the wordmark so it
          // stays visible on any cover color.
          SvgPicture.asset(
            'iconos-svg/app/icono-app.svg',
            width: 18,
            height: 18,
            colorFilter: ColorFilter.mode(
              color.withValues(alpha: 1),
              BlendMode.srcIn,
            ),
          ),
      const SizedBox(width: 7),
      Text(
        'Apolo Music',
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    ],
  );

  /// B: immersive — blurred cover fills the card, big bold lyrics.
  Widget _aurora() {
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: palette.backdropBottom),
        Positioned.fill(
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
            child: Transform.scale(scale: 1.6, child: _art(640, radius: 0)),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                palette.backdropTop.withValues(alpha: 0.35),
                palette.backdropBottom.withValues(alpha: 0.85),
                const Color(0xF0050507),
              ],
              stops: const [0, 0.55, 1],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 40, 28, 30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  DecoratedBox(
                    decoration: const BoxDecoration(
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x66000000),
                          blurRadius: 18,
                          offset: Offset(0, 8),
                        ),
                      ],
                    ),
                    child: _art(64, radius: 8),
                  ),
                  const SizedBox(width: 14),
                  Expanded(child: _titleBlock(16)),
                ],
              ),
              const Spacer(),
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    l,
                    style: const TextStyle(
                      fontSize: 27,
                      height: 1.18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                    ),
                  ),
                ),
              const Spacer(),
              _brand(),
            ],
          ),
        ),
      ],
    );
  }

  /// A: editorial — near-black page, serif italic lyrics, thin accent rule.
  Widget _editorial() {
    final accent = Color.lerp(palette.accent, const Color(0xFFE9C46A), 0.35)!;
    return ColoredBox(
      color: const Color(0xFF0B0B0D),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 46, 32, 30),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'LETRA',
              style: TextStyle(
                color: accent,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 3,
              ),
            ),
            const SizedBox(height: 10),
            Container(height: 1, width: 44, color: accent),
            const Spacer(),
            Text(
              '“',
              style: TextStyle(
                fontFamily: AppleMusicTheme.serifFamily,
                fontFamilyFallback: AppleMusicTheme.serifFallback,
                color: accent,
                fontSize: 72,
                height: 0.8,
              ),
            ),
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  l,
                  style: const TextStyle(
                    fontFamily: AppleMusicTheme.serifFamily,
                    fontFamilyFallback: AppleMusicTheme.serifFallback,
                    fontSize: 27,
                    height: 1.25,
                    fontStyle: FontStyle.italic,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            const Spacer(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _art(58, radius: 4),
                const SizedBox(width: 14),
                Expanded(child: _titleBlock(15)),
              ],
            ),
            const SizedBox(height: 22),
            _brand(color: const Color(0xCCFFFFFF)),
          ],
        ),
      ),
    );
  }

  /// C: vinyl — the cover becomes the label of a record.
  Widget _vinilo() {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, -0.45),
          radius: 1.1,
          colors: [
            Color.lerp(palette.backdropTop, palette.accent, 0.35)!,
            palette.backdropBottom,
            const Color(0xFF050507),
          ],
          stops: const [0, 0.6, 1],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 40, 28, 30),
        child: Column(
          children: [
            VinylDisc(size: 236, label: _art(96, round: true)),
            const SizedBox(height: 26),
            _titleBlock(16, center: true),
            const Spacer(),
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Text(
                  l,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
            const Spacer(),
            _brand(),
          ],
        ),
      ),
    );
  }

  Widget _titleBlock(double size, {bool center = false}) => Column(
    crossAxisAlignment: center
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        track.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: center ? TextAlign.center : TextAlign.start,
        style: TextStyle(fontSize: size, fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 2),
      Text(
        track.artistLine,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: const Color(0xB3FFFFFF),
          fontSize: size - 2,
          fontWeight: FontWeight.w500,
        ),
      ),
    ],
  );
}

/// A vinyl record with grooves and [label] in the centre. Spins when
/// [spin] is provided (0→1 = one turn); static otherwise.
class VinylDisc extends StatelessWidget {
  final double size;
  final Widget label;
  final double spin;

  const VinylDisc({
    super.key,
    required this.size,
    required this.label,
    this.spin = 0,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Transform.rotate(
        angle: spin * 2 * math.pi,
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              ClipOval(
                child: CustomPaint(
                  size: Size.square(size),
                  painter: _GroovesPainter(),
                ),
              ),
              label,
              Container(
                width: size * 0.04,
                height: size * 0.04,
                decoration: const BoxDecoration(
                  color: Color(0xFF0A0A0B),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroovesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF1A1A1C), Color(0xFF0B0B0C), Color(0xFF161618)],
          stops: [0.4, 0.8, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = const Color(0x22FFFFFF);
    for (var gr = r * 0.44; gr < r * 0.97; gr += r * 0.028) {
      canvas.drawCircle(c, gr, groove);
    }
    // Light sheen across the record.
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.72),
      -math.pi * 0.85,
      math.pi * 0.35,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.5
        ..color = const Color(0x0DFFFFFF),
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r * 0.72),
      math.pi * 0.15,
      math.pi * 0.35,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.5
        ..color = const Color(0x08FFFFFF),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

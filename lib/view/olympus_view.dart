import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../controller/download_controller.dart';
import '../controller/play_history_controller.dart';
import '../controller/player_controller.dart';
import '../dao/easter_egg_dao.dart';
import '../dao/network_dao.dart';
import '../dto/track_dto.dart';

/// Easter egg behind 7 taps on the logo in "Información": "El despertar de
/// Apolo". A short story: in the dark, a young listener searches everywhere
/// for their music and nothing fits — until a golden note calls them. Boom:
/// one of the user's most played songs starts, the sun rises between Greek
/// columns and Apolo's logo draws itself in gold inside a laurel wreath.
/// The twist: that young listener was the user. Afterwards the logo can be
/// played like a lyre.
class OlympusView extends StatefulWidget {
  final PlayerController? player;
  final PlayHistoryController? history;
  final DownloadController? downloads;
  final String userName;

  const OlympusView({
    super.key,
    this.player,
    this.history,
    this.downloads,
    this.userName = '',
  });

  static Future<void> open(
    BuildContext context, {
    PlayerController? player,
    PlayHistoryController? history,
    DownloadController? downloads,
    String userName = '',
  }) {
    return Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 900),
        reverseTransitionDuration: const Duration(milliseconds: 500),
        pageBuilder: (_, _, _) => OlympusView(
          player: player,
          history: history,
          downloads: downloads,
          userName: userName,
        ),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  State<OlympusView> createState() => _OlympusViewState();
}

/// The story's timeline, in seconds.
class _T {
  static const double boom = 14.5;
  static const double logoDraw = 16.5;
  static const double logoDrawDur = 3.2;
  static const double logoFill = 19.4;
  static const double title = 21;
  static const double twist = 25;
  static const double end = 30.5;
}

class _OlympusViewState extends State<OlympusView>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;

  /// Seconds since the scene started.
  double _t = 0;
  TrackDto? _song;
  List<TrackDto> _queue = const [];
  bool _songStarted = false;
  bool _boomDone = false;
  Rect _logoRect = Rect.zero;

  /// Taps on the logo once it's playable: ripples and a little bounce.
  final List<_Ripple> _ripples = [];
  int _nextNote = 0;
  int _lastZone = -1;
  double _lastZoneAt = -10;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _ticker = createTicker((elapsed) {
      setState(() => _t = elapsed.inMicroseconds / 1e6);
      _cues();
    })..start();
    EasterEggDao.markOlympusVisit();
    _pickSong();
  }

  @override
  void dispose() {
    _ticker.dispose();
    // Back to the app's normal bars (it never changes the mode itself).
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  /// Silence first (whatever was playing pauses) and choose one of the
  /// user's most played songs — a downloaded one when offline — or what was
  /// playing if there's no history. It starts with the boom.
  Future<void> _pickSong() async {
    final player = widget.player;
    if (player == null) return;
    if (player.isPlaying) player.togglePlayPause();
    final top = widget.history?.topTracks(limit: 8, days: 3650) ?? const [];
    var candidates = [for (final e in top) e.track];
    if (!(await NetworkDao.status()).connected) {
      final dl = widget.downloads;
      candidates = [
        for (final t in candidates)
          if (t.isLocal || (dl?.isDownloaded(t.id) ?? false)) t,
      ];
    }
    // Their #1 most of the time, sometimes another favourite.
    final rnd = math.Random();
    final TrackDto? pick = candidates.isEmpty
        ? player.currentTrack
        : rnd.nextDouble() < 0.6
        ? candidates.first
        : candidates[rnd.nextInt(candidates.length)];
    if (!mounted || pick == null) return;
    setState(() {
      _song = pick;
      _queue = candidates;
    });
  }

  Future<void> _playSong() async {
    final player = widget.player;
    final pick = _song;
    if (player == null || pick == null) return;
    if (player.currentTrack?.id == pick.id) {
      if (!player.isPlaying) player.togglePlayPause();
    } else {
      await player.playTrack(
        pick,
        contextQueue: _queue.isEmpty ? null : _queue,
      );
    }
  }

  /// One-off moments of the timeline: the song (a beat early, so it's
  /// loaded by the boom) and the boom itself.
  void _cues() {
    if (!_songStarted && _t >= _T.boom - 0.6) {
      _songStarted = true;
      _playSong();
    }
    if (!_boomDone && _t >= _T.boom) {
      _boomDone = true;
      HapticFeedback.heavyImpact();
      // A bright chord on the flash.
      for (final n in const [0, 2, 4]) {
        EasterEggDao.playFx('lyre_$n.m4a', volume: 0.8);
      }
    }
  }

  bool get _playable => _t >= _T.logoFill + 1;

  void _tapDown(TapDownDetails d) {
    if (!_playable || !_logoRect.inflate(20).contains(d.localPosition)) return;
    // Repeated taps climb the scale: a little melody.
    final note = _nextNote % 7;
    _nextNote++;
    _strike(note, d.localPosition, strong: true);
  }

  void _dragUpdate(DragUpdateDetails d) {
    // Sweep across the logo like a harp: each seventh is a note.
    if (!_playable || !_logoRect.inflate(20).contains(d.localPosition)) return;
    final zone = ((d.localPosition.dx - _logoRect.left) / _logoRect.width * 7)
        .floor()
        .clamp(0, 6);
    if (zone == _lastZone && _t - _lastZoneAt < 0.25) return;
    _lastZone = zone;
    _lastZoneAt = _t;
    _strike(zone, d.localPosition, strong: false);
  }

  void _strike(int note, Offset at, {required bool strong}) {
    _ripples.add(_Ripple(_t, at, note));
    if (_ripples.length > 10) _ripples.removeAt(0);
    strong ? HapticFeedback.lightImpact() : HapticFeedback.selectionClick();
    EasterEggDao.playFx('lyre_$note.m4a', volume: strong ? 0.9 : 0.75);
  }

  /// Fades in at [start], out at [end] (null: stays).
  double _window(double start, double? end, {double fade = 0.8}) {
    final a = ((_t - start) / fade).clamp(0.0, 1.0);
    if (end == null) return a;
    final b = ((end - _t) / fade).clamp(0.0, 1.0);
    return math.min(a, b);
  }

  double _p(double start, double dur, [Curve curve = Curves.easeOutCubic]) =>
      curve.transform(((_t - start) / dur).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final name = widget.userName.trim();
    final song = _song;
    final s = math.min(size.width, size.height) * 0.36;
    final center = Offset(size.width / 2, size.height * 0.45);
    _logoRect = Rect.fromCenter(center: center, width: s * 1.1, height: s);

    const story = TextStyle(
      fontSize: 20,
      height: 1.35,
      fontStyle: FontStyle.italic,
      color: Color(0xE6FFFFFF),
      fontFamily: 'serif',
    );

    return CupertinoPageScaffold(
      backgroundColor: const Color(0xFF000000),
      child: DefaultTextStyle(
        style: const TextStyle(
          color: CupertinoColors.white,
          decoration: TextDecoration.none,
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: _tapDown,
          onPanUpdate: _dragUpdate,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: _OlympusPainter(
                    t: _t,
                    center: center,
                    s: s,
                    ripples: _ripples,
                  ),
                ),
              ),
              // The story, line by line.
              for (final line in const [
                (0.6, 4.2, 'Había una vez un joven\nque buscaba su música.'),
                (
                  4.6,
                  8.2,
                  'Buscó en la radio, en mil apps,\nen mil playlists…',
                ),
                (8.6, 11.3, '…pero ninguna canción\nsonaba como él.'),
                (11.6, 14.2, 'Hasta que una noche,\nuna nota dorada lo llamó.'),
              ])
                _caption(
                  top: size.height * 0.18,
                  opacity: _window(line.$1, line.$2),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      line.$3,
                      textAlign: TextAlign.center,
                      style: story,
                    ),
                  ),
                ),
              // Name reveal.
              _caption(
                top: size.height * 0.09,
                opacity: _window(_T.title, null, fade: 1.4),
                child: Column(
                  children: [
                    _ApoloTitle(progress: _p(_T.title, 2.4)),
                    const SizedBox(height: 6),
                    Opacity(
                      opacity: _window(_T.title + 1.3, null),
                      child: const Text(
                        'Dios de la música, la luz y la poesía',
                        style: TextStyle(
                          fontSize: 14.5,
                          letterSpacing: 0.6,
                          color: Color(0xCCFFE7A8),
                          fontFamily: 'serif',
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // The twist: that young listener was the user.
              _caption(
                top: size.height * 0.70,
                opacity: _window(_T.twist, null, fade: 1.2),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    children: [
                      Text(
                        name.isEmpty
                            ? 'Ese joven eras tú.'
                            : 'Ese joven eras tú, $name.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'serif',
                          color: Color(0xFFFFF1C9),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Opacity(
                        opacity: _window(_T.twist + 1.5, null),
                        child: const Text(
                          'Y hoy, el Olimpo suena para ti.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            fontStyle: FontStyle.italic,
                            fontFamily: 'serif',
                            color: Color(0xDDFFE7A8),
                          ),
                        ),
                      ),
                      if (song != null) ...[
                        const SizedBox(height: 10),
                        Opacity(
                          opacity: _window(_T.twist + 2.6, null),
                          child: Text(
                            '♪  ${song.title} · ${song.artistLine}',
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              color: Color(0xAAFFFFFF),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              // Signature and the invitation to play.
              _caption(
                bottom: 96,
                opacity: _window(_T.end - 1, null),
                child: Column(
                  children: [
                    Text(
                      'Toca o desliza sobre el logo de Apolo',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: const Color(0xFFFFE7A8).withValues(
                          alpha: 0.55 + 0.35 * math.sin(_t * 2.4).abs(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SvgPicture.asset(
                          'iconos-svg/app/icono-app.svg',
                          height: 18,
                          colorFilter: const ColorFilter.mode(
                            Color(0xAAFFFFFF),
                            BlendMode.srcIn,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Flexible(
                          child: Text(
                            'Apolo Music · Software Escobedo',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              letterSpacing: 0.4,
                              color: Color(0x99FFFFFF),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 28,
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: Opacity(
                      opacity: _window(_T.end, null),
                      child: IgnorePointer(
                        ignoring: _t < _T.end,
                        child: CupertinoButton(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 10,
                          ),
                          color: const Color(0x26FFE7A8),
                          borderRadius: BorderRadius.circular(22),
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text(
                            'Volver a la Tierra',
                            style: TextStyle(
                              color: Color(0xFFFFE7A8),
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Always there: leave at any moment.
              Positioned(
                top: 0,
                left: 0,
                child: SafeArea(
                  child: CupertinoButton(
                    padding: const EdgeInsets.all(14),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Icon(
                      CupertinoIcons.xmark,
                      color: Color(0x88FFFFFF),
                      size: 22,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _caption({
    double? top,
    double? bottom,
    required double opacity,
    required Widget child,
  }) {
    if (opacity <= 0) return const SizedBox.shrink();
    return Positioned(
      top: top,
      bottom: bottom,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Opacity(
          opacity: opacity,
          child: Center(child: child),
        ),
      ),
    );
  }
}

/// "APOLO" in gold, letters opening out from tight to wide spacing.
class _ApoloTitle extends StatelessWidget {
  final double progress;

  const _ApoloTitle({required this.progress});

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (r) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFFFFF4C4), Color(0xFFFFC94D), Color(0xFFB8860B)],
      ).createShader(r),
      child: Text(
        'APOLO',
        style: TextStyle(
          fontSize: 56,
          fontWeight: FontWeight.w700,
          fontFamily: 'serif',
          color: CupertinoColors.white,
          letterSpacing: 2 + 16 * progress,
          shadows: const [Shadow(color: Color(0x88FFB800), blurRadius: 24)],
        ),
      ),
    );
  }
}

class _Ripple {
  final double start;
  final Offset at;
  final int note;

  const _Ripple(this.start, this.at, this.note);
}

/// The app's mark (`iconos-svg/app/icono-app.svg`, a 256×256 viewBox) as a
/// path centred on 0,0 and [width] wide, so it can be traced and filled.
Path _logoPath(double width) {
  // The mark spans x 34…236 and y 25.8…230.2 of the viewBox.
  final k = width / 202;
  Offset p(double x, double y) => Offset((x - 135) * k, (y - 128) * k);
  final path = Path()
    ..addOval(Rect.fromCircle(center: p(78, 128), radius: 44 * k))
    ..moveTo(p(72.9, 25.8).dx, p(72.9, 25.8).dy)
    ..lineTo(p(208, 103.8).dx, p(208, 103.8).dy)
    ..arcToPoint(p(208, 152.2), radius: Radius.circular(28 * k))
    ..lineTo(p(72.9, 230.2).dx, p(72.9, 230.2).dy)
    ..arcToPoint(p(66.6, 195), radius: Radius.circular(19 * k))
    ..arcToPoint(p(66.6, 61), radius: Radius.circular(68 * k), clockwise: false)
    ..arcToPoint(p(72.9, 25.8), radius: Radius.circular(19 * k))
    ..close();
  return path;
}

class _OlympusPainter extends CustomPainter {
  final double t;
  final Offset center;
  final double s;
  final List<_Ripple> ripples;

  _OlympusPainter({
    required this.t,
    required this.center,
    required this.s,
    required this.ripples,
  });

  static final List<_Star> _stars = List.generate(140, (i) {
    final r = math.Random(i * 7919);
    return _Star(
      r.nextDouble(),
      r.nextDouble() * 0.8,
      0.4 + r.nextDouble() * 1.4,
      r.nextDouble() * math.pi * 2,
      0.6 + r.nextDouble() * 2.2,
    );
  });

  static final Map<String, TextPainter> _glyphCache = {};

  double _p(double start, double dur, [Curve curve = Curves.easeOutCubic]) =>
      curve.transform(((t - start) / dur).clamp(0.0, 1.0));

  double _window(double start, double end, {double fade = 0.8}) => math.min(
    ((t - start) / fade).clamp(0.0, 1.0),
    ((end - t) / fade).clamp(0.0, 1.0),
  );

  /// Where the young listener's feet are (they walk to the middle when the
  /// golden note calls, then rise into the light and vanish).
  Offset _youthFeet(Size size) {
    final ground = size.height * 0.84;
    final walk = _p(12, 2.6, Curves.easeInOut);
    final x = size.width * (0.30 + 0.20 * walk);
    final rise = _p(_T.boom + 0.8, 2.6, Curves.easeInCubic);
    return Offset(x, ground - rise * size.height * 0.22);
  }

  /// The golden note: appears in the sky, dances, and leads to the centre.
  Offset _sparkAt(Size size, double time) {
    final p = Curves.easeInOut.transform(
      ((time - 11.8) / (_T.boom - 11.8)).clamp(0.0, 1.0),
    );
    final from = Offset(size.width * 0.86, size.height * 0.36);
    final wobble = Offset(
      math.sin(time * 3.1) * size.width * 0.10 * (1 - p),
      math.cos(time * 2.3) * size.height * 0.05 * (1 - p),
    );
    return Offset.lerp(from, center, p)! + wobble;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final dawn = _p(_T.boom, 4.5, Curves.easeInOut);

    // Sky: night → violet dawn → warm horizon.
    final sky = Rect.fromLTWH(0, 0, w, h);
    canvas.drawRect(
      sky,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(const Color(0xFF000000), const Color(0xFF0B0620), dawn)!,
            Color.lerp(const Color(0xFF02010A), const Color(0xFF2A1240), dawn)!,
            Color.lerp(const Color(0xFF07041A), const Color(0xFF7A2E3A), dawn)!,
            Color.lerp(const Color(0xFF0E0A26), const Color(0xFFE08A3C), dawn)!,
          ],
          stops: const [0, 0.45, 0.78, 1],
        ).createShader(sky),
    );

    // Stars twinkle, then fade with the dawn.
    final starsIn = _p(0.2, 2.5);
    final starPaint = Paint();
    for (final st in _stars) {
      final tw = 0.5 + 0.5 * math.sin(t * st.speed + st.phase);
      final a = starsIn * (1 - dawn * 0.75) * tw;
      if (a <= 0.01) continue;
      starPaint.color = const Color(0xFFFFFFFF).withValues(alpha: a);
      canvas.drawCircle(Offset(st.x * w, st.y * h), st.r, starPaint);
    }

    _sun(canvas, size);
    _hill(canvas, size, dawn);
    _columns(canvas, size);
    _searching(canvas, size);
    _youth(canvas, size);
    _spark(canvas, size);
    _laurel(canvas);
    _logo(canvas);
    _notes(canvas, size);
    _boom(canvas, size);
  }

  void _sun(Canvas canvas, Size size) {
    final h = size.height;
    final rise = _p(_T.boom, 5, Curves.easeOutQuart);
    if (rise <= 0) return;
    final sunC = Offset(center.dx, h * 1.05 - (h * 1.05 - center.dy) * rise);
    final pulse = 1 + 0.03 * math.sin(t * 1.6);
    final sunR = s * 0.95 * pulse;
    canvas.drawCircle(
      sunC,
      sunR * 2.6,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x66FFC46B), Color(0x22FF8A3C), Color(0x00FF8A3C)],
        ).createShader(Rect.fromCircle(center: sunC, radius: sunR * 2.6)),
    );
    // Slow rays.
    final rays = Paint()
      ..color = const Color(0xFFFFE2A0).withValues(alpha: 0.07 * rise);
    for (var i = 0; i < 18; i++) {
      final a = i * math.pi * 2 / 18 + t * 0.05;
      final path = Path()
        ..moveTo(sunC.dx, sunC.dy)
        ..lineTo(
          sunC.dx + math.cos(a - 0.05) * sunR * 3.4,
          sunC.dy + math.sin(a - 0.05) * sunR * 3.4,
        )
        ..lineTo(
          sunC.dx + math.cos(a + 0.05) * sunR * 3.4,
          sunC.dy + math.sin(a + 0.05) * sunR * 3.4,
        )
        ..close();
      canvas.drawPath(path, rays);
    }
    canvas.drawCircle(
      sunC,
      sunR,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFFFFE9B0), Color(0xFFFFB45A), Color(0xFFE8672A)],
          stops: [0, 0.55, 1],
        ).createShader(Rect.fromCircle(center: sunC, radius: sunR)),
    );
  }

  /// The ground the story walks on.
  void _hill(Canvas canvas, Size size, double dawn) {
    final w = size.width;
    final h = size.height;
    final top = h * 0.84;
    final path = Path()
      ..moveTo(0, top + h * 0.03)
      ..quadraticBezierTo(w * 0.5, top - h * 0.035, w, top + h * 0.03)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = Color.lerp(
          const Color(0xFF15102C),
          const Color(0xFF2A1426),
          dawn,
        )!,
    );
  }

  void _columns(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final colW = w * 0.12;
    final colH = h * 0.56;
    for (var k = 0; k < 4; k++) {
      final left = k < 2;
      final p = _p(_T.boom + 1 + (k % 2) * 0.5, 3.2, Curves.easeOutBack);
      if (p <= 0) continue;
      final inner = k % 2 == 1;
      final scale = inner ? 0.78 : 1.0;
      final cw = colW * scale;
      final ch = colH * scale;
      final x = left
          ? (inner ? w * 0.20 : w * 0.03)
          : (inner ? w * 0.80 - cw : w * 0.97 - cw);
      final baseY = h + (1 - p) * ch;
      final top = baseY - ch;
      final lit = _p(_T.boom, 5);
      final light = Color.lerp(
        const Color(0xFF6B6372),
        const Color(0xFFF1E4C8),
        lit,
      )!;
      final shade = Color.lerp(
        const Color(0xFF2B2630),
        const Color(0xFFA48E6E),
        lit,
      )!;
      final shaft = Rect.fromLTWH(x + cw * 0.1, top + ch * 0.07, cw * 0.8, ch);
      canvas.drawRect(
        shaft,
        Paint()
          ..shader = LinearGradient(
            colors: [shade, light, shade],
            stops: left ? const [0, 0.65, 1] : const [0, 0.35, 1],
          ).createShader(shaft),
      );
      // Flutes.
      final flute = Paint()
        ..color = shade.withValues(alpha: 0.5)
        ..strokeWidth = 1;
      for (var f = 1; f < 6; f++) {
        final fx = shaft.left + shaft.width * f / 6;
        canvas.drawLine(
          Offset(fx, shaft.top + 4),
          Offset(fx, shaft.bottom),
          flute,
        );
      }
      // Capital.
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x - cw * 0.04, top, cw * 1.08, ch * 0.07),
          const Radius.circular(3),
        ),
        Paint()..color = light,
      );
      canvas.drawRect(
        Rect.fromLTWH(x + cw * 0.04, top + ch * 0.07, cw * 0.92, ch * 0.015),
        Paint()..color = shade,
      );
    }
  }

  TextPainter _glyph(String g, double fontSize, Color color) {
    return _glyphCache.putIfAbsent(
      '$g$fontSize${color.toARGB32()}',
      () => TextPainter(
        text: TextSpan(
          text: g,
          style: TextStyle(fontSize: fontSize, color: color),
        ),
        textDirection: TextDirection.ltr,
      )..layout(),
    );
  }

  void _drawGlyph(Canvas canvas, TextPainter tp, Offset at, double alpha) {
    if (alpha <= 0.01) return;
    canvas.saveLayer(
      Rect.fromCenter(center: at, width: 80, height: 80),
      Paint()..color = Color.fromRGBO(255, 255, 255, alpha),
    );
    tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
    canvas.restore();
  }

  /// Grey songs that don't fit: they float up around the young listener,
  /// flicker and crumble.
  void _searching(Canvas canvas, Size size) {
    final a = _window(4.4, 11.4, fade: 1.2);
    if (a <= 0) return;
    final feet = _youthFeet(size);
    final hy = size.height * 0.11;
    const glyphs = ['♪', '?', '♫', '♩', '?', '♬', '♪', '?', '♫'];
    for (var k = 0; k < glyphs.length; k++) {
      final phase = (t * 0.22 + k / glyphs.length) % 1.0;
      final x =
          feet.dx +
          math.sin(k * 2.1) * size.width * 0.17 +
          math.sin(phase * 5 + k) * 8;
      final y = feet.dy - hy * 1.2 - phase * size.height * 0.26;
      final flicker = 0.6 + 0.4 * math.sin(t * 9 + k * 3).abs();
      final alpha = a * math.sin(phase * math.pi) * flicker * 0.75;
      final tp = _glyph(glyphs[k], 15 + (k % 3) * 5.0, const Color(0xFF8C879E));
      _drawGlyph(canvas, tp, Offset(x, y), alpha);
    }
  }

  /// The young listener: a pale silhouette with headphones, walking.
  void _youth(Canvas canvas, Size size) {
    final appear = _p(0.4, 1.6);
    final vanish = 1 - _p(_T.boom + 1.4, 2);
    final alpha = appear * vanish;
    if (alpha <= 0) return;
    final feet = _youthFeet(size);
    final hgt = size.height * 0.11;
    // Walks in place while searching, really walks when called, and stops
    // to look up at the boom.
    final walking = t < _T.boom;
    final speed = t >= 12 ? 7.5 : 5.0;
    final ph = walking ? math.sin(t * speed) : 0.0;
    final bob = walking ? math.sin(t * speed * 2).abs() * hgt * 0.02 : 0.0;
    final base = Color.lerp(
      const Color(0xFFB8B2D9),
      const Color(0xFFFFE7A8),
      _p(11.8, 2.5),
    )!;
    // Against the rising sun they become a dark silhouette.
    final color = Color.lerp(
      base,
      const Color(0xFF2A1220),
      _p(_T.boom, 0.6),
    )!.withValues(alpha: alpha);

    canvas.save();
    canvas.translate(feet.dx, feet.dy - bob);
    // A soft glow so they read in the dark.
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(0, -hgt * 0.5),
        width: hgt * 0.9,
        height: hgt * 1.3,
      ),
      Paint()
        ..color = color.withValues(alpha: 0.10 * alpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );
    final limb = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final hip = Offset(0, -hgt * 0.44);
    final shoulder = Offset(0, -hgt * 0.76);
    // Legs.
    limb.strokeWidth = hgt * 0.085;
    for (final side in const [-1.0, 1.0]) {
      final a = side * ph * 0.42;
      canvas.drawLine(
        hip,
        hip + Offset(math.sin(a) * hgt * 0.44, math.cos(a) * hgt * 0.44),
        limb,
      );
    }
    // Arms swing the other way.
    limb.strokeWidth = hgt * 0.065;
    for (final side in const [-1.0, 1.0]) {
      final a = -side * ph * 0.5;
      canvas.drawLine(
        shoulder,
        shoulder + Offset(math.sin(a) * hgt * 0.32, math.cos(a) * hgt * 0.32),
        limb,
      );
    }
    // Torso.
    limb.strokeWidth = hgt * 0.15;
    canvas.drawLine(shoulder, hip, limb);
    // Head, looking up after the boom.
    final head = Offset(0, -hgt * 0.92);
    final r = hgt * 0.095;
    canvas.drawCircle(head, r, Paint()..color = color);
    // Headphones.
    final band = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = hgt * 0.025;
    canvas.drawArc(
      Rect.fromCircle(center: head, radius: r * 1.35),
      math.pi * 1.05,
      math.pi * 0.9,
      false,
      band,
    );
    for (final side in const [-1.0, 1.0]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: head + Offset(side * r * 1.3, r * 0.1),
            width: r * 0.6,
            height: r * 1.0,
          ),
          Radius.circular(r * 0.3),
        ),
        Paint()..color = color,
      );
    }
    canvas.restore();
  }

  /// The golden note that calls them, with a short trail.
  void _spark(Canvas canvas, Size size) {
    final a = _window(11.8, _T.boom + 0.1, fade: 0.5);
    if (a <= 0) return;
    for (var i = 6; i >= 0; i--) {
      final at = _sparkAt(size, t - i * 0.06);
      final k = 1 - i / 7;
      canvas.drawCircle(
        at,
        (4 + 10 * k),
        Paint()
          ..color = const Color(0xFFFFD86B).withValues(alpha: 0.18 * k * a)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
      );
    }
    final at = _sparkAt(size, t);
    canvas.drawCircle(
      at,
      22,
      Paint()
        ..color = const Color(0xFFFFE08A).withValues(alpha: 0.35 * a)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
    );
    final tp = _glyph('♪', 30, const Color(0xFFFFE08A));
    _drawGlyph(canvas, tp, at, a);
  }

  void _laurel(Canvas canvas) {
    const leaves = 11;
    final r = s * 0.92;
    for (final side in const [-1.0, 1.0]) {
      for (var i = 0; i < leaves; i++) {
        final start = _T.logoFill - 0.4 + i * 0.12 + (side > 0 ? 0.06 : 0);
        final p = _p(start, 0.6, Curves.easeOutBack);
        if (p <= 0) continue;
        // From the bottom up each side of the logo.
        final a = math.pi / 2 + side * (0.35 + i * 0.22);
        final pos = center + Offset(math.cos(a) * r, math.sin(a) * r * 1.05);
        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.rotate(a + (side > 0 ? math.pi / 2 : -math.pi / 2) + side * 0.5);
        canvas.scale(p);
        final leaf = Path()
          ..moveTo(0, -s * 0.07)
          ..quadraticBezierTo(s * 0.045, 0, 0, s * 0.07)
          ..quadraticBezierTo(-s * 0.045, 0, 0, -s * 0.07);
        canvas.drawPath(
          leaf,
          Paint()
            ..shader =
                const LinearGradient(
                  colors: [Color(0xFFE9D27A), Color(0xFF9C7A22)],
                ).createShader(
                  Rect.fromLTWH(-s * 0.05, -s * 0.07, s * 0.1, s * 0.14),
                ),
        );
        canvas.restore();
      }
    }
  }

  /// Apolo's logo: traced in gold, then filled, breathing; taps make it
  /// bounce and send out rings.
  void _logo(Canvas canvas) {
    final draw = _p(_T.logoDraw, _T.logoDrawDur, Curves.easeInOut);
    if (draw <= 0) return;
    final width = s * 1.1;
    final path = _logoPath(width);
    final bounds = Rect.fromCenter(
      center: Offset.zero,
      width: width,
      height: width * 1.02,
    );

    var bounce = 0.0;
    for (final r in ripples) {
      final since = t - r.start;
      if (since >= 0 && since < 0.6) {
        bounce = math.max(bounce, math.exp(-since * 9) * 0.07);
      }
    }
    final fill = _p(_T.logoFill, 1.1);
    final breathe = fill > 0 ? 0.015 * math.sin(t * 2.2) : 0.0;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(1 + bounce + breathe);

    final goldShader = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFFFFF4C4), Color(0xFFFFC94D), Color(0xFFB8860B)],
      stops: [0, 0.45, 1],
    ).createShader(bounds);

    if (fill > 0) {
      // Halo, a dark edge for contrast against the sun, then the gold body.
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFFFFC94D).withValues(alpha: 0.55 * fill)
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            18 + 8 * bounce * 10,
          ),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.06
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xFF3A1600).withValues(alpha: 0.85 * fill)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
      canvas.saveLayer(
        bounds.inflate(4),
        Paint()..color = Color.fromRGBO(255, 255, 255, fill),
      );
      canvas.drawPath(path, Paint()..shader = goldShader);
      // A glint that sweeps across now and then.
      final sweep = ((t - _T.logoFill) % 4.0) / 1.2;
      if (sweep < 1) {
        final x = bounds.left + bounds.width * (sweep * 1.6 - 0.3);
        canvas.drawPath(
          path,
          Paint()
            ..blendMode = BlendMode.srcATop
            ..shader =
                LinearGradient(
                  colors: const [
                    Color(0x00FFFFFF),
                    Color(0x99FFFFFF),
                    Color(0x00FFFFFF),
                  ],
                ).createShader(
                  Rect.fromLTWH(x, bounds.top, width * 0.25, bounds.height),
                ),
        );
      }
      canvas.restore();
    }

    // The tracing outline, which stays on as a bright rim.
    final partial = Path();
    final metrics = path.computeMetrics().toList();
    final total = metrics.fold<double>(0, (a, m) => a + m.length);
    var left = total * draw;
    for (final m in metrics) {
      if (left <= 0) break;
      partial.addPath(m.extractPath(0, math.min(left, m.length)), Offset.zero);
      left -= m.length;
    }
    canvas.drawPath(
      partial,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.08
        ..color = const Color(0x66FFC94D)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
    );
    canvas.drawPath(
      partial,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = s * 0.022
        ..shader = goldShader,
    );
    // The pen's bright tip while tracing.
    if (draw < 1) {
      var remaining = total * draw;
      for (final m in metrics) {
        if (remaining <= m.length) {
          final tip = m.getTangentForOffset(remaining)?.position;
          if (tip != null) {
            canvas.drawCircle(
              tip,
              s * 0.05,
              Paint()
                ..color = const Color(0xFFFFF4C4)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
            );
          }
          break;
        }
        remaining -= m.length;
      }
    }
    canvas.restore();

    // Rings from each tap.
    for (final r in ripples) {
      final since = t - r.start;
      if (since < 0 || since > 1.4) continue;
      final k = since / 1.4;
      canvas.drawCircle(
        r.at,
        s * (0.1 + 0.9 * Curves.easeOutCubic.transform(k)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3 * (1 - k) + 0.5
          ..color = const Color(0xFFFFE08A).withValues(alpha: 0.8 * (1 - k)),
      );
      final tp = _glyph(
        const ['♪', '♫', '♩', '♬'][r.note % 4],
        22,
        const Color(0xFFFFF1C9),
      );
      _drawGlyph(
        canvas,
        tp,
        r.at + Offset(math.sin(r.note * 1.9) * 30 * k, -s * 0.6 * k),
        1 - k,
      );
    }
  }

  void _notes(Canvas canvas, Size size) {
    final appear = _p(_T.logoFill + 1, 2);
    if (appear <= 0) return;
    const glyphs = ['♪', '♫', '♩', '♬'];
    for (var k = 0; k < 14; k++) {
      final phase = (t * 0.12 + k / 14) % 1.0;
      final x =
          center.dx +
          math.sin(k * 1.7) * s * 0.9 +
          math.sin(phase * 6 + k) * 12;
      final y = center.dy + s * 0.2 - phase * size.height * 0.55;
      final a = math.sin(phase * math.pi) * appear * 0.85;
      final tp = _glyph(
        glyphs[k % glyphs.length],
        16 + (k % 4) * 5.0,
        const Color(0xFFFFE7A8),
      );
      _drawGlyph(canvas, tp, Offset(x, y), a);
    }
  }

  /// The flash and the shockwave when the note reaches the centre.
  void _boom(Canvas canvas, Size size) {
    final since = t - _T.boom;
    if (since < 0 || since > 2.5) return;
    final flash = math.exp(-since * 2.6);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFFFF6DE).withValues(alpha: flash * 0.95),
    );
    final reach = math.sqrt(
      size.width * size.width + size.height * size.height,
    );
    for (var i = 0; i < 3; i++) {
      final k = ((since - i * 0.18) / 1.6).clamp(0.0, 1.0);
      if (k <= 0 || k >= 1) continue;
      canvas.drawCircle(
        center,
        reach * Curves.easeOutCubic.transform(k),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10 * (1 - k) + 1
          ..color = const Color(0xFFFFD86B).withValues(alpha: 0.7 * (1 - k)),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OlympusPainter old) => true;
}

class _Star {
  final double x;
  final double y;
  final double r;
  final double phase;
  final double speed;

  const _Star(this.x, this.y, this.r, this.phase, this.speed);
}

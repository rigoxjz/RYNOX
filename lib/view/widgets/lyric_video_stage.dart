import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';

import '../../dto/lyrics_dto.dart';

/// A single word with its (real or estimated) sung time window.
class TimedWord {
  final String text;
  final int startMs;
  final int endMs;

  const TimedWord(this.text, this.startMs, this.endMs);

  int get durMs => math.max(1, endMs - startMs);

  double progressAt(int t) {
    if (t <= startMs) return 0.0;
    if (t >= endMs) return 1.0;
    return (t - startMs) / durMs;
  }
}

/// Builds word timings for a lyric line.
/// - Word/syllable-synced lyrics: syllables are merged into whole words.
/// - Line-synced lyrics: word timings are estimated by character weight
///   across a natural singing window so the "video lyric" reveal still works.
List<TimedWord> buildTimedWords(LyricLineDto line, int lineEndMs) {
  final main = line.parts
      .where((p) => !p.isBackground && p.text.isNotEmpty)
      .toList();

  if (main.isNotEmpty) {
    final out = <TimedWord>[];
    final buf = StringBuffer();
    int? start;
    var end = 0;
    for (var i = 0; i < main.length; i++) {
      final p = main[i];
      start ??= p.startMs;
      buf.write(p.text);
      end = math.max(end, p.endMs);
      final boundary = p.text.endsWith(' ') ||
          i == main.length - 1 ||
          main[i + 1].text.startsWith(' ');
      if (boundary) {
        final w = buf.toString().trim();
        if (w.isNotEmpty) out.add(TimedWord(w, start, end));
        buf.clear();
        start = null;
        end = 0;
      }
    }
    return out;
  }

  final words = line.text
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return const [];

  // Estimated word timing (no real word sync available): time is split by
  // SYLLABLES — how people actually sing — plus a short pause after commas,
  // inside a natural singing window (~4.5 syllables/s, never past 90 % of
  // the line so the last word finishes before the next line starts).
  final lineDur = math.max(600, lineEndMs - line.startMs);
  final weights = [for (final w in words) _wordWeight(w)];
  final totalWeight = weights.fold<double>(0, (a, b) => a + b);
  final reveal = math.min(lineDur * 0.9, totalWeight * 220.0 + 250.0);
  final out = <TimedWord>[];
  var cursor = line.startMs.toDouble();
  for (var i = 0; i < words.length; i++) {
    final dur = reveal * weights[i] / totalWeight;
    out.add(TimedWord(words[i], cursor.round(), (cursor + dur).round()));
    cursor += dur;
  }
  return out;
}

final RegExp _vowelGroups = RegExp(r'[aeiouyáéíóúüàèìòùâêîôû]+', caseSensitive: false);

/// Syllable estimate (vowel groups) + pause weight for trailing punctuation.
double _wordWeight(String word) {
  final syllables = math.max(1, _vowelGroups.allMatches(word).length);
  final pause = RegExp(r'[,;:]$').hasMatch(word)
      ? 0.6
      : (RegExp(r'[.!?…]$').hasMatch(word) ? 0.9 : 0.0);
  return syllables + pause;
}

/// Boosts the artwork accent into a vivid neon tone for glows.
Color neonFromAccent(Color accent, {bool alternate = false}) {
  var hsl = HSLColor.fromColor(accent);
  if (hsl.saturation < 0.12) {
    hsl = HSLColor.fromColor(const Color(0xFFFF2D78));
  }
  if (alternate) hsl = hsl.withHue((hsl.hue + 160) % 360);
  return hsl
      .withSaturation(math.max(hsl.saturation, 0.78))
      .withLightness(0.63)
      .toColor();
}

class _StageData {
  final LyricLineDto line;
  final int lineIndex;
  final List<TimedWord> words;
  final int t;
  final int lineStart;
  final int lineEnd;
  final String? upcoming;
  final int? upcomingStart;
  final String? translation;
  final Color neon;
  final ValueChanged<int>? onSeek;

  const _StageData({
    required this.line,
    required this.lineIndex,
    required this.words,
    required this.t,
    required this.lineStart,
    required this.lineEnd,
    required this.upcoming,
    required this.upcomingStart,
    required this.translation,
    required this.neon,
    required this.onSeek,
  });

  bool get isEmpty => line.instrumental || words.isEmpty;

  double get lineProgress {
    final dur = math.max(1, lineEnd - lineStart);
    return ((t - lineStart) / dur).clamp(0.0, 1.0);
  }

  /// Last word whose start time has been reached (the "focus" word).
  TimedWord? get focusWord {
    TimedWord? f;
    for (final w in words) {
      if (w.startMs <= t) {
        f = w;
      } else {
        break;
      }
    }
    return f;
  }
}

/// Full-stage "video lyric" renderer used by the Cinemático and Neón Kinetic
/// lyric styles. Everything is derived from the playback clock, so seeking,
/// pausing and offset tweaks stay perfectly in sync.
class LyricVideoStage extends StatelessWidget {
  final LyricsDto lyrics;
  final LyricsDisplayStyle style;
  final int activeIndex;
  final int effectiveMs;
  final Color accent;
  final List<String?>? translations;
  final ValueChanged<int>? onSeek;

  const LyricVideoStage({
    super.key,
    required this.lyrics,
    required this.style,
    required this.activeIndex,
    required this.effectiveMs,
    required this.accent,
    this.translations,
    this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    final lines = lyrics.lines;
    if (lines.isEmpty) return const SizedBox.shrink();
    final idx = activeIndex.clamp(0, lines.length - 1);
    final line = lines[idx];
    final prev = idx - 1 >= 0 ? lines[idx - 1] : null;
    final next = idx + 1 < lines.length ? lines[idx + 1] : null;
    final lineEnd = line.durMs > 0
        ? line.endMs
        : (next?.startMs ?? line.startMs + 4000);

    String? prevText;
    for (var i = idx - 1; i >= 0; i--) {
      final l = lines[i];
      if (!l.instrumental && l.text.trim().isNotEmpty) {
        prevText = l.text.trim();
        break;
      }
    }

    String? upcoming;
    int? upcomingStart;
    for (var i = idx + 1; i < lines.length; i++) {
      final l = lines[i];
      if (!l.instrumental && l.text.trim().isNotEmpty) {
        upcoming = l.text.trim();
        upcomingStart = l.startMs;
        break;
      }
    }

    final data = _StageData(
      line: line,
      lineIndex: idx,
      words: line.instrumental ? const [] : buildTimedWords(line, lineEnd),
      t: effectiveMs,
      lineStart: line.startMs,
      lineEnd: lineEnd,
      upcoming: upcoming,
      upcomingStart: upcomingStart,
      translation: translations?.elementAtOrNull(idx),
      neon: neonFromAccent(accent, alternate: line.agent == 'v2'),
      onSeek: onSeek,
    );

    return switch (style) {
      LyricsDisplayStyle.kinetic => _KineticStage(data: data),
      LyricsDisplayStyle.wave => _WaveStage(data: data),
      LyricsDisplayStyle.spotlight => _SpotlightStage(
          data: data,
          prevText: prevText,
          prevStart: prev?.startMs,
        ),
      _ => _CinematicStage(data: data),
    };
  }
}

// ---------------------------------------------------------------------------
// Cinemático: one line at a time, words materialize from blur, giant outlined
// echo of the current word behind, cinematic push-through line transitions.
// ---------------------------------------------------------------------------

class _CinematicStage extends StatelessWidget {
  final _StageData data;
  const _CinematicStage({required this.data});

  @override
  Widget build(BuildContext context) {
    final d = data;
    final focus = d.focusWord;
    final fs = _fitFont(d.line.text.length, 36);

    return Stack(
      fit: StackFit.expand,
      children: [
        if (focus != null && !d.isEmpty)
          Positioned.fill(
            child: IgnorePointer(child: _GhostWord(word: focus, t: d.t)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 8, 26, 10),
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) => Center(
                    child: _LineSwitcher(
                      lineKey: 'cine_${d.lineIndex}',
                      fx: _LineFx.cinematic,
                      child: d.isEmpty
                          ? _BreathingDots(t: d.t, color: CupertinoColors.white)
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: fs * 0.28,
                                  runSpacing: 2,
                                  children: [
                                    for (final w in d.words)
                                      _fitWidth(
                                        c.maxWidth,
                                        _cineWord(w, d.t, fs),
                                      ),
                                  ],
                                ),
                                if (d.translation != null &&
                                    d.translation!.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    d.translation!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xBBFFFFFF),
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 20),
                                _LineProgress(
                                  progress: d.lineProgress,
                                  color: d.neon,
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
              _UpcomingPreview(data: d),
            ],
          ),
        ),
      ],
    );
  }

  Widget _cineWord(TimedWord w, int t, double fs) {
    final reveal = ((t - w.startMs) / 420.0).clamp(0.0, 1.0);
    final e = Curves.easeOutCubic.transform(reveal);
    final singing = t >= w.startMs && t < w.endMs;
    final sing = singing ? math.sin(w.progressAt(t) * math.pi) : 0.0;
    final alpha = 0.18 + 0.82 * e;

    Widget txt = Text(
      w.text,
      style: TextStyle(
        color: CupertinoColors.white.withValues(alpha: alpha),
        fontSize: fs,
        fontWeight: FontWeight.w800,
        height: 1.18,
        letterSpacing: -0.6,
        shadows: [
          Shadow(
            color: CupertinoColors.white
                .withValues(alpha: (0.22 * e + 0.5 * sing).clamp(0.0, 1.0)),
            blurRadius: 12 + 12 * sing,
          ),
        ],
      ),
    );

    final blur = 5.0 * (1.0 - e);
    if (blur > 0.05) {
      txt = ImageFiltered(
        imageFilter: ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          tileMode: TileMode.decal,
        ),
        child: txt,
      );
    }

    return Transform.translate(
      offset: Offset(0, 16 * (1 - e) - 4 * sing),
      child: Transform.scale(
        scale: 0.92 + 0.08 * e + 0.05 * sing,
        child: txt,
      ),
    );
  }
}

/// Giant outlined echo of the current word drifting behind the lyric.
class _GhostWord extends StatelessWidget {
  final TimedWord word;
  final int t;
  const _GhostWord({required this.word, required this.t});

  @override
  Widget build(BuildContext context) {
    final age = ((t - word.startMs) / 1600.0).clamp(0.0, 1.0);
    final drift = Curves.easeOutCubic.transform(age);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 420),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: Center(
        key: ValueKey('${word.startMs}_${word.text}'),
        child: Transform.scale(
          scale: 1.0 + 0.14 * drift,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                word.text.toUpperCase(),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 150,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -4,
                  foreground: Paint()
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = 1.6
                    ..color = CupertinoColors.white
                        .withValues(alpha: 0.13 * (1.0 - 0.45 * drift)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LineProgress extends StatelessWidget {
  final double progress;
  final Color color;
  const _LineProgress({required this.progress, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      height: 3,
      decoration: BoxDecoration(
        color: const Color(0x26FFFFFF),
        borderRadius: BorderRadius.circular(2),
      ),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: progress,
        child: Container(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
            boxShadow: [
              BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 8),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Neón Kinetic: kinetic typography. Words punch in with overshoot & spin,
// the sung word burns in neon, a beat-pulse glow and shockwave ring fire on
// every word, and lines flip in 3D like a lyric video.
// ---------------------------------------------------------------------------

class _KineticStage extends StatelessWidget {
  final _StageData data;
  const _KineticStage({required this.data});

  @override
  Widget build(BuildContext context) {
    final d = data;
    final focus = d.focusWord;
    final since = focus == null ? 1 << 20 : math.max(0, d.t - focus.startMs);
    final pulse = math.exp(-since / 280.0);
    final ring = (since / 900.0).clamp(0.0, 1.0);

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _PulsePainter(
                pulse: d.isEmpty ? 0.0 : pulse,
                ring: d.isEmpty ? 1.0 : ring,
                color: d.neon,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 10),
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) => Center(
                    child: _LineSwitcher(
                      lineKey: 'kin_${d.lineIndex}',
                      fx: _LineFx.flip,
                      child: d.isEmpty
                          ? _BreathingDots(t: d.t, color: d.neon)
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 10,
                                  runSpacing: 4,
                                  children: [
                                    for (var i = 0; i < d.words.length; i++)
                                      _fitWidth(
                                        c.maxWidth,
                                        _kineticWord(
                                          d.words[i],
                                          i,
                                          d.t,
                                          d.neon,
                                          _sizeScale(d.line.text.length),
                                        ),
                                      ),
                                  ],
                                ),
                                if (d.translation != null &&
                                    d.translation!.isNotEmpty) ...[
                                  const SizedBox(height: 14),
                                  Text(
                                    d.translation!,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Color.lerp(
                                        CupertinoColors.white,
                                        d.neon,
                                        0.35,
                                      )!
                                          .withValues(alpha: 0.85),
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                    ),
                  ),
                ),
              ),
              _UpcomingPreview(data: d, tint: d.neon),
            ],
          ),
        ),
      ],
    );
  }

  static double _sizeScale(int chars) {
    if (chars > 80) return 0.68;
    if (chars > 55) return 0.8;
    if (chars > 34) return 0.9;
    return 1.0;
  }

  Widget _kineticWord(TimedWord w, int i, int t, Color neon, double k) {
    final len = w.text.length;
    final fs = (len <= 3 ? 27.0 : (len >= 7 ? 44.0 : 35.0)) * k;
    final started = t >= w.startMs;
    final singing = started && t < w.endMs;
    final sp = singing ? math.sin(w.progressAt(t) * math.pi) : 0.0;
    final appear = ((t - w.startMs) / 520.0).clamp(0.0, 1.0);
    final seed = ((i * 7919 + len * 104729) % 1000) / 1000.0;
    final dir = i.isEven ? -1.0 : 1.0;

    double scale;
    double rot;
    double alpha;
    double dx;
    double dy;
    if (!started) {
      scale = 0.84;
      rot = 0.0;
      alpha = 0.10;
      dx = 0.0;
      dy = 0.0;
    } else {
      final back = Curves.easeOutBack.transform(appear);
      final cub = Curves.easeOutCubic.transform(appear);
      scale = 0.35 + 0.65 * back + 0.09 * sp;
      rot = (seed - 0.5) * 0.8 * (1.0 - cub);
      alpha = 0.25 + 0.75 * cub;
      dx = 34.0 * dir * (1.0 - cub);
      dy = -26.0 * (1.0 - cub) - 3.0 * sp;
    }

    final color = singing
        ? Color.lerp(CupertinoColors.white, neon, 0.55)!
        : CupertinoColors.white.withValues(alpha: started ? 0.92 * alpha : alpha);

    final shadows = singing
        ? [
            Shadow(color: neon.withValues(alpha: 0.95), blurRadius: 14),
            Shadow(color: neon.withValues(alpha: 0.6), blurRadius: 34),
          ]
        : started
            ? [Shadow(color: neon.withValues(alpha: 0.28 * alpha), blurRadius: 12)]
            : null;

    return Transform.translate(
      offset: Offset(dx, dy),
      child: Transform.rotate(
        angle: rot,
        child: Transform.scale(
          scale: scale,
          child: Text(
            w.text.toUpperCase(),
            style: TextStyle(
              color: color,
              fontSize: fs,
              fontWeight: FontWeight.w900,
              height: 1.06,
              letterSpacing: -0.4,
              shadows: shadows,
            ),
          ),
        ),
      ),
    );
  }
}

class _PulsePainter extends CustomPainter {
  final double pulse;
  final double ring;
  final Color color;

  _PulsePainter({required this.pulse, required this.ring, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height * 0.45);
    final r = size.shortestSide * (0.48 + 0.14 * pulse);

    final glow = Paint()
      ..shader = RadialGradient(
        colors: [
          color.withValues(alpha: 0.10 + 0.26 * pulse),
          color.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    canvas.drawCircle(c, r, glow);

    if (ring < 1.0) {
      final e = Curves.easeOutCubic.transform(ring);
      final ringPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6 + 2.4 * (1.0 - ring)
        ..color = color.withValues(alpha: 0.42 * (1.0 - ring));
      canvas.drawCircle(c, 30 + size.shortestSide * 0.62 * e, ringPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PulsePainter old) =>
      old.pulse != pulse || old.ring != ring || old.color != color;
}

// ---------------------------------------------------------------------------
// Onda Karaoke: smooth horizontal gradient sweep + sinusoidal wave bounce per
// word, soft aurora wave backdrop, and glowing underline on the sung word.
// ---------------------------------------------------------------------------

class _WaveStage extends StatelessWidget {
  final _StageData data;
  const _WaveStage({required this.data});

  @override
  Widget build(BuildContext context) {
    final d = data;
    final fs = _fitFont(d.line.text.length, 34);
    final phase = d.t / 900.0;

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _WaveAuroraPainter(
                phase: phase,
                progress: d.isEmpty ? 0.0 : d.lineProgress,
                color: d.neon,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 10),
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) => Center(
                    child: _LineSwitcher(
                      lineKey: 'wave_${d.lineIndex}',
                      fx: _LineFx.wave,
                      child: d.isEmpty
                          ? _BreathingDots(t: d.t, color: d.neon)
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: fs * 0.28,
                                  runSpacing: 6,
                                  children: [
                                    for (var i = 0; i < d.words.length; i++)
                                      _fitWidth(
                                        c.maxWidth,
                                        _waveWord(d.words[i], i, d.t, fs, d.neon),
                                      ),
                                  ],
                                ),
                                if (d.translation != null &&
                                    d.translation!.isNotEmpty) ...[
                                  const SizedBox(height: 14),
                                  Text(
                                    d.translation!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xBBFFFFFF),
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 18),
                                _LineProgress(
                                  progress: d.lineProgress,
                                  color: d.neon,
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
              _UpcomingPreview(data: d, tint: d.neon),
            ],
          ),
        ),
      ],
    );
  }

  Widget _waveWord(TimedWord w, int idx, int t, double fs, Color neon) {
    final p = w.progressAt(t);
    final singing = t >= w.startMs && t < w.endMs;
    final sung = t >= w.endMs;
    final waveBounce = singing ? math.sin(p * math.pi) : 0.0;
    final idleWave = math.sin(t / 480.0 - idx * 0.45) * 1.4;
    final dy = -9.0 * waveBounce + idleWave;
    final scale = 1.0 + 0.08 * waveBounce;

    final sweep = (p * 1.15).clamp(0.0, 1.0);
    final activeText = Text(
      w.text,
      style: TextStyle(
        color: CupertinoColors.white,
        fontSize: fs,
        fontWeight: FontWeight.w800,
        height: 1.2,
        letterSpacing: -0.5,
        shadows: singing || sung
            ? [
                Shadow(
                  color: neon.withValues(alpha: singing ? 0.85 : 0.3),
                  blurRadius: singing ? 18 : 8,
                ),
              ]
            : null,
      ),
    );

    final Widget swept = ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => LinearGradient(
        colors: [
          Color.lerp(CupertinoColors.white, neon, 0.25)!,
          CupertinoColors.white,
          const Color(0x42FFFFFF),
        ],
        stops: [
          (sweep - 0.14).clamp(0.0, 1.0),
          sweep,
          (sweep + 0.06).clamp(0.0, 1.0),
        ],
      ).createShader(bounds),
      child: activeText,
    );

    return Transform.translate(
      offset: Offset(0, dy),
      child: Transform.scale(
        scale: scale,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            swept,
            AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              margin: const EdgeInsets.only(top: 2),
              height: 2.5,
              width: singing ? 22.0 * (0.4 + 0.6 * waveBounce) : 0,
              decoration: BoxDecoration(
                color: neon,
                borderRadius: BorderRadius.circular(2),
                boxShadow: [
                  BoxShadow(color: neon.withValues(alpha: 0.7), blurRadius: 8),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WaveAuroraPainter extends CustomPainter {
  final double phase;
  final double progress;
  final Color color;

  _WaveAuroraPainter({
    required this.phase,
    required this.progress,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.48;
    final path = Path();
    path.moveTo(0, cy);
    for (var x = 0.0; x <= size.width; x += 12) {
      final norm = x / size.width;
      final y = cy +
          math.sin(norm * math.pi * 2.5 + phase) * 26 +
          math.cos(norm * math.pi * 4.0 - phase * 1.3) * 12;
      path.lineTo(x, y);
    }

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..shader = LinearGradient(
        colors: [
          color.withValues(alpha: 0.0),
          color.withValues(alpha: 0.35 + 0.25 * progress),
          CupertinoColors.white.withValues(alpha: 0.25),
          color.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.3, 0.7, 1.0],
      ).createShader(Offset.zero & size);
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(covariant _WaveAuroraPainter old) =>
      old.phase != phase || old.progress != progress || old.color != color;
}

// ---------------------------------------------------------------------------
// Spotlight: studio-focus stage with previous line above, bright karaoke
// light-sweep across the active line, and upcoming line below.
// ---------------------------------------------------------------------------

class _SpotlightStage extends StatelessWidget {
  final _StageData data;
  final String? prevText;
  final int? prevStart;

  const _SpotlightStage({
    required this.data,
    this.prevText,
    this.prevStart,
  });

  @override
  Widget build(BuildContext context) {
    final d = data;
    final fs = _fitFont(d.line.text.length, 32);

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _SpotlightPainter(
                progress: d.isEmpty ? 0.5 : d.lineProgress,
                color: d.neon,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 8, 26, 10),
          child: Column(
            children: [
              // Previous line context
              SizedBox(
                height: 46,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 360),
                  child: prevText == null
                      ? const SizedBox.shrink(key: ValueKey('prev_none'))
                      : GestureDetector(
                          key: ValueKey('prev_${prevStart}_$prevText'),
                          behavior: HitTestBehavior.opaque,
                          onTap: d.onSeek != null && prevStart != null
                              ? () => d.onSeek!(prevStart!)
                              : null,
                          child: Center(
                            child: Text(
                              prevText!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0x40FFFFFF),
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) => Center(
                    child: _LineSwitcher(
                      lineKey: 'spot_${d.lineIndex}',
                      fx: _LineFx.spotlight,
                      child: d.isEmpty
                          ? _BreathingDots(t: d.t, color: CupertinoColors.white)
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: fs * 0.28,
                                  runSpacing: 4,
                                  children: [
                                    for (final w in d.words)
                                      _fitWidth(
                                        c.maxWidth,
                                        _spotlightWord(w, d.t, fs, d.neon),
                                      ),
                                  ],
                                ),
                                if (d.translation != null &&
                                    d.translation!.isNotEmpty) ...[
                                  const SizedBox(height: 14),
                                  Text(
                                    d.translation!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xCCFFFFFF),
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                    ),
                  ),
                ),
              ),
              _UpcomingPreview(data: d),
            ],
          ),
        ),
      ],
    );
  }

  Widget _spotlightWord(TimedWord w, int t, double fs, Color neon) {
    final p = w.progressAt(t);
    final singing = t >= w.startMs && t < w.endMs;
    final sung = t >= w.endMs;
    final sweep = (p * 1.1).clamp(0.0, 1.0);

    final base = Text(
      w.text,
      style: TextStyle(
        color: CupertinoColors.white,
        fontSize: fs,
        fontWeight: FontWeight.w800,
        height: 1.22,
        letterSpacing: -0.5,
        shadows: singing
            ? [
                Shadow(
                  color: CupertinoColors.white.withValues(alpha: 0.75),
                  blurRadius: 16,
                ),
                Shadow(
                  color: neon.withValues(alpha: 0.45),
                  blurRadius: 28,
                ),
              ]
            : null,
      ),
    );

    return Transform.scale(
      scale: singing ? 1.0 + 0.04 * math.sin(p * math.pi) : 1.0,
      child: ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => LinearGradient(
          colors: [
            CupertinoColors.white,
            sung ? CupertinoColors.white : const Color(0x3DFFFFFF),
          ],
          stops: [
            (sweep - 0.08).clamp(0.0, 1.0),
            (sweep + 0.04).clamp(0.0, 1.0),
          ],
        ).createShader(bounds),
        child: base,
      ),
    );
  }
}

class _SpotlightPainter extends CustomPainter {
  final double progress;
  final Color color;

  _SpotlightPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(
      size.width * (0.25 + 0.5 * progress),
      size.height * 0.48,
    );
    final r = size.shortestSide * 0.65;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          CupertinoColors.white.withValues(alpha: 0.09),
          color.withValues(alpha: 0.08),
          color.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: r));
    canvas.drawCircle(center, r, paint);
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter old) =>
      old.progress != progress || old.color != color;
}

// ---------------------------------------------------------------------------
// Shared pieces
// ---------------------------------------------------------------------------

enum _LineFx { cinematic, flip, wave, spotlight }

class _LineSwitcher extends StatelessWidget {
  final Object lineKey;
  final _LineFx fx;
  final Widget child;

  const _LineSwitcher({
    required this.lineKey,
    required this.fx,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: Duration(milliseconds: fx == _LineFx.cinematic ? 720 : 640),
      reverseDuration: const Duration(milliseconds: 460),
      switchInCurve: Curves.linear,
      switchOutCurve: Curves.linear,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [...previous, ?current],
      ),
      transitionBuilder: (c, a) => _LineTransition(animation: a, fx: fx, child: c),
      child: KeyedSubtree(key: ValueKey(lineKey), child: child),
    );
  }
}

class _LineTransition extends StatelessWidget {
  final Animation<double> animation;
  final _LineFx fx;
  final Widget child;

  const _LineTransition({
    required this.animation,
    required this.fx,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, ch) {
        final v = animation.value;
        final leaving = animation.status == AnimationStatus.reverse ||
            animation.status == AnimationStatus.dismissed;

        if (fx == _LineFx.cinematic) {
          if (!leaving) {
            final e = Curves.easeOutCubic.transform(v);
            return _fx(ch, opacity: e, dy: 46 * (1 - e), scale: 0.9 + 0.1 * e, blur: 12 * (1 - e));
          }
          final o = Curves.easeInCubic.transform(1 - v);
          return _fx(ch, opacity: 1 - o, dy: -70 * o, scale: 1 + 0.22 * o, blur: 16 * o);
        }

        if (fx == _LineFx.wave) {
          if (!leaving) {
            final e = Curves.easeOutCubic.transform(v);
            return Opacity(
              opacity: e.clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(28 * (1 - e), 18 * (1 - e)),
                child: ch,
              ),
            );
          }
          final o = Curves.easeInCubic.transform(1 - v);
          return Opacity(
            opacity: (1 - o).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(-28 * o, -18 * o),
              child: ch,
            ),
          );
        }

        if (fx == _LineFx.spotlight) {
          if (!leaving) {
            final e = Curves.easeOutCubic.transform(v);
            return Opacity(
              opacity: e.clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, 26 * (1 - e)),
                child: Transform.scale(scale: 0.94 + 0.06 * e, child: ch),
              ),
            );
          }
          final o = Curves.easeInCubic.transform(1 - v);
          return Opacity(
            opacity: (1 - o).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, -26 * o),
              child: Transform.scale(scale: 1.0 - 0.06 * o, child: ch),
            ),
          );
        }

        // 3D flip
        final double angle;
        final double opacity;
        final double dy;
        if (!leaving) {
          final e = Curves.easeOutCubic.transform(v);
          angle = (1 - e) * 1.25;
          opacity = e;
          dy = 34 * (1 - e);
        } else {
          final o = Curves.easeInCubic.transform(1 - v);
          angle = -o * 1.25;
          opacity = 1 - o;
          dy = -34 * o;
        }
        return Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0014)
                ..rotateX(angle),
              child: ch,
            ),
          ),
        );
      },
    );
  }

  static Widget _fx(
    Widget? ch, {
    required double opacity,
    required double dy,
    required double scale,
    required double blur,
  }) {
    Widget w = ch ?? const SizedBox.shrink();
    if (blur > 0.05) {
      w = ImageFiltered(
        imageFilter: ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          tileMode: TileMode.decal,
        ),
        child: w,
      );
    }
    return Opacity(
      opacity: opacity.clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(0, dy),
        child: Transform.scale(scale: scale, child: w),
      ),
    );
  }
}

class _UpcomingPreview extends StatelessWidget {
  final _StageData data;
  final Color? tint;
  const _UpcomingPreview({required this.data, this.tint});

  @override
  Widget build(BuildContext context) {
    final text = data.upcoming;
    final start = data.upcomingStart;
    return SizedBox(
      height: 54,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 380),
        child: text == null
            ? const SizedBox.shrink(key: ValueKey('none'))
            : GestureDetector(
                key: ValueKey('$start$text'),
                behavior: HitTestBehavior.opaque,
                onTap: data.onSeek != null && start != null
                    ? () => data.onSeek!(start)
                    : null,
                child: Center(
                  child: Text(
                    text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: (tint != null
                              ? Color.lerp(CupertinoColors.white, tint, 0.3)!
                              : CupertinoColors.white)
                          .withValues(alpha: 0.38),
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _BreathingDots extends StatelessWidget {
  final int t;
  final Color color;
  const _BreathingDots({required this.t, required this.color});

  @override
  Widget build(BuildContext context) {
    final phase = t / 420.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(3, (i) {
        final wave = 0.5 + 0.5 * math.sin(phase - i * 0.9);
        return Transform.scale(
          scale: 0.8 + 0.4 * wave,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 8),
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.4 + 0.6 * wave),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.5 * wave),
                  blurRadius: 14,
                ),
              ],
            ),
          ),
        );
      }),
    );
  }
}

double _fitFont(int chars, double base) {
  if (chars > 90) return base * 0.66;
  if (chars > 60) return base * 0.78;
  if (chars > 38) return base * 0.9;
  return base;
}

Widget _fitWidth(double maxWidth, Widget child) => ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: FittedBox(fit: BoxFit.scaleDown, child: child),
    );

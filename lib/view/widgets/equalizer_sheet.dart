import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/equalizer_controller.dart';

/// Bottom sheet with the equalizer: on/off, presets and five band sliders
/// drawn over the resulting curve.
class EqualizerSheet extends StatelessWidget {
  final EqualizerController eq;

  const EqualizerSheet({super.key, required this.eq});

  static Future<void> show(BuildContext context, EqualizerController eq) {
    return showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => EqualizerSheet(eq: eq),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
        child: Container(
          color: const Color(0xE61C1C1E),
          padding: EdgeInsets.fromLTRB(20, 10, 20, 18 + bottom),
          child: ListenableBuilder(
            listenable: eq,
            builder: (context, _) => DefaultTextStyle(
              style: const TextStyle(color: CupertinoColors.white, decoration: TextDecoration.none),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 5,
                      decoration: BoxDecoration(color: const Color(0x55FFFFFF), borderRadius: BorderRadius.circular(3)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Ecualizador', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4)),
                            const SizedBox(height: 2),
                            Text(
                              !eq.supported
                                  ? 'Disponible en Android'
                                  : (eq.enabled ? eq.presetName : 'Desactivado'),
                              style: const TextStyle(color: AppleMusicTheme.labelSecondaryDark, fontSize: 13.5),
                            ),
                          ],
                        ),
                      ),
                      CupertinoSwitch(
                        value: eq.enabled,
                        activeTrackColor: AppleMusicTheme.accent,
                        onChanged: eq.supported
                            ? (v) {
                                HapticFeedback.selectionClick();
                                eq.setEnabled(v);
                              }
                            : null,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 220),
                    opacity: eq.enabled ? 1 : 0.45,
                    child: IgnorePointer(
                      ignoring: !eq.supported,
                      child: _Bands(eq: eq),
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final p in EqualizerController.presets) _chip(p.id, p.name),
                        _chip(EqualizerController.customId, 'Personalizado'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Se aplica a todas las canciones. Los ajustes se guardan en tu respaldo.',
                    style: TextStyle(color: AppleMusicTheme.labelTertiaryDark, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(String id, String name) {
    final selected = eq.enabled && eq.presetId == id;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: eq.supported
            ? () {
                HapticFeedback.selectionClick();
                eq.selectPreset(id);
              }
            : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? AppleMusicTheme.accent : const Color(0x1FFFFFFF),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            name,
            style: TextStyle(
              color: CupertinoColors.white,
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _Bands extends StatelessWidget {
  final EqualizerController eq;
  const _Bands({required this.eq});

  @override
  Widget build(BuildContext context) {
    const height = 190.0;
    final gains = eq.gains;
    return SizedBox(
      height: height + 40,
      child: Stack(
        children: [
          // Curve + 0 dB line behind the sliders.
          Positioned(
            left: 0,
            right: 0,
            top: 20,
            height: height,
            child: CustomPaint(
              painter: _CurvePainter(
                eq: eq,
                gains: gains,
                minDb: eq.minDb,
                maxDb: eq.maxDb,
                active: eq.enabled,
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < gains.length; i++)
                Expanded(
                  child: Column(
                    children: [
                      SizedBox(
                        height: 20,
                        child: Text(
                          '${gains[i] > 0 ? '+' : ''}${gains[i].toStringAsFixed(gains[i] == gains[i].roundToDouble() ? 0 : 1)}',
                          style: const TextStyle(
                            color: AppleMusicTheme.labelSecondaryDark,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [ui.FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      SizedBox(
                        height: height,
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: CupertinoSlider(
                            value: gains[i].clamp(eq.minDb, eq.maxDb),
                            min: eq.minDb,
                            max: eq.maxDb,
                            activeColor: CupertinoColors.transparent,
                            thumbColor: CupertinoColors.white,
                            onChanged: (v) => eq.setBand(i, (v * 2).roundToDouble() / 2),
                            onChangeEnd: (_) {
                              HapticFeedback.selectionClick();
                              eq.commitBands();
                            },
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 20,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Text(
                            EqualizerController.referenceLabels[i],
                            style: const TextStyle(color: AppleMusicTheme.labelTertiaryDark, fontSize: 11.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CurvePainter extends CustomPainter {
  final EqualizerController eq;
  final List<double> gains;
  final double minDb;
  final double maxDb;
  final bool active;

  _CurvePainter({
    required this.eq,
    required this.gains,
    required this.minDb,
    required this.maxDb,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Slider thumbs are centred in five equal columns; the curve passes
    // through those x positions.
    final colW = size.width / gains.length;
    double yFor(double db) {
      final t = ((db - minDb) / (maxDb - minDb)).clamp(0.0, 1.0);
      // CupertinoSlider keeps ~14 px of padding at both ends.
      return size.height - 14 - t * (size.height - 28);
    }

    final zero = Paint()
      ..color = const Color(0x22FFFFFF)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, yFor(0)), Offset(size.width, yFor(0)), zero);

    // Smooth curve sampled in log-frequency between the reference bands.
    final path = Path();
    const samples = 60;
    final logMin = math.log(EqualizerController.referenceHz.first);
    final logMax = math.log(EqualizerController.referenceHz.last);
    for (var s = 0; s <= samples; s++) {
      final f = s / samples;
      final hz = math.exp(logMin + (logMax - logMin) * f);
      final x = colW / 2 + f * (size.width - colW);
      final y = yFor(eq.curveAt(hz, gains));
      s == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    final fill = Path.from(path)
      ..lineTo(size.width - colW / 2, yFor(minDb))
      ..lineTo(colW / 2, yFor(minDb))
      ..close();
    final color = active ? AppleMusicTheme.accent : const Color(0xFF8E8E93);
    canvas.drawPath(
      fill,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, yFor(maxDb)),
          Offset(0, yFor(minDb)),
          [color.withValues(alpha: 0.35), color.withValues(alpha: 0.0)],
        ),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _CurvePainter old) =>
      old.gains != gains || old.active != active || old.minDb != minDb || old.maxDb != maxDb;
}

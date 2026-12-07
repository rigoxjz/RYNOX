import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../../dto/track_dto.dart';
import 'artwork_image.dart';

/// The song's cover drawn as a vinyl record: black disc with grooves and the
/// artwork as the round centre label. It spins while [spinning] is true and
/// eases to a stop (keeping its angle) when it turns false.
class VinylDisc extends StatefulWidget {
  final List<ThumbDto> thumbs;
  final double size;
  final bool spinning;

  /// Seconds per full turn.
  final double secondsPerTurn;

  const VinylDisc({
    super.key,
    required this.thumbs,
    required this.size,
    this.spinning = false,
    this.secondsPerTurn = 6,
  });

  @override
  State<VinylDisc> createState() => _VinylDiscState();
}

class _VinylDiscState extends State<VinylDisc>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ticker =
      AnimationController.unbounded(vsync: this)..addListener(_tick);

  double _angle = 0; // radians
  double _speed = 0; // 0..1 of full speed
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _speed = widget.spinning ? 1 : 0;
    if (widget.spinning) _start();
  }

  void _start() {
    if (_ticker.isAnimating) return;
    _last = Duration.zero;
    _ticker.repeat(min: 0, max: 1, period: const Duration(seconds: 1));
  }

  @override
  void didUpdateWidget(covariant VinylDisc oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.spinning) _start();
  }

  void _tick() {
    final now = _ticker.lastElapsedDuration ?? Duration.zero;
    var dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (dt <= 0 || dt > 0.25) dt = 1 / 60;
    final target = widget.spinning ? 1.0 : 0.0;
    // Spin up / slow down over ~0.8 s, like a turntable.
    final change = dt / 0.8;
    if (_speed < target) {
      _speed = math.min(target, _speed + change);
    } else if (_speed > target) {
      _speed = math.max(target, _speed - change);
    }
    if (_speed == 0) {
      _ticker.stop(); // fully stopped: no more frames until it spins again
      return;
    }
    _angle = (_angle + _speed * dt * 2 * math.pi / widget.secondsPerTurn) %
        (2 * math.pi);
    setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final label = size * 0.42;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.rotate(
            angle: reduceMotion ? 0 : _angle,
            child: CustomPaint(
              size: Size.square(size),
              painter: _GroovesPainter(),
              child: SizedBox.square(
                dimension: size,
                child: Center(
                  child: ArtworkImage(
                    thumbs: widget.thumbs,
                    size: label,
                    round: true,
                    cdnPx: 544,
                  ),
                ),
              ),
            ),
          ),
          // Spindle hole (doesn't rotate, nothing to see turning).
          Container(
            width: size * 0.035,
            height: size * 0.035,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF111111),
              border: Border.all(color: const Color(0x33FFFFFF), width: 0.8),
            ),
          ),
          // Fixed light reflection: sells the spin as the grooves move under it.
          IgnorePointer(
            child: Container(
              width: size,
              height: size,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: SweepGradient(
                  colors: [
                    Color(0x00FFFFFF),
                    Color(0x14FFFFFF),
                    Color(0x00FFFFFF),
                    Color(0x00FFFFFF),
                    Color(0x14FFFFFF),
                    Color(0x00FFFFFF),
                  ],
                  stops: [0.0, 0.12, 0.25, 0.5, 0.62, 0.75],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroovesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF0E0E0E));
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6;
    // Fine grooves between the label and the outer edge.
    for (var rr = r * 0.24; rr < r * 0.97; rr += r * 0.018) {
      final shade = ((rr * 7).floor() % 3 == 0) ? 0x22 : 0x12;
      groove.color = Color.fromARGB(shade, 255, 255, 255);
      canvas.drawCircle(c, rr, groove);
    }
    // A couple of gaps between "tracks" and the outer rim.
    final band = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = const Color(0xFF050505);
    canvas.drawCircle(c, r * 0.55, band);
    canvas.drawCircle(c, r * 0.78, band);
    canvas.drawCircle(
        c,
        r - 1,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0x22FFFFFF));
  }

  @override
  bool shouldRepaint(covariant _GroovesPainter oldDelegate) => false;
}

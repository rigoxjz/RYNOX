import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

/// Star toggle for the Now Playing sheet (artwork & lyrics).
/// Lights up gold with a pop + spark burst when marked favorite and shows a
/// thin progress ring while the track downloads in the background.
class FavoriteStarButton extends StatefulWidget {
  final bool isFavorite;
  final bool downloading;
  final double downloadProgress;
  final VoidCallback onTap;
  final double size;

  const FavoriteStarButton({
    super.key,
    required this.isFavorite,
    required this.onTap,
    this.downloading = false,
    this.downloadProgress = 0.0,
    this.size = 24,
  });

  static const Color gold = Color(0xFFFFFFFF);

  @override
  State<FavoriteStarButton> createState() => _FavoriteStarButtonState();
}

class _FavoriteStarButtonState extends State<FavoriteStarButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );

  @override
  void didUpdateWidget(covariant FavoriteStarButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isFavorite && widget.isFavorite) {
      _pop.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final box = widget.size + 18;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: SizedBox(
        width: box,
        height: box,
        child: AnimatedBuilder(
          animation: _pop,
          builder: (context, _) {
            final t = _pop.value;
            // 1 -> 1.38 -> 1 springy pop
            final popScale = _pop.isAnimating
                ? 1.0 + 0.38 * math.sin(t * math.pi) * (1.0 - t * 0.35)
                : 1.0;
            return Stack(
              alignment: Alignment.center,
              children: [
                if (widget.downloading)
                  CustomPaint(
                    size: Size.square(box - 4),
                    painter: _RingPainter(
                      progress: widget.downloadProgress.clamp(0.0, 1.0),
                    ),
                  ),
                if (_pop.isAnimating)
                  CustomPaint(
                    size: Size.square(box),
                    painter: _SparkPainter(progress: t),
                  ),
                Transform.scale(
                  scale: popScale,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    transitionBuilder: (child, anim) =>
                        ScaleTransition(scale: anim, child: child),
                    child: Icon(
                      widget.isFavorite
                          ? CupertinoIcons.heart_fill
                          : CupertinoIcons.heart,
                      key: ValueKey(widget.isFavorite),
                      size: widget.size,
                      color: widget.isFavorite
                          ? FavoriteStarButton.gold
                          : const Color(0xCCFFFFFF),
                      shadows: widget.isFavorite
                          ? const [
                              Shadow(
                                color: Color(0x66FFFFFF),
                                blurRadius: 14,
                              ),
                            ]
                          : null,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  _RingPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final bg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0x33FFFFFF);
    final fg = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = FavoriteStarButton.gold;
    canvas.drawArc(rect.deflate(1), 0, math.pi * 2, false, bg);
    canvas.drawArc(
      rect.deflate(1),
      -math.pi / 2,
      math.pi * 2 * math.max(progress, 0.04),
      false,
      fg,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.progress != progress;
}

class _SparkPainter extends CustomPainter {
  final double progress;
  _SparkPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final e = Curves.easeOutCubic.transform(progress);
    final alpha = (1.0 - progress).clamp(0.0, 1.0);
    final paint = Paint()
      ..color = FavoriteStarButton.gold.withValues(alpha: alpha)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.2;
    const rays = 8;
    final inner = size.width * (0.22 + 0.18 * e);
    final outer = size.width * (0.30 + 0.22 * e);
    for (var i = 0; i < rays; i++) {
      final a = (i / rays) * math.pi * 2 - math.pi / 2;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + dir * inner, c + dir * outer, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) => old.progress != progress;
}

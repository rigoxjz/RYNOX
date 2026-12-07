import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';
import '../../dto/download_dto.dart';

/// Animated state of a song's download:
/// - queued: faint ring with a slowly orbiting arc;
/// - downloading: ring filling with the progress and an arrow dropping in;
/// - failed: red exclamation.
class DownloadIndicator extends StatefulWidget {
  final DownloadTaskDto task;
  final double size;
  final Color? color;

  const DownloadIndicator({super.key, required this.task, this.size = 22, this.color});

  @override
  State<DownloadIndicator> createState() => _DownloadIndicatorState();
}

class _DownloadIndicatorState extends State<DownloadIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce && _loop.isAnimating) _loop.stop();
    if (!reduce && !_loop.isAnimating) _loop.repeat();
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final size = widget.size;
    final color = widget.color ?? AppleMusicTheme.accent;

    if (task.status == DownloadStatus.failed) {
      return Icon(
        CupertinoIcons.exclamationmark_circle_fill,
        size: size,
        color: CupertinoColors.systemRed,
      );
    }

    final queued = task.status == DownloadStatus.queued;
    return Semantics(
      label: queued ? 'En cola para descargar' : 'Descargando ${(task.progress * 100).round()}%',
      child: SizedBox.square(
        dimension: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: queued ? 0 : task.progress.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          builder: (context, progress, _) => AnimatedBuilder(
            animation: _loop,
            builder: (context, _) => CustomPaint(
              painter: _RingPainter(
                progress: progress,
                queued: queued,
                phase: _loop.value,
                color: color,
                track: AppleMusicTheme.labelTertiary(context),
              ),
              child: queued
                  ? null
                  : Center(
                      child: _DroppingArrow(phase: _loop.value, size: size * 0.48, color: color),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Arrow that falls from the top, fades out at the bottom and repeats.
class _DroppingArrow extends StatelessWidget {
  final double phase;
  final double size;
  final Color color;
  const _DroppingArrow({required this.phase, required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    final t = Curves.easeInOut.transform(phase);
    final dy = (t - 0.5) * size * 0.7;
    final opacity = phase < 0.15 ? phase / 0.15 : (phase > 0.8 ? (1 - phase) / 0.2 : 1.0);
    return ClipRect(
      child: Transform.translate(
        offset: Offset(0, dy),
        child: Opacity(
          opacity: opacity.clamp(0.0, 1.0),
          child: Icon(CupertinoIcons.arrow_down, size: size, color: color),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final bool queued;
  final double phase;
  final Color color;
  final Color track;

  _RingPainter({
    required this.progress,
    required this.queued,
    required this.phase,
    required this.color,
    required this.track,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = math.max(2.0, size.width * 0.1);
    final rect = Offset(stroke / 2, stroke / 2) &
        Size(size.width - stroke, size.height - stroke);
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = queued ? color.withValues(alpha: 0.55) : color;
    if (queued) {
      canvas.drawArc(rect, phase * math.pi * 2 - math.pi / 2, math.pi * 0.45, false, arc);
    } else if (progress > 0) {
      canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * progress, false, arc);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress || old.queued != queued || old.phase != phase || old.color != color;
}

/// Small "saved on your phone" mark, like Apple Music's downloaded arrow.
class DownloadedMark extends StatelessWidget {
  final double size;
  const DownloadedMark({super.key, this.size = 15});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Descargada',
      child: Icon(
        CupertinoIcons.arrow_down_circle_fill,
        size: size,
        color: AppleMusicTheme.labelSecondary(context),
      ),
    );
  }
}

/// Switches between nothing / animated progress / downloaded mark with a
/// springy pop when a download finishes.
class TrackDownloadStatus extends StatelessWidget {
  final DownloadController downloads;
  final String videoId;
  final double size;

  const TrackDownloadStatus({
    super.key,
    required this.downloads,
    required this.videoId,
    this.size = 20,
  });

  @override
  Widget build(BuildContext context) {
    final task = downloads.taskFor(videoId);
    final downloaded = downloads.isDownloaded(videoId);
    final Widget child;
    if (task != null && task.status != DownloadStatus.completed && !downloaded) {
      child = DownloadIndicator(key: const ValueKey('progress'), task: task, size: size);
    } else if (downloaded) {
      child = DownloadedMark(key: const ValueKey('done'), size: size * 0.8);
    } else {
      child = const SizedBox.shrink(key: ValueKey('none'));
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 520),
      // Only the scale overshoots (the pop); opacity must stay within 0–1.
      transitionBuilder: (c, anim) => ScaleTransition(
        scale: CurvedAnimation(parent: anim, curve: Curves.elasticOut, reverseCurve: Curves.easeIn),
        child: FadeTransition(opacity: anim, child: c),
      ),
      child: child,
    );
  }
}

/// Determinate ring for a whole collection; a small stop square inside
/// reminds that tapping stops the download.
class DownloadProgressRing extends StatelessWidget {
  final double progress;
  final double size;
  final bool stopping;

  const DownloadProgressRing({
    super.key,
    required this.progress,
    this.size = 24,
    this.stopping = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: progress.clamp(0.0, 1.0)),
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOut,
        builder: (context, v, _) => CustomPaint(
          painter: _RingPainter(
            // Show a sliver even at 0 % so it reads as "started".
            progress: math.max(v, 0.04),
            queued: false,
            phase: 0,
            color: stopping ? AppleMusicTheme.labelSecondary(context) : AppleMusicTheme.accent,
            track: AppleMusicTheme.labelTertiary(context),
          ),
          child: size >= 20
              ? Center(
                  child: Container(
                    width: size * 0.3,
                    height: size * 0.3,
                    decoration: BoxDecoration(
                      color: AppleMusicTheme.accent,
                      borderRadius: BorderRadius.circular(1.5),
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }
}

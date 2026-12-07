import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../dao/update_dao.dart';

/// Small floating capsule at the top of the screen while a manual update
/// downloads, so the user can keep using Apolo (replaces the blocking dialog).
class UpdateProgressPill extends StatelessWidget {
  const UpdateProgressPill({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UpdateDownloadState?>(
      valueListenable: UpdateDao.download,
      builder: (context, state, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutBack,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(scale: anim, child: child),
        ),
        child: state == null
            ? const SizedBox.shrink(key: ValueKey('none'))
            : _Pill(key: const ValueKey('pill'), state: state),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final UpdateDownloadState state;

  const _Pill({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final failed = state.phase == UpdateDownloadPhase.failed;
    final version = 'v${state.info.version}';
    final String label = switch (state.phase) {
      UpdateDownloadPhase.downloading =>
        'Actualizando a $version · ${(state.progress * 100).floor()} %',
      UpdateDownloadPhase.installing => 'Instalando $version…',
      UpdateDownloadPhase.failed => 'No se pudo actualizar · Reintentar',
    };

    return GestureDetector(
      onTap: failed ? () => unawaited(UpdateDao.startManualDownload(state.info)) : null,
      child: Container(
        height: 34,
        padding: const EdgeInsets.only(left: 8, right: 12),
        decoration: BoxDecoration(
          color: const Color(0xF21C1C1E),
          borderRadius: BorderRadius.circular(17),
          border: Border.all(color: const Color(0x22FFFFFF), width: 0.6),
          boxShadow: const [
            BoxShadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 6)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: switch (state.phase) {
                UpdateDownloadPhase.downloading => _Ring(progress: state.progress),
                UpdateDownloadPhase.installing =>
                  const CupertinoActivityIndicator(radius: 8, color: CupertinoColors.white),
                UpdateDownloadPhase.failed => const Icon(
                    CupertinoIcons.exclamationmark_circle_fill,
                    size: 19,
                    color: AppleMusicTheme.accent,
                  ),
              },
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                color: CupertinoColors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.none,
              ),
            ),
            if (failed) ...[
              const SizedBox(width: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: UpdateDao.dismissDownload,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(CupertinoIcons.xmark, size: 14, color: Color(0x99FFFFFF)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  final double progress;

  const _Ring({required this.progress});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: progress.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 250),
      builder: (_, p, _) => CustomPaint(painter: _RingPainter(p)),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;

  _RingPainter(this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final track = Paint()
      ..color = const Color(0x33FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6;
    final bar = Paint()
      ..color = AppleMusicTheme.accent
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.6;
    final r = rect.deflate(1.5);
    canvas.drawArc(r, 0, 6.2832, false, track);
    canvas.drawArc(r, -1.5708, 6.2832 * progress, false, bar);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress;
}

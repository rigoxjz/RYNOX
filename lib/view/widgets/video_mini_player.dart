import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../controller/video_session.dart';
import 'video_tiles.dart';

/// The video in a small floating window while the user moves around the
/// app. Drag it to any corner; tap it to go back to the watch page; the X
/// ends the video.
///
/// Fills its parent (put it last in a [Stack]); [bottomReserve] keeps it
/// above the tab bar and the music mini player.
class VideoMiniPlayer extends StatefulWidget {
  final VideoSession session;
  final VoidCallback onOpen;
  final double topReserve;
  final double bottomReserve;

  const VideoMiniPlayer({
    super.key,
    required this.session,
    required this.onOpen,
    this.topReserve = 0,
    this.bottomReserve = 0,
  });

  @override
  State<VideoMiniPlayer> createState() => _VideoMiniPlayerState();
}

class _VideoMiniPlayerState extends State<VideoMiniPlayer> {
  static const double _margin = 10;

  /// Corner it rests in: x and y are -1 (left/top) or 1 (right/bottom).
  Alignment _corner = Alignment.bottomRight;

  /// Where it is while being dragged (top-left, in the parent).
  Offset? _drag;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final video = widget.session.video;
        if (!widget.session.showMini || video == null) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, box) {
            final width = (box.maxWidth * 0.46).clamp(150.0, 260.0);
            final height = width * 9 / 16;
            final minX = _margin;
            final maxX = box.maxWidth - width - _margin;
            final minY = widget.topReserve + _margin;
            final maxY =
                box.maxHeight - widget.bottomReserve - height - _margin;
            Offset rest(Alignment a) =>
                Offset(a.x < 0 ? minX : maxX, a.y < 0 ? minY : maxY);
            final pos = _drag ?? rest(_corner);

            return Stack(
              children: [
                AnimatedPositioned(
                  duration: _drag == null
                      ? const Duration(milliseconds: 260)
                      : Duration.zero,
                  curve: Curves.easeOutCubic,
                  left: pos.dx,
                  top: pos.dy,
                  width: width,
                  height: height,
                  child: GestureDetector(
                    onTap: widget.onOpen,
                    onPanStart: (_) => setState(() => _drag = pos),
                    onPanUpdate: (d) => setState(() {
                      final p = (_drag ?? pos) + d.delta;
                      _drag = Offset(
                        p.dx.clamp(minX, maxX),
                        p.dy.clamp(minY, maxY),
                      );
                    }),
                    onPanEnd: (d) {
                      final p = _drag ?? pos;
                      // A flick decides the side; otherwise the nearer one.
                      final vx = d.velocity.pixelsPerSecond.dx;
                      final vy = d.velocity.pixelsPerSecond.dy;
                      final right = vx.abs() > 600
                          ? vx > 0
                          : p.dx + width / 2 > box.maxWidth / 2;
                      final bottom = vy.abs() > 600
                          ? vy > 0
                          : p.dy + height / 2 > box.maxHeight / 2;
                      HapticFeedback.selectionClick();
                      setState(() {
                        _drag = null;
                        _corner = Alignment(right ? 1 : -1, bottom ? 1 : -1);
                      });
                    },
                    child: _Window(session: widget.session),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _Window extends StatelessWidget {
  final VideoSession session;

  const _Window({required this.session});

  @override
  Widget build(BuildContext context) {
    final video = session.video!;
    final c = session.controller;
    const white = Color(0xFFFFFFFF);
    const shadow = [Shadow(color: Color(0xAA000000), blurRadius: 6)];

    Widget surface;
    if (session.error != null) {
      surface = Stack(
        fit: StackFit.expand,
        children: [
          Opacity(opacity: 0.3, child: VideoThumb(video: video, radius: 0)),
          const Center(
            child: Icon(
              CupertinoIcons.exclamationmark_triangle_fill,
              color: white,
              size: 26,
            ),
          ),
        ],
      );
    } else if (c == null) {
      surface = Stack(
        fit: StackFit.expand,
        children: [
          Opacity(opacity: 0.4, child: VideoThumb(video: video, radius: 0)),
          const Center(child: CupertinoActivityIndicator(color: white)),
        ],
      );
    } else {
      surface = FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: c.value.size.width > 0 ? c.value.size.width : 16,
          height: c.value.size.height > 0 ? c.value.size.height : 9,
          child: VideoPlayer(c),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF000000),
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 18,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          fit: StackFit.expand,
          children: [
            surface,
            // Shade under the buttons so they read on bright frames.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x66000000),
                    Color(0x00000000),
                    Color(0x00000000),
                    Color(0x66000000),
                  ],
                  stops: [0, 0.35, 0.6, 1],
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: _MiniButton(
                icon: CupertinoIcons.xmark,
                size: 16,
                onTap: session.close,
              ),
            ),
            if (c != null)
              Positioned(
                left: 0,
                bottom: 2,
                child: ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: c,
                  builder: (context, v, _) => _MiniButton(
                    icon: v.isPlaying
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    size: 20,
                    onTap: session.togglePlay,
                  ),
                ),
              ),
            if (session.hasNext)
              Positioned(
                left: 34,
                bottom: 2,
                child: _MiniButton(
                  icon: CupertinoIcons.forward_end_fill,
                  size: 18,
                  onTap: session.next,
                ),
              ),
            if (session.error != null)
              Positioned(
                left: 0,
                bottom: 2,
                child: _MiniButton(
                  icon: CupertinoIcons.refresh,
                  size: 18,
                  onTap: session.retry,
                ),
              ),
            if (c != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 3,
                child: IgnorePointer(
                  child: VideoProgressIndicator(
                    c,
                    allowScrubbing: false,
                    padding: EdgeInsets.zero,
                    colors: const VideoProgressColors(
                      playedColor: Color(0xFFFF2D55),
                      bufferedColor: Color(0x55FFFFFF),
                      backgroundColor: Color(0x33FFFFFF),
                    ),
                  ),
                ),
              ),
            Positioned(
              // Clear of play (and next, in a list).
              left: session.hasNext ? 74 : 40,
              right: 8,
              bottom: 8,
              child: Text(
                video.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  shadows: shadow,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final VoidCallback onTap;

  const _MiniButton({
    required this.icon,
    required this.size,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(
          icon,
          size: size,
          color: const Color(0xFFFFFFFF),
          shadows: const [Shadow(color: Color(0xAA000000), blurRadius: 6)],
        ),
      ),
    );
  }
}

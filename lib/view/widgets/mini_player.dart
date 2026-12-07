import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/player_controller.dart';
import 'artwork_image.dart';

/// Floating frosted-glass Apple Music MiniPlayer bar docked above the CupertinoTabBar.
class MiniPlayer extends StatelessWidget {
  final PlayerController player;
  final VoidCallback onOpenNowPlaying;

  const MiniPlayer({
    super.key,
    required this.player,
    required this.onOpenNowPlaying,
  });

  @override
  Widget build(BuildContext context) {
    final track = player.currentTrack;
    if (track == null) return const SizedBox.shrink();

    final progress = player.duration.inMilliseconds > 0
        ? (player.position.inMilliseconds / player.duration.inMilliseconds)
              .clamp(0.0, 1.0)
        : 0.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
      child: GestureDetector(
        onTap: onOpenNowPlaying,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: Container(
              height: 58,
              decoration: BoxDecoration(
                color: AppleMusicTheme.miniPlayerBg(context),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppleMusicTheme.separator(context),
                  width: 0.5,
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: _MiniSwipeToSkip(
                              player: player,
                              trackId: track.id,
                              child: Row(
                                children: [
                                  Hero(
                                    tag: 'now_playing_artwork_${track.id}',
                                    child: ArtworkImage(
                                      thumbs: track.thumbs,
                                      size: 40,
                                      borderRadius: 6,
                                      cdnPx: 226,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          track.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: AppleMusicTheme.labelPrimary(
                                              context,
                                            ),
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (track.artistLine.isNotEmpty)
                                          Text(
                                            track.artistLine,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color:
                                                  AppleMusicTheme.labelSecondary(
                                                    context,
                                                  ),
                                              fontSize: 12.5,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (player.loadingTrack || player.isBuffering)
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 12),
                              child: CupertinoActivityIndicator(radius: 9),
                            )
                          else
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              minimumSize: const Size(36, 36),
                              onPressed: player.togglePlayPause,
                              child: Icon(
                                player.isPlaying
                                    ? CupertinoIcons.pause_fill
                                    : CupertinoIcons.play_fill,
                                color: AppleMusicTheme.labelPrimary(context),
                                size: 22,
                              ),
                            ),
                          CupertinoButton(
                            padding: const EdgeInsets.only(left: 2, right: 4),
                            minimumSize: const Size(36, 36),
                            onPressed: player.skipNext,
                            child: Icon(
                              CupertinoIcons.forward_fill,
                              color: AppleMusicTheme.labelPrimary(context),
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 2,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: progress,
                        child: Container(color: AppleMusicTheme.accent),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Swipe the mini player's song info left/right to skip, like the big cover.
/// The info slides with the finger and the new song slides in from the side.
class _MiniSwipeToSkip extends StatefulWidget {
  final PlayerController player;
  final String trackId;
  final Widget child;

  const _MiniSwipeToSkip({
    required this.player,
    required this.trackId,
    required this.child,
  });

  @override
  State<_MiniSwipeToSkip> createState() => _MiniSwipeToSkipState();
}

class _MiniSwipeToSkipState extends State<_MiniSwipeToSkip>
    with SingleTickerProviderStateMixin {
  static const double _threshold = 56;
  late final AnimationController _back =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 260),
      )..addListener(
        () => setState(
          () =>
              _dx = _backFrom * (1 - Curves.easeOutBack.transform(_back.value)),
        ),
      );
  double _dx = 0;
  double _backFrom = 0;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _end(DragEndDetails d) {
    final v = d.velocity.pixelsPerSecond.dx;
    final next =
        (_dx < -_threshold || v < -700) && widget.player.peekNext != null;
    final prev =
        (_dx > _threshold || v > 700) && widget.player.peekPrevious != null;
    if (next || prev) {
      HapticFeedback.mediumImpact();
      if (next) {
        widget.player.skipNext();
      } else {
        widget.player.skipPrevious(restartIfPlayed: false);
      }
      setState(() => _dx = 0);
      return;
    }
    _backFrom = _dx;
    _back.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final dir = widget.player.lastChangeDirection.toDouble();
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => _back.stop(),
      onHorizontalDragUpdate: (d) {
        final hasTarget = (_dx + d.delta.dx) < 0
            ? widget.player.peekNext != null
            : widget.player.peekPrevious != null;
        setState(
          () => _dx = (_dx + d.delta.dx * (hasTarget ? 1 : 0.3)).clamp(
            -140.0,
            140.0,
          ),
        );
      },
      onHorizontalDragEnd: _end,
      child: ClipRect(
        child: Transform.translate(
          offset: Offset(_dx, 0),
          child: Opacity(
            opacity: (1 - _dx.abs() / 220).clamp(0.3, 1.0),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 360),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, ?current],
              ),
              transitionBuilder: (child, anim) {
                final incoming = child.key == ValueKey(widget.trackId);
                final dx = dir == 0 ? 0.0 : (incoming ? 0.35 : -0.35) * dir;
                return FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: Offset(dx, dir == 0 ? 0.4 : 0),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                );
              },
              child: KeyedSubtree(
                key: ValueKey(widget.trackId),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

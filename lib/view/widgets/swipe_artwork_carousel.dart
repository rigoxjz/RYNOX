import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../controller/player_controller.dart';
import '../../dao/playback_settings_dao.dart';
import '../../dto/track_dto.dart';
import 'artwork_image.dart';
import 'vinyl_disc.dart';

/// Now Playing cover that you can swipe left/right to change song.
///
/// While dragging, the previous and next covers slide in from the sides with
/// a light 3D tilt; releasing past the threshold (or flicking) commits the
/// change with a spring and a haptic tap, otherwise the cover springs back.
/// Changes made elsewhere (buttons, end of song) play the same slide in the
/// right direction, and a brand-new selection pops in.
/// The transport buttons keep working: the swipe only adds a shortcut.
class SwipeArtworkCarousel extends StatefulWidget {
  final PlayerController player;
  final double size;
  final double borderRadius;

  const SwipeArtworkCarousel({
    super.key,
    required this.player,
    required this.size,
    this.borderRadius = 14,
  });

  @override
  State<SwipeArtworkCarousel> createState() => _SwipeArtworkCarouselState();
}

class _SwipeArtworkCarouselState extends State<SwipeArtworkCarousel>
    with TickerProviderStateMixin {
  static const double _gap = 26;
  static const double _commitFraction = 0.26;
  static const double _flingVelocity = 650;
  static const SpringDescription _spring = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 34,
  );

  /// Horizontal offset of the current cover, in pixels.
  late final AnimationController _offset = AnimationController.unbounded(
    vsync: this,
  )..addListener(_redraw);

  /// 0 → 1 "pop in" for new selections (not next/previous).
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    value: 1,
  )..addListener(_redraw);

  String? _shownTrackId;
  bool _committing = false;
  bool _passedThreshold = false;

  double get _spacing => widget.size + _gap;

  @override
  void initState() {
    super.initState();
    _shownTrackId = widget.player.currentTrack?.id;
    widget.player.addListener(_onPlayer);
  }

  @override
  void didUpdateWidget(covariant SwipeArtworkCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      oldWidget.player.removeListener(_onPlayer);
      widget.player.addListener(_onPlayer);
    }
  }

  @override
  void dispose() {
    widget.player.removeListener(_onPlayer);
    _offset.dispose();
    _pop.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// The song changed without a swipe: animate it in from the right side.
  void _onPlayer() {
    final id = widget.player.currentTrack?.id;
    if (id == _shownTrackId) return;
    _shownTrackId = id;
    if (_committing) return; // the swipe already placed it
    if (_reduceMotion) {
      _offset.value = 0;
      return;
    }
    final dir = widget.player.lastChangeDirection;
    if (dir == 0) {
      _offset.value = 0;
      _pop.forward(from: 0);
    } else {
      // New cover starts where its neighbour slot was and settles in the middle.
      _offset.value = dir * _spacing;
      _offset.animateWith(SpringSimulation(_spring, _offset.value, 0, 0));
    }
  }

  void _onDragStart(DragStartDetails _) {
    if (_committing) return;
    _offset.stop();
    _passedThreshold = false;
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (_committing) return;
    var next = _offset.value + d.delta.dx;
    final hasTarget = next < 0
        ? widget.player.peekNext != null
        : widget.player.peekPrevious != null;
    // Rubber band when there is no song on that side.
    if (!hasTarget) {
      next = _offset.value + d.delta.dx * 0.3;
      next = next.clamp(-_spacing * 0.18, _spacing * 0.18);
    }
    _offset.value = next.clamp(-_spacing, _spacing);

    final passed = _offset.value.abs() > _spacing * _commitFraction;
    if (passed != _passedThreshold) {
      _passedThreshold = passed;
      HapticFeedback.selectionClick();
    }
  }

  void _onDragEnd(DragEndDetails d) {
    if (_committing) return;
    final v = d.velocity.pixelsPerSecond.dx;
    final x = _offset.value;
    final goNext =
        (x < -_spacing * _commitFraction || v < -_flingVelocity) &&
        x < 0 &&
        widget.player.peekNext != null;
    final goPrev =
        (x > _spacing * _commitFraction || v > _flingVelocity) &&
        x > 0 &&
        widget.player.peekPrevious != null;

    if (goNext || goPrev) {
      _commit(goNext ? -1 : 1, v);
    } else {
      _offset.animateWith(SpringSimulation(_spring, x, 0, v));
    }
  }

  Future<void> _commit(int side, double velocity) async {
    _committing = true;
    HapticFeedback.mediumImpact();
    await _offset.animateWith(
      SpringSimulation(_spring, _offset.value, side * _spacing, velocity),
    );
    if (!mounted) return;
    // The neighbour is now centred: switch song and recenter in the same frame.
    if (side < 0) {
      widget.player.skipNext();
    } else {
      widget.player.skipPrevious(restartIfPlayed: false);
    }
    _shownTrackId = widget.player.currentTrack?.id;
    _offset.value = 0;
    _committing = false;
  }

  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final current = player.currentTrack;
    if (current == null) return SizedBox.square(dimension: widget.size);

    final prev = player.peekPrevious;
    final next = player.peekNext;
    final x = _offset.value;
    final p = (x / _spacing).clamp(-1.0, 1.0);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (prev != null && x > 0) _card(prev, x - _spacing, (p - 1)),
            if (next != null && x < 0) _card(next, x + _spacing, (p + 1)),
            _card(current, x, p, isCurrent: true),
          ],
        ),
      ),
    );
  }

  /// [t] is how far the card is from the centre: 0 = centred, ±1 = side slot.
  Widget _card(TrackDto track, double dx, double t, {bool isCurrent = false}) {
    final dist = t.abs().clamp(0.0, 1.0);
    final popT = isCurrent ? Curves.easeOutBack.transform(_pop.value) : 1.0;
    final scale = (1 - 0.12 * dist) * (0.9 + 0.1 * popT);
    final playingScale = isCurrent && !widget.player.isPlaying
        ? (widget.player.settings.coverStyle == CoverStyle.disc ? 0.96 : 0.88)
        : 1.0;
    final opacity =
        (1 - 0.45 * dist) * (isCurrent ? _pop.value.clamp(0.0, 1.0) : 1);

    final vinyl = widget.player.settings.coverStyle == CoverStyle.disc;
    Widget art = vinyl
        ? VinylDisc(
            key: ValueKey('vinyl_${track.id}'),
            thumbs: track.thumbs,
            size: widget.size,
            spinning: isCurrent && widget.player.isPlaying,
          )
        : ArtworkImage(
            thumbs: track.thumbs,
            size: widget.size,
            borderRadius: widget.borderRadius,
            cdnPx: 1200,
          );
    if (isCurrent) {
      art = Hero(tag: 'now_playing_artwork_${track.id}', child: art);
    }

    final shadowOpacity = (0x77 * (1 - dist)).round();
    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.identity()
        ..setEntry(3, 2, 0.0012)
        ..translateByDouble(dx, 0, 0, 1)
        ..rotateY(-t * math.pi * 0.11),
      child: Opacity(
        opacity: opacity.clamp(0.0, 1.0),
        child: AnimatedScale(
          scale: playingScale,
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutBack,
          child: Transform.scale(
            scale: scale,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: vinyl ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: vinyl
                    ? null
                    : BorderRadius.circular(widget.borderRadius),
                boxShadow: [
                  BoxShadow(
                    color: Color.fromARGB(shadowOpacity, 0, 0, 0),
                    blurRadius: 32,
                    offset: const Offset(0, 16),
                  ),
                ],
              ),
              child: art,
            ),
          ),
        ),
      ),
    );
  }
}

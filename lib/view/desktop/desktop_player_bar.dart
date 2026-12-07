import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/player_controller.dart';
import '../widgets/artwork_image.dart';

/// Full-width bottom player bar for the desktop layout: song on the left,
/// transport + scrubber in the middle, volume and "expand" on the right.
class DesktopPlayerBar extends StatelessWidget {
  final PlayerController player;
  final VoidCallback onOpenNowPlaying;

  const DesktopPlayerBar({
    super.key,
    required this.player,
    required this.onOpenNowPlaying,
  });

  @override
  Widget build(BuildContext context) {
    final track = player.currentTrack;
    final hasTrack = track != null;
    final secondary = AppleMusicTheme.labelSecondary(context);

    return Container(
      height: 88,
      decoration: BoxDecoration(
        color: AppleMusicTheme.surface(context),
        border: Border(
          top: BorderSide(color: AppleMusicTheme.separator(context), width: 0.5),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          // ── Song ────────────────────────────────────────────────────────
          Expanded(
            flex: 3,
            child: hasTrack
                ? _Hoverable(
                    onTap: onOpenNowPlaying,
                    child: Row(
                      children: [
                        Hero(
                          tag: 'now_playing_artwork_${track.id}',
                          child: ArtworkImage(
                            thumbs: track.thumbs,
                            size: 56,
                            borderRadius: 6,
                            cdnPx: 226,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: AppleMusicTheme.labelPrimary(context),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (track.artistLine.isNotEmpty)
                                Text(
                                  track.artistLine,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: secondary, fontSize: 12.5),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                : Text(
                    'Nada reproduciéndose',
                    style: TextStyle(color: secondary, fontSize: 13),
                  ),
          ),

          // ── Transport + scrubber ────────────────────────────────────────
          Expanded(
            flex: 4,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _BarButton(
                      icon: CupertinoIcons.shuffle,
                      size: 16,
                      active: player.shuffle,
                      tooltip: 'Aleatorio',
                      onTap: hasTrack ? player.toggleShuffle : null,
                    ),
                    const SizedBox(width: 14),
                    _BarButton(
                      icon: CupertinoIcons.backward_fill,
                      size: 20,
                      tooltip: 'Anterior (Ctrl+←)',
                      onTap: hasTrack ? player.skipPrevious : null,
                    ),
                    const SizedBox(width: 12),
                    _PlayButton(player: player, enabled: hasTrack),
                    const SizedBox(width: 12),
                    _BarButton(
                      icon: CupertinoIcons.forward_fill,
                      size: 20,
                      tooltip: 'Siguiente (Ctrl+→)',
                      onTap: hasTrack ? player.skipNext : null,
                    ),
                    const SizedBox(width: 14),
                    _BarButton(
                      icon: player.repeat.repeatsSong
                          ? CupertinoIcons.repeat_1
                          : CupertinoIcons.repeat,
                      size: 16,
                      active: player.repeat != PlaybackRepeatMode.off,
                      tooltip: 'Repetir',
                      onTap: hasTrack ? player.cycleRepeat : null,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _Scrubber(player: player, enabled: hasTrack),
              ],
            ),
          ),

          // ── Volume + expand ─────────────────────────────────────────────
          Expanded(
            flex: 3,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _BarButton(
                  icon: CupertinoIcons.quote_bubble,
                  size: 17,
                  tooltip: 'Letra y reproductor',
                  onTap: hasTrack ? onOpenNowPlaying : null,
                ),
                const SizedBox(width: 14),
                _BarButton(
                  icon: player.volume == 0
                      ? CupertinoIcons.speaker_slash_fill
                      : CupertinoIcons.speaker_2_fill,
                  size: 16,
                  tooltip: 'Silenciar',
                  onTap: () => player.setVolume(player.volume == 0 ? 1 : 0),
                ),
                SizedBox(
                  width: 120,
                  child: CupertinoSlider(
                    value: player.volume.clamp(0.0, 1.0),
                    activeColor: AppleMusicTheme.labelPrimary(context),
                    thumbColor: AppleMusicTheme.labelPrimary(context),
                    onChanged: player.setVolume,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  final PlayerController player;
  final bool enabled;

  const _PlayButton({required this.player, required this.enabled});

  @override
  Widget build(BuildContext context) {
    final loading = player.loadingTrack || player.isBuffering;
    final fg = AppleMusicTheme.bg(context);
    return _Hoverable(
      onTap: enabled ? player.togglePlayPause : null,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: AppleMusicTheme.labelPrimary(context)
              .withValues(alpha: enabled ? 1 : 0.35),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: loading && enabled
            ? CupertinoActivityIndicator(radius: 8, color: fg)
            : Icon(
                player.isPlaying ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
                size: 18,
                color: fg,
              ),
      ),
    );
  }
}

/// Seek bar with elapsed / total time. Keeps a local value while dragging so
/// position updates don't fight the mouse.
class _Scrubber extends StatefulWidget {
  final PlayerController player;
  final bool enabled;

  const _Scrubber({required this.player, required this.enabled});

  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber> {
  double? _drag;

  static String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final totalMs = p.duration.inMilliseconds;
    final pos = totalMs > 0
        ? (p.position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;
    final value = _drag ?? pos;
    final shown = Duration(milliseconds: (value * totalMs).round());
    final style = TextStyle(
      color: AppleMusicTheme.labelSecondary(context),
      fontSize: 11,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Row(
      children: [
        SizedBox(
          width: 40,
          child: Text(_fmt(shown), textAlign: TextAlign.right, style: style),
        ),
        Expanded(
          child: SizedBox(
            height: 22,
            child: CupertinoSlider(
              value: value,
              activeColor: AppleMusicTheme.labelPrimary(context),
              thumbColor: AppleMusicTheme.labelPrimary(context),
              onChanged: widget.enabled && totalMs > 0
                  ? (v) => setState(() => _drag = v)
                  : null,
              onChangeEnd: (v) {
                setState(() => _drag = null);
                p.seek(Duration(milliseconds: (v * totalMs).round()));
              },
            ),
          ),
        ),
        SizedBox(width: 40, child: Text(_fmt(p.duration), style: style)),
      ],
    );
  }
}

class _BarButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final bool active;
  final String? tooltip;
  final VoidCallback? onTap;

  const _BarButton({
    required this.icon,
    required this.size,
    this.active = false,
    this.tooltip,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = onTap == null
        ? AppleMusicTheme.labelTertiary(context)
        : active
            ? AppleMusicTheme.accent
            : AppleMusicTheme.labelPrimary(context);
    return Semantics(
      label: tooltip,
      button: true,
      child: _Hoverable(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: size, color: color),
        ),
      ),
    );
  }
}

/// Click cursor + slight dim on hover, the desktop affordance for buttons.
class _Hoverable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _Hoverable({required this.child, this.onTap});

  @override
  State<_Hoverable> createState() => _HoverableState();
}

class _HoverableState extends State<_Hoverable> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 100),
          opacity: enabled && _hover ? 0.7 : 1,
          child: widget.child,
        ),
      ),
    );
  }
}

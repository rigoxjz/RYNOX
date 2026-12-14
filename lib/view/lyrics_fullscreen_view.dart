import 'dart:ui' show FontFeature;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../controller/download_controller.dart';
import '../controller/lyrics_controller.dart';
import '../controller/player_controller.dart';
import 'lyrics_view.dart';
import 'widgets/marquee_text.dart';
import 'widgets/track_context_menu.dart';

/// Full-screen lyrics: colored backdrop, scrolling title, big synced lyrics,
/// progress bar and a white play button.
class LyricsFullScreenView extends StatefulWidget {
  final PlayerController player;
  final LyricsController lyrics;
  final DownloadController downloads;

  const LyricsFullScreenView({
    super.key,
    required this.player,
    required this.lyrics,
    required this.downloads,
  });

  @override
  State<LyricsFullScreenView> createState() => _LyricsFullScreenViewState();
}

class _LyricsFullScreenViewState extends State<LyricsFullScreenView> {
  double? _drag;

  static String _fmt(int ms) {
    final secs = (ms / 1000).floor().clamp(0, 86400);
    return '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
  }

  Widget _scrubber() {
    final player = widget.player;
    final totalMs = player.duration.inMilliseconds;
    final posMs = _drag != null
        ? (_drag! * totalMs).round()
        : player.position.inMilliseconds;
    final value = totalMs > 0 ? (posMs / totalMs).clamp(0.0, 1.0) : 0.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, c) {
              final width = c.maxWidth.clamp(1.0, double.infinity);
              void update(double dx) =>
                  setState(() => _drag = (dx / width).clamp(0.0, 1.0));
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) {
                  if (totalMs > 0) {
                    HapticFeedback.selectionClick();
                    player.seek(
                      Duration(
                        milliseconds:
                            ((d.localPosition.dx / width).clamp(0.0, 1.0) *
                                    totalMs)
                                .round(),
                      ),
                    );
                  }
                },
                onHorizontalDragStart: (d) => update(d.localPosition.dx),
                onHorizontalDragUpdate: (d) => update(d.localPosition.dx),
                onHorizontalDragEnd: (_) {
                  final v = _drag;
                  setState(() => _drag = null);
                  if (v != null && totalMs > 0) {
                    player.seek(Duration(milliseconds: (v * totalMs).round()));
                  }
                },
                onHorizontalDragCancel: () => setState(() => _drag = null),
                child: SizedBox(
                  height: 28,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0x40FFFFFF),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      FractionallySizedBox(
                        widthFactor: value,
                        child: Container(
                          height: 4,
                          decoration: BoxDecoration(
                            color: CupertinoColors.white,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment(value * 2 - 1, 0),
                        child: Container(
                          width: 14,
                          height: 14,
                          decoration: const BoxDecoration(
                            color: CupertinoColors.white,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _fmt(posMs),
                style: const TextStyle(
                  color: Color(0xB3FFFFFF),
                  fontSize: 13,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                _fmt(totalMs),
                style: const TextStyle(
                  color: Color(0xB3FFFFFF),
                  fontSize: 13,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return ListenableBuilder(
      listenable: widget.player,
      builder: (context, _) {
        final player = widget.player;
        final track = player.currentTrack;
        if (track == null) return const SizedBox.shrink();
        final palette = player.palette;

        return CupertinoPageScaffold(
          backgroundColor: palette.backdropBottom,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [palette.backdropTop, palette.backdropBottom],
              ),
            ),
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(8, topPad + 6, 8, 0),
                  child: Row(
                    children: [
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(46, 46),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Icon(
                          CupertinoIcons.chevron_down,
                          color: CupertinoColors.white,
                          size: 28,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            MarqueeText(
                              text: track.title,
                              style: const TextStyle(
                                color: CupertinoColors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              track.artistLine,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xCCFFFFFF),
                                fontSize: 15,
                              ),
                            ),
                          ],
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(46, 46),
                        onPressed: () => showTrackContextMenu(
                          context,
                          track: track,
                          playerController: player,
                          downloadController: widget.downloads,
                        ),
                        child: const Icon(
                          CupertinoIcons.ellipsis_vertical,
                          color: CupertinoColors.white,
                          size: 24,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: LyricsView(
                    player: player,
                    lyrics: widget.lyrics,
                    downloads: widget.downloads,
                  ),
                ),
                _scrubber(),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CupertinoButton(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(56, 56),
                            onPressed: () => player.skipPrevious(),
                            child: const Icon(
                              CupertinoIcons.backward_end_fill,
                              color: CupertinoColors.white,
                              size: 30,
                            ),
                          ),
                          const SizedBox(width: 14),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.lightImpact();
                              player.togglePlayPause();
                            },
                            child: Container(
                              width: 68,
                              height: 68,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(
                                color: CupertinoColors.white,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                player.isPlaying
                                    ? CupertinoIcons.pause_fill
                                    : CupertinoIcons.play_fill,
                                color: const Color(0xFF111111),
                                size: 32,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          CupertinoButton(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(56, 56),
                            onPressed: () => player.skipNext(),
                            child: const Icon(
                              CupertinoIcons.forward_end_fill,
                              color: CupertinoColors.white,
                              size: 30,
                            ),
                          ),
                        ],
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(46, 46),
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Icon(
                            CupertinoIcons.arrow_down_right_arrow_up_left,
                            color: CupertinoColors.white,
                            size: 24,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: bottomPad + 14),
              ],
            ),
          ),
        );
      },
    );
  }
}

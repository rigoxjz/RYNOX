import 'package:flutter/cupertino.dart';

import '../app/apple_music_theme.dart';
import '../controller/player_controller.dart';
import 'widgets/artwork_image.dart';

/// Apple Music "A continuación" queue & Autoplay view inside Now Playing.
class QueueView extends StatelessWidget {
  final PlayerController player;

  const QueueView({super.key, required this.player});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final q = player.queue;
        final cur = player.currentIndex;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Row(
                children: [
                  const Text(
                    'A continuación',
                    style: TextStyle(
                      color: CupertinoColors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  _PillIcon(
                    icon: CupertinoIcons.shuffle,
                    active: player.shuffle,
                    onTap: player.toggleShuffle,
                  ),
                  const SizedBox(width: 8),
                  _PillIcon(
                    icon: player.repeat.repeatsSong
                        ? CupertinoIcons.repeat_1
                        : CupertinoIcons.repeat,
                    active: player.repeat != PlaybackRepeatMode.off,
                    onTap: player.cycleRepeat,
                  ),
                  const SizedBox(width: 8),
                  _PillIcon(
                    icon: CupertinoIcons.infinite,
                    active: player.autoplayRadio,
                    onTap: player.toggleAutoplayRadio,
                  ),
                ],
              ),
            ),
            Expanded(
              child: q.isEmpty
                  ? const Center(
                      child: Text(
                        'La cola está vacía',
                        style: TextStyle(color: Color(0x99FFFFFF)),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: q.length,
                      itemBuilder: (context, i) {
                        final t = q[i];
                        final isCurrent = i == cur;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => player.jumpToIndex(i),
                          child: Container(
                            color: isCurrent
                                ? const Color(0x22FFFFFF)
                                : CupertinoColors.transparent,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                ArtworkImage(
                                  thumbs: t.thumbs,
                                  size: 46,
                                  borderRadius: 6,
                                  cdnPx: 226,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        t.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: isCurrent
                                              ? AppleMusicTheme.accent
                                              : CupertinoColors.white,
                                          fontSize: 15.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        t.artistLine,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Color(0x99FFFFFF),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isCurrent)
                                  const Icon(
                                    CupertinoIcons.waveform,
                                    color: AppleMusicTheme.accent,
                                    size: 18,
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _PillIcon extends StatelessWidget {
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  const _PillIcon({
    required this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 34,
        height: 30,
        decoration: BoxDecoration(
          color: active ? CupertinoColors.white : const Color(0x22FFFFFF),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          icon,
          size: 17,
          color: active ? CupertinoColors.black : CupertinoColors.white,
        ),
      ),
    );
  }
}

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/daily_mix_controller.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import 'widgets/artwork_image.dart';
import 'widgets/track_tile.dart';

/// Square cover made of the first four songs' artwork, with the mix name.
/// Cover tints for the genre mixes ("Mix Rap mexicano"…).
const List<Color> _genreColors = [
  Color(0xFFD9822B),
  Color(0xFF2B7BD9),
  Color(0xFFC0306B),
  Color(0xFF3E9E4F),
  Color(0xFF8E44AD),
  Color(0xFF1F8A8A),
];

class DailyMixCover extends StatelessWidget {
  final DailyMixDto mix;
  final double size;

  const DailyMixCover({super.key, required this.mix, required this.size});

  @override
  Widget build(BuildContext context) {
    final arts = mix.tracks.where((t) => t.thumbs.isNotEmpty).take(4).toList();
    final half = size / 2;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          children: [
            if (arts.length >= 4)
              Wrap(
                children: [
                  for (final t in arts)
                    ArtworkImage(thumbs: t.thumbs, size: half, borderRadius: 0),
                ],
              )
            else if (arts.isNotEmpty)
              ArtworkImage(thumbs: arts.first.thumbs, size: size, borderRadius: 0)
            else
              Container(color: AppleMusicTheme.surface(context)),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      const Color(0x00000000),
                      (mix.id == 'global'
                              ? const Color(0xFF5B3CC4)
                              : mix.id.startsWith('genre_')
                              ? _genreColors[mix.id.codeUnits.fold(0, (a, b) => a + b) %
                                    _genreColors.length]
                              : mix.discovery
                              ? const Color(0xFF1E6F5C)
                              : AppleMusicTheme.accent)
                          .withValues(alpha: 0.85),
                    ],
                    stops: const [0.35, 1],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Text(
                mix.title,
                maxLines: 2,
                style: TextStyle(
                  color: CupertinoColors.white,
                  fontSize: size > 200 ? 26 : 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  height: 1.05,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Horizontal row of today's mixes for the Home screen.
class DailyMixShelf extends StatelessWidget {
  final DailyMixController mixes;
  final PlayerController player;
  final DownloadController downloads;

  /// Which mixes to show (all when null).
  final bool Function(DailyMixDto)? include;

  const DailyMixShelf({
    super.key,
    required this.mixes,
    required this.player,
    required this.downloads,
    this.include,
  });

  @override
  Widget build(BuildContext context) {
    const size = 156.0;
    final keep = include;
    final list = keep == null ? mixes.mixes : mixes.mixes.where(keep).toList();
    return SizedBox(
      height: size + 54,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: list.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, i) {
          final mix = list[i];
          return GestureDetector(
            onTap: () => DailyMixView.open(
              context,
              mixId: mix.id,
              mixes: mixes,
              player: player,
              downloads: downloads,
            ),
            child: SizedBox(
              width: size,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DailyMixCover(mix: mix, size: size),
                  const SizedBox(height: 7),
                  Text(
                    mix.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 12.5,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Detail page of one mix: play, shuffle, save as a playlist, song list.
class DailyMixView extends StatelessWidget {
  final String mixId;
  final DailyMixController mixes;
  final PlayerController player;
  final DownloadController downloads;

  const DailyMixView({
    super.key,
    required this.mixId,
    required this.mixes,
    required this.player,
    required this.downloads,
  });

  static Future<void> open(
    BuildContext context, {
    required String mixId,
    required DailyMixController mixes,
    required PlayerController player,
    required DownloadController downloads,
  }) {
    return Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => DailyMixView(
          mixId: mixId,
          mixes: mixes,
          player: player,
          downloads: downloads,
        ),
      ),
    );
  }

  Future<void> _save(BuildContext context, DailyMixDto mix) async {
    final playlists = PlaylistScope.maybeOf(context);
    if (playlists == null) return;
    HapticFeedback.mediumImpact();
    final d = DateTime.now();
    final name = '${mix.title} · ${d.day}/${d.month}';
    await playlists.saveDownloadedCollection(
      sourceId: 'mix:${mix.id}:${d.year}-${d.month}-${d.day}',
      name: name,
      thumbs: mix.tracks.first.thumbs,
      tracks: mix.tracks,
    );
    if (!context.mounted) return;
    await showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Guardado'),
        content: Text('Encuéntralo en Biblioteca › Playlists como "$name".'),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mix = mixes.byId(mixId);
    if (mix == null) {
      return CupertinoPageScaffold(
        navigationBar: const CupertinoNavigationBar(middle: Text('Mix')),
        child: Center(
          child: Text(
            'Este mix ya se renovó. Vuelve a Inicio para ver los de hoy.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppleMusicTheme.labelSecondary(context)),
          ),
        ),
      );
    }
    Widget pill(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: CupertinoButton(
            color: AppleMusicTheme.surface(context),
            borderRadius: BorderRadius.circular(12),
            padding: const EdgeInsets.symmetric(vertical: 12),
            onPressed: onTap,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: AppleMusicTheme.accent),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: const TextStyle(
                    color: AppleMusicTheme.accent,
                    fontWeight: FontWeight.w600,
                    fontSize: 15.5,
                  ),
                ),
              ],
            ),
          ),
        );

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(mix.title),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => _save(context, mix),
          child: const Icon(CupertinoIcons.add_circled, size: 24),
        ),
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([player, downloads]),
        builder: (context, _) => CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 102, 24, 16),
                child: Column(
                  children: [
                    DailyMixCover(mix: mix, size: 220),
                    const SizedBox(height: 14),
                    Text(
                      mix.subtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppleMusicTheme.labelSecondary(context),
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      mix.discovery
                          ? 'Se renueva cada día con música que aún no escuchas'
                          : 'Se renueva cada día según lo que escuchas',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppleMusicTheme.labelTertiary(context),
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        pill(CupertinoIcons.play_fill, 'Reproducir',
                            () => player.playQueue(mix.tracks)),
                        const SizedBox(width: 12),
                        pill(CupertinoIcons.shuffle, 'Aleatorio',
                            () => player.playQueue(mix.tracks, shuffled: true)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) => TrackTile(
                  track: mix.tracks[i],
                  playerController: player,
                  downloadController: downloads,
                  onTap: () => player.playTrack(
                    mix.tracks[i],
                    contextQueue: mix.tracks,
                  ),
                ),
                childCount: mix.tracks.length,
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 140)),
          ],
        ),
      ),
    );
  }
}

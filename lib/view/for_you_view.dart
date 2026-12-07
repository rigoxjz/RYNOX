import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/daily_mix_controller.dart';
import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/profile_controller.dart';
import '../controller/radar_controller.dart';
import '../dao/taste_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/taste_dto.dart';
import 'artist_picker_view.dart';
import 'artist_view.dart';
import 'collection_view.dart';
import 'daily_mix_view.dart';
import 'widgets/artwork_image.dart';
import 'widgets/home_widgets.dart';

/// "Para ti" tab: everything built from the profile's artists. Mix global,
/// one mix per favourite genre, "Radar de novedades" (this year's releases of
/// the circle), the daily mixes and the circle of artists itself.
class ForYouView extends StatefulWidget {
  final YtmDao ytmDao;
  final PlayerController player;
  final DownloadController downloads;
  final ProfileController profiles;
  final DailyMixController mixes;
  final RadarController radar;

  const ForYouView({
    super.key,
    required this.ytmDao,
    required this.player,
    required this.downloads,
    required this.profiles,
    required this.mixes,
    required this.radar,
  });

  @override
  State<ForYouView> createState() => _ForYouViewState();
}

class _ForYouViewState extends State<ForYouView> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.mixes.ensureFresh());
    unawaited(widget.radar.ensureFresh());
  }

  void _openPicker() => ArtistPickerView.open(
    context,
    ytmDao: widget.ytmDao,
    profiles: widget.profiles,
  );

  void _openMix(DailyMixDto mix) => DailyMixView.open(
    context,
    mixId: mix.id,
    mixes: widget.mixes,
    player: widget.player,
    downloads: widget.downloads,
  );

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppleMusicTheme.backgroundDark,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          widget.mixes,
          widget.radar,
          TasteDao.active,
          widget.profiles,
        ]),
        builder: (context, _) {
          final taste = TasteDao.active.value;
          final mixes = widget.mixes.mixes;
          DailyMixDto? global;
          for (final m in mixes) {
            if (m.id == 'global') global = m;
          }
          final genreMixes = mixes
              .where((m) => m.id.startsWith('genre_'))
              .toList();
          final daily = mixes
              .where((m) => m.id.startsWith('mix') || m.discovery)
              .toList();

          return CustomScrollView(
            slivers: [
              SliverSafeArea(
                bottom: false,
                sliver: SliverToBoxAdapter(child: _header(taste)),
              ),
              if (taste == null)
                SliverToBoxAdapter(child: _emptyState())
              else ...[
                SliverToBoxAdapter(
                  child: global != null
                      ? _GlobalHero(
                          mix: global,
                          onOpen: () => _openMix(global!),
                          onPlay: (shuffled) => widget.player.playQueue(
                            global!.tracks,
                            shuffled: shuffled,
                          ),
                        )
                      : _loadingBox(
                          widget.mixes.building ? 'Armando tu Mix global…' : 'Tu Mix global aparecerá aquí en cuanto haya conexión.',
                        ),
                ),
                if (genreMixes.isNotEmpty) ...[
                  const SliverToBoxAdapter(
                    child: HomeSectionHeader(
                      strapline: 'Por género',
                      title: 'Tus géneros',
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: DailyMixShelf(
                      mixes: widget.mixes,
                      player: widget.player,
                      downloads: widget.downloads,
                      include: (m) => m.id.startsWith('genre_'),
                    ),
                  ),
                ],
                ..._radarSlivers(),
                if (daily.isNotEmpty) ...[
                  const SliverToBoxAdapter(
                    child: HomeSectionHeader(
                      strapline: 'De lo que escuchas',
                      title: 'Mixes del día',
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: DailyMixShelf(
                      mixes: widget.mixes,
                      player: widget.player,
                      downloads: widget.downloads,
                      include: (m) => m.id.startsWith('mix') || m.discovery,
                    ),
                  ),
                ],
                SliverToBoxAdapter(child: _circle(taste)),
              ],
              const SliverToBoxAdapter(child: SizedBox(height: 160)),
            ],
          );
        },
      ),
    );
  }

  Widget _header(TasteProfileDto? taste) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 12, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Para ti', style: homeSerif(34, weight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                  taste == null
                      ? 'Música hecha con tus artistas'
                      : 'Hecho con ${taste.artists.length} artistas que te gustan',
                  style: const TextStyle(
                    color: AppleMusicTheme.labelSecondaryDark,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
          if (taste != null)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              onPressed: _openPicker,
              child: const Text(
                'Editar',
                style: TextStyle(
                  color: AppleMusicTheme.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _emptyState() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 0),
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: AppleMusicTheme.surfaceDark,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          children: [
            const Icon(
              CupertinoIcons.person_2_fill,
              color: AppleMusicTheme.accent,
              size: 40,
            ),
            const SizedBox(height: 12),
            const Text(
              'Dinos qué te gusta',
              style: TextStyle(
                color: CupertinoColors.white,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Elige al menos 10 artistas y armamos tu Mix global, mixes por '
              'género y un radar con sus lanzamientos.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppleMusicTheme.labelSecondaryDark,
                fontSize: 14,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 16),
            CupertinoButton.filled(
              onPressed: _openPicker,
              child: const Text('Elegir mis artistas'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loadingBox(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
      child: Container(
        height: 120,
        decoration: BoxDecoration(
          color: AppleMusicTheme.surfaceDark,
          borderRadius: BorderRadius.circular(16),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            if (widget.mixes.building) ...[
              const CupertinoActivityIndicator(),
              const SizedBox(width: 14),
            ],
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  color: AppleMusicTheme.labelSecondaryDark,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _radarSlivers() {
    final radar = widget.radar;
    final releases = radar.releases;
    if (releases.isEmpty && !radar.building) return const [];
    return [
      SliverToBoxAdapter(
        child: HomeSectionHeader(
          strapline: 'Cada viernes',
          title: 'Radar de novedades',
          trailing: releases.isEmpty
              ? null
              : CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(36, 36),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    widget.player.playQueue(radar.tracks);
                  },
                  child: const Icon(
                    CupertinoIcons.play_circle_fill,
                    color: AppleMusicTheme.accent,
                    size: 34,
                  ),
                ),
        ),
      ),
      SliverToBoxAdapter(
        child: releases.isEmpty
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 30),
                child: Center(child: CupertinoActivityIndicator()),
              )
            : SizedBox(
                height: 206,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: releases.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (context, i) {
                    final r = releases[i];
                    return GestureDetector(
                      onTap: () => Navigator.of(context).push(
                        CupertinoPageRoute<void>(
                          builder: (_) => CollectionView(
                            browseId: r.browseId,
                            isAlbum: true,
                            initialTitle: r.title,
                            ytmDao: widget.ytmDao,
                            player: widget.player,
                            downloads: widget.downloads,
                          ),
                        ),
                      ),
                      child: SizedBox(
                        width: 140,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ArtworkImage(
                              thumbs: r.thumbs,
                              size: 140,
                              borderRadius: 10,
                              cdnPx: 360,
                            ),
                            const SizedBox(height: 7),
                            Text(
                              r.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: CupertinoColors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${r.artist} · ${r.subtitle.split('•').first.trim()}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppleMusicTheme.labelSecondaryDark,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
      ),
    ];
  }

  Widget _circle(TasteProfileDto taste) {
    final similar = taste.related.length + taste.extended.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HomeSectionHeader(
          strapline: similar > 0
              ? 'Y $similar artistas parecidos'
              : 'Tus artistas',
          title: 'Tu círculo',
        ),
        SizedBox(
          height: 118,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: taste.artists.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, i) {
              final a = taste.artists[i];
              return GestureDetector(
                onTap: () => Navigator.of(context).push(
                  CupertinoPageRoute<void>(
                    builder: (_) => ArtistView(
                      browseId: a.id,
                      initialName: a.name,
                      ytmDao: widget.ytmDao,
                      player: widget.player,
                      downloads: widget.downloads,
                    ),
                  ),
                ),
                child: SizedBox(
                  width: 84,
                  child: Column(
                    children: [
                      ArtworkImage(
                        thumbs: a.thumbs,
                        size: 84,
                        round: true,
                        cdnPx: 226,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 12.5,
                        ),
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
  }
}

/// Big Mix global card: cover, title, subtitle, play and shuffle.
class _GlobalHero extends StatelessWidget {
  final DailyMixDto mix;
  final VoidCallback onOpen;
  final void Function(bool shuffled) onPlay;

  const _GlobalHero({
    required this.mix,
    required this.onOpen,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
      child: GestureDetector(
        onTap: onOpen,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF3A2490), Color(0xFF16112B)],
            ),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              DailyMixCover(mix: mix, size: 128),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'HECHO PARA TI',
                      style: TextStyle(
                        color: Color(0xAAFFFFFF),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      mix.title,
                      style: homeSerif(24, weight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${mix.subtitle} · ${mix.tracks.length} canciones',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xCCFFFFFF),
                        fontSize: 12.5,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        _pill(CupertinoIcons.play_fill, 'Reproducir', () {
                          HapticFeedback.lightImpact();
                          onPlay(false);
                        }),
                        const SizedBox(width: 8),
                        _pill(CupertinoIcons.shuffle, null, () {
                          HapticFeedback.lightImpact();
                          onPlay(true);
                        }),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pill(IconData icon, String? label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: label == null ? 10 : 14,
          vertical: 8,
        ),
        decoration: BoxDecoration(
          color: CupertinoColors.white,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: const Color(0xFF16112B)),
            if (label != null) ...[
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  color: Color(0xFF16112B),
                  fontWeight: FontWeight.w700,
                  fontSize: 13.5,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

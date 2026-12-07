import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';
import '../../controller/player_controller.dart';
import '../../dto/download_dto.dart';
import '../../dto/track_dto.dart';
import 'artwork_image.dart';
import 'download_indicator.dart';
import 'lyrics_share_sheet.dart' show VinylDisc;
import 'track_context_menu.dart';

// Building blocks of the "Olimpo" Home: an editorial layout (serif display
// type, gold hairlines), an immersive swipeable stage, and vinyl records for
// what you've been playing.

/// Serif display style used for the big Home titles.
TextStyle homeSerif(
  double size, {
  FontWeight weight = FontWeight.w500,
  Color? color,
  FontStyle? style,
  double height = 1.1,
}) => TextStyle(
  fontFamily: AppleMusicTheme.serifFamily,
  fontFamilyFallback: AppleMusicTheme.serifFallback,
  fontSize: size,
  fontWeight: weight,
  fontStyle: style,
  height: height,
  letterSpacing: -0.4,
  color: color ?? AppleMusicTheme.labelPrimaryDark,
);

const TextStyle _strapStyle = TextStyle(
  color: AppleMusicTheme.gold,
  fontSize: 11,
  fontWeight: FontWeight.w700,
  letterSpacing: 1.8,
);

/// Section header: small gold caps line + serif title.
class HomeSectionHeader extends StatelessWidget {
  final String? strapline;
  final String title;
  final Widget? trailing;

  const HomeSectionHeader({
    super.key,
    this.strapline,
    required this.title,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 34, 20, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (strapline != null && strapline!.isNotEmpty) ...[
                  Text(
                    strapline!.toUpperCase(),
                    style: _strapStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  title,
                  style: homeSerif(25),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Soft glow of the current song's colors behind the top of Home.
class HomeAmbientGlow extends StatelessWidget {
  final ArtPaletteDto palette;
  final double height;

  const HomeAmbientGlow({super.key, required this.palette, this.height = 520});

  @override
  Widget build(BuildContext context) {
    return _PaletteGlow(palette: palette, height: height);
  }
}

class _PaletteGlow extends StatefulWidget {
  final ArtPaletteDto palette;
  final double height;
  const _PaletteGlow({required this.palette, required this.height});

  @override
  State<_PaletteGlow> createState() => _PaletteGlowState();
}

class _PaletteGlowState extends State<_PaletteGlow>
    with SingleTickerProviderStateMixin {
  late ArtPaletteDto _from = widget.palette;
  late ArtPaletteDto _to = widget.palette;
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
    value: 1,
  );

  @override
  void didUpdateWidget(covariant _PaletteGlow old) {
    super.didUpdateWidget(old);
    if (!identical(widget.palette, _to)) {
      _from = ArtPaletteDto.lerp(_from, _to, _c.value);
      _to = widget.palette;
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final p = ArtPaletteDto.lerp(
          _from,
          _to,
          Curves.easeInOut.transform(_c.value),
        );
        return IgnorePointer(
          child: Container(
            height: widget.height,
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.6, -1.1),
                radius: 1.25,
                colors: [
                  Color.lerp(
                    p.accent,
                    p.backdropTop,
                    0.45,
                  )!.withValues(alpha: 0.55),
                  p.backdropTop.withValues(alpha: 0.35),
                  const Color(0x00000000),
                ],
                stops: const [0, 0.45, 1],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------- Stage

/// One page of the Home stage.
sealed class StageItem {
  const StageItem();
}

class NowPlayingStageItem extends StageItem {
  final TrackDto track;
  final bool isLive; // true = currently loaded in the player
  final String? localCoverPath;
  const NowPlayingStageItem(
    this.track, {
    required this.isLive,
    this.localCoverPath,
  });
}

class CardStageItem extends StageItem {
  final CardDto card;
  final String strapline;
  const CardStageItem(this.card, this.strapline);
}

class MixStageItem extends StageItem {
  final String title;
  final String subtitle;
  final List<TrackDto> tracks;
  const MixStageItem(this.title, this.subtitle, this.tracks);
}

/// Swipeable "stage" of big cards with parallax, depth and a page indicator.
class HomeStage extends StatefulWidget {
  final List<StageItem> items;
  final PlayerController player;
  final Animation<double> spin;
  final void Function(CardDto card) onOpenCard;
  final VoidCallback onOpenNowPlaying;

  const HomeStage({
    super.key,
    required this.items,
    required this.player,
    required this.spin,
    required this.onOpenCard,
    required this.onOpenNowPlaying,
  });

  @override
  State<HomeStage> createState() => _HomeStageState();
}

class _HomeStageState extends State<HomeStage> {
  final PageController _pages = PageController(viewportFraction: 0.86);
  double _page = 0;

  @override
  void initState() {
    super.initState();
    _pages.addListener(() {
      if (mounted) setState(() => _page = _pages.page ?? 0);
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final width = MediaQuery.sizeOf(context).width;
    final cardHeight = math.min(430.0, width * 1.08);
    return Column(
      children: [
        SizedBox(
          height: cardHeight,
          child: PageView.builder(
            controller: _pages,
            itemCount: widget.items.length,
            onPageChanged: (_) => HapticFeedback.selectionClick(),
            itemBuilder: (context, i) {
              final delta = (i - _page).clamp(-1.0, 1.0);
              final scale = reduceMotion ? 1.0 : 1 - 0.07 * delta.abs();
              return Transform.scale(
                scale: scale,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(26),
                    child: _buildCard(
                      widget.items[i],
                      reduceMotion ? 0 : delta,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (widget.items.length > 1) ...[
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < widget.items.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: (_page.round() == i) ? 18 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: (_page.round() == i)
                        ? AppleMusicTheme.labelPrimaryDark
                        : AppleMusicTheme.labelTertiaryDark,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildCard(StageItem item, double parallax) {
    return switch (item) {
      NowPlayingStageItem() => _NowPlayingCard(
        item: item,
        player: widget.player,
        spin: widget.spin,
        parallax: parallax,
        onOpen: widget.onOpenNowPlaying,
      ),
      CardStageItem() => _FeaturedCard(
        item: item,
        parallax: parallax,
        onTap: () => widget.onOpenCard(item.card),
      ),
      MixStageItem() => _MixCard(
        item: item,
        player: widget.player,
        parallax: parallax,
      ),
    };
  }
}

/// Blurred cover as a card background, with a gradient for legibility.
class _BlurredArtBackground extends StatelessWidget {
  final List<ThumbDto> thumbs;
  final String? localCoverPath;
  final double parallax;
  final Color tint;

  const _BlurredArtBackground({
    required this.thumbs,
    this.localCoverPath,
    required this.parallax,
    this.tint = const Color(0xFF0B0B0D),
  });

  @override
  Widget build(BuildContext context) {
    // Own layer: the blur is costly and must not repaint with the records.
    return RepaintBoundary(child: _build());
  }

  Widget _build() {
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: tint),
        Transform.translate(
          offset: Offset(parallax * 60, 0),
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 34, sigmaY: 34),
            child: Transform.scale(
              scale: 1.5,
              child: Opacity(
                opacity: 0.85,
                child: ArtworkImage(
                  thumbs: thumbs,
                  localCoverPath: localCoverPath,
                  size: 420,
                  borderRadius: 0,
                  cdnPx: 226,
                ),
              ),
            ),
          ),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x22000000), Color(0x66000000), Color(0xE6000000)],
              stops: [0, 0.5, 1],
            ),
          ),
        ),
        // Hairline border for definition on black.
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: const Color(0x1FFFFFFF), width: 0.8),
          ),
        ),
      ],
    );
  }
}

/// Sleeve + spinning record for the song playing now (or the last one).
class _NowPlayingCard extends StatelessWidget {
  final NowPlayingStageItem item;
  final PlayerController player;
  final Animation<double> spin;
  final double parallax;
  final VoidCallback onOpen;

  const _NowPlayingCard({
    required this.item,
    required this.player,
    required this.spin,
    required this.parallax,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final track = item.track;
    final live = item.isLive;
    final playing = live && player.isPlaying;
    return GestureDetector(
      onTap: live ? onOpen : () => player.playTrack(track),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _BlurredArtBackground(
            thumbs: track.thumbs,
            localCoverPath: item.localCoverPath,
            parallax: parallax,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
            child: LayoutBuilder(
              builder: (context, c) {
                final sleeve = math.min(c.maxWidth * 0.62, c.maxHeight * 0.55);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      live
                          ? (playing ? 'SONANDO AHORA' : 'EN PAUSA')
                          : 'SIGUE ESCUCHANDO',
                      style: _strapStyle,
                    ),
                    const Spacer(),
                    SizedBox(
                      height: sleeve,
                      width: c.maxWidth,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // The record slides out of the sleeve while playing.
                          AnimatedPositioned(
                            duration: const Duration(milliseconds: 700),
                            curve: Curves.easeOutCubic,
                            left: playing ? sleeve * 0.42 : sleeve * 0.18,
                            top: sleeve * 0.04,
                            child: AnimatedBuilder(
                              animation: spin,
                              builder: (context, _) => VinylDisc(
                                size: sleeve * 0.92,
                                spin: playing ? spin.value : 0,
                                label: ArtworkImage(
                                  thumbs: track.thumbs,
                                  localCoverPath: item.localCoverPath,
                                  size: sleeve * 0.36,
                                  round: true,
                                  cdnPx: 226,
                                ),
                              ),
                            ),
                          ),
                          Transform.translate(
                            offset: Offset(parallax * -24, 0),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x99000000),
                                    blurRadius: 26,
                                    offset: Offset(6, 14),
                                  ),
                                ],
                              ),
                              child: ArtworkImage(
                                thumbs: track.thumbs,
                                localCoverPath: item.localCoverPath,
                                size: sleeve,
                                borderRadius: 10,
                                cdnPx: 544,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                track.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: homeSerif(26, weight: FontWeight.w600),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                track.artistLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xB3FFFFFF),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        _RoundPlayButton(
                          playing: playing,
                          loading:
                              live &&
                              (player.loadingTrack || player.isBuffering),
                          onTap: () {
                            HapticFeedback.lightImpact();
                            live
                                ? player.togglePlayPause()
                                : player.playTrack(track);
                          },
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundPlayButton extends StatelessWidget {
  final bool playing;
  final bool loading;
  final VoidCallback onTap;
  const _RoundPlayButton({
    required this.playing,
    this.loading = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 52,
        height: 52,
        decoration: const BoxDecoration(
          color: CupertinoColors.white,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Color(0x55000000),
              blurRadius: 14,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: loading
            ? const CupertinoActivityIndicator(color: CupertinoColors.black)
            : Icon(
                playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
                color: CupertinoColors.black,
                size: 22,
              ),
      ),
    );
  }
}

/// Album / playlist / artist pick shown big on the stage.
class _FeaturedCard extends StatelessWidget {
  final CardStageItem item;
  final double parallax;
  final VoidCallback onTap;

  const _FeaturedCard({
    required this.item,
    required this.parallax,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final card = item.card;
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _BlurredArtBackground(thumbs: card.thumbs, parallax: parallax),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
            child: LayoutBuilder(
              builder: (context, c) {
                final art = math.min(c.maxWidth, c.maxHeight * 0.58);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.strapline.toUpperCase(),
                      style: _strapStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const Spacer(),
                    Center(
                      child: Transform.translate(
                        offset: Offset(parallax * -30, 0),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              card.round ? art : 14,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x99000000),
                                blurRadius: 30,
                                offset: Offset(0, 16),
                              ),
                            ],
                          ),
                          child: ArtworkImage(
                            thumbs: card.thumbs,
                            size: art,
                            borderRadius: 14,
                            round: card.round,
                            cdnPx: 544,
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      card.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: homeSerif(26, weight: FontWeight.w600),
                    ),
                    if (card.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        card.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xB3FFFFFF),
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// "Mezcla de la noche": mosaic of four covers, plays the mix shuffled.
class _MixCard extends StatelessWidget {
  final MixStageItem item;
  final PlayerController player;
  final double parallax;

  const _MixCard({
    required this.item,
    required this.player,
    required this.parallax,
  });

  @override
  Widget build(BuildContext context) {
    final covers = item.tracks.take(4).toList();
    void play() {
      HapticFeedback.lightImpact();
      player.playQueue(item.tracks, shuffled: true);
    }

    return GestureDetector(
      onTap: play,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _BlurredArtBackground(
            thumbs: covers.isNotEmpty ? covers.first.thumbs : const [],
            parallax: parallax,
            tint: const Color(0xFF1A1206),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
            child: LayoutBuilder(
              builder: (context, c) {
                final side = math.min(c.maxWidth * 0.78, c.maxHeight * 0.56);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('HECHO PARA TI', style: _strapStyle),
                    const Spacer(),
                    Center(
                      child: Transform.translate(
                        offset: Offset(parallax * -30, 0),
                        child: Transform.rotate(
                          angle: -0.04,
                          child: Container(
                            width: side,
                            height: side,
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x99000000),
                                  blurRadius: 30,
                                  offset: Offset(0, 16),
                                ),
                              ],
                            ),
                            child: GridView.count(
                              crossAxisCount: 2,
                              physics: const NeverScrollableScrollPhysics(),
                              padding: EdgeInsets.zero,
                              children: [
                                for (var i = 0; i < 4; i++)
                                  i < covers.length
                                      ? ArtworkImage(
                                          thumbs: covers[i].thumbs,
                                          size: side / 2,
                                          borderRadius: 0,
                                          cdnPx: 226,
                                        )
                                      : const ColoredBox(
                                          color: AppleMusicTheme.surfaceDark,
                                        ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: homeSerif(
                                  26,
                                  weight: FontWeight.w600,
                                  style: FontStyle.italic,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                item.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xB3FFFFFF),
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        _RoundPlayButton(playing: false, onTap: play),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------- Vinyl shelf

/// Horizontal shelf of records; the one playing spins.
class VinylShelf extends StatelessWidget {
  final List<TrackDto> tracks;
  final PlayerController player;
  final DownloadController downloads;
  final Animation<double> spin;

  const VinylShelf({
    super.key,
    required this.tracks,
    required this.player,
    required this.downloads,
    required this.spin,
  });

  String? _cover(String id) {
    for (final d in downloads.downloads) {
      if (d.videoId == id) return d.coverPath;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    const disc = 124.0;
    return SizedBox(
      height: disc + 54,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: tracks.length,
        separatorBuilder: (_, _) => const SizedBox(width: 16),
        itemBuilder: (context, i) {
          final t = tracks[i];
          final current = player.currentTrack?.id == t.id;
          final spinning = current && player.isPlaying;
          final cover = _cover(t.id);
          return GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              current
                  ? player.togglePlayPause()
                  : player.playTrack(t, contextQueue: tracks);
            },
            onLongPress: () => showTrackContextMenu(
              context,
              track: t,
              playerController: player,
              downloadController: downloads,
              localCoverPath: cover,
            ),
            child: SizedBox(
              width: disc,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedBuilder(
                    animation: spin,
                    builder: (context, _) => VinylDisc(
                      key: ValueKey('disc_${t.id}'),
                      size: disc,
                      spin: spinning ? spin.value : 0,
                      label: ArtworkImage(
                        thumbs: t.thumbs,
                        localCoverPath: cover,
                        size: disc * 0.5,
                        round: true,
                        cdnPx: 226,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    t.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: current
                          ? AppleMusicTheme.accent
                          : AppleMusicTheme.labelPrimaryDark,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    t.artistLine,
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
    );
  }
}

// ------------------------------------------------------ Editorial list

/// Numbered track list in magazine style ("01  Title — Artist   3:41").
class EditorialTrackList extends StatelessWidget {
  final List<TrackDto> tracks;
  final PlayerController player;
  final DownloadController downloads;
  final int limit;

  const EditorialTrackList({
    super.key,
    required this.tracks,
    required this.player,
    required this.downloads,
    this.limit = 6,
  });

  @override
  Widget build(BuildContext context) {
    final shown = tracks.take(limit).toList();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          for (var i = 0; i < shown.length; i++) _row(context, shown[i], i),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, TrackDto t, int i) {
    final current = player.currentTrack?.id == t.id;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        player.playTrack(t, contextQueue: tracks);
      },
      onLongPress: () => showTrackContextMenu(
        context,
        track: t,
        playerController: player,
        downloadController: downloads,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            top: i == 0
                ? BorderSide.none
                : const BorderSide(
                    color: AppleMusicTheme.separatorDark,
                    width: 0.5,
                  ),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              child: current && player.isPlaying
                  ? const Icon(
                      CupertinoIcons.waveform,
                      color: AppleMusicTheme.accent,
                      size: 20,
                    )
                  : Text(
                      (i + 1).toString().padLeft(2, '0'),
                      style: homeSerif(
                        24,
                        weight: FontWeight.w400,
                        color: AppleMusicTheme.gold,
                        style: FontStyle.italic,
                      ),
                    ),
            ),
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
                      color: current
                          ? AppleMusicTheme.accent
                          : AppleMusicTheme.labelPrimaryDark,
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
                      color: AppleMusicTheme.labelSecondaryDark,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: TrackDownloadStatus(downloads: downloads, videoId: t.id, size: 18),
            ),
            if (t.durationSeconds != null && t.durationSeconds! > 0)
              Text(
                '${t.durationSeconds! ~/ 60}:${(t.durationSeconds! % 60).toString().padLeft(2, '0')}',
                style: const TextStyle(
                  color: AppleMusicTheme.labelTertiaryDark,
                  fontSize: 13,
                  fontFeatures: [ui.FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ Mood tabs

/// Moods as large text tabs instead of pills; the active one gets a gold rule.
class MoodTabs extends StatelessWidget {
  final List<ChipDto> chips;
  final void Function(ChipDto chip) onTap;

  const MoodTabs({super.key, required this.chips, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 22),
        itemBuilder: (context, i) {
          final c = chips[i];
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              onTap(c);
            },
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 220),
                  style: homeSerif(
                    19,
                    weight: c.selected ? FontWeight.w600 : FontWeight.w400,
                    color: c.selected
                        ? AppleMusicTheme.labelPrimaryDark
                        : AppleMusicTheme.labelSecondaryDark,
                    style: c.selected ? FontStyle.italic : FontStyle.normal,
                  ),
                  child: Text(c.title),
                ),
                const SizedBox(height: 6),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  height: 1.5,
                  width: c.selected ? 26 : 0,
                  color: AppleMusicTheme.gold,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Regular YouTube Music card shelf in the Home style.
class HomeCardShelf extends StatelessWidget {
  final List<CardDto> cards;
  final void Function(CardDto card) onTap;

  const HomeCardShelf({super.key, required this.cards, required this.onTap});

  @override
  Widget build(BuildContext context) {
    const side = 152.0;
    return SizedBox(
      height: side + 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: cards.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, i) {
          final card = cards[i];
          return GestureDetector(
            onTap: () => onTap(card),
            child: SizedBox(
              width: side,
              child: Column(
                crossAxisAlignment: card.round
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.start,
                children: [
                  ArtworkImage(
                    thumbs: card.thumbs,
                    size: side,
                    borderRadius: 12,
                    round: card.round,
                  ),
                  const SizedBox(height: 9),
                  Text(
                    card.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppleMusicTheme.labelPrimaryDark,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (card.subtitle.isNotEmpty)
                    Text(
                      card.subtitle,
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
    );
  }
}

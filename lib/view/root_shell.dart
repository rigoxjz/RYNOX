import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';

import '../app/apple_music_theme.dart';
import '../app/platform_ui.dart';
import '../controller/daily_mix_controller.dart';
import '../controller/download_controller.dart';
import '../controller/home_controller.dart';
import '../controller/lyrics_controller.dart';
import '../controller/play_history_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../controller/profile_controller.dart';
import '../controller/radar_controller.dart';
import '../controller/search_controller.dart';
import '../controller/video_controller.dart';
import '../dao/apple_music_import_dao.dart';
import '../dao/author_promo_dao.dart';
import '../dao/error_report_dao.dart';
import '../dao/link_song_dao.dart';
import '../dao/share_intent_dao.dart';
import '../dao/spotify_import_dao.dart';
import '../dao/taste_dao.dart';
import '../dao/update_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/spotify_import_dto.dart';
import '../dto/track_dto.dart';
import 'artist_picker_view.dart';
import 'artist_view.dart';
import 'collection_view.dart';
import 'desktop/desktop_shell.dart';
import 'for_you_view.dart';
import 'home_view.dart';
import 'link_song_sheet.dart';
import 'library_view.dart';
import 'now_playing_sheet.dart';
import 'search_view.dart';
import 'video_player_view.dart';
import 'videos_view.dart';
import 'spotify_import_view.dart';
import 'youtube_link_opener.dart';
import 'widgets/author_promo_banner.dart';
import 'widgets/video_mini_player.dart';
import 'widgets/mini_player.dart';
import 'widgets/recover_songs_prompt.dart';
import 'widgets/storage_access_sheet.dart';
import 'widgets/update_progress_pill.dart';
import 'widgets/user_onboarding_dialog.dart';
import 'widgets/ry_icon.dart';

/// Root Apple Music shell: CupertinoTabScaffold (Inicio, Biblioteca, Buscar)
/// with floating frosted-glass MiniPlayer docked right above the tab bar.
class RootShell extends StatefulWidget {
  final YtmDao ytmDao;
  final HomeController homeController;
  final MusicSearchController searchController;
  final PlayerController playerController;
  final LyricsController lyricsController;
  final DownloadController downloadController;
  final ProfileController profileController;
  final PlayHistoryController historyController;
  final Future<void>? initFuture;
  final void Function(TrackDto track)? onPromoPlay;

  const RootShell({
    super.key,
    required this.ytmDao,
    required this.homeController,
    required this.searchController,
    required this.playerController,
    required this.lyricsController,
    required this.downloadController,
    required this.profileController,
    required this.historyController,
    this.initFuture,
    this.onPromoPlay,
  });

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  final CupertinoTabController _tabController = CupertinoTabController();

  /// Sections of the tab bar (sidebar on desktop), in order. Videos only
  /// where the platform plays them.
  static final List<({IconData icon, String label})> _sections = [
    (icon: CupertinoIcons.house_fill, label: 'Inicio'),
    (icon: CupertinoIcons.sparkles, label: 'Para ti'),
    if (videosSupported)
      (icon: CupertinoIcons.play_rectangle_fill, label: 'Videos'),
    (icon: CupertinoIcons.music_albums_fill, label: 'Biblioteca'),
    (icon: CupertinoIcons.search, label: 'Buscar'),
  ];

  final List<GlobalKey<NavigatorState>> _tabNavKeys = [
    for (var i = 0; i < _sections.length; i++) GlobalKey<NavigatorState>(),
  ];

  static final int _searchTab = _tabNames.indexOf('Buscar');

  /// Today's mixes and the weekly radar, shared by Inicio and "Para ti".
  late final DailyMixController _mixes = DailyMixController(
    widget.ytmDao,
    widget.historyController,
    widget.profileController,
  );
  late final RadarController _radar =
      RadarController(widget.ytmDao, widget.profileController);
  String? _tasteProfileId;

  late final AuthorPromoDao _promoDao;
  final Random _rng = Random();
  Timer? _promoTimer;
  AutoUpdater? _autoUpdater;
  bool _promoModalOpen = false;

  /// Last tab the user was on, tracked here because CupertinoTabScaffold
  /// updates the controller before calling tabBar.onTap.
  int _lastTabIndex = 0;

  static final List<String> _tabNames = [
    for (final s in _sections) s.label,
  ];

  NavigatorState? get _activeTabNavigator =>
      _tabNavKeys[_tabController.index.clamp(0, _tabNavKeys.length - 1)]
          .currentState;

  @override
  void initState() {
    super.initState();
    widget.profileController.addListener(_syncTaste);
    _promoDao = AuthorPromoDao();
    ShareIntentDao.onShared = _handleShared;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Ask for shared-storage access FIRST: app data init (backup restore,
      // music folder resolution) waits on this so a reinstall can read the
      // songs and backup left by the previous install.
      await StorageAccessSheet.maybeAsk(context);
      // Wait for backup restoration and profile loading before checking
      // first-run prompts so completed users are never asked again.
      if (widget.initFuture != null) {
        try {
          await widget.initFuture;
        } catch (_) {}
      }
      if (!mounted) return;
      _syncTaste();
      // Profile already set up before this launch = not a fresh install.
      final wasSetUp = await UserOnboardingDialog.isCompleted(
        widget.profileController,
      );
      if (!mounted) return;
      await UserOnboardingDialog.maybeShowMandatorySetup(
        context,
        profiles: widget.profileController,
      );
      if (!mounted) return;
      // Spotify-style "pick 10 artists" (feeds Mix global).
      await ArtistPickerView.maybeShowFirstRun(
        context,
        ytmDao: widget.ytmDao,
        profiles: widget.profileController,
        freshInstall: !wasSetUp,
      );
      if (!mounted) return;
      // Rynox opened from "Compartir" (e.g. a TikTok link).
      final shared = await ShareIntentDao.takeSharedText();
      if (shared != null && mounted) _handleShared(shared);
      if (!mounted) return;
      await RecoverSongsPrompt.maybeShow(context, widget.downloadController);
      _scheduleNextAuthorPromo(initial: true);
      if (!mounted) return;
      // Silent self-updates from GitHub Releases (see AutoUpdater).
      await UpdateDao.maybeAskInstallPermission(context);
      _autoUpdater = AutoUpdater(
        isPlaying: () => widget.playerController.isPlaying,
        playerChanges: widget.playerController,
      )..start();
    });
  }

  /// The Videos tab's magnifier: Buscar, with the "Videos" filter on and
  /// the keyboard up. One search box for music and videos.
  void _openVideoSearch() {
    _tabNavKeys[_searchTab].currentState?.popUntil((route) => route.isFirst);
    widget.searchController
      ..setTab(SearchTab.videos)
      ..requestFocus();
    setState(() {
      _tabController.index = _searchTab;
      _lastTabIndex = _searchTab;
    });
  }

  /// Text shared to Rynox: a YouTube link opens the playlist or plays the
  /// song, a TikTok link opens "Canción del TikTok"; any other text is
  /// searched in Buscar.
  void _handleShared(String text) {
    if (!mounted) return;
    void search(String q) {
      _tabController.index = _searchTab;
      _lastTabIndex = _searchTab;
      widget.searchController.submitSearch(q);
    }

    if (YoutubeLinkOpener.open(
      _activeTabNavigator?.context ?? context,
      text,
      ytmDao: widget.ytmDao,
      player: widget.playerController,
      downloads: widget.downloadController,
    )) {
      return;
    }
    if (LinkSongDao.isTikTokLink(text)) {
      final ctx = _activeTabNavigator?.context ?? context;
      LinkSongSheet.show(
        ctx,
        text: text,
        ytmDao: widget.ytmDao,
        player: widget.playerController,
        downloads: widget.downloadController,
        onSearch: search,
      );
      return;
    }
    // A Spotify / Apple Music playlist opens its importer.
    final ctx = _activeTabNavigator?.context ?? context;
    final playlists = PlaylistScope.maybeOf(ctx);
    final apple = AppleMusicImportDao.parsePlaylist(text) != null;
    if (playlists != null &&
        (apple ||
            SpotifyImportDao.parsePlaylistId(text) != null ||
            SpotifyImportDao.isShortLink(text))) {
      Navigator.of(ctx).push(
        CupertinoPageRoute<void>(
          builder: (_) => SpotifyImportView(
            initialLink: text,
            source: apple ? ImportSource.appleMusic : ImportSource.spotify,
            ytmDao: widget.ytmDao,
            playlists: playlists,
            player: widget.playerController,
            downloads: widget.downloadController,
          ),
        ),
      );
      return;
    }
    final q = text.trim();
    if (q.isNotEmpty) search(q.length > 120 ? q.substring(0, 120) : q);
  }

  /// Apple Music behavior: switching tabs keeps each tab where you left it,
  /// and tapping the tab you're already on (e.g. Biblioteca while inside an
  /// album opened from it) goes back to that tab's main screen.
  void _onTabTapped(int index) {
    final reTap = index == _lastTabIndex;
    _lastTabIndex = index;
    ErrorReportDao.currentScreen = _tabNames[index];
    if (reTap) {
      _tabNavKeys[index].currentState?.popUntil((route) => route.isFirst);
    }
  }

  void _scheduleNextAuthorPromo({bool initial = false}) {
    _promoTimer?.cancel();
    final delaySec = initial
        ? 60 + _rng.nextInt(120) // 1m – 3m after launch
        : 7200 + _rng.nextInt(7200); // 2h – 4h (max 3 times/day)
    _promoTimer = Timer(Duration(seconds: delaySec), () async {
      if (!mounted) return;
      final isForeground =
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ||
              WidgetsBinding.instance.lifecycleState == null;
      if (isForeground && !_promoModalOpen && await _promoDao.canShowPromoToday()) {
        final track = await _promoDao.pickRandomAuthorTrack();
        if (track != null && mounted) {
          _promoModalOpen = true;
          await _promoDao.markPromoShown();
          try {
            if (!mounted) return;
            await AuthorPromoModal.show(
              context,
              track: track,
              onPlay: () {
                widget.onPromoPlay?.call(track);
                widget.playerController.playTrack(track);
              },
            );
          } finally {
            _promoModalOpen = false;
          }
        }
      }
      _scheduleNextAuthorPromo();
    });
  }

  /// Keeps [TasteDao.active] on the profile in use (the player's radio
  /// filters with it).
  void _syncTaste() {
    final id = widget.profileController.activeProfileId;
    if (id == _tasteProfileId) return;
    _tasteProfileId = id;
    unawaited(TasteDao.loadActive(id));
  }

  @override
  void dispose() {
    widget.profileController.removeListener(_syncTaste);
    _mixes.dispose();
    _radar.dispose();
    _promoTimer?.cancel();
    ShareIntentDao.onShared = null;
    _autoUpdater?.dispose();
    _tabController.dispose();
    super.dispose();
  }

  /// Root screen of each section (shared by the phone tabs and the
  /// desktop sidebar).
  Widget _buildTabPage(BuildContext context, int index) {
    final videos = VideoScope.maybeOf(context);
    return switch (_sections[index].label) {
      'Inicio' => HomeView(
          controller: widget.homeController,
          ytmDao: widget.ytmDao,
          player: widget.playerController,
          downloads: widget.downloadController,
          profiles: widget.profileController,
          history: widget.historyController,
          mixes: _mixes,
          onOpenNowPlaying: () => _openNowPlaying(context),
        ),
      'Para ti' => ForYouView(
          ytmDao: widget.ytmDao,
          player: widget.playerController,
          downloads: widget.downloadController,
          profiles: widget.profileController,
          mixes: _mixes,
          radar: _radar,
        ),
      'Videos' => videos == null
          ? const SizedBox.shrink()
          : VideosView(
              videos: videos,
              player: widget.playerController,
              downloads: widget.downloadController,
              onSearch: _openVideoSearch,
            ),
      'Biblioteca' => LibraryView(
          downloads: widget.downloadController,
          player: widget.playerController,
          profiles: widget.profileController,
          history: widget.historyController,
          ytmDao: widget.ytmDao,
        ),
      _ => SearchView(
          controller: widget.searchController,
          ytmDao: widget.ytmDao,
          player: widget.playerController,
          downloads: widget.downloadController,
          videos: videosSupported ? videos : null,
        ),
    };
  }

  BottomNavigationBarItem _tabItem(String label) {
    final icon = switch (label) {
      'Inicio' => 'house',
      'Para ti' => 'sparkle',
      'Videos' => 'play-circle',
      'Biblioteca' => 'books',
      _ => 'magnifying-glass',
    };
    return BottomNavigationBarItem(
      icon: RyIcon(icon, size: 24),
      activeIcon: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        decoration: BoxDecoration(
          color: AppleMusicTheme.accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
        ),
        child: RyIcon('$icon-fill', size: 24),
      ),
      label: label,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (PlatformUi.useDesktopLayout(context)) {
      return Stack(
        children: [
          DesktopShell(
            tabController: _tabController,
            navKeys: _tabNavKeys,
            items: [
              for (final s in _sections) DesktopNavItem(s.icon, s.label),
            ],
            searchIndex: _searchTab,
            pageBuilder: _buildTabPage,
            onSelect: _onTabTapped,
            player: widget.playerController,
            onOpenNowPlaying: () => _openNowPlaying(context),
          ),
          ?_videoMini(context, bottomReserve: 96),
          const Positioned(
            left: 16,
            right: 16,
            top: 10,
            child: Center(child: UpdateProgressPill()),
          ),
        ],
      );
    }

    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Stack(
      children: [
        CupertinoTabScaffold(
          controller: _tabController,
          tabBar: _FloatingTabBar(
            onTap: _onTabTapped,
            activeColor: AppleMusicTheme.accent,
            inactiveColor: AppleMusicTheme.labelSecondary(context),
            backgroundColor:
                AppleMusicTheme.tabBarBg(context).withValues(alpha: 0.92),
            outline: AppleMusicTheme.separator(context),
            items: [
              for (final s in _sections)
                _tabItem(s.label),
            ],
          ),
          tabBuilder: (context, index) {
            return CupertinoTabView(
              navigatorKey: _tabNavKeys[index],
              builder: (context) => _buildTabPage(context, index),
            );
          },
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: _FloatingTabBar.space + bottomInset,
          child: ListenableBuilder(
            listenable: widget.playerController,
            builder: (context, _) => MiniPlayer(
              player: widget.playerController,
              onOpenNowPlaying: () => _openNowPlaying(context),
            ),
          ),
        ),
        // The video keeps playing in a corner while moving around the app.
        ?_videoMini(
          context,
          bottomReserve: _FloatingTabBar.space + bottomInset,
          clearOfMusic: true,
        ),
        // Manual update downloading: small pill instead of a blocking dialog.
        Positioned(
          left: 16,
          right: 16,
          top: MediaQuery.of(context).padding.top + 6,
          child: const Center(child: UpdateProgressPill()),
        ),
      ],
    );
  }

  /// Floating video window (see [VideoMiniPlayer]); null where videos
  /// don't play. With [clearOfMusic] it also stays above the music mini
  /// player.
  Widget? _videoMini(
    BuildContext context, {
    required double bottomReserve,
    bool clearOfMusic = false,
  }) {
    final session = VideoScope.sessionOf(context);
    if (session == null || !videosSupported) return null;
    final player = widget.playerController;
    return Positioned.fill(
      child: ListenableBuilder(
        listenable: player,
        builder: (context, _) => VideoMiniPlayer(
          session: session,
          topReserve: MediaQuery.of(context).padding.top,
          bottomReserve: bottomReserve +
              (clearOfMusic && player.currentTrack != null ? 66 : 0),
          onOpen: () {
            final videos = VideoScope.read(context);
            final video = session.video;
            if (videos == null || video == null) return;
            VideoPlayerView.open(
              context,
              video: video,
              videos: videos,
              player: player,
              downloads: widget.downloadController,
            );
          },
        ),
      ),
    );
  }

  /// Opens the full-screen Now Playing sheet (mini player, Home stage).
  void _openNowPlaying(BuildContext context) {
    ErrorReportDao.currentScreen = 'Reproduciendo';
    FocusManager.instance.primaryFocus?.unfocus();
    NowPlayingSheet.show(
      context,
      player: widget.playerController,
      lyrics: widget.lyricsController,
      downloads: widget.downloadController,
      onOpenActiveCollection: () {
        final activeCol = widget.playerController.activeCollection;
        if (activeCol == null || !mounted) return;
        (_activeTabNavigator ?? Navigator.of(context)).push(
          CupertinoPageRoute<void>(
            builder: (_) => CollectionView(
              browseId: activeCol.browseId,
              isAlbum: activeCol.isAlbum,
              initialTitle: activeCol.title,
              ytmDao: widget.ytmDao,
              player: widget.playerController,
              downloads: widget.downloadController,
            ),
          ),
        );
      },
      onOpenArtist: (artist) =>
          _openArtistFromPlayer(context, artist),
    ).whenComplete(() {
      ErrorReportDao.currentScreen =
          _tabNames[_tabController.index.clamp(0, _tabNames.length - 1)];
    });
  }

  Future<void> _openArtistFromPlayer(
    BuildContext context,
    MediaLinkDto artist,
  ) async {
    String? browseId = artist.id;
    if (browseId == null || browseId.isEmpty) {
      // Fallback: resolve artist browseId via unfiltered YTM search
      try {
        final unfiltered = await widget.ytmDao.searchUnfiltered(artist.name);
        for (final c in unfiltered.cards) {
          if (c.target.kind == TargetKind.artist && c.target.id != null) {
            browseId = c.target.id;
            break;
          }
        }
        if (browseId == null) {
          final artists = await widget.ytmDao.searchCards(
            artist.name,
            filter: SearchFilter.artists,
          );
          if (artists.isNotEmpty) {
            browseId = artists.first.target.id;
          }
        }
      } catch (_) {}
    }

    if (!mounted) return;

    if (browseId != null && browseId.isNotEmpty) {
      final resolvedId = browseId;
      (_activeTabNavigator ?? Navigator.of(context)).push(
        CupertinoPageRoute<void>(
          builder: (_) => ArtistView(
            browseId: resolvedId,
            initialName: artist.name,
            ytmDao: widget.ytmDao,
            player: widget.playerController,
            downloads: widget.downloadController,
          ),
        ),
      );
    } else {
      // If channel has no dedicated Artist page, switch to Search tab for that artist
      _tabController.index = _searchTab;
      _lastTabIndex = _searchTab;
      widget.searchController.submitSearch(artist.name);
    }
  }
}


/// Rounded tab bar that floats above the bottom edge of the screen.
class _FloatingTabBar extends CupertinoTabBar {
  static const double _barHeight = 60;
  static const double _gap = 10;

  /// Height taken from the bottom, without the system inset.
  static const double space = _barHeight + _gap;

  final Color outline;

  const _FloatingTabBar({
    super.key,
    required super.items,
    required this.outline,
    super.onTap,
    super.currentIndex,
    super.backgroundColor,
    super.activeColor,
    super.inactiveColor,
    super.iconSize = 26,
    super.height = _barHeight,
  }) : super(border: null);

  @override
  Size get preferredSize => Size.fromHeight(height + _gap);

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, _gap + inset),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: outline, width: 0.5),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(30),
          // The system inset is already outside the bar.
          child: MediaQuery.removeViewPadding(
            context: context,
            removeBottom: true,
            child: Builder(builder: super.build),
          ),
        ),
      ),
    );
  }

  @override
  CupertinoTabBar copyWith({
    Key? key,
    List<BottomNavigationBarItem>? items,
    Color? backgroundColor,
    Color? activeColor,
    Color? inactiveColor,
    double? iconSize,
    double? height,
    Border? border,
    int? currentIndex,
    ValueChanged<int>? onTap,
  }) {
    return _FloatingTabBar(
      key: key ?? this.key,
      items: items ?? this.items,
      outline: outline,
      backgroundColor: backgroundColor ?? this.backgroundColor,
      activeColor: activeColor ?? this.activeColor,
      inactiveColor: inactiveColor ?? this.inactiveColor,
      iconSize: iconSize ?? this.iconSize,
      height: height ?? this.height,
      currentIndex: currentIndex ?? this.currentIndex,
      onTap: onTap ?? this.onTap,
    );
  }
}

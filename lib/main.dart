import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';

import 'app/apple_music_theme.dart';
import 'controller/cloud_sync_controller.dart';
import 'controller/community_notice_controller.dart';
import 'controller/download_controller.dart';
import 'controller/home_controller.dart';
import 'controller/local_music_controller.dart';
import 'controller/lyrics_controller.dart';
import 'controller/play_history_controller.dart';
import 'controller/player_controller.dart';
import 'controller/playlist_controller.dart';
import 'controller/profile_controller.dart';
import 'controller/search_controller.dart';
import 'controller/video_controller.dart';
import 'controller/video_session.dart';
import 'dao/rynox_audio_handler.dart';
import 'dao/art_dao.dart';
import 'dao/audio_proxy_dao.dart';
import 'dao/backup_dao.dart';
import 'dao/easter_egg_dao.dart';
import 'dao/download_dao.dart';
import 'dao/error_report_dao.dart';
import 'dao/home_widget_dao.dart';
import 'dao/innertube_dao.dart';
import 'dao/lyrics_dao.dart';
import 'dao/notification_dao.dart';
import 'dao/playlist_dao.dart';
import 'dao/profile_dao.dart';
import 'dao/storage_access_dao.dart';
import 'dao/stream_dao.dart';
import 'dao/update_dao.dart';
import 'dao/video_dao.dart';
import 'dao/ytm_dao.dart';
import 'view/root_shell.dart';

late final RynoxAudioHandler _globalAudioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ErrorReportDao.install();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);

  // just_audio has no native Linux backend: route it through media_kit (libmpv).
  if (Platform.isLinux) JustAudioMediaKit.ensureInitialized(linux: true);
  // Same for video_player (Videos section); Android/iOS keep the native one.
  VideoPlayerMediaKit.ensureInitialized(linux: true);

  // audio_service only has Android/iOS/macOS/web backends; on desktop the
  // handler is used directly (no system notification).
  if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
    _globalAudioHandler = RynoxAudioHandler();
    runApp(AppleYtmApp(audioHandler: _globalAudioHandler));
    return;
  }

  _globalAudioHandler = await AudioService.init(
    builder: () => RynoxAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId:
          'com.rynox.channel.audio',
      androidNotificationChannelName: 'Rynox',
      androidNotificationChannelDescription:
          'Controles de reproducción de Rynox',
      androidNotificationIcon: 'drawable/ic_stat_rynox',
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: true,
      notificationColor: AppleMusicTheme.accent,
    ),
  );

  // Home-screen widget mirrors the audio handler (now playing + controls).
  HomeWidgetDao(_globalAudioHandler).start();

  runApp(AppleYtmApp(audioHandler: _globalAudioHandler));
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => _askBackgroundPermissions(),
  );
}

/// The playback notification needs the notification permission (Android 13+)
/// and, on phones that kill background apps, the battery exemption.
Future<void> _askBackgroundPermissions() async {
  if (!Platform.isAndroid) return;
  if (!await NotificationDao.hasPermission()) {
    await NotificationDao.requestPermission();
  }
  await Future<void>.delayed(const Duration(seconds: 2));
  await NotificationDao.requestIgnoreBatteryOptimizations();
}

class AppleYtmApp extends StatefulWidget {
  final RynoxAudioHandler? audioHandler;

  const AppleYtmApp({super.key, this.audioHandler});

  @override
  State<AppleYtmApp> createState() => _AppleYtmAppState();
}

class _AppleYtmAppState extends State<AppleYtmApp> with WidgetsBindingObserver {
  // DAOs
  late final RynoxAudioHandler _audioHandler;
  late final InnerTubeDao _innerTubeDao;
  late final YtmDao _ytmDao;
  late final StreamDao _streamDao;
  late final AudioProxyDao _audioProxyDao;
  late final LyricsDao _lyricsDao;
  late final ArtDao _artDao;
  late final DownloadDao _downloadDao;
  late final PlaylistDao _playlistDao;
  late final ProfileDao _profileDao;

  // Controllers (MVC)
  late final HomeController _homeController;
  late final MusicSearchController _searchController;
  late final PlayerController _playerController;
  late final LyricsController _lyricsController;
  late final DownloadController _downloadController;
  late final PlaylistController _playlistController;
  late final ProfileController _profileController;
  late final PlayHistoryController _historyController;
  late final CommunityNoticeController _noticeController;
  late final VideoController _videoController;
  late final VideoSession _videoSession;
  String? _videoProfileId;
  late final Future<void> _initFuture;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _audioHandler = widget.audioHandler ?? RynoxAudioHandler();
    _innerTubeDao = InnerTubeDao();
    _ytmDao = YtmDao(_innerTubeDao);
    _streamDao = StreamDao(_innerTubeDao)
      ..substituteSearch = (q) => _ytmDao.searchTracks(q);
    _audioProxyDao = AudioProxyDao(_streamDao);
    _lyricsDao = LyricsDao(_ytmDao);
    _artDao = ArtDao();
    _downloadDao = DownloadDao(_streamDao, _lyricsDao);
    _playlistDao = PlaylistDao();
    _profileDao = ProfileDao();

    _homeController = HomeController(_ytmDao);
    _searchController = MusicSearchController(_ytmDao);
    _playerController = PlayerController(
      _audioHandler,
      _streamDao,
      _audioProxyDao,
      _ytmDao,
      _downloadDao,
      _artDao,
    );
    _lyricsController = LyricsController(_lyricsDao, _downloadDao);
    _downloadController = DownloadController(_downloadDao);
    _playlistController = PlaylistController(_playlistDao);
    _profileController = ProfileController(
      _profileDao,
      _downloadController,
      _playerController,
      _playlistController,
    );
    _historyController = PlayHistoryController(
      _playerController,
      _profileController,
    );

    _noticeController = CommunityNoticeController(_playerController);

    _videoController = VideoController(
      VideoDao(_innerTubeDao, _streamDao),
      _streamDao,
      () => _profileController.activeProfileId,
    );
    _videoSession = VideoSession(_videoController, _playerController);
    _profileController.addListener(_syncVideoProfile);

    // "Buscar" without internet looks through the songs on the phone.
    _searchController.offlineLibrary = () async {
      final local = LocalMusicController.instance;
      await local.init();
      return [
        for (final d in _downloadController.downloads) d.track,
        ...local.tracks,
      ];
    };

    // Star in the notification / lock screen.
    _audioHandler.onToggleFavorite = _toggleFavoriteFromSystem;
    _playerController.addListener(_syncFavoriteStar);
    _playlistController.addListener(_syncFavoriteStar);

    ErrorReportDao.userName = () => _profileController.activeProfile.name;
    _lyricsController.userName = () => _profileController.activeProfile.name;
    ErrorReportDao.currentSong = () {
      final t = _playerController.currentTrack;
      if (t == null) return null;
      return '${t.title} - ${t.artistLine} (${t.isLocal ? 'local' : t.id})';
    };

    _initFuture = _initAppData();
  }

  Future<void> _initAppData() async {
    // Restore local DB & configuration from persistent backup if app storage was
    // reset during an update or reinstall. Wait until the user answered the
    // storage-access prompt so the public backup folder is readable.
    await UpdateDao.loadInstalledVersion();
    await StorageAccessDao.waitUntilResolved();
    await BackupDao.restoreIfNeeded();
    await _profileController.init();
    _syncVideoProfile();
    await _historyController.init();
    // Cuenta opcional en Supabase: respalda nombre/foto, favoritos, playlists
    // e historial cuando hay sesión iniciada.
    await CloudSyncController.instance.attach(
      playlists: _playlistController,
      history: _historyController,
      profiles: _profileController,
    );
    await EasterEggDao.load();
    unawaited(_noticeController.start());
    _homeController.refreshRecommendations(
      profileName: _profileController.activeProfile.name,
      profileDownloads: _downloadController.downloads,
      profilePlaylists: _playlistController.playlists,
    );
    BackupDao.scheduleBackup(reason: 'startup');
  }

  Future<void> _toggleFavoriteFromSystem() async {
    final track = _playerController.currentTrack;
    if (track == null) return;
    final nowFavorite = await _playlistController.toggleFavorite(track);
    _syncFavoriteStar();
    // Same as the star in the app: a favorite is also saved offline.
    if (nowFavorite && !track.isLocal && !_downloadController.isDownloaded(track.id)) {
      unawaited(_downloadController.downloadTrack(track));
    }
  }

  /// Saved videos and video favorites follow the active profile.
  void _syncVideoProfile() {
    final id = _profileController.activeProfileId;
    if (id == _videoProfileId) return;
    _videoProfileId = id;
    unawaited(_videoController.switchProfile(id));
  }

  void _syncFavoriteStar() {
    final track = _playerController.currentTrack;
    _audioHandler.setFavorite(
        track != null && _playlistController.isFavorite(track.id));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _noticeController.onAppResumed();
      CloudSyncController.instance.onAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _noticeController.dispose();
    _profileController.removeListener(_syncVideoProfile);
    _videoSession.dispose();
    _videoController.dispose();
    _playerController.removeListener(_syncFavoriteStar);
    _playlistController.removeListener(_syncFavoriteStar);
    _homeController.dispose();
    _searchController.dispose();
    _playerController.dispose();
    _lyricsController.dispose();
    _downloadController.dispose();
    _playlistController.dispose();
    _profileController.dispose();
    _historyController.dispose();
    // Do not dispose _audioProxyDao while background playback may still be streaming.
    if (!_audioHandler.player.playing) {
      _audioProxyDao.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PlaylistScope(
      controller: _playlistController,
      child: VideoScope(
        controller: _videoController,
        session: _videoSession,
        child: CupertinoApp(
          title: 'Rynox',
          debugShowCheckedModeBanner: false,
          theme: AppleMusicTheme.darkTheme,
          home: RootShell(
            ytmDao: _ytmDao,
            homeController: _homeController,
            searchController: _searchController,
            playerController: _playerController,
            lyricsController: _lyricsController,
            downloadController: _downloadController,
            profileController: _profileController,
            historyController: _historyController,
            initFuture: _initFuture,
          ),
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../dao/art_dao.dart';
import '../dao/download_dao.dart';
import '../dao/notification_dao.dart';
import '../dao/progress_notification_dao.dart';
import '../dto/download_dto.dart';
import '../dto/stream_dto.dart';
import '../dto/track_dto.dart';

/// Progress of downloading a whole playlist or album.
class CollectionDownloadJob {
  final String id;
  final String title;
  final int total;
  int done = 0;
  int failed = 0;
  bool cancelled = false;

  CollectionDownloadJob({required this.id, required this.title, required this.total});

  int get finished => done + failed;
  double get progress => total == 0 ? 1 : finished / total;
}

class DownloadController extends ChangeNotifier {
  final DownloadDao _downloadDao;

  final Map<String, DownloadTaskDto> _activeTasks = {};
  final Map<String, CollectionDownloadJob> _jobs = {};
  List<DownloadEntryDto> _downloads = const [];
  bool _ready = false;

  // Notification-shade progress for everything downloading right now
  // ("session" = from the first queued song until nothing is left).
  final Set<String> _sessionIds = {};
  int _sessionDone = 0;
  int _sessionFailed = 0;
  bool _sessionCancelled = false;
  bool _notificationShown = false;
  bool _askedNotificationPermission = false;
  Timer? _notificationTimer;

  DownloadController(this._downloadDao) {
    ProgressNotificationDao.onCancelDownloads = cancelAll;
  }

  @override
  void notifyListeners() {
    super.notifyListeners();
    _scheduleNotification();
  }

  void _setDownloads(List<DownloadEntryDto> list) {
    _downloads = list;
    ArtDao.setOfflineCovers(list);
  }

  bool get ready => _ready;
  List<DownloadEntryDto> get downloads => _downloads;
  Map<String, DownloadTaskDto> get activeTasks => Map.unmodifiable(_activeTasks);

  Future<void> init({String? profileId}) async {
    await _downloadDao.init(profileId: profileId);
    _setDownloads(_downloadDao.allDownloads);
    _ready = true;
    notifyListeners();
  }

  bool _moving = false;
  int _moveDone = 0;
  int _moveTotal = 0;
  bool get moving => _moving;
  int get moveDone => _moveDone;
  int get moveTotal => _moveTotal;

  /// Moves all downloaded music to [path] (phone or SD card). Returns an
  /// error message, or null when it worked.
  Future<String?> moveMusicTo(String path) async {
    if (_moving) return null;
    if (_activeTasks.values.any((t) =>
        t.status == DownloadStatus.downloading ||
        t.status == DownloadStatus.queued)) {
      return 'Espera a que terminen las descargas en curso.';
    }
    _moving = true;
    _moveDone = 0;
    _moveTotal = 0;
    notifyListeners();
    try {
      await _downloadDao.moveMusicTo(path, onProgress: (done, total) {
        _moveDone = done;
        _moveTotal = total;
        notifyListeners();
      });
      _setDownloads(_downloadDao.allDownloads);
      return null;
    } catch (_) {
      return 'No se pudieron mover las canciones (¿falta espacio o se retiró '
          'la tarjeta?). Tus canciones siguen donde estaban.';
    } finally {
      _moving = false;
      notifyListeners();
    }
  }

  /// Switches the active profile's isolated download library.
  Future<void> switchProfile(String profileId) async {
    for (final job in _jobs.values) {
      job.cancelled = true;
    }
    _activeTasks.clear();
    await _downloadDao.switchProfile(profileId);
    _setDownloads(_downloadDao.allDownloads);
    _ready = true;
    notifyListeners();
  }

  /// Local-music songs already live on the phone, so they count as downloaded.
  bool isDownloaded(String videoId) =>
      videoId.startsWith(TrackDto.localPrefix) || _downloadDao.isDownloaded(videoId);

  DownloadTaskDto? taskFor(String videoId) => _activeTasks[videoId];

  /// Collection downloads in progress (playlist / album id → job).
  List<CollectionDownloadJob> get collectionJobs => List.unmodifiable(_jobs.values);
  CollectionDownloadJob? jobFor(String collectionId) => _jobs[collectionId];

  /// True when every song of [tracks] is already saved on the phone.
  bool allDownloaded(List<TrackDto> tracks) =>
      tracks.isNotEmpty && tracks.every((t) => _downloadDao.isDownloaded(t.id));

  /// Downloads a whole playlist/album one song at a time. Pending songs show
  /// as "queued" right away so the user sees what's coming.
  Future<void> downloadCollection({
    required String id,
    required String title,
    required List<TrackDto> tracks,
  }) async {
    if (_jobs.containsKey(id)) return;
    final pending = <TrackDto>[];
    final seen = <String>{};
    for (final t in tracks) {
      if (!seen.add(t.id) || _downloadDao.isDownloaded(t.id)) continue;
      pending.add(t);
    }
    if (pending.isEmpty) return;

    final job = CollectionDownloadJob(id: id, title: title, total: pending.length);
    _jobs[id] = job;
    _startSession();
    for (final t in pending) {
      _sessionIds.add(t.id);
      _activeTasks.putIfAbsent(
        t.id,
        () => DownloadTaskDto(track: t, status: DownloadStatus.queued),
      );
    }
    notifyListeners();

    try {
      for (final t in pending) {
        if (job.cancelled) break;
        await downloadTrack(t);
        if (_downloadDao.isDownloaded(t.id)) {
          job.done++;
        } else {
          job.failed++;
        }
        notifyListeners();
      }
    } finally {
      if (job.cancelled) {
        // Drop songs that were still waiting; finished ones stay.
        final dropped = _activeTasks.entries
            .where((e) =>
                e.value.status == DownloadStatus.queued &&
                pending.any((t) => t.id == e.key))
            .map((e) => e.key)
            .toList();
        for (final videoId in dropped) {
          _activeTasks.remove(videoId);
          _sessionIds.remove(videoId);
        }
      }
      _jobs.remove(id);
      notifyListeners();
    }
  }

  /// Stops a collection download after the song currently downloading.
  void cancelCollection(String id) {
    final job = _jobs[id];
    if (job == null) return;
    job.cancelled = true;
    notifyListeners();
  }

  /// Stops every download: queued songs are dropped right away and the song
  /// downloading now is the last one ("Detener" in the notification).
  void cancelAll() {
    for (final job in _jobs.values) {
      job.cancelled = true;
    }
    final queued = _activeTasks.entries
        .where((e) => e.value.status == DownloadStatus.queued)
        .map((e) => e.key)
        .toList();
    for (final id in queued) {
      _activeTasks.remove(id);
      _sessionIds.remove(id);
    }
    _sessionCancelled = true;
    notifyListeners();
  }

  Future<void> downloadTrack(TrackDto track) async {
    if (track.isLocal) return; // already a file on the phone
    if (_downloadDao.isDownloaded(track.id)) {
      if (_activeTasks.remove(track.id) != null && _sessionIds.contains(track.id)) {
        _sessionDone++;
      }
      return;
    }
    if (_activeTasks[track.id]?.status == DownloadStatus.downloading) return;
    _startSession();
    _sessionIds.add(track.id);

    _activeTasks[track.id] = DownloadTaskDto(
      track: track,
      status: DownloadStatus.downloading,
      progress: 0.0,
    );
    notifyListeners();

    try {
      await _downloadDao.downloadTrack(
        track,
        onProgress: (p) {
          _activeTasks[track.id] = DownloadTaskDto(
            track: track,
            status: DownloadStatus.downloading,
            progress: p,
          );
          notifyListeners();
        },
      );
      _activeTasks.remove(track.id);
      _setDownloads(_downloadDao.allDownloads);
      _sessionDone++;
    } catch (e) {
      _activeTasks[track.id] = DownloadTaskDto(
        track: track,
        status: DownloadStatus.failed,
        error: _friendlyError(e),
      );
      _sessionFailed++;
    }
    notifyListeners();
  }

  static String _friendlyError(Object e) {
    if (e is StreamRefusedException && e.isAgeGate) {
      return 'Restricción de edad en YouTube: no encontramos otra versión para descargar';
    }
    final msg = e.toString();
    if (msg.contains('SocketException') ||
        msg.contains('Failed host lookup') ||
        msg.contains('TimeoutException') ||
        msg.contains('HandshakeException')) {
      return 'Sin conexión. Intenta de nuevo';
    }
    return msg.replaceFirst(RegExp(r'^Exception:\s*'), '');
  }

  // ------------------------------------------------- Notification progress

  void _startSession() {
    if (_askedNotificationPermission) return;
    _askedNotificationPermission = true;
    // Android 13+: the progress bar needs notification permission.
    unawaited(() async {
      if (!await NotificationDao.hasPermission()) {
        await NotificationDao.requestPermission();
      }
    }());
  }

  void _scheduleNotification() {
    if (_notificationTimer != null) return;
    // Android drops updates faster than ~5/s; twice a second is plenty.
    _notificationTimer = Timer(const Duration(milliseconds: 500), () {
      _notificationTimer = null;
      _syncNotification();
    });
  }

  void _syncNotification() {
    final running = _activeTasks.values
        .where((t) =>
            t.status == DownloadStatus.downloading ||
            t.status == DownloadStatus.queued)
        .toList();

    if (running.isEmpty) {
      if (_notificationShown) {
        final done = _sessionDone;
        final failed = _sessionFailed;
        String? title;
        String? text;
        if (!_sessionCancelled && done + failed > 0) {
          if (done + failed == 1) {
            title = done == 1 ? 'Canción descargada' : 'No se pudo descargar';
            text = _lastTitle;
          } else {
            title = 'Descarga completa';
            text = '$done ${done == 1 ? 'canción lista' : 'canciones listas'} para escuchar sin conexión'
                '${failed > 0 ? ' · $failed con error' : ''}';
          }
        }
        unawaited(ProgressNotificationDao.downloadDone(title: title, text: text));
      }
      _notificationShown = false;
      _sessionIds.clear();
      _sessionDone = 0;
      _sessionFailed = 0;
      _sessionCancelled = false;
      return;
    }

    final current = running.firstWhere(
      (t) => t.status == DownloadStatus.downloading,
      orElse: () => running.first,
    );
    _lastTitle = current.track.title;
    final total = math.max(_sessionIds.length, 1);
    final finished = math.min(_sessionDone + _sessionFailed, total);
    final partial =
        current.status == DownloadStatus.downloading ? current.progress : 0.0;
    final progress = ((finished + partial) / total).clamp(0.0, 1.0);
    final job = _jobs.values.where((j) => !j.cancelled).firstOrNull;

    final String title;
    final String text;
    if (total == 1) {
      title = 'Descargando "${current.track.title}"';
      text = current.track.artistLine;
    } else {
      title = 'Descargando ${math.min(finished + 1, total)} de $total';
      text = job != null
          ? '${job.title} · ${current.track.title}'
          : current.track.title;
    }
    _notificationShown = true;
    unawaited(ProgressNotificationDao.downloadProgress(
      title: _sessionCancelled ? 'Deteniendo descargas…' : title,
      text: text,
      progress: progress,
    ));
  }

  String? _lastTitle;

  @override
  void dispose() {
    _notificationTimer?.cancel();
    super.dispose();
  }

  Future<void> downloadMany(List<TrackDto> tracks) async {
    for (final t in tracks) {
      if (!_downloadDao.isDownloaded(t.id)) {
        await downloadTrack(t);
      }
    }
  }

  Future<void> deleteDownload(String videoId) async {
    await _downloadDao.deleteDownload(videoId);
    _setDownloads(_downloadDao.allDownloads);
    notifyListeners();
  }


  /// Deletes many downloads at once (a whole playlist or album).
  Future<int> deleteDownloads(Iterable<String> videoIds) async {
    final ids = videoIds
        .where((id) => !id.startsWith(TrackDto.localPrefix))
        .toSet();
    if (ids.isEmpty) return 0;
    final removed = await _downloadDao.deleteDownloads(ids);
    _setDownloads(_downloadDao.allDownloads);
    notifyListeners();
    return removed;
  }

  // ---------------------------------------------------------- Recovery

  bool _recovering = false;
  int _recoverTotal = 0;
  int _recoverDone = 0;
  int _recoverFailed = 0;

  bool get recovering => _recovering;
  int get recoverTotal => _recoverTotal;
  int get recoverDone => _recoverDone;
  int get recoverFailed => _recoverFailed;

  /// Songs that were downloaded before but whose files are gone.
  Future<List<TrackDto>> missingDownloads() => _downloadDao.missingDownloads();

  /// Recovers lost downloads: first looks for the files in folders of
  /// previous versions, then re-downloads whatever is still missing.
  /// Returns how many songs are back in the library.
  Future<int> recoverMissingDownloads() async {
    if (_recovering) return 0;
    _recovering = true;
    _recoverDone = 0;
    _recoverFailed = 0;
    _recoverTotal = 0;
    notifyListeners();
    var recovered = 0;
    try {
      recovered += await importFromOtherVersions();
      final missing = await _downloadDao.missingDownloads();
      _recoverTotal = missing.length;
      notifyListeners();
      for (final track in missing) {
        await downloadTrack(track);
        if (_downloadDao.isDownloaded(track.id)) {
          recovered++;
        } else {
          _recoverFailed++;
        }
        _recoverDone++;
        notifyListeners();
      }
    } finally {
      _recovering = false;
      _setDownloads(_downloadDao.allDownloads);
      notifyListeners();
    }
    return recovered;
  }

  /// Imports downloaded songs, covers, and lyrics from previous Rynox versions.
  Future<int> importFromOtherVersions() async {
    final count = await _downloadDao.importFromOtherVersions();
    if (count > 0) {
      _setDownloads(_downloadDao.allDownloads);
      notifyListeners();
    }
    return count;
  }
}


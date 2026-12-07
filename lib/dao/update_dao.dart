import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../app/apple_music_theme.dart';
import 'backup_dao.dart';
import 'progress_notification_dao.dart';

enum UpdateDownloadPhase { downloading, installing, failed }

/// State of a manual update download, shown as a pill at the top of the app
/// (see UpdateProgressPill) and in the notification shade.
class UpdateDownloadState {
  final AppUpdateInfo info;
  final UpdateDownloadPhase phase;
  final double progress;

  const UpdateDownloadState(this.info, this.phase, [this.progress = 0]);
}

class AppUpdateInfo {
  final String version;
  final int versionCode;
  final String releaseNotes;
  final String downloadUrl;
  final String sha256;
  final int sizeBytes;
  final bool mandatory;

  const AppUpdateInfo({
    required this.version,
    required this.versionCode,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.sha256,
    required this.sizeBytes,
    required this.mandatory,
  });
}

/// Automatic self-update from GitHub Releases (`rigoxjz/RYNOX`).
///
/// Flow (no user action needed):
///  1. On startup and every 6 h, ask the server for the latest published APK.
///  2. If its versionCode is higher, download it in the background to private
///     storage and verify its SHA-256.
///  3. Install it through PackageInstaller at a moment that doesn't interrupt
///     the user: when Rynox goes to background and nothing is playing (or right
///     away if the release is marked as mandatory). On Android 12+ the system
///     installs it silently; older versions show one "Update" confirmation.
/// Updates are signed with the same permanent key, so they never conflict.
class UpdateDao {
  /// Fallback only; the real installed version comes from the platform.
  static const String _fallbackVersion = '1.0.7';
  /// GitHub repository (owner/name) whose latest Release feeds the updater.
  static const String githubRepo = 'rigoxjz/RYNOX';
  static const String latestEndpoint =
      'https://api.github.com/repos/$githubRepo/releases/latest';
  static const MethodChannel _channel = MethodChannel('rynox/updater');
  static const String _permissionAskedName = 'rynox_update_permission_asked.flag';

  static String _currentVersion = _fallbackVersion;
  static int _currentVersionCode = 0;
  static bool _versionLoaded = false;

  static String get currentVersion => _currentVersion;

  /// "Manufacturer Model" on Android (null elsewhere or before loading).
  static String? deviceModel;

  static Future<void> loadInstalledVersion() async {
    if (_versionLoaded) return;
    try {
      final info = await _channel.invokeMapMethod<String, dynamic>('versionInfo');
      if (info != null) {
        _currentVersion = (info['versionName'] as String?) ?? _fallbackVersion;
        _currentVersionCode = (info['versionCode'] as num?)?.toInt() ?? 0;
        deviceModel = (info['model'] as String?)?.trim();
      }
    } catch (_) {}
    _versionLoaded = true;
  }

  static Future<AppUpdateInfo?> checkForUpdate({http.Client? client}) async {
    if (!Platform.isAndroid) return null;
    await loadInstalledVersion();
    final httpClient = client ?? http.Client();
    try {
      final resp = await httpClient.get(
        Uri.parse(latestEndpoint),
        headers: {
          'User-Agent': 'Rynox/$_currentVersion',
          'Accept': 'application/vnd.github+json',
        },
      ).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['draft'] == true || data['prerelease'] == true) return null;

      // Tag like "v1.0.6" or "1.0.6".
      final version =
          (data['tag_name'] as String? ?? '').trim().replaceFirst(RegExp(r'^[vV]'), '');
      if (version.isEmpty || !_isNewer(version, _currentVersion)) return null;

      final assets = (data['assets'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final apk = assets.firstWhere(
        (a) => (a['name'] as String? ?? '').toLowerCase().endsWith('.apk'),
        orElse: () => const {},
      );
      final url = (apk['browser_download_url'] as String? ?? '').trim();
      if (url.isEmpty) return null;

      // SHA-256: GitHub's asset digest ("sha256:<hex>"), or a "<apk>.sha256" asset.
      var sha = '';
      final digest = (apk['digest'] as String? ?? '').trim().toLowerCase();
      if (digest.startsWith('sha256:')) sha = digest.substring(7);
      if (sha.length != 64) {
        final shaAsset = assets.firstWhere(
          (a) => (a['name'] as String? ?? '') == '${apk['name']}.sha256',
          orElse: () => const {},
        );
        final shaUrl = (shaAsset['browser_download_url'] as String? ?? '').trim();
        if (shaUrl.isNotEmpty) {
          final r = await httpClient
              .get(Uri.parse(shaUrl))
              .timeout(const Duration(seconds: 10));
          if (r.statusCode == 200) {
            sha = r.body.trim().split(RegExp(r'\s+')).first.toLowerCase();
          }
        }
      }
      if (sha.length != 64) return null; // never install an unverified APK

      return AppUpdateInfo(
        version: version,
        versionCode: 0,
        releaseNotes: (data['body'] as String? ?? '').trim(),
        downloadUrl: url,
        sha256: sha,
        sizeBytes: (apk['size'] as num?)?.toInt() ?? 0,
        mandatory: false,
      );
    } catch (_) {
      return null;
    } finally {
      if (client == null) httpClient.close();
    }
  }

  static Future<File?>? _inFlight;
  static String? _inFlightVersion;
  static final List<void Function(double)> _progressListeners = [];

  /// Downloads (or reuses an already verified download of) the update APK.
  /// A second caller for the same version (manual tap while the automatic
  /// download runs) joins the download already in progress.
  static Future<File?> downloadUpdate(
    AppUpdateInfo info, {
    void Function(double progress)? onProgress,
  }) {
    if (onProgress != null) _progressListeners.add(onProgress);
    final running = _inFlight;
    if (running != null && _inFlightVersion == info.version) return running;
    _inFlightVersion = info.version;
    return _inFlight = _downloadUpdate(info, (p) {
      for (final l in List.of(_progressListeners)) {
        l(p);
      }
    }).whenComplete(() {
      _inFlight = null;
      _inFlightVersion = null;
      _progressListeners.clear();
    });
  }

  static Future<File?> _downloadUpdate(
    AppUpdateInfo info,
    void Function(double progress) onProgress,
  ) async {
    final dir = Directory('${(await getApplicationSupportDirectory()).path}/updates');
    await dir.create(recursive: true);
    final apk = File('${dir.path}/rynox-${info.version}.apk');

    // Remove stale downloads of other versions.
    await for (final f in dir.list()) {
      if (f is File && f.path != apk.path && !f.path.endsWith('${info.version}.apk.part')) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }

    if (await apk.exists() && await _sha256Of(apk) == info.sha256) return apk;

    final part = File('${apk.path}.part');
    final client = http.Client();
    try {
      final resp = await client
          .send(http.Request('GET', Uri.parse(info.downloadUrl)))
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) return null;
      final total = resp.contentLength ?? info.sizeBytes;
      var received = 0;
      final sink = part.openWrite();
      try {
        await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress(received / total);
        }
      } finally {
        await sink.close();
      }
      if (await _sha256Of(part) != info.sha256) {
        await part.delete();
        return null; // corrupted or tampered download
      }
      if (await apk.exists()) await apk.delete();
      return await part.rename(apk.path);
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Backs up user data and hands the APK to the system installer. The app
  /// process is replaced when the install finishes.
  static Future<bool> install(File apk) async {
    try {
      await BackupDao.backupAll(reason: 'pre_update');
      return await _channel.invokeMethod<bool>('install', {'path': apk.path}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> canInstallSilently() async {
    try {
      return await _channel.invokeMethod<bool>('canInstall') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// One-time sheet asking to allow "Install unknown apps" for Rynox, which
  /// is what makes future updates install with no prompts at all.
  static Future<void> maybeAskInstallPermission(BuildContext context) async {
    if (!Platform.isAndroid || await canInstallSilently()) return;
    final flag = File(
      '${(await getApplicationDocumentsDirectory()).path}/$_permissionAskedName',
    );
    if (await flag.exists()) return;
    await flag.writeAsString(DateTime.now().toIso8601String(), flush: true);
    if (!context.mounted) return;
    await showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Actualizaciones automáticas'),
        content: const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'Para que Rynox se actualice solo cuando publiquemos una versión '
            'nueva, activa "Permitir de esta fuente" en la siguiente pantalla.',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Ahora no'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              Navigator.pop(ctx);
              _channel.invokeMethod<void>('openInstallSettings');
            },
            child: const Text(
              'Activar',
              style: TextStyle(color: AppleMusicTheme.accent),
            ),
          ),
        ],
      ),
    );
  }

  /// Manual update in progress (null when idle). Drives the top pill.
  static final ValueNotifier<UpdateDownloadState?> download = ValueNotifier(null);

  /// Downloads [info] in the background (pill + notification, the app stays
  /// usable) and installs it as soon as it's verified.
  static Future<void> startManualDownload(AppUpdateInfo info) async {
    final current = download.value;
    if (current != null && current.phase != UpdateDownloadPhase.failed) return;
    download.value = UpdateDownloadState(info, UpdateDownloadPhase.downloading);
    var lastPct = -1;
    final apk = await downloadUpdate(info, onProgress: (p) {
      final pct = (p * 100).floor();
      if (pct == lastPct) return; // one update per percent is enough
      lastPct = pct;
      download.value = UpdateDownloadState(info, UpdateDownloadPhase.downloading, p);
      unawaited(ProgressNotificationDao.updateProgress(
        title: 'Actualizando Rynox a v${info.version}',
        text: '$pct %',
        progress: p,
      ));
    });
    if (apk == null) {
      download.value = UpdateDownloadState(info, UpdateDownloadPhase.failed);
      await ProgressNotificationDao.updateDone();
      return;
    }
    download.value = UpdateDownloadState(info, UpdateDownloadPhase.installing, 1);
    await ProgressNotificationDao.updateProgress(
      title: 'Instalando Rynox v${info.version}',
      text: 'La app se reiniciará en unos segundos',
    );
    final ok = await install(apk);
    if (!ok) {
      download.value = UpdateDownloadState(info, UpdateDownloadPhase.failed);
      await ProgressNotificationDao.updateDone();
      return;
    }
    // Normally the app restarts into the new version. If the user declined
    // the system prompt (Android < 12), don't leave the pill stuck.
    await Future<void>.delayed(const Duration(seconds: 90));
    if (download.value?.phase == UpdateDownloadPhase.installing) {
      download.value = null;
      await ProgressNotificationDao.updateDone();
    }
  }

  static void dismissDownload() {
    if (download.value?.phase == UpdateDownloadPhase.failed) download.value = null;
  }

  /// Manual check from About: asks, then downloads in the background.
  static Future<void> showUpdateDialog(
    BuildContext context,
    AppUpdateInfo info,
  ) async {
    if (!context.mounted) return;
    final go = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('Nueva versión v${info.version}'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            info.releaseNotes.isNotEmpty
                ? info.releaseNotes
                : 'Hay una actualización con mejoras y correcciones.',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Más tarde'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Actualizar ahora',
              style: TextStyle(color: AppleMusicTheme.accent),
            ),
          ),
        ],
      ),
    );
    if (go != true) return;
    unawaited(startManualDownload(info));
  }

  static Future<String> _sha256Of(File f) async =>
      (await sha256.bind(f.openRead()).first).toString();

  static bool _isNewer(String candidate, String current) {
    final a = _parseSemver(candidate);
    final b = _parseSemver(current);
    for (var i = 0; i < 3; i++) {
      if (a[i] > b[i]) return true;
      if (a[i] < b[i]) return false;
    }
    return false;
  }

  static List<int> _parseSemver(String raw) {
    final parts = raw.split('-').first.split('+').first.split('.');
    return List<int>.generate(
      3,
      (i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
    );
  }
}

/// Runs the background check → download → install-when-idle loop.
class AutoUpdater with WidgetsBindingObserver {
  final bool Function() isPlaying;
  final Listenable playerChanges;

  Timer? _timer;
  File? _readyApk;
  AppUpdateInfo? _readyInfo;
  bool _busy = false;
  bool _installing = false;
  bool _inBackground = false;

  AutoUpdater({required this.isPlaying, required this.playerChanges});

  void start() {
    WidgetsBinding.instance.addObserver(this);
    playerChanges.addListener(_maybeInstall);
    unawaited(_checkAndDownload());
    _timer = Timer.periodic(const Duration(hours: 6), (_) => _checkAndDownload());
  }

  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    playerChanges.removeListener(_maybeInstall);
  }

  Future<void> _checkAndDownload() async {
    if (_busy || _readyApk != null) return;
    _busy = true;
    try {
      final info = await UpdateDao.checkForUpdate();
      if (info == null) return;
      final apk = await UpdateDao.downloadUpdate(info);
      if (apk == null) return;
      _readyApk = apk;
      _readyInfo = info;
      _maybeInstall();
    } finally {
      _busy = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inBackground = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    _maybeInstall();
  }

  void _maybeInstall() {
    final apk = _readyApk;
    final info = _readyInfo;
    if (apk == null || info == null || _installing) return;
    final idle = _inBackground && !isPlaying();
    if (!idle && !info.mandatory) return;
    _installing = true;
    UpdateDao.install(apk).then((ok) {
      if (!ok) _installing = false; // retry on the next idle moment
    });
  }
}

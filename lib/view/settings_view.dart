import 'dart:io';

import 'package:flutter/cupertino.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/equalizer_controller.dart';
import '../controller/play_history_controller.dart';
import '../controller/player_controller.dart';
import '../dto/stream_dto.dart';
import '../controller/profile_controller.dart';
import '../dao/backup_dao.dart';
import '../dao/playback_settings_dao.dart';
import '../dao/update_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/profile_dto.dart';
import 'about_view.dart';
import 'profile_view.dart';
import 'widgets/equalizer_sheet.dart';

/// Apple Music-style Settings screen allowing the user to update their profile
/// name & avatar, import songs saved from previous app versions, and manage
/// local database backups.
class SettingsView extends StatefulWidget {
  final ProfileController profiles;
  final DownloadController downloads;
  final EqualizerController? equalizer;
  final PlayerController? player;
  final YtmDao? ytmDao;
  final PlayHistoryController? history;

  const SettingsView({
    super.key,
    required this.profiles,
    required this.downloads,
    this.equalizer,
    this.player,
    this.ytmDao,
    this.history,
  });

  static Future<void> open(
    BuildContext context, {
    required ProfileController profiles,
    required DownloadController downloads,
    EqualizerController? equalizer,
    PlayerController? player,
    YtmDao? ytmDao,
    PlayHistoryController? history,
  }) {
    return Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => SettingsView(
          profiles: profiles,
          downloads: downloads,
          equalizer: equalizer,
          player: player,
          ytmDao: ytmDao,
          history: history,
        ),
      ),
    );
  }

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  bool _importing = false;
  bool _backingUp = false;
  String? _importMsg;
  String? _recoverMsg;
  String? _storageMsg;
  BackupStatusInfo? _backupInfo;

  @override
  void initState() {
    super.initState();
    _loadBackupStatus();
  }

  Future<void> _loadBackupStatus() async {
    final info = await BackupDao.getStatus();
    if (mounted) {
      setState(() => _backupInfo = info);
    }
  }

  /// "Teléfono" or "Tarjeta SD" for the current music folder.
  String get _storageLabel {
    final path = _backupInfo?.musicBasePath ?? '';
    final onSd = path.startsWith('/storage/') && !path.startsWith('/storage/emulated/');
    return onSd ? 'Tarjeta SD' : 'Teléfono';
  }

  Future<void> _chooseStorage() async {
    setState(() => _storageMsg = null);
    final options = await BackupDao.musicStorageOptions();
    if (!mounted) return;
    final now = _backupInfo?.musicBasePath;
    if (now != null &&
        _storageLabel == 'Teléfono' &&
        !options.any((o) => o.path == now)) {
      options.insert(0, MusicStorageOption(label: 'Teléfono', path: now));
    }
    if (!options.any((o) => o.removable)) {
      setState(() => _storageMsg =
          'No detectamos una tarjeta SD. Insértala y vuelve a intentarlo.');
      return;
    }
    final current = _backupInfo?.musicBasePath;
    final picked = await showCupertinoModalPopup<MusicStorageOption>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Guardar descargas en'),
        message: const Text(
            'Las canciones que ya descargaste se moverán a la nueva ubicación.'),
        actions: [
          for (final o in options)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, o),
              child: Text(o.path == current ? '${o.label}  ✓' : o.label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ),
    );
    if (picked == null || picked.path == current || !mounted) return;

    if (picked.wipedOnUninstall) {
      final ok = await showCupertinoDialog<bool>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('Ojo con la tarjeta SD'),
          content: const Text(
              'Android solo deja a Rynox guardar en su carpeta de la tarjeta. '
              'Si desinstalas la app, esas canciones se borran.'),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Usar SD'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    final error = await widget.downloads.moveMusicTo(picked.path);
    await _loadBackupStatus();
    if (!mounted) return;
    setState(() => _storageMsg =
        error ?? 'Listo: tus descargas ahora se guardan en ${picked.label}.');
  }

  Future<void> _importSongs() async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _importMsg = 'Buscando canciones en versiones anteriores...';
    });
    final count = await widget.downloads.importFromOtherVersions();
    await _loadBackupStatus();
    if (!mounted) return;
    setState(() {
      _importing = false;
      _importMsg = count > 0
          ? 'Se importaron $count canciones a tu biblioteca.'
          : 'No se encontraron canciones nuevas en otras rutas.';
    });
  }

  Future<void> _recoverSongs() async {
    setState(() => _recoverMsg = null);
    final recovered = await widget.downloads.recoverMissingDownloads();
    if (!mounted) return;
    final failed = widget.downloads.recoverFailed;
    setState(() {
      _recoverMsg = recovered == 0 && failed == 0
          ? 'No hay canciones perdidas: tu biblioteca está completa.'
          : 'Se recuperaron $recovered canciones.'
              '${failed > 0 ? ' $failed no se pudieron descargar; inténtalo más tarde.' : ''}';
    });
  }

  Future<void> _backupNow() async {
    if (_backingUp) return;
    setState(() => _backingUp = true);
    final info = await BackupDao.backupAll(reason: 'manual_settings');
    if (!mounted) return;
    setState(() {
      _backingUp = false;
      if (info != null) _backupInfo = info;
    });
  }

  /// Photo, name and "Ver perfil": editing lives in the Profile page.
  Widget _profileRow(BuildContext context, ProfileDto active, File? avatar) {
    final canOpen = widget.history != null &&
        widget.player != null &&
        widget.ytmDao != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: !canOpen
          ? null
          : () => ProfileView.open(
                context,
                profiles: widget.profiles,
                history: widget.history!,
                downloads: widget.downloads,
                player: widget.player!,
                ytmDao: widget.ytmDao!,
              ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppleMusicTheme.surface(context),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: active.color,
              ),
              clipBehavior: Clip.antiAlias,
              alignment: Alignment.center,
              child: avatar != null
                  ? Image.file(avatar, width: 58, height: 58, fit: BoxFit.cover)
                  : Text(
                      active.initials,
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    active.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Foto, nombre, tus artistas y estadísticas',
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            if (canOpen)
              Icon(
                CupertinoIcons.chevron_right,
                size: 16,
                color: AppleMusicTheme.labelTertiary(context),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bg = AppleMusicTheme.bg(context);
    final surface = AppleMusicTheme.surface(context);
    final primary = AppleMusicTheme.labelPrimary(context);
    final secondary = AppleMusicTheme.labelSecondary(context);

    return CupertinoPageScaffold(
      backgroundColor: bg,
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Ajustes'),
      ),
      child: ListenableBuilder(
        listenable: widget.profiles,
        builder: (context, _) {
          final active = widget.profiles.activeProfile;
          final existingAvatar = active.avatarPath != null &&
                  File(active.avatarPath!).existsSync()
              ? File(active.avatarPath!)
              : null;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 108, 16, 120),
            children: [
              _profileRow(context, active, existingAvatar),
              const SizedBox(height: 24),
              Text(
                'CANCIONES Y RESPALDO',
                style: TextStyle(
                  color: secondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (Platform.isAndroid) ...[
                      ListenableBuilder(
                        listenable: widget.downloads,
                        builder: (context, _) {
                          final d = widget.downloads;
                          return CupertinoButton(
                            padding: const EdgeInsets.symmetric(
                                vertical: 12, horizontal: 14),
                            color: const Color(0x22FFFFFF),
                            borderRadius: BorderRadius.circular(11),
                            onPressed: d.moving ? null : _chooseStorage,
                            child: d.moving
                                ? Text(
                                    d.moveTotal > 0
                                        ? 'Moviendo ${d.moveDone} de ${d.moveTotal} archivos...'
                                        : 'Preparando...',
                                    style: TextStyle(color: secondary, fontSize: 15),
                                  )
                                : Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          'Guardar descargas en',
                                          style: TextStyle(
                                            color: primary,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        _storageLabel,
                                        style: TextStyle(color: secondary, fontSize: 15),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(CupertinoIcons.chevron_right,
                                          size: 15, color: secondary),
                                    ],
                                  ),
                          );
                        },
                      ),
                      if (_storageMsg != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _storageMsg!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: secondary, fontSize: 13),
                        ),
                      ],
                      const SizedBox(height: 10),
                    ],
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      color: const Color(0x22FFFFFF),
                      borderRadius: BorderRadius.circular(11),
                      onPressed: _importing ? null : _importSongs,
                      child: _importing
                          ? const CupertinoActivityIndicator()
                          : Text(
                              'Importar canciones de otra versión',
                              style: TextStyle(
                                color: primary,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                    if (_importMsg != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _importMsg!,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: secondary, fontSize: 13),
                      ),
                    ],
                    const SizedBox(height: 10),
                    ListenableBuilder(
                      listenable: widget.downloads,
                      builder: (context, _) {
                        final d = widget.downloads;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              color: const Color(0x22FFFFFF),
                              borderRadius: BorderRadius.circular(11),
                              onPressed: d.recovering ? null : _recoverSongs,
                              child: d.recovering
                                  ? Text(
                                      d.recoverTotal > 0
                                          ? 'Recuperando ${d.recoverDone} de ${d.recoverTotal}...'
                                          : 'Buscando canciones perdidas...',
                                      style: TextStyle(color: secondary, fontSize: 15),
                                    )
                                  : Text(
                                      'Recuperar canciones perdidas',
                                      style: TextStyle(
                                        color: primary,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                            ),
                            if (_recoverMsg != null && !d.recovering) ...[
                              const SizedBox(height: 8),
                              Text(
                                _recoverMsg!,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: secondary, fontSize: 13),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      color: const Color(0x18FFFFFF),
                      borderRadius: BorderRadius.circular(11),
                      onPressed: _backingUp ? null : _backupNow,
                      child: _backingUp
                          ? const CupertinoActivityIndicator()
                          : const Text(
                              'Respaldar base de datos ahora',
                              style: TextStyle(
                                color: AppleMusicTheme.accent,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                    if (_backupInfo != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        'Ruta de música:\n${_backupInfo!.musicBasePath}\n\nRespaldo BD:\n${_backupInfo!.backupPath}',
                        style: TextStyle(
                          color: secondary,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.player != null) ...[
                const SizedBox(height: 24),
                Text(
                  'REPRODUCCIÓN',
                  style: TextStyle(
                    color: secondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 8),
                _PlaybackSettingsCard(player: widget.player!, surface: surface),
              ],
              if (widget.equalizer != null) ...[
                const SizedBox(height: 24),
                Container(
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: ListenableBuilder(
                    listenable: widget.equalizer!,
                    builder: (context, _) => CupertinoListTile(
                      leading: const Icon(
                        CupertinoIcons.slider_horizontal_3,
                        color: AppleMusicTheme.accent,
                      ),
                      title: Text('Ecualizador', style: TextStyle(color: primary)),
                      additionalInfo: Text(
                        widget.equalizer!.enabled
                            ? widget.equalizer!.presetName
                            : 'Desactivado',
                      ),
                      trailing: const CupertinoListTileChevron(),
                      onTap: () => EqualizerSheet.show(context, widget.equalizer!),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Container(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: CupertinoListTile(
                  leading: const Icon(
                    CupertinoIcons.info_circle,
                    color: AppleMusicTheme.accent,
                  ),
                  title: Text(
                    'Información y actualizaciones',
                    style: TextStyle(color: primary),
                  ),
                  trailing: const CupertinoListTileChevron(),
                  onTap: () => AboutView.open(
                    context,
                    player: widget.player,
                    history: widget.history,
                    downloads: widget.downloads,
                    userName: widget.profiles.activeProfile.name,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Center(
                child: Text(
                  'Rynox · Versión ${UpdateDao.currentVersion}',
                  style: TextStyle(
                    color: AppleMusicTheme.labelSecondary(context),
                    fontSize: 12.5,
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          );
        },
      ),
    );
  }
}



/// Crossfade, streaming quality per network and offline behavior.
class _PlaybackSettingsCard extends StatelessWidget {
  final PlayerController player;
  final Color surface;

  const _PlaybackSettingsCard({required this.player, required this.surface});

  static const List<int> _fades = [0, 3, 5, 8, 12];

  Future<T?> _pick<T>(
    BuildContext context, {
    required String title,
    String? message,
    required List<T> values,
    required T current,
    required String Function(T) label,
  }) {
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(title),
        message: message == null ? null : Text(message),
        actions: [
          for (final v in values)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(ctx, v),
              child: Text(v == current ? '${label(v)}  ✓' : label(v)),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ),
    );
  }

  static String _fadeLabel(int s) => s == 0 ? 'Apagado' : '$s segundos';

  Future<void> _pickQuality(BuildContext context, {required bool mobile}) async {
    final current =
        mobile ? player.settings.mobileQuality : player.settings.wifiQuality;
    final q = await _pick<StreamQuality>(
      context,
      title: mobile ? 'Calidad con datos móviles' : 'Calidad con Wi-Fi',
      message: mobile
          ? 'Ahorro de datos gasta cerca de una cuarta parte. Las descargas '
              'siempre se guardan en la mejor calidad.'
          : null,
      values: StreamQuality.values,
      current: current,
      label: (q) => '${q.label} · ${q.detail}',
    );
    if (q == null) return;
    mobile ? player.setMobileQuality(q) : player.setWifiQuality(q);
  }

  @override
  Widget build(BuildContext context) {
    final primary = AppleMusicTheme.labelPrimary(context);
    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: ListenableBuilder(
        listenable: player,
        builder: (context, _) {
          final st = player.settings;
          return Column(
            children: [
              CupertinoListTile(
                leading: const Icon(CupertinoIcons.waveform_path,
                    color: AppleMusicTheme.accent),
                title: Text('Fundido entre canciones',
                    style: TextStyle(color: primary)),
                additionalInfo: Text(_fadeLabel(st.crossfadeSeconds)),
                trailing: const CupertinoListTileChevron(),
                onTap: () async {
                  final v = await _pick<int>(
                    context,
                    title: 'Fundido entre canciones',
                    message: 'Al final de cada canción, la siguiente '
                        'empieza a sonar mientras la anterior se desvanece.',
                    values: _fades,
                    current: st.crossfadeSeconds,
                    label: _fadeLabel,
                  );
                  if (v != null) player.setCrossfade(v);
                },
              ),
              CupertinoListTile(
                leading: const Icon(CupertinoIcons.wifi,
                    color: AppleMusicTheme.accent),
                title: Text('Calidad con Wi-Fi', style: TextStyle(color: primary)),
                additionalInfo: Text(st.wifiQuality.label),
                trailing: const CupertinoListTileChevron(),
                onTap: () => _pickQuality(context, mobile: false),
              ),
              CupertinoListTile(
                leading: const Icon(CupertinoIcons.antenna_radiowaves_left_right,
                    color: AppleMusicTheme.accent),
                title: Text('Calidad con datos móviles',
                    style: TextStyle(color: primary)),
                additionalInfo: Text(st.mobileQuality.label),
                trailing: const CupertinoListTileChevron(),
                onTap: () => _pickQuality(context, mobile: true),
              ),
              if (Platform.isAndroid || Platform.isIOS)
                CupertinoListTile(
                  leading: const Icon(CupertinoIcons.play_rectangle,
                      color: AppleMusicTheme.accent),
                  title: Text('Canvas (video de fondo)',
                      style: TextStyle(color: primary)),
                  additionalInfo: Text(st.canvas.label),
                  trailing: const CupertinoListTileChevron(),
                  onTap: () async {
                    final v = await _pick<CanvasMode>(
                      context,
                      title: 'Canvas',
                      message: 'El video oficial de la canción, sin sonido y '
                          'en loop, detrás del reproductor (estilo Video). '
                          'Usa poco: unos 300 KB por canción.',
                      values: CanvasMode.values,
                      current: st.canvas,
                      label: (m) => m.label,
                    );
                    if (v != null) player.setCanvasMode(v);
                  },
                ),
              CupertinoListTile(
                leading: const Icon(CupertinoIcons.music_albums,
                    color: AppleMusicTheme.accent),
                title: Text('Estilo de la portada',
                    style: TextStyle(color: primary)),
                additionalInfo: Text(st.coverStyle.label),
                trailing: const CupertinoListTileChevron(),
                onTap: () async {
                  final v = await _pick<CoverStyle>(
                    context,
                    title: 'Estilo de la portada',
                    message: 'También puedes cambiarlo desde el reproductor '
                        'con el botón de la esquina o manteniendo pulsada '
                        'la portada.',
                    values: CoverStyle.values,
                    current: st.coverStyle,
                    label: (s) => '${s.label} · ${s.hint}',
                  );
                  if (v != null) player.setCoverStyle(v);
                },
              ),
              CupertinoListTile(
                leading: const Icon(CupertinoIcons.speaker_2,
                    color: AppleMusicTheme.accent),
                title: Text('Volumen parejo',
                    style: TextStyle(color: primary)),
                subtitle: const Text('Baja las canciones más fuertes'),
                trailing: CupertinoSwitch(
                  value: st.normalizeVolume,
                  activeTrackColor: AppleMusicTheme.accent,
                  onChanged: player.setNormalizeVolume,
                ),
              ),
              CupertinoListTile(
                leading: const Icon(CupertinoIcons.cloud_bolt,
                    color: AppleMusicTheme.accent),
                title: Text('Sin internet, saltar a descargas',
                    style: TextStyle(color: primary)),
                subtitle: const Text('Omite las canciones no descargadas'),
                trailing: CupertinoSwitch(
                  value: st.offlineSkip,
                  activeTrackColor: AppleMusicTheme.accent,
                  onChanged: player.setOfflineSkip,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

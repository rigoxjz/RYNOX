import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../app/apple_music_theme.dart';
import '../controller/download_controller.dart';
import '../controller/play_history_controller.dart';
import '../controller/player_controller.dart';
import '../dao/backup_dao.dart';
import '../dao/update_dao.dart';
import 'feedback_view.dart';
import 'olympus_view.dart';

/// iOS / Apple Music-style "Información" screen for Apolo Music
/// (desarrollado por Ing. Rigo Jimenez).
class AboutView extends StatefulWidget {
  /// For the hidden "El despertar de Apolo" (7 taps on the logo).
  final PlayerController? player;
  final PlayHistoryController? history;
  final DownloadController? downloads;
  final String userName;

  const AboutView({
    super.key,
    this.player,
    this.history,
    this.downloads,
    this.userName = '',
  });

  static Future<void> open(
    BuildContext context, {
    PlayerController? player,
    PlayHistoryController? history,
    DownloadController? downloads,
    String userName = '',
  }) {
    return Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => AboutView(
          player: player,
          history: history,
          downloads: downloads,
          userName: userName,
        ),
      ),
    );
  }

  @override
  State<AboutView> createState() => _AboutViewState();
}

class _AboutViewState extends State<AboutView> {
  static const String _contact = '@i_amr1x';
  bool _copied = false;
  bool _checkingUpdate = false;
  bool _backingUp = false;
  String? _updateStatus;
  String? _backupStatus;

  int _logoTaps = 0;
  DateTime _lastLogoTap = DateTime(2000);
  String? _logoHint;

  static const int _tapsToWake = 7;

  /// 7 quick taps on the logo wake Apolo up. From the 4th tap on, a hint
  /// counts down (like Android's developer options).
  void _onLogoTap() {
    final now = DateTime.now();
    if (now.difference(_lastLogoTap) > const Duration(seconds: 2)) {
      _logoTaps = 0;
    }
    _lastLogoTap = now;
    _logoTaps++;
    HapticFeedback.selectionClick();
    final left = _tapsToWake - _logoTaps;
    if (left <= 0) {
      _logoTaps = 0;
      setState(() => _logoHint = null);
      HapticFeedback.heavyImpact();
      OlympusView.open(
        context,
        player: widget.player,
        history: widget.history,
        downloads: widget.downloads,
        userName: widget.userName,
      );
      return;
    }
    setState(() {
      _logoHint = _logoTaps < 4
          ? null
          : left == 1
          ? 'Un toque más y despiertas a Apolo…'
          : 'Estás a $left toques de algo legendario';
    });
  }

  Future<void> _backupNow() async {
    if (_backingUp) return;
    setState(() {
      _backingUp = true;
      _backupStatus = 'Respaldando...';
    });
    final info = await BackupDao.backupAll(reason: 'manual');
    if (!mounted) return;
    setState(() {
      _backingUp = false;
      _backupStatus = info != null
          ? 'Copia guardada en:\n${info.backupPath}\nMúsica: ${info.musicBasePath}'
          : 'No se pudo completar el respaldo';
    });
  }

  Future<void> _checkUpdates() async {
    if (_checkingUpdate) return;
    setState(() {
      _checkingUpdate = true;
      _updateStatus = null;
    });
    final info = await UpdateDao.checkForUpdate();
    if (!mounted) return;
    setState(() => _checkingUpdate = false);
    if (info != null) {
      await UpdateDao.showUpdateDialog(context, info);
    } else {
      setState(() => _updateStatus = 'Tienes la última versión (${UpdateDao.currentVersion})');
    }
  }

  Future<void> _copyContact() async {
    await Clipboard.setData(const ClipboardData(text: _contact));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final bg = AppleMusicTheme.bg(context);
    final surface = AppleMusicTheme.surface(context);
    final primary = AppleMusicTheme.labelPrimary(context);
    final secondary = AppleMusicTheme.labelSecondary(context);
    final tertiary = AppleMusicTheme.labelTertiary(context);

    return CupertinoPageScaffold(
      backgroundColor: bg,
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Información'),
      ),
      child: ListView(
        padding: const EdgeInsets.only(top: 108, bottom: 140),
        children: [
          // App Icon & Brand Hero (using official Apolo SVG logos)
          Column(
            children: [
              GestureDetector(
                onTap: _onLogoTap,
                child: AnimatedScale(
                  scale: 1 + (_logoTaps.clamp(0, 6)) * 0.025,
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutBack,
                  child: const _ApoloLogoBadge(),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                child: _logoHint == null
                    ? const SizedBox(height: 0, width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          _logoHint!,
                          style: const TextStyle(
                            color: AppleMusicTheme.gold,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: 18),
              SvgPicture.asset(
                'iconos-svg/app/icono-app-con-nombre.svg',
                height: 44,
                colorFilter: ColorFilter.mode(primary, BlendMode.srcIn),
              ),
              const SizedBox(height: 8),
              Text(
                'Tu música favorita con una experiencia fluida y moderna.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: secondary,
                  fontSize: 13.5,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: AppleMusicTheme.accentSoft,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0x55FA243C),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  'Versión ${UpdateDao.currentVersion}',
                  style: const TextStyle(
                    color: AppleMusicTheme.accent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 28),

          // Feedback & Updates Section
          CupertinoListSection.insetGrouped(
            backgroundColor: bg,
            header: Text(
              'COMUNIDAD Y NOVEDADES',
              style: TextStyle(
                color: secondary,
                fontSize: 12,
                letterSpacing: 0.6,
              ),
            ),
            children: [
              CupertinoListTile.notched(
                backgroundColor: surface,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                leadingSize: 40,
                onTap: () => FeedbackView.open(context),
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0x330A84FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    CupertinoIcons.paperplane_fill,
                    color: CupertinoColors.systemBlue,
                    size: 20,
                  ),
                ),
                title: Text(
                  'Recomendaciones y Errores',
                  style: TextStyle(
                    color: primary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  'Envía sugerencias o reporta fallos al equipo',
                  style: TextStyle(color: secondary, fontSize: 13),
                ),
                trailing: Icon(
                  CupertinoIcons.chevron_forward,
                  color: secondary,
                  size: 18,
                ),
              ),
              CupertinoListTile.notched(
                backgroundColor: surface,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                leadingSize: 40,
                onTap: _checkingUpdate ? null : _checkUpdates,
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppleMusicTheme.accentSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    CupertinoIcons.arrow_down_circle_fill,
                    color: AppleMusicTheme.accent,
                    size: 22,
                  ),
                ),
                title: Text(
                  'Buscar actualizaciones',
                  style: TextStyle(
                    color: primary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  _updateStatus ?? 'Verifica nuevas versiones en GitHub Releases',
                  style: TextStyle(color: secondary, fontSize: 13),
                ),
                trailing: _checkingUpdate
                    ? const CupertinoActivityIndicator(radius: 9)
                    : Icon(
                        CupertinoIcons.chevron_forward,
                        color: secondary,
                        size: 18,
                      ),
              ),
              CupertinoListTile.notched(
                backgroundColor: surface,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                leadingSize: 40,
                onTap: _backingUp ? null : _backupNow,
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0x3330D158),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    CupertinoIcons.cloud_upload_fill,
                    color: CupertinoColors.systemGreen,
                    size: 20,
                  ),
                ),
                title: Text(
                  'Respaldar datos y música',
                  style: TextStyle(
                    color: primary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  _backupStatus ??
                      'Guarda copia de la BD local y ruta de canciones antes de actualizar',
                  style: TextStyle(color: secondary, fontSize: 12.5),
                ),
                trailing: _backingUp
                    ? const CupertinoActivityIndicator(radius: 9)
                    : Icon(
                        CupertinoIcons.chevron_forward,
                        color: secondary,
                        size: 18,
                      ),
              ),
            ],
          ),

          // Developer
          CupertinoListSection.insetGrouped(
            backgroundColor: bg,
            header: Text(
              'DESARROLLADO POR',
              style: TextStyle(
                color: secondary,
                fontSize: 12,
                letterSpacing: 0.6,
              ),
            ),
            children: [
              CupertinoListTile.notched(
                backgroundColor: surface,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                leadingSize: 44,
                leading: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    color: AppleMusicTheme.accentSoft,
                  ),
                  child: const Icon(
                    CupertinoIcons.person_crop_circle_fill,
                    color: AppleMusicTheme.accent,
                    size: 26,
                  ),
                ),
                title: Text(
                  'Ing. Rigo Jimenez',
                  style: TextStyle(
                    color: primary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              CupertinoListTile.notched(
                backgroundColor: surface,
                onTap: _copyContact,
                leading: const Icon(
                  CupertinoIcons.at,
                  color: AppleMusicTheme.accent,
                ),
                title: Text(
                  'Contacto',
                  style: TextStyle(color: primary),
                ),
                subtitle: const Text(
                  _contact,
                  style: TextStyle(
                    color: CupertinoColors.systemBlue,
                    fontSize: 13,
                  ),
                ),
                trailing: Icon(
                  _copied
                      ? CupertinoIcons.checkmark_alt
                      : CupertinoIcons.doc_on_doc,
                  size: 18,
                  color: _copied ? CupertinoColors.systemGreen : secondary,
                ),
              ),
            ],
          ),

          const SizedBox(height: 28),

          // Footer copyright
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                Text(
                  '© 2026 Ing. Rigo Jimenez',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: secondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Apolo Music',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: tertiary, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Official Apolo app icon badge using `iconos-svg/app/icono-app.svg`.
class _ApoloLogoBadge extends StatelessWidget {
  const _ApoloLogoBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 96,
      height: 96,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFFF4D6D),
            Color(0xFFFA243C),
            Color(0xFFC9184A),
          ],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66FA243C),
            blurRadius: 28,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SvgPicture.asset(
            'iconos-svg/app/icono-app.svg',
            colorFilter: const ColorFilter.mode(
              CupertinoColors.white,
              BlendMode.srcIn,
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/apple_music_theme.dart';
import '../../dao/storage_access_dao.dart';

/// Explains why Apolo needs "All files access" and asks for it. With it,
/// downloaded songs go to `Música/Apolo` and the local DB / profile backup to
/// `Documentos/ApoloBackup`, so they survive uninstalling the app.
class StorageAccessSheet {
  static const String _snoozeName = 'apolo_storage_prompt_snooze.txt';
  static const Duration _snooze = Duration(days: 3);

  /// Shows the prompt if access is missing (and not snoozed). Always resolves
  /// the startup gate so app data can load afterwards.
  static Future<void> maybeAsk(BuildContext context) async {
    try {
      if (!Platform.isAndroid || await StorageAccessDao.hasAccess()) return;
      if (await _isSnoozed()) return;
      if (!context.mounted) return;
      await showCupertinoModalPopup<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _StorageAccessSheetBody(),
      );
    } catch (_) {
    } finally {
      StorageAccessDao.markResolved();
    }
  }

  static Future<File> _snoozeFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_snoozeName');
  }

  static Future<bool> _isSnoozed() async {
    try {
      final f = await _snoozeFile();
      if (!await f.exists()) return false;
      final at = DateTime.tryParse((await f.readAsString()).trim());
      return at != null && DateTime.now().difference(at) < _snooze;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _snoozeNow() async {
    try {
      final f = await _snoozeFile();
      await f.writeAsString(DateTime.now().toIso8601String(), flush: true);
    } catch (_) {}
  }
}

class _StorageAccessSheetBody extends StatefulWidget {
  const _StorageAccessSheetBody();

  @override
  State<_StorageAccessSheetBody> createState() =>
      _StorageAccessSheetBodyState();
}

class _StorageAccessSheetBodyState extends State<_StorageAccessSheetBody> {
  bool _requesting = false;
  bool _denied = false;

  Future<void> _allow() async {
    if (_requesting) return;
    setState(() => _requesting = true);
    final granted = await StorageAccessDao.requestAccess();
    if (!mounted) return;
    if (granted) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _requesting = false;
        _denied = true;
      });
    }
  }

  Future<void> _later() async {
    await StorageAccessSheet._snoozeNow();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return PopScope(
      canPop: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppleMusicTheme.surfaceDark,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(
            top: BorderSide(color: Color(0x28FFFFFF), width: 0.8),
          ),
        ),
        padding: EdgeInsets.fromLTRB(24, 16, 24, bottomPad + 22),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 5,
                decoration: BoxDecoration(
                  color: const Color(0x44FFFFFF),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              const SizedBox(height: 22),
              const Icon(
                CupertinoIcons.folder_fill,
                color: AppleMusicTheme.accent,
                size: 46,
              ),
              const SizedBox(height: 14),
              const Text(
                'Guarda tu música para siempre',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Apolo necesita el permiso "Acceso a todos los archivos" para '
                'guardar tus canciones en Música/Apolo y un respaldo de tu '
                'perfil, foto, listas y configuración en Documentos/ApoloBackup.\n\n'
                'Así, aunque desinstales la app o instales una versión nueva, '
                'tu información se recupera automáticamente.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xCCFFFFFF),
                  fontSize: 14.5,
                  height: 1.35,
                ),
              ),
              if (_denied) ...[
                const SizedBox(height: 14),
                const Text(
                  'No se concedió el permiso. Activa "Permitir acceso para '
                  'administrar todos los archivos" para Apolo y vuelve.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppleMusicTheme.accent,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: CupertinoButton(
                  color: AppleMusicTheme.accent,
                  borderRadius: BorderRadius.circular(14),
                  onPressed: _requesting ? null : _allow,
                  child: _requesting
                      ? const CupertinoActivityIndicator(
                          color: CupertinoColors.white,
                        )
                      : Text(
                          _denied ? 'Intentar de nuevo' : 'Permitir',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 6),
              CupertinoButton(
                onPressed: _requesting ? null : _later,
                child: const Text(
                  'Ahora no',
                  style: TextStyle(color: Color(0x99FFFFFF), fontSize: 14),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

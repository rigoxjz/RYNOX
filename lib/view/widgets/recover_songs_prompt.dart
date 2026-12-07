import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';

/// On startup, offers to recover songs that were downloaded before but whose
/// files are gone (e.g. after reinstalling the app). Re-downloads run in the
/// background with progress in Settings. Snoozed 3 days when dismissed.
class RecoverSongsPrompt {
  static const String _snoozeName = 'apolo_recover_prompt_snooze.txt';
  static const Duration _snooze = Duration(days: 3);

  static Future<void> maybeShow(
    BuildContext context,
    DownloadController downloads,
  ) async {
    try {
      if (downloads.recovering || await _isSnoozed()) return;
      final missing = await downloads.missingDownloads();
      if (missing.isEmpty || !context.mounted) return;

      final n = missing.length;
      final go = await showCupertinoDialog<bool>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('Recuperar tu música'),
          content: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              n == 1
                  ? 'Encontramos 1 canción que tenías descargada y ya no está en '
                      'tu teléfono. ¿Quieres descargarla de nuevo?'
                  : 'Encontramos $n canciones que tenías descargadas y ya no están '
                      'en tu teléfono. ¿Quieres descargarlas de nuevo?',
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Ahora no'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'Recuperar',
                style: TextStyle(color: AppleMusicTheme.accent),
              ),
            ),
          ],
        ),
      );
      if (go == true) {
        unawaited(downloads.recoverMissingDownloads());
      } else {
        await _snoozeNow();
      }
    } catch (_) {}
  }

  static Future<File> _file() async =>
      File('${(await getApplicationDocumentsDirectory()).path}/$_snoozeName');

  static Future<bool> _isSnoozed() async {
    try {
      final f = await _file();
      if (!await f.exists()) return false;
      final at = DateTime.tryParse((await f.readAsString()).trim());
      return at != null && DateTime.now().difference(at) < _snooze;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _snoozeNow() async {
    try {
      await (await _file()).writeAsString(DateTime.now().toIso8601String(), flush: true);
    } catch (_) {}
  }
}

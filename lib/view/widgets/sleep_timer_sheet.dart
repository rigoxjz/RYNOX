import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../controller/sleep_timer_controller.dart';

/// Action sheet to set, change or turn off the sleep timer.
class SleepTimerSheet {
  static Future<void> show(BuildContext context, SleepTimerController timer) {
    return showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: timer,
        builder: (ctx, _) {
          void pick(VoidCallback action) {
            HapticFeedback.selectionClick();
            action();
            Navigator.of(ctx).pop();
          }

          return CupertinoActionSheet(
            title: const Text('Temporizador para dormir'),
            message: Text(
              timer.isActive
                  ? (timer.isEndOfTrack
                        ? 'La música se detendrá al terminar esta canción.'
                        : 'La música se detendrá en ${timer.label}, con un fundido suave.')
                  : 'Detén la música automáticamente.',
            ),
            actions: [
              for (final m in SleepTimerController.presetMinutes)
                CupertinoActionSheetAction(
                  onPressed: () => pick(() => timer.startMinutes(m)),
                  child: Text(
                    m < 60
                        ? '$m minutos'
                        : (m == 60 ? '1 hora' : '${m ~/ 60} h ${m % 60} min'),
                  ),
                ),
              CupertinoActionSheetAction(
                onPressed: () => pick(timer.startEndOfTrack),
                child: const Text('Al terminar la canción'),
              ),
              if (timer.isActive)
                CupertinoActionSheetAction(
                  isDestructiveAction: true,
                  onPressed: () => pick(timer.cancel),
                  child: const Text('Desactivar temporizador'),
                ),
            ],
            cancelButton: CupertinoActionSheetAction(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
          );
        },
      ),
    );
  }
}

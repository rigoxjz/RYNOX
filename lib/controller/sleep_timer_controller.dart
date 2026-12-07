import 'dart:async';

import 'package:flutter/foundation.dart';

import 'player_controller.dart';

/// Sleep timer: stops the music after a set time (with a gentle fade-out) or
/// when the current song ends. Owned by [PlayerController.sleepTimer].
class SleepTimerController extends ChangeNotifier {
  final PlayerController _player;

  SleepTimerController(this._player);

  static const List<int> presetMinutes = [5, 15, 30, 45, 60, 90];

  /// The music fades out during this last stretch before pausing.
  static const Duration fadeDuration = Duration(seconds: 10);

  Timer? _ticker;
  DateTime? _endsAt;
  bool _endOfTrack = false;
  bool _fading = false;

  bool get isActive => _endsAt != null || _endOfTrack;
  bool get isEndOfTrack => _endOfTrack;

  /// Time left, or null for "al terminar la canción" / inactive.
  Duration? get remaining {
    final end = _endsAt;
    if (end == null) return null;
    final left = end.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// Short label for badges: "29:41", "Fin de canción" or "".
  String get label {
    if (_endOfTrack) return 'Fin de canción';
    final r = remaining;
    if (r == null) return '';
    final h = r.inHours;
    final m = r.inMinutes.remainder(60).toString().padLeft(h > 0 ? 2 : 1, '0');
    final s = r.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  void startMinutes(int minutes) {
    _clear();
    _endsAt = DateTime.now().add(Duration(minutes: minutes));
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    notifyListeners();
  }

  void startEndOfTrack() {
    _clear();
    _endOfTrack = true;
    _player.stopAfterCurrent = true;
    notifyListeners();
  }

  void cancel() {
    if (!isActive) return;
    if (_fading) unawaited(_player.cancelFadeOut());
    _clear();
    notifyListeners();
  }

  /// Called by the player after it stopped at the end of the song.
  void onStoppedAfterTrack() {
    _endOfTrack = false;
    notifyListeners();
  }

  void _tick() {
    final r = remaining;
    if (r == null) return;
    if (!_fading && r <= fadeDuration) {
      _fading = true;
      final fade = r < const Duration(seconds: 1)
          ? const Duration(seconds: 1)
          : r;
      unawaited(
        _player.fadeOutAndPause(over: fade).whenComplete(() {
          _clear();
          notifyListeners();
        }),
      );
    }
    notifyListeners();
  }

  void _clear() {
    _ticker?.cancel();
    _ticker = null;
    _endsAt = null;
    _fading = false;
    if (_endOfTrack) {
      _endOfTrack = false;
      _player.stopAfterCurrent = false;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Device (Android STREAM_MUSIC) volume, bridged through the `apolo/volume`
/// method channel and `apolo/volume_events` event channel in MainActivity.
///
/// Singleton with ref-counted listening so several sliders (artwork & lyrics
/// modes) can share one native subscription.
class DeviceVolumeController extends ChangeNotifier {
  DeviceVolumeController._();
  static final DeviceVolumeController instance = DeviceVolumeController._();

  static const MethodChannel _method = MethodChannel('apolo/volume');
  static const EventChannel _events = EventChannel('apolo/volume_events');

  double _volume = 0.5;
  bool _available = true;
  bool _dragging = false;
  int _attached = 0;
  StreamSubscription<dynamic>? _sub;

  // Throttled writes: only the latest requested value is sent.
  bool _sending = false;
  double? _pending;

  double get volume => _volume;
  bool get available => _available;

  void attach() {
    // The volume channels only exist in the Android MainActivity.
    if (!Platform.isAndroid) {
      _available = false;
      return;
    }
    _attached++;
    if (_attached > 1) return;
    _refresh();
    try {
      _sub = _events.receiveBroadcastStream().listen(
        (v) {
          if (v is num && !_dragging && !_sending) {
            final next = v.toDouble().clamp(0.0, 1.0);
            if ((next - _volume).abs() > 0.001) {
              _volume = next;
              notifyListeners();
            }
          }
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  void detach() {
    if (_attached == 0) return;
    _attached--;
    if (_attached == 0) {
      _sub?.cancel();
      _sub = null;
    }
  }

  Future<void> _refresh() async {
    try {
      final v = await _method.invokeMethod<double>('getVolume');
      if (v != null && !_dragging && !_sending) {
        _volume = v.clamp(0.0, 1.0);
        _available = true;
        notifyListeners();
      }
    } on MissingPluginException {
      _available = false;
      notifyListeners();
    } catch (_) {}
  }

  void beginDrag() => _dragging = true;

  void endDrag() {
    _dragging = false;
    // Snap the UI to the real (stepped) device volume after the gesture.
    Future<void>.delayed(const Duration(milliseconds: 250), _refresh);
  }

  void setVolume(double value) {
    _volume = value.clamp(0.0, 1.0);
    notifyListeners();
    _pending = _volume;
    if (!_sending) _flush();
  }

  Future<void> _flush() async {
    _sending = true;
    try {
      while (_pending != null) {
        final v = _pending!;
        _pending = null;
        await _method.invokeMethod<double>('setVolume', {'value': v});
      }
    } on MissingPluginException {
      _available = false;
      notifyListeners();
    } catch (_) {
    } finally {
      _sending = false;
    }
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../dao/backup_dao.dart';

/// An equalizer curve defined at [EqualizerController.referenceHz].
class EqPreset {
  final String id;
  final String name;
  final List<double> gainsDb;
  const EqPreset(this.id, this.name, this.gainsDb);
}

/// Equalizer on top of Android's system effect. The UI always shows five
/// bands ([referenceHz]); each device band (count and frequencies vary by
/// phone) gets the curve interpolated at its centre frequency.
class EqualizerController extends ChangeNotifier {
  final AndroidEqualizer _eq;

  EqualizerController(this._eq);

  static const List<double> referenceHz = [60, 230, 910, 3600, 14000];
  static const List<String> referenceLabels = ['60', '230', '910', '3.6k', '14k'];
  static const double _limitDb = 12;

  static const List<EqPreset> presets = [
    EqPreset('plano', 'Plano', [0, 0, 0, 0, 0]),
    EqPreset('graves', 'Más graves', [6, 4, 0, 0, 0]),
    EqPreset('urbano', 'Urbano', [5, 3, -1, 1, 2]),
    EqPreset('pop', 'Pop', [-1, 2, 3, 1, -1]),
    EqPreset('rock', 'Rock', [4, 2, -1, 2, 4]),
    EqPreset('electronica', 'Electrónica', [5, 2, 0, 2, 4]),
    EqPreset('acustico', 'Acústico', [3, 1, 1, 2, 2]),
    EqPreset('voz', 'Voz', [-2, 0, 3, 3, 1]),
    EqPreset('agudos', 'Más agudos', [0, 0, 0, 3, 5]),
    EqPreset('noche', 'Noche', [-1, 0, 1, 0, -3]),
  ];
  static const String customId = 'personalizado';

  bool _enabled = false;
  String _presetId = 'plano';
  List<double> _custom = List.filled(5, 0);
  AndroidEqualizerParameters? _params;
  bool _loaded = false;

  bool get supported => Platform.isAndroid;
  bool get enabled => _enabled;
  String get presetId => _presetId;

  /// Device limits in dB (defaults until the player reports them).
  double get minDb => math.max(_params?.minDecibels ?? -_limitDb, -_limitDb);
  double get maxDb => math.min(_params?.maxDecibels ?? _limitDb, _limitDb);

  /// Curve currently selected (preset or custom), one value per reference band.
  List<double> get gains {
    if (_presetId == customId) return List.unmodifiable(_custom);
    return presets.firstWhere((p) => p.id == _presetId, orElse: () => presets.first).gainsDb;
  }

  String get presetName => _presetId == customId
      ? 'Personalizado'
      : presets.firstWhere((p) => p.id == _presetId, orElse: () => presets.first).name;

  Future<void> init() async {
    await _load();
    if (!supported) return;
    unawaited(_safeEnable(_enabled));
    // Band info arrives once the player is active (first song loaded).
    unawaited(_eq.parameters.then((p) {
      _params = p;
      notifyListeners();
      _apply();
    }).catchError((_) {}));
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    notifyListeners();
    if (supported) await _safeEnable(value);
    _apply();
    _save();
  }

  void selectPreset(String id) {
    if (id == _presetId) return;
    if (id == customId) {
      _presetId = customId;
    } else {
      final preset = presets.where((p) => p.id == id).firstOrNull;
      if (preset == null) return;
      _presetId = id;
      _custom = List.of(preset.gainsDb); // start custom edits from here
    }
    if (!_enabled) {
      _enabled = true;
      if (supported) unawaited(_safeEnable(true));
    }
    notifyListeners();
    _apply();
    _save();
  }

  /// Moves one reference band; switches to the custom curve.
  void setBand(int index, double db) {
    if (index < 0 || index >= _custom.length) return;
    if (_presetId != customId) {
      _custom = List.of(gains);
      _presetId = customId;
    }
    _custom[index] = db.clamp(minDb, maxDb);
    if (!_enabled) {
      _enabled = true;
      if (supported) unawaited(_safeEnable(true));
    }
    notifyListeners();
    _apply();
  }

  /// Persist after a slider drag ends (avoids writing on every frame).
  void commitBands() => _save();

  /// Gain of the curve at [hz], interpolated on a log-frequency scale.
  double curveAt(double hz, [List<double>? curve]) {
    final g = curve ?? gains;
    final x = math.log(hz.clamp(20.0, 20000.0));
    final xs = referenceHz.map(math.log).toList();
    if (x <= xs.first) return g.first;
    if (x >= xs.last) return g.last;
    for (var i = 0; i < xs.length - 1; i++) {
      if (x <= xs[i + 1]) {
        final t = (x - xs[i]) / (xs[i + 1] - xs[i]);
        return g[i] + (g[i + 1] - g[i]) * t;
      }
    }
    return 0;
  }

  /// Some phones' AudioEffect throws "set/get parameter error" (busy or
  /// unsupported session): never let that crash the app.
  Future<void> _safeEnable(bool value) async {
    try {
      await _eq.setEnabled(value);
    } catch (_) {}
  }

  void _apply() {
    final p = _params;
    if (!supported || p == null) return;
    for (final band in p.bands) {
      // just_audio reports centre frequencies in Hz.
      final db = _enabled ? curveAt(band.centerFrequency).clamp(p.minDecibels, p.maxDecibels) : 0.0;
      unawaited(band.setGain(db.toDouble()).catchError((_) {}));
    }
  }

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/apolo_equalizer.json');
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final data = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      _enabled = data['enabled'] == true;
      _presetId = (data['preset'] as String?) ?? 'plano';
      final c = (data['custom'] as List?)?.map((e) => (e as num).toDouble()).toList();
      if (c != null && c.length == 5) _custom = c;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode({
        'enabled': _enabled,
        'preset': _presetId,
        'custom': _custom,
      }));
      BackupDao.scheduleBackup(reason: 'equalizer');
    } catch (_) {}
  }
}

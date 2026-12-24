import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../dao/together_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/together_dto.dart';
import '../dto/track_dto.dart';
import 'player_controller.dart';

enum TogetherStatus { idle, connecting, connected, reconnecting }

/// Rynox Together: el anfitrión manda; cada teléfono reproduce su propio audio.
/// Vive fuera de la pantalla, así la sala sigue activa al cerrarla.
class TogetherController extends ChangeNotifier {
  TogetherController._(this.player, this._ytm);

  static TogetherController? _instance;

  static TogetherController of(PlayerController player, YtmDao ytm) {
    if (_instance?.player != player) _instance = TogetherController._(player, ytm);
    return _instance!;
  }

  final PlayerController player;
  final YtmDao _ytm;
  final TogetherDao _dao = TogetherDao();
  final Stopwatch _clock = Stopwatch()..start();

  TogetherStatus status = TogetherStatus.idle;
  String? code;
  String? error;
  bool isHost = false;
  List<TogetherMember> members = const [];
  Map<String, dynamic>? roomTrack;

  /// El invitado puso otra canción o pausó: no se le corrige hasta que vuelva.
  bool detached = false;
  bool pausedHere = false;

  WebSocket? _ws;
  String? _url, _hostKey, _memberId, _name;
  Timer? _tick, _startTimer;
  int _session = 0, _load = 0, _rev = 0;

  // Estado de la sala, en hora del servidor.
  bool _playing = false, _waiting = false, _applying = false, _heard = false;
  double _positionMs = 0, _atMs = 0, _speed = 1;

  // Reloj: se queda con el ping de ida y vuelta más corto.
  double _offset = 0, _bestRtt = double.infinity;
  int _ticks = 0;

  // Lo que sonaba aquí y lo último que envió el anfitrión.
  String? _localId, _sentId;
  bool _sentPlaying = false;
  double _sentPos = 0, _sentAt = 0, _lastSeek = 0;

  bool get active => status != TogetherStatus.idle;
  bool get playing => _playing;
  double get _mono => _clock.elapsedMicroseconds / 1000;
  double get _serverNow => _mono + _offset;
  double get _herePos => player.audioPlayer.position.inMilliseconds.toDouble();
  double get _expected {
    if (!_playing) return _positionMs;
    final elapsed = _serverNow - _atMs;
    return _positionMs + (elapsed > 0 ? elapsed * _speed : 0);
  }

  Future<void> create(String name) => _enter(name, () async {
        final made = await _dao.createRoom();
        code = made['code'] as String;
        _hostKey = made['hostKey'] as String;
        _url = made['socket'] as String;
        isHost = true;
      });

  Future<void> join(String roomCode, String name) => _enter(name, () async {
        final info = await _dao.roomInfo(roomCode);
        code = roomCode;
        _url = info['socket'] as String;
      });

  Future<void> _enter(String name, Future<void> Function() prepare) async {
    if (active) return;
    _reset();
    final session = _session;
    _name = name.trim().isEmpty ? 'Invitado' : name.trim();
    status = TogetherStatus.connecting;
    notifyListeners();
    try {
      await prepare();
      if (session != _session) return;
      await _open(session);
    } catch (e) {
      if (session == _session) _finish(_text(e is TogetherException ? e.code : 'network'));
    }
  }

  Future<void> _open(int session) async {
    final ws = await _dao.connect(_url!);
    if (session != _session) {
      unawaited(ws.close());
      return;
    }
    _ws = ws;
    _bestRtt = double.infinity;
    _ticks = 0;
    ws.listen(
      (data) => _onMessage(session, data),
      onDone: () => _onClosed(session, ws),
      onError: (_) {},
      cancelOnError: false,
    );
    _send({
      't': 'hello',
      'v': 1,
      'name': _name,
      if (_memberId != null) 'memberId': _memberId,
      if (_hostKey != null) 'hostKey': _hostKey,
    });
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) => _onTick());
  }

  Future<void> _onClosed(int session, WebSocket ws) async {
    if (session != _session || _ws != ws) return;
    _ws = null;
    _tick?.cancel();
    status = TogetherStatus.reconnecting;
    notifyListeners();
    for (final wait in const [1, 2, 4, 8, 10, 10]) {
      await Future<void>.delayed(Duration(seconds: wait));
      if (session != _session) return;
      try {
        await _open(session);
        return;
      } catch (_) {}
    }
    if (session == _session) _finish(_text('network'));
  }

  /// Abandonar (invitado) o terminar la sala (anfitrión).
  void leave() {
    _send({'t': isHost ? 'end' : 'leave'});
    _finish(null);
  }

  void _finish(String? message) {
    _reset();
    error = message;
    status = TogetherStatus.idle;
    notifyListeners();
  }

  void _reset() {
    _session++;
    _load++;
    _tick?.cancel();
    _startTimer?.cancel();
    unawaited(_ws?.close());
    _ws = null;
    if (_speed != 1 || code != null) unawaited(player.audioPlayer.setSpeed(1));
    code = error = _url = _hostKey = _memberId = _localId = _sentId = null;
    roomTrack = null;
    members = const [];
    isHost = detached = pausedHere = _playing = _waiting = _applying = _heard = false;
    _rev = 0;
    _positionMs = _atMs = 0;
    _speed = 1;
  }

  void _send(Map<String, dynamic> message) {
    final ws = _ws;
    if (ws != null && ws.readyState == WebSocket.open) ws.add(jsonEncode(message));
  }

  void _onMessage(int session, dynamic data) {
    if (session != _session || data is! String) return;
    final m = jsonDecode(data) as Map<String, dynamic>;
    switch (m['t']) {
      case 'welcome':
        final you = m['you'] as Map<String, dynamic>;
        final room = m['room'] as Map<String, dynamic>;
        _memberId = you['memberId'] as String?;
        isHost = you['host'] == true;
        _offset = (m['serverNow'] as num).toDouble() - _mono;
        status = TogetherStatus.connected;
        _setMembers(room['members'] as List);
        final state = room['state'] as Map<String, dynamic>;
        if (!isHost) {
          _onState(state);
        } else {
          _rev = (state['rev'] as num).toInt();
          _sentId = null; // vuelve a publicar lo que suena aquí
        }
      case 'pong':
        final rtt = _mono - (m['t0'] as num);
        if (rtt < _bestRtt) {
          _bestRtt = rtt;
          _offset = (m['ts'] as num).toDouble() + rtt / 2 - _mono;
        }
      case 'members':
        _setMembers(m['members'] as List);
      case 'load':
        _rev = (m['rev'] as num).toInt();
        _playing = false;
        _waiting = true;
        _positionMs = (m['positionMs'] as num).toDouble();
        roomTrack = m['track'] as Map<String, dynamic>;
        unawaited(_prepare(announce: true));
      case 'start':
        if (m['rev'] != _rev) return;
        _waiting = false;
        _playing = true;
        _speed = 1;
        _positionMs = (m['positionMs'] as num).toDouble();
        _atMs = (m['atServerMs'] as num).toDouble();
        _scheduleStart();
      case 'state':
        if (!isHost) _onState(m['state'] as Map<String, dynamic>);
      case 'bye':
        _finish(_text('${m['reason']}'));
        return;
    }
    notifyListeners();
  }

  void _setMembers(List<dynamic> list) {
    members = [for (final j in list) TogetherMember.fromJson(j as Map<String, dynamic>)];
    final host = members.any((x) => x.id == _memberId && x.host);
    // El servidor puede pasarte el mando si el anfitrión desaparece.
    if (host && !isHost) _sentId = player.currentTrack?.id;
    isHost = host;
  }

  void _onState(Map<String, dynamic> s) {
    final track = s['track'] as Map<String, dynamic>?;
    if (track == null) return;
    final rev = (s['rev'] as num).toInt();
    final newSong = rev != _rev || roomTrack == null;
    _rev = rev;
    roomTrack = track;
    _playing = s['playing'] == true;
    _waiting = s['waiting'] == true;
    _positionMs = (s['positionMs'] as num).toDouble();
    _atMs = (s['at'] as num).toDouble();
    _speed = (s['speed'] as num?)?.toDouble() ?? 1;
    if (newSong) {
      unawaited(_prepare(announce: _waiting));
    } else if (!_applying && !detached) {
      _heard = false;
      pausedHere = false;
      unawaited(_align());
    }
  }

  /// Deja la canción cargada y en pausa; con [announce] avisa `ready`.
  Future<void> _prepare({required bool announce}) async {
    final load = ++_load;
    final rev = _rev;
    _applying = true;
    detached = pausedHere = _heard = false;
    _startTimer?.cancel();
    try {
      if (!isHost) {
        final track = await _resolve(roomTrack!);
        if (load != _load) return;
        if (track != null) {
          _localId = track.id;
          if (player.currentTrack?.id != track.id) await player.loadPaused(track);
        } else {
          error = 'No se encontró esta canción en tu teléfono.';
          detached = true;
        }
      }
      for (var i = 0; i < 50 && player.loadingTrack; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      // Deja que arranque el fundido normal antes de pausar.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (load != _load) return;
      if (_waiting) {
        await player.syncPause();
        await player.seek(Duration(milliseconds: _positionMs.round()));
        if (announce) _send({'t': 'ready', 'rev': rev});
      }
    } catch (e) {
      debugPrint('Together: $e');
    } finally {
      if (load == _load) {
        _applying = false;
        if (!_waiting && !detached) unawaited(_align());
        notifyListeners();
      }
    }
  }

  Future<TrackDto?> _resolve(Map<String, dynamic> wire) async {
    if (wire['yt'] != null) return trackFromWire(wire);
    final artists = (wire['artists'] as List? ?? const []).join(' ');
    final found = await _ytm.searchTracks('${wire['title']} $artists');
    return found.isEmpty ? null : found.first;
  }

  void _scheduleStart() {
    _startTimer?.cancel();
    _sentPlaying = true;
    _sentPos = _positionMs;
    _sentAt = _atMs - _offset;
    final wait = _atMs - _serverNow;
    _startTimer = Timer(Duration(milliseconds: wait > 0 ? wait.round() : 0), () {
      // Si todavía está cargando, _prepare o _onTick lo alcanzan después.
      if (!_applying && !detached) unawaited(player.syncPlay());
    });
  }

  Future<void> _align() async {
    if (_waiting || (_playing && _serverNow < _atMs)) {
      if (!_waiting) _scheduleStart();
      return;
    }
    if (!_playing) await player.syncPause();
    await player.seek(Duration(milliseconds: _expected.round()));
    if (_playing) await player.syncPlay();
  }

  /// Vuelve a la canción y posición de la sala.
  Future<void> resync() async {
    error = null;
    await _prepare(announce: false);
    notifyListeners();
  }

  void _onTick() {
    // Cinco pings seguidos y después uno cada 10 s.
    if (_ticks < 5 || _ticks % 20 == 0) _send({'t': 'ping', 't0': _mono});
    _ticks++;
    if (status != TogetherStatus.connected) return;
    isHost ? _publish() : _follow();
  }

  void _publish() {
    final track = player.currentTrack;
    if (track == null) return;
    final here = player.audioPlayer.playing;
    if (track.id != _sentId) {
      _sentId = track.id;
      _waiting = true;
      roomTrack = trackToWire(track);
      _send({
        't': 'play',
        'track': roomTrack,
        'positionMs': player.loadingTrack ? 0 : _herePos.round(),
      });
      return;
    }
    if (_waiting || _applying || player.loadingTrack || _serverNow < _atMs) return;
    final expected = _sentPos + (_sentPlaying ? _mono - _sentAt : 0);
    if (here == _sentPlaying &&
        (_herePos - expected).abs() < 1200 &&
        _mono - _sentAt < 20000) {
      return;
    }
    _sentPlaying = _playing = here;
    _sentPos = _herePos;
    _sentAt = _mono;
    _send({
      't': 'state',
      'rev': _rev,
      'positionMs': _sentPos.round(),
      'playing': here,
      'speed': 1,
    });
    notifyListeners();
  }

  void _follow() {
    if (_applying || _waiting || roomTrack == null || player.loadingTrack) return;
    if (player.currentTrack?.id != _localId) {
      if (!detached) {
        detached = true;
        unawaited(player.audioPlayer.setSpeed(1));
        notifyListeners();
      }
      return;
    }
    if (detached || !_playing || _serverNow < _atMs) return;
    final here = player.audioPlayer.playing;
    if (!here) {
      if (!_heard) {
        unawaited(player.syncPlay());
      } else if (!pausedHere) {
        pausedHere = true; // pausa local (botón, llamada): se respeta
        notifyListeners();
      }
      return;
    }
    _heard = true;
    if (pausedHere) {
      pausedHere = false;
      notifyListeners();
    }
    if (player.isBuffering) return;
    final drift = _expected - _herePos;
    if (drift.abs() > 750) {
      if (_mono - _lastSeek < 2500) return;
      _lastSeek = _mono;
      unawaited(player.seek(Duration(milliseconds: _expected.round() + 150)));
    } else {
      final nudge = drift.abs() < 40 ? 0.0 : (drift > 0 ? 0.015 : -0.015);
      final speed = _speed + nudge;
      if (player.audioPlayer.speed != speed) {
        unawaited(player.audioPlayer.setSpeed(speed));
      }
    }
  }

  String _text(String reason) => switch (reason) {
        'no_room' => 'No existe una sala con ese código.',
        'room_full' => 'La sala está llena.',
        'ended' || 'host_left' => 'El anfitrión cerró la sala.',
        'kicked' => 'Te sacaron de la sala.',
        'idle' => 'La sala se cerró por inactividad.',
        'bad_password' || 'http_401' => 'El servidor pide contraseña.',
        'network' => 'No se pudo conectar. Revisa tu internet.',
        _ => 'Se cerró la sesión ($reason).',
      };
}

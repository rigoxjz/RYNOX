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

/// Rynox Together: solo suena el teléfono del anfitrión; los demás son control
/// remoto de su cola.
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

  /// Cola del anfitrión; la primera es la que suena.
  List<Map<String, dynamic>> queue = const [];
  String? notice;

  WebSocket? _ws;
  String? _url, _hostKey, _memberId, _name;
  Timer? _tick;
  int _session = 0, _rev = 0, _ticks = 0;
  bool _playing = false, _waiting = false;

  // Lo último que publicó el anfitrión.
  String? _sentId, _sentQueue;
  bool _sentPlaying = false;
  double _sentPos = 0, _sentAt = 0;

  bool get active => status != TogetherStatus.idle;
  bool get playing => _playing;
  double get _mono => _clock.elapsedMicroseconds / 1000;
  double get _herePos => player.audioPlayer.position.inMilliseconds.toDouble();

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
    _tick?.cancel();
    unawaited(_ws?.close());
    _ws = null;
    code = error = notice = _url = _hostKey = _memberId = _sentId = _sentQueue = null;
    roomTrack = null;
    members = const [];
    queue = const [];
    isHost = _playing = _waiting = false;
    _rev = _ticks = 0;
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
        status = TogetherStatus.connected;
        _setMembers(room['members'] as List);
        _setQueue(room['queue'] as List? ?? const []);
        final state = room['state'] as Map<String, dynamic>;
        _sentId = _sentQueue = null; // el anfitrión vuelve a publicar
        if (isHost) {
          _rev = (state['rev'] as num).toInt();
        } else {
          unawaited(player.syncPause()); // el invitado no reproduce
          _onState(state);
        }
      case 'members':
        _setMembers(m['members'] as List);
      case 'queue':
        _setQueue(m['items'] as List);
      case 'command':
        if (isHost) unawaited(_run(m));
      case 'load':
        _rev = (m['rev'] as num).toInt();
        _waiting = true;
        roomTrack = m['track'] as Map<String, dynamic>;
        // Nadie tiene que precargar: se avisa listo sin tocar el audio.
        _send({'t': 'ready', 'rev': _rev});
      case 'start':
        if (m['rev'] != _rev) return;
        _waiting = false;
        _playing = true;
        _sentPlaying = true;
        _sentPos = (m['positionMs'] as num).toDouble();
        _sentAt = _mono;
      case 'state':
        if (!isHost) _onState(m['state'] as Map<String, dynamic>);
      case 'error':
        if (m['code'] == 'host_away') notice = 'El anfitrión no está conectado.';
        if (m['about'] == 'command' && m['code'] == 'bad_message') {
          notice = 'Actualiza tu servidor para usar el control remoto.';
        }
      case 'bye':
        _finish(_text('${m['reason']}'));
        return;
    }
    notifyListeners();
  }

  void _setQueue(List<dynamic> list) =>
      queue = [for (final t in list) t as Map<String, dynamic>];

  void _setMembers(List<dynamic> list) {
    members = [for (final j in list) TogetherMember.fromJson(j as Map<String, dynamic>)];
    final host = members.any((x) => x.id == _memberId && x.host);
    // El servidor puede pasarte el mando si el anfitrión desaparece.
    if (host && !isHost) _sentId = player.currentTrack?.id;
    isHost = host;
  }

  void _onState(Map<String, dynamic> s) {
    _rev = (s['rev'] as num).toInt();
    roomTrack = s['track'] as Map<String, dynamic>?;
    _playing = s['playing'] == true;
    if (s['waiting'] == true) _send({'t': 'ready', 'rev': _rev});
  }

  /// Invitado: pide un cambio; lo ejecuta el teléfono del anfitrión.
  void command(String action, {TrackDto? track, int? index}) {
    notice = null;
    _send({
      't': 'command',
      'action': action,
      if (track != null) 'track': trackToWire(track),
      if (index != null) 'index': index,
      if (index != null && index < queue.length) 'yt': queue[index]['yt'],
    });
    notifyListeners();
  }

  Future<List<TrackDto>> search(String query) => _ytm.searchTracks(query);

  Future<void> _run(Map<String, dynamic> m) async {
    final wire = m['track'] as Map<String, dynamic>?;
    switch (m['action']) {
      case 'toggle':
        await player.togglePlayPause();
      case 'next':
        await player.skipNext();
      case 'prev':
        await player.skipPrevious();
      case 'add' || 'playNow':
        final track = await _resolve(wire!);
        if (track == null) return;
        if (m['action'] == 'playNow' || player.currentTrack == null) {
          await player.playTrack(track);
        } else {
          player.addToQueue(track);
        }
      case 'remove' || 'jump':
        // El índice es relativo a la canción actual; `yt` evita equivocarse
        // si la cola cambió mientras tanto.
        final list = player.queue;
        final yt = m['yt'] as String?;
        var i = player.currentIndex + ((m['index'] as num?)?.toInt() ?? -1);
        if (yt != null && (i >= list.length || i < 0 || list[i].id != yt)) {
          i = list.indexWhere((t) => t.id == yt, player.currentIndex + 1);
        }
        if (i <= player.currentIndex || i >= list.length) return;
        if (m['action'] == 'remove') {
          player.removeFromQueue(i);
        } else {
          await player.playQueue(list.toList(), startIndex: i);
        }
    }
  }

  Future<TrackDto?> _resolve(Map<String, dynamic> wire) async {
    if (wire['yt'] != null) return trackFromWire(wire);
    final artists = (wire['artists'] as List? ?? const []).join(' ');
    final found = await _ytm.searchTracks('${wire['title']} $artists');
    return found.isEmpty ? null : found.first;
  }

  void _onTick() {
    if (_ticks++ % 20 == 0) _send({'t': 'ping', 't0': _mono});
    if (status == TogetherStatus.connected && isHost) _publish();
  }

  void _publish() {
    final track = player.currentTrack;
    if (track == null) return;
    final start = player.currentIndex < 0 ? 0 : player.currentIndex;
    final upcoming = player.queue.skip(start).take(30).toList();
    final signature = upcoming.map((t) => t.id).join(',');
    if (signature != _sentQueue) {
      _sentQueue = signature;
      _setQueue([for (final t in upcoming) trackToWire(t)]);
      _send({'t': 'queue', 'items': queue});
      notifyListeners();
    }
    final here = player.audioPlayer.playing;
    if (track.id != _sentId) {
      _sentId = track.id;
      _waiting = true;
      roomTrack = trackToWire(track);
      _send({'t': 'play', 'track': roomTrack, 'positionMs': 0});
      return;
    }
    if (_waiting || player.loadingTrack) return;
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

import 'dart:async';

import '../dao/community_lyrics_dao.dart';
import '../dao/notification_dao.dart';
import '../dto/lyrics_dto.dart';
import '../dto/track_dto.dart';
import 'player_controller.dart';

/// Tells the user when their community lyrics are approved, rejected or
/// withdrawn for review.
///
/// Apolo asks the server (`accion=novedades`) when it starts, when it comes
/// back to the foreground (at most once a minute) and when the song changes
/// (at most every 30 minutes). Each status is notified only once: after showing the
/// notification the app confirms it (`novedades_vistas`), and the server only
/// sends that letter again if its status changes to a different one.
class CommunityNoticeController {
  /// Song changes (often in the background) check at most this often...
  static const Duration _minInterval = Duration(minutes: 30);

  /// ...opening Apolo or coming back to it, this often.
  static const Duration _minForegroundInterval = Duration(minutes: 1);

  final CommunityLyricsDao _dao;
  final PlayerController _player;

  DateTime? _lastCheck;
  bool _checking = false;
  String? _lastTrackId;
  bool _askedPermission = false;

  CommunityNoticeController(this._player, {CommunityLyricsDao? dao})
      : _dao = dao ?? CommunityLyricsDao();

  Future<void> start() async {
    NotificationDao.onTap = _openSong;
    _player.addListener(_onPlayerChanged);
    final launch = await NotificationDao.takeLaunchPayload();
    if (launch != null) _openSong(launch);
    unawaited(check(inForeground: true));
  }

  void onAppResumed() => unawaited(check(inForeground: true));

  void _onPlayerChanged() {
    final id = _player.currentTrack?.id;
    if (id == null || id == _lastTrackId) return;
    _lastTrackId = id;
    unawaited(check());
  }

  /// Fetches pending notices and shows them. [force] skips the throttle.
  /// [inForeground] allows asking for the notification permission.
  Future<void> check({bool force = false, bool inForeground = false}) async {
    if (_checking) return;
    final now = DateTime.now();
    final wait = inForeground ? _minForegroundInterval : _minInterval;
    if (!force && _lastCheck != null && now.difference(_lastCheck!) < wait) {
      return;
    }
    _checking = true;
    _lastCheck = now;
    try {
      var allowed = await NotificationDao.hasPermission();
      // Without permission (and no chance to ask) skip the request entirely.
      if (!allowed && (!inForeground || _askedPermission)) return;
      final notices = await _dao.notices();
      if (notices.isEmpty) return;
      if (!allowed) {
        // Someone who shared lyrics before notifications existed: ask now,
        // once per session. If they say no, the notices stay on the server.
        _askedPermission = true;
        allowed = await NotificationDao.requestPermission();
        if (!allowed) return;
      }
      final shown = <CommunityLyricsNoticeDto>[];
      for (final n in notices) {
        final (title, body) = _texts(n);
        final ok = await NotificationDao.show(
          id: n.id,
          title: title,
          body: body,
          song: NotificationTapDto(
            videoId: n.videoId,
            title: n.title,
            artist: n.artist,
            durationSeconds: n.durationSeconds,
          ),
        );
        if (ok) shown.add(n);
      }
      await _dao.markNoticesSeen(shown);
    } catch (_) {
      // Offline or server error: try again on the next trigger.
      _lastCheck = null;
    } finally {
      _checking = false;
    }
  }

  static (String, String) _texts(CommunityLyricsNoticeDto n) {
    final song = '“${n.title}”';
    switch (n.status) {
      case 'aprobada':
        return (
          '🎶 ¡Tu letra fue aprobada!',
          'Tu letra de $song ya la ven todos en Apolo. ¡Gracias por compartirla!',
        );
      case 'rechazada':
        final reason = n.rejectReason?.trim() ?? '';
        return (
          'Tu letra no fue aprobada',
          reason.isEmpty ? 'Tu letra de $song no fue aprobada.' : '$song: $reason',
        );
      default: // en_revision
        return (
          'Tu letra se retiró para revisión',
          'Tu letra de $song recibió varios votos en contra. El equipo de Apolo la revisará de nuevo.',
        );
    }
  }

  /// Plays the song of a tapped notification (unless it's already playing).
  void _openSong(NotificationTapDto tap) {
    if (_player.currentTrack?.id == tap.videoId) return;
    final artist = tap.artist?.trim() ?? '';
    unawaited(_player.playTrack(TrackDto(
      id: tap.videoId,
      title: tap.title ?? 'Canción',
      artists: artist.isEmpty ? const [] : [MediaLinkDto(name: artist)],
      durationSeconds: tap.durationSeconds,
    )));
  }

  void dispose() {
    _player.removeListener(_onPlayerChanged);
    NotificationDao.onTap = null;
  }
}

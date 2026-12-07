import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../dao/backup_dao.dart';
import '../dao/community_lyrics_dao.dart';
import '../dao/download_dao.dart';
import '../dao/lyrics_dao.dart';
import '../dto/lyrics_dto.dart';
import '../dto/track_dto.dart';

/// Lyrics & Apple Music karaoke sync controller
/// (timing offsets ported from ytm-rs/src/ui/karaoke.rs).
class LyricsController extends ChangeNotifier {
  /// Visual lead compensation matching Better Lyrics / ytm-rs:
  /// +150 ms for word/syllable sync, +115 ms for line sync.
  static const int wordSyncLeadMs = 150;
  static const int lineSyncLeadMs = 115;

  final LyricsDao _lyricsDao;
  final DownloadDao _downloadDao;
  final CommunityLyricsDao _communityDao;

  /// Name shown as author when sharing lyrics (active profile).
  String Function()? userName;

  /// Community lyrics loaded for the current song (only when no other
  /// source had lyrics).
  CommunityLyricsDto? _community;
  bool _voting = false;

  /// The user's own submission for the current song, when the lyrics on
  /// screen are their custom ones (so they can see it was sent and its status).
  CommunityLyricsDto? _mySubmission;

  String? _currentVideoId;
  LyricsSetDto _lyricsSet = const LyricsSetDto();
  LyricsProvider? _selectedProvider;
  bool _loading = false;
  bool _translating = false;
  bool _showTranslation = false;
  LyricsExtrasDto? _extras;

  /// Per-song|provider manual timing offset in milliseconds.
  final Map<String, int> _offsetsMs = {};

  LyricsDisplayStyle _displayStyle = LyricsDisplayStyle.appleMusic;

  LyricsController(
    this._lyricsDao,
    this._downloadDao, {
    CommunityLyricsDao? communityDao,
  }) : _communityDao = communityDao ?? CommunityLyricsDao() {
    _loadDisplayStyle();
  }

  LyricsDisplayStyle get displayStyle => _displayStyle;

  void setDisplayStyle(LyricsDisplayStyle style) {
    if (_displayStyle == style) return;
    _displayStyle = style;
    notifyListeners();
    _saveDisplayStyle();
  }

  Future<File> _styleFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/apolo_lyrics_style.txt');
  }

  Future<void> _loadDisplayStyle() async {
    try {
      final f = await _styleFile();
      if (!await f.exists()) return;
      final s = LyricsDisplayStyle.fromName((await f.readAsString()).trim());
      if (s != _displayStyle) {
        _displayStyle = s;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _saveDisplayStyle() async {
    try {
      final f = await _styleFile();
      await f.writeAsString(_displayStyle.name, flush: true);
      BackupDao.scheduleBackup(reason: 'lyrics_style');
    } catch (_) {}
  }

  LyricsSetDto get lyricsSet => _lyricsSet;

  /// Community metadata when the lyrics on screen came from the community.
  CommunityLyricsDto? get community =>
      activeLyrics?.provider == LyricsProvider.community ? _community : null;

  /// True when the song only has the user's own lyrics (no provider found
  /// any), so they're worth sharing with the community.
  bool get canShareActiveLyrics {
    final l = activeLyrics;
    if (l == null || l.provider != LyricsProvider.custom) return false;
    // Already sent: show its status instead (re-sending is allowed if rejected).
    final mine = _mySubmission;
    if (mine != null && mine.status != 'rechazada') return false;
    return _onlyOwnLyrics;
  }

  bool get _onlyOwnLyrics => _lyricsSet.sources.every(
        (s) => s.provider == LyricsProvider.custom || s.provider == LyricsProvider.community,
      );

  /// The user's submission for this song while their custom lyrics are shown.
  CommunityLyricsDto? get mySubmission =>
      activeLyrics?.provider == LyricsProvider.custom ? _mySubmission : null;
  bool get loading => _loading;
  bool get translating => _translating;
  bool get showTranslation => _showTranslation;
  LyricsExtrasDto? get extras => _extras;

  LyricsDto? get activeLyrics {
    if (_lyricsSet.isEmpty) return null;
    if (_selectedProvider != null) {
      final found = _lyricsSet.getByProvider(_selectedProvider!);
      if (found != null) return found;
    }
    return _lyricsSet.sources.first;
  }

  int get currentOffsetMs {
    final vid = _currentVideoId;
    final prov = activeLyrics?.provider;
    if (vid == null || prov == null) return 0;
    return _offsetsMs['$vid|${prov.key}'] ?? 0;
  }

  /// Saves user-authored / synced lyrics locally and switches to display them immediately.
  Future<void> saveCustomLyrics(TrackDto track, LyricsDto customLyrics) async {
    await _downloadDao.saveCustomLyrics(track.id, customLyrics);
    if (_currentVideoId == track.id) {
      final merged = <LyricsDto>[
        customLyrics,
        ..._lyricsSet.sources.where((s) => s.provider != LyricsProvider.custom),
      ];
      _lyricsSet = LyricsSetDto(sources: merged);
      _selectedProvider = LyricsProvider.custom;
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> loadForTrack(TrackDto track, {bool force = false}) async {
    if (!force && _currentVideoId == track.id) return;
    _currentVideoId = track.id;
    _loading = true;
    _lyricsSet = const LyricsSetDto();
    _selectedProvider = null;
    _extras = null;
    _showTranslation = false;
    _community = null;
    _mySubmission = null;
    notifyListeners();

    try {
      // 1. Offline lyrics first if downloaded
      final offline = await _downloadDao.loadOfflineLyrics(track.id);
      if (offline != null && !offline.isEmpty && _currentVideoId == track.id) {
        _lyricsSet = offline;
        _selectedProvider = offline.sources.first.provider;
        _loading = false;
        notifyListeners();
        if (_onlyOwnLyrics) unawaited(_loadMySubmission(track));
        return;
      }

      // 2. Fetch online in parallel (Unison + LRCLib + YTM)
      final online = await _lyricsDao.fetchLyrics(track);
      if (_currentVideoId == track.id) {
        _lyricsSet = online;
        _selectedProvider =
            online.sources.isNotEmpty ? online.sources.first.provider : null;
        if (!online.isEmpty && _downloadDao.isDownloaded(track.id)) {
          await _downloadDao.saveOfflineLyrics(track.id, online);
        }
      }

      // 3. Nothing anywhere: lyrics written by the Apolo community.
      if (online.isEmpty && _currentVideoId == track.id) {
        await _loadCommunity(track);
      }
    } catch (_) {
    } finally {
      if (_currentVideoId == track.id) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> _loadCommunity(TrackDto track) async {
    try {
      final found = await _communityDao.find(track);
      if (found == null || _currentVideoId != track.id) return;
      final songMs = (track.durationSeconds ?? 0) * 1000;
      final lines = found.synced
          ? LyricsDao.parseLrc(found.lrc, songMs)
          : LyricsDao.parsePlain(found.lrc);
      if (lines.isEmpty) return;
      _community = found;
      _lyricsSet = LyricsSetDto(sources: [
        LyricsDto(
          lines: lines,
          sync: found.synced ? LyricsSyncType.line : LyricsSyncType.none,
          provider: LyricsProvider.community,
        ),
      ]);
      _selectedProvider = LyricsProvider.community;
    } catch (_) {
      // Offline or server error: simply no lyrics.
    }
  }

  /// Looks up whether the user already sent lyrics for [track] (the server
  /// returns the user's own pending/rejected entry in `buscar`).
  Future<void> _loadMySubmission(TrackDto track) async {
    try {
      final found = await _communityDao.find(track);
      if (_currentVideoId != track.id) return;
      _mySubmission = (found != null && found.isMine) ? found : null;
      notifyListeners();
    } catch (_) {}
  }

  /// Votes for the community lyrics on screen. Tapping the same vote again
  /// removes it. Updates the counters right away and reverts on failure.
  Future<String?> voteCommunity(int vote) async {
    final c = community;
    if (c == null || !c.canVote || _voting) return null;
    final newVote = c.myVote == vote ? 0 : vote;
    var up = c.votesUp - (c.myVote == 1 ? 1 : 0) + (newVote == 1 ? 1 : 0);
    var down = c.votesDown - (c.myVote == -1 ? 1 : 0) + (newVote == -1 ? 1 : 0);
    _community = c.copyWith(votesUp: up, votesDown: down, myVote: newVote);
    _voting = true;
    notifyListeners();
    try {
      final (u, d, mine) = await _communityDao.vote(c.id, newVote);
      if (_community?.id == c.id) {
        _community = _community!.copyWith(votesUp: u, votesDown: d, myVote: mine);
      }
      return null;
    } catch (e) {
      if (_community?.id == c.id) _community = c;
      return e is CommunityLyricsException ? e.message : 'No se pudo registrar tu voto.';
    } finally {
      _voting = false;
      notifyListeners();
    }
  }

  /// Uploads [lyrics] for [track] to the community (pending review).
  /// Returns the server's message; throws [CommunityLyricsException] on error.
  Future<String> shareWithCommunity(TrackDto track, LyricsDto lyrics) async {
    final lrc = LyricsDao.toLrc(lyrics);
    if (lrc.trim().isEmpty) {
      throw const CommunityLyricsException('La letra está vacía.');
    }
    final name = userName?.call().trim() ?? '';
    final msg = await _communityDao.upload(
      track,
      lrc,
      userName: name.isEmpty ? 'Usuario de Apolo' : name,
    );
    // Show "Pendiente de revisión" right away so the user knows it was sent.
    if (_currentVideoId == track.id) await _loadMySubmission(track);
    return msg;
  }

  void selectProvider(LyricsProvider provider) {
    if (_selectedProvider == provider) return;
    _selectedProvider = provider;
    _extras = null;
    _showTranslation = false;
    notifyListeners();
  }

  void adjustOffsetMs(int deltaMs) {
    final vid = _currentVideoId;
    final prov = activeLyrics?.provider;
    if (vid == null || prov == null) return;
    final key = '$vid|${prov.key}';
    _offsetsMs[key] = ((_offsetsMs[key] ?? 0) + deltaMs).clamp(-5000, 5000);
    notifyListeners();
  }

  Future<void> toggleTranslation({String targetLang = 'es'}) async {
    final l = activeLyrics;
    if (l == null) return;
    if (_showTranslation) {
      _showTranslation = false;
      notifyListeners();
      return;
    }
    _showTranslation = true;
    if (_extras != null) {
      notifyListeners();
      return;
    }
    _translating = true;
    notifyListeners();
    try {
      final rawLines = l.lines.map((e) => e.text).toList();
      _extras = await _lyricsDao.translateLines(
        rawLines,
        sourceLang: l.language,
        targetLang: targetLang,
      );
    } finally {
      _translating = false;
      notifyListeners();
    }
  }

  /// Computes effective display timestamp (ms) including perceptual lead + manual offset.
  int effectiveTimeMs(Duration playbackPos) {
    final l = activeLyrics;
    if (l == null) return playbackPos.inMilliseconds;
    final lead = switch (l.sync) {
      LyricsSyncType.word => wordSyncLeadMs,
      LyricsSyncType.line => lineSyncLeadMs,
      LyricsSyncType.none => 0,
    };
    return playbackPos.inMilliseconds + lead - currentOffsetMs;
  }

  /// Returns the index of the currently active lyric line, or -1 if unsynced/none.
  int activeLineIndex(Duration playbackPos) {
    final l = activeLyrics;
    if (l == null || l.sync == LyricsSyncType.none || l.lines.isEmpty) return -1;
    final t = effectiveTimeMs(playbackPos);
    var active = -1;
    for (var i = 0; i < l.lines.length; i++) {
      if (l.lines[i].startMs <= t) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }
}


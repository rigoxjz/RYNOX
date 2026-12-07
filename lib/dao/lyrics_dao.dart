import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../dto/lyrics_dto.dart';
import '../dto/track_dto.dart';
import 'ytm_dao.dart';

/// Multi-provider synced lyrics, parsers (TTML, Enhanced LRC, LRC, Plain),
/// and translation/romanization DAO (ported from ytm-rs/src/lyrics.rs & translate.rs).
class LyricsDao {
  static const String unisonApi = 'https://unison.betterlyrics.org/lyrics';
  static const String unisonTranslate = 'https://unison.betterlyrics.org/translate';
  static const String lrclibSearch = 'https://lrclib.net/api/search';
  static const int instrumentalGapMs = 5000;

  static const List<(String, String)> _googleEndpoints = [
    ('https://translate.googleapis.com/translate_a/single', 'gtx'),
    ('https://clients5.google.com/translate_a/single', 'dict-chrome-ex'),
  ];

  final http.Client _http;
  final YtmDao _ytm;
  final Map<String, LyricsSetDto> _memoryCache = {};

  LyricsDao(this._ytm, {http.Client? client}) : _http = client ?? http.Client();

  /// Fetches lyrics in parallel from Unison, LRCLib, and YouTube Music's Lyrics tab.
  Future<LyricsSetDto> fetchLyrics(TrackDto track) async {
    final cached = _memoryCache[track.id];
    if (cached != null) return cached;

    final (bareSong, mainArtist) = YtmDao.lyricsNames(track);
    final durationSec = track.durationSeconds ?? 0;

    final results = await Future.wait<List<LyricsDto>>([
      _fetchUnison(
        // A local song's id is a file path: never send it anywhere.
        videoId: track.isLocal ? '' : track.id,
        song: track.title,
        artist: track.artistLine,
        album: track.album?.name,
        durationSec: durationSec,
      ).catchError((_) => <LyricsDto>[]),
      _fetchLrcLib(
        bareSong: bareSong,
        mainArtist: mainArtist,
        durationSec: durationSec,
      ).catchError((_) => <LyricsDto>[]),
      if (track.isLocal)
        Future.value(<LyricsDto>[])
      else
        _fetchYoutubePlain(track.id).catchError((_) => <LyricsDto>[]),
    ]);

    final all = <LyricsDto>[
      ...results[0],
      ...results[1],
      ...results[2],
    ].where((l) => l.isUsable).toList();

    all.sort((a, b) => a.provider.index.compareTo(b.provider.index));
    final set = LyricsSetDto(sources: all);
    if (!set.isEmpty) {
      _memoryCache[track.id] = set;
    }
    return set;
  }

  Future<List<LyricsDto>> _fetchUnison({
    required String videoId,
    required String song,
    required String artist,
    String? album,
    required int durationSec,
  }) async {
    final uri = Uri.parse(unisonApi).replace(queryParameters: {
      'v': videoId,
      'song': song,
      'artist': artist,
      'duration': durationSec.toString(),
      if (album != null && album.isNotEmpty) 'album': album,
    });
    final resp = await _http.get(uri).timeout(const Duration(seconds: 10));
    if (resp.statusCode == 404 || resp.statusCode < 200 || resp.statusCode >= 300) {
      return const [];
    }
    final json = jsonDecode(resp.body) as Map<String, dynamic>;
    final data = json['data'] as Map<String, dynamic>?;
    if (data == null) return const [];

    final format = data['format'] as String?;
    final text = data['lyrics'] as String?;
    if (format == null || text == null || text.trim().isEmpty) return const [];

    final submitter = data['submitter']?['displayName'] as String?;
    final durMs = durationSec * 1000;

    switch (format) {
      case 'ttml':
        final parsed = parseTtml(text, durMs);
        if (parsed.lines.isEmpty) return const [];
        final provider = parsed.wordSynced
            ? LyricsProvider.unisonRich
            : LyricsProvider.unisonSynced;
        return [
          LyricsDto(
            lines: parsed.lines,
            sync: deriveSyncType(parsed.lines),
            provider: provider,
            language: parsed.language,
            songwriters: parsed.songwriters,
            unisonSubmitter: submitter,
          ),
        ];
      case 'lrc':
        final lines = insertInstrumentals(parseLrc(text, durMs), durMs);
        if (lines.isEmpty) return const [];
        final sync = deriveSyncType(lines);
        final provider = (data['syncType'] == 'richsync' || sync == LyricsSyncType.word)
            ? LyricsProvider.unisonWord
            : LyricsProvider.unisonSynced;
        return [
          LyricsDto(
            lines: lines,
            sync: sync,
            provider: provider,
            language: data['language'] as String?,
            unisonSubmitter: submitter,
          ),
        ];
      case 'plain':
        final lines = parsePlain(text);
        if (lines.isEmpty) return const [];
        return [
          LyricsDto(
            lines: lines,
            sync: LyricsSyncType.none,
            provider: LyricsProvider.unisonPlain,
            unisonSubmitter: submitter,
          ),
        ];
      default:
        return const [];
    }
  }

  Future<List<LyricsDto>> _fetchLrcLib({
    required String bareSong,
    required String mainArtist,
    required int durationSec,
  }) async {
    if (bareSong.isEmpty || mainArtist.isEmpty) return const [];
    final uri = Uri.parse(lrclibSearch).replace(queryParameters: {
      'track_name': bareSong,
      'artist_name': mainArtist,
    });
    final resp = await _http.get(
      uri,
      headers: const {'User-Agent': 'apple_ytm/1.0 (https://github.com/grapedjuice/ytm-rs)'},
    ).timeout(const Duration(seconds: 10));
    if (resp.statusCode < 200 || resp.statusCode >= 300) return const [];

    final hits = (jsonDecode(resp.body) as List<dynamic>).whereType<Map<String, dynamic>>();
    final durMs = durationSec * 1000;

    Map<String, dynamic>? best;
    int bestDiff = 1 << 30;
    bool bestHasSynced = false;

    for (final h in hits) {
      if (h['instrumental'] == true) continue;
      final d = ((h['duration'] as num?)?.toDouble() ?? 0.0) * 1000.0;
      final diff = durMs > 0 ? (d.round() - durMs).abs() : 0;
      if (durMs > 0 && diff > 3000) continue;

      final hasSynced = ((h['syncedLyrics'] as String?) ?? '').trim().isNotEmpty;
      final better = best == null ||
          (hasSynced && !bestHasSynced) ||
          (hasSynced == bestHasSynced && diff < bestDiff);
      if (better) {
        best = h;
        bestDiff = diff;
        bestHasSynced = hasSynced;
      }
    }

    if (best == null) return const [];
    final out = <LyricsDto>[];
    final synced = (best['syncedLyrics'] as String?)?.trim() ?? '';
    final plain = (best['plainLyrics'] as String?)?.trim() ?? '';
    final targetMs = durMs > 0
        ? durMs
        : (((best['duration'] as num?)?.toDouble() ?? 0.0) * 1000).round();

    if (synced.isNotEmpty) {
      final lines = insertInstrumentals(parseLrc(synced, targetMs), targetMs);
      if (lines.isNotEmpty) {
        out.add(LyricsDto(
          lines: lines,
          sync: deriveSyncType(lines),
          provider: LyricsProvider.lrclibSynced,
        ));
      }
    }
    if (plain.isNotEmpty) {
      final lines = parsePlain(plain);
      if (lines.isNotEmpty) {
        out.add(LyricsDto(
          lines: lines,
          sync: LyricsSyncType.none,
          provider: LyricsProvider.lrclibPlain,
        ));
      }
    }
    return out;
  }

  Future<List<LyricsDto>> _fetchYoutubePlain(String videoId) async {
    final text = await _ytm.fetchYoutubeLyrics(videoId);
    if (text == null || text.isEmpty) return const [];
    final lines = parsePlain(text);
    if (lines.isEmpty) return const [];
    return [
      LyricsDto(
        lines: lines,
        sync: LyricsSyncType.none,
        provider: LyricsProvider.youtubePlain,
      ),
    ];
  }

  // ------------------------------------------------------------------ Translation

  Future<LyricsExtrasDto?> translateLines(
    List<String> lines, {
    String? sourceLang,
    String targetLang = 'es',
  }) async {
    final uniq = <String>[];
    for (final l in lines) {
      final t = l.trim();
      if (t.isNotEmpty && t != '♪' && !uniq.contains(t)) {
        uniq.add(t);
      }
    }
    if (uniq.isEmpty) return null;

    final trans = List<String?>.filled(uniq.length, null);
    final roman = List<String?>.filled(uniq.length, null);

    // 1. Try Unison translate (returns both translation & romanization)
    try {
      final body = <String, dynamic>{
        'lines': uniq,
        'to': targetLang,
        'from': ?sourceLang,
      };
      final resp = await _http
          .post(
            Uri.parse(unisonTranslate),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final v = jsonDecode(resp.body) as Map<String, dynamic>;
        final rows = v['lines'] as List<dynamic>?;
        if (rows != null && rows.length == uniq.length) {
          for (var i = 0; i < rows.length; i++) {
            final row = rows[i] as Map<String, dynamic>;
            final t = (row['translation'] as String?)?.trim();
            final r = (row['romanization'] as String?)?.trim();
            if (t != null && t.isNotEmpty && t.toLowerCase() != uniq[i].toLowerCase()) {
              trans[i] = t;
            }
            if (r != null && r.isNotEmpty && r.toLowerCase() != uniq[i].toLowerCase()) {
              roman[i] = r;
            }
          }
        }
      }
    } catch (_) {}

    // 2. Fallback to Google Translate keyless gtx endpoint for missing lines
    final missingIdx = [
      for (var i = 0; i < uniq.length; i++)
        if (trans[i] == null) i,
    ];
    if (missingIdx.isNotEmpty) {
      try {
        const sep = '\n\n;\n\n';
        final joined = missingIdx.map((i) => uniq[i]).join(sep);
        final gResp = await _googleTranslate(joined, targetLang);
        if (gResp != null) {
          var parts = gResp.split(sep);
          if (parts.length != missingIdx.length) {
            parts = gResp.split('\n').where((s) => s.trim().isNotEmpty).toList();
          }
          for (var k = 0; k < math.min(parts.length, missingIdx.length); k++) {
            final t = parts[k].trim();
            if (t.isNotEmpty && t.toLowerCase() != uniq[missingIdx[k]].toLowerCase()) {
              trans[missingIdx[k]] = t;
            }
          }
        }
      } catch (_) {}
    }

    String? pick(List<String?> table, String line) {
      final idx = uniq.indexOf(line.trim());
      return idx >= 0 ? table[idx] : null;
    }

    return LyricsExtrasDto(
      romanized: lines.map((l) => pick(roman, l)).toList(),
      translated: lines.map((l) => pick(trans, l)).toList(),
    );
  }

  Future<String?> _googleTranslate(String text, String targetLang) async {
    for (final (url, client) in _googleEndpoints) {
      try {
        final uri = Uri.parse(url).replace(queryParameters: {
          'client': client,
          'sl': 'auto',
          'tl': targetLang,
          'dt': 't',
        });
        final resp = await _http
            .post(uri, body: {'q': text})
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode >= 200 && resp.statusCode < 300) {
          final arr = jsonDecode(resp.body) as List<dynamic>;
          final segments = arr[0] as List<dynamic>;
          return segments.map((s) => (s as List<dynamic>)[0]?.toString() ?? '').join();
        }
      } catch (_) {}
    }
    return null;
  }

  // ------------------------------------------------------------------ Parsers

  static LyricsSyncType deriveSyncType(List<LyricLineDto> lines) {
    if (lines.any((l) => !l.instrumental && l.parts.any((p) => p.durMs != 0))) {
      return LyricsSyncType.word;
    }
    if (lines.every((l) => l.startMs == 0)) {
      return LyricsSyncType.none;
    }
    return LyricsSyncType.line;
  }

  static List<LyricLineDto> parsePlain(String text) {
    return text
        .split('\n')
        .map((s) => LyricLineDto(startMs: 0, durMs: 0, text: s.trimRight()))
        .toList();
  }

  /// Parses standard LRC and Enhanced LRC (`<mm:ss.xx>` word stamps + `[bg: ...]`).
  static List<LyricLineDto> parseLrc(String text, int songMs) {
    final lines = <LyricLineDto>[];
    var offsetMs = 0;

    final lineStampRe = RegExp(r'\[(\d+:\d+(?:\.\d+)?)\]');
    final wordStampRe = RegExp(r'<(\d+:\d+(?:\.\d+)?)>');

    for (final raw in text.split('\n')) {
      final a = raw.trim();
      if (a.isEmpty) continue;

      final offMatch = RegExp(r'^\[offset:([+-]?[\d.]+)\]$').firstMatch(a);
      if (offMatch != null) {
        offsetMs = ((double.tryParse(offMatch.group(1)!) ?? 0.0) * 1000).round();
        continue;
      }

      final stamps = lineStampRe.allMatches(a).toList();
      if (stamps.isEmpty) continue;

      final times = stamps.map((m) => parseTimeMs(m.group(1)!)).toList();
      final startMs = times.reduce(math.min);
      final maxMs = times.reduce(math.max);
      final body = a.replaceAll(lineStampRe, '').trim();

      String mainText = body;
      String? bgText;
      final bgIdx = body.lastIndexOf('[bg:');
      if (bgIdx >= 0 && body.trimRight().endsWith(']')) {
        mainText = body.substring(0, bgIdx).trimRight();
        final trimmed = body.substring(bgIdx + 4).trimRight();
        bgText = trimmed.substring(0, trimmed.length - 1);
      }

      final parts = <LyricPartDto>[];
      final textBuf = StringBuffer();

      void walkSegment(String src, bool isBg) {
        final matches = wordStampRe.allMatches(src).toList();
        if (matches.isEmpty) {
          if (!isBg) textBuf.write(src);
          return;
        }
        int cursor = 0;
        for (final m in matches) {
          final before = src.substring(cursor, m.start);
          if (before.isNotEmpty) {
            if (!isBg) textBuf.write(before);
            if (parts.isNotEmpty) {
              final prev = parts.removeLast();
              parts.add(LyricPartDto(
                startMs: prev.startMs,
                durMs: prev.durMs,
                text: prev.text + before,
                isBackground: prev.isBackground,
              ));
            }
          }
          final t = parseTimeMs(m.group(1)!);
          if (parts.isNotEmpty) {
            final prev = parts.removeLast();
            parts.add(LyricPartDto(
              startMs: prev.startMs,
              durMs: math.max(0, t - prev.startMs),
              text: prev.text,
              isBackground: prev.isBackground,
            ));
          }
          parts.add(LyricPartDto(startMs: t, durMs: 0, text: '', isBackground: isBg));
          cursor = m.end;
        }
        final tail = src.substring(cursor);
        if (tail.isNotEmpty) {
          if (!isBg) textBuf.write(tail);
          if (parts.isNotEmpty) {
            final prev = parts.removeLast();
            parts.add(LyricPartDto(
              startMs: prev.startMs,
              durMs: prev.durMs,
              text: prev.text + tail,
              isBackground: prev.isBackground,
            ));
          }
        }
      }

      walkSegment(mainText, false);
      if (bgText != null) walkSegment(bgText, true);

      lines.add(LyricLineDto(
        startMs: startMs,
        durMs: maxMs - startMs,
        text: textBuf.toString().trim(),
        parts: parts,
      ));
    }

    // Fill missing line/part durations
    for (var i = 0; i < lines.length; i++) {
      final cur = lines[i];
      final nextStart = i + 1 < lines.length ? lines[i + 1].startMs : songMs;
      var dur = cur.durMs;
      if (dur <= 0 && nextStart > cur.startMs) {
        dur = nextStart - cur.startMs;
      }
      final fixedParts = List<LyricPartDto>.from(cur.parts);
      if (fixedParts.isNotEmpty && fixedParts.last.durMs <= 0 && nextStart > fixedParts.last.startMs) {
        final last = fixedParts.removeLast();
        fixedParts.add(LyricPartDto(
          startMs: last.startMs,
          durMs: nextStart - last.startMs,
          text: last.text,
          isBackground: last.isBackground,
        ));
      }
      lines[i] = cur.copyWith(
        startMs: cur.startMs - offsetMs,
        durMs: math.max(0, dur),
        parts: fixedParts
            .map((p) => LyricPartDto(
                  startMs: p.startMs - offsetMs,
                  durMs: p.durMs,
                  text: p.text,
                  isBackground: p.isBackground,
                ))
            .toList(),
      );
    }

    return lines;
  }

  /// Parses Apple Music-style TTML (word/syllable spans, agents, background vocals, translations).
  static ({
    List<LyricLineDto> lines,
    bool wordSynced,
    String? language,
    List<String> songwriters,
  }) parseTtml(String text, int songMs) {
    try {
      final doc = XmlDocument.parse(text.replaceAll(r'\"', '"'));
      final tt = doc.rootElement;
      if (tt.name.local != 'tt') {
        return (lines: const [], wordSynced: false, language: null, songwriters: const []);
      }

      final body = tt.childElements.where((e) => e.name.local == 'body').firstOrNull;
      final lang = _attr(tt, 'lang') ?? (body != null ? _attr(body, 'lang') : null);
      if (body == null) {
        return (lines: const [], wordSynced: false, language: lang, songwriters: const []);
      }

      // Agents map (person/character -> v1, v2..., others -> v1000)
      final agents = <String, String>{};
      final head = tt.childElements.where((e) => e.name.local == 'head').firstOrNull;
      final meta = head?.childElements.where((e) => e.name.local == 'metadata').firstOrNull;
      if (meta != null) {
        var personIdx = 0;
        for (final a in meta.childElements.where((e) => e.name.local == 'agent')) {
          final id = _attr(a, 'id');
          if (id == null) continue;
          final kind = _attr(a, 'type') ?? '';
          if (kind == 'person' || kind == 'character') {
            personIdx++;
            agents[id] = 'v$personIdx';
          } else {
            agents[id] = 'v1000';
          }
        }
      }

      final lines = <LyricLineDto>[];
      var wordSynced = false;
      final keyToIdx = <String, List<int>>{};

      for (final div in body.childElements.where((e) => e.name.local == 'div')) {
        for (final p in div.childElements.where((e) => e.name.local == 'p')) {
          final beginAttr = _attr(p, 'begin');
          if (beginAttr == null) continue;
          final startMs = parseTimeMs(beginAttr);
          final endAttr = _attr(p, 'end');
          final endMs = endAttr != null ? parseTimeMs(endAttr) : startMs;

          final (parts, lineText, timed) = _parseTtmlParts(p, startMs);
          wordSynced |= timed;
          final rawAgent = _attr(p, 'agent');
          final agent = rawAgent != null ? (agents[rawAgent] ?? rawAgent) : null;
          final key = _attr(p, 'key');
          if (key != null) {
            keyToIdx.putIfAbsent(key, () => []).add(lines.length);
          }

          lines.add(LyricLineDto(
            startMs: startMs,
            durMs: endMs - startMs,
            text: lineText.trim(),
            parts: parts,
            agent: agent,
          ));
        }
      }

      final songwriters = <String>[];
      if (meta != null) {
        for (final sw in meta.descendants.whereType<XmlElement>().where((e) => e.name.local == 'songwriter')) {
          final name = sw.innerText.trim();
          if (name.isNotEmpty && !songwriters.contains(name)) {
            songwriters.add(name);
          }
        }
      }

      final bodyDurAttr = _attr(body, 'dur');
      final totalMs = bodyDurAttr != null ? parseTimeMs(bodyDurAttr) : songMs;
      return (
        lines: insertInstrumentals(lines, totalMs),
        wordSynced: wordSynced,
        language: lang,
        songwriters: songwriters,
      );
    } catch (_) {
      return (lines: const [], wordSynced: false, language: null, songwriters: const []);
    }
  }

  static (List<LyricPartDto>, String, bool) _parseTtmlParts(
    XmlElement node,
    int lineStart,
  ) {
    final parts = <LyricPartDto>[];
    final buf = StringBuffer();
    var timed = false;

    void visit(XmlNode child, bool isBg) {
      if (child is XmlText) {
        final raw = child.value;
        if (raw.isEmpty) return;
        // Skip pretty-printed XML newline indentation between spans.
        if (raw.contains('\n') && raw.trim().isEmpty) return;
        final t = raw;
        buf.write(t);
        final start = parts.isNotEmpty ? parts.last.endMs : lineStart;
        parts.add(LyricPartDto(startMs: start, durMs: 0, text: t, isBackground: isBg));
      } else if (child is XmlElement && child.name.local == 'span') {
        if (_attr(child, 'role') == 'x-bg') {
          for (final sub in child.children) {
            visit(sub, true);
          }
          return;
        }
        final txt = child.innerText;
        if (txt.isEmpty) return;
        final b = parseTimeMs(_attr(child, 'begin') ?? '');
        final e = parseTimeMs(_attr(child, 'end') ?? '');
        parts.add(LyricPartDto(
          startMs: b,
          durMs: math.max(0, e - b),
          text: txt,
          isBackground: isBg,
        ));
        buf.write(txt);
        timed = true;
      }
    }

    for (final c in node.children) {
      visit(c, false);
    }
    if (!timed) parts.clear();
    return (parts, buf.toString(), timed);
  }

  /// Inserts instrumental break lines whenever gaps exceed 5 seconds.
  static List<LyricLineDto> insertInstrumentals(
    List<LyricLineDto> input,
    int songMs,
  ) {
    if (input.isEmpty) return input;
    final lines = List<LyricLineDto>.from(input);
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].durMs < 0) {
        final until = i + 1 < lines.length ? lines[i + 1].startMs : songMs;
        lines[i] = lines[i].copyWith(durMs: math.max(0, until - lines[i].startMs));
      }
    }

    final out = <LyricLineDto>[];
    if (lines.first.startMs > instrumentalGapMs) {
      out.add(LyricLineDto(
        startMs: 0,
        durMs: lines.first.startMs,
        text: '',
        instrumental: true,
      ));
    }

    var lastEnd = 0;
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (l.endMs > lastEnd) lastEnd = l.endMs;
      out.add(l);
      if (i + 1 < lines.length) {
        final gap = lines[i + 1].startMs - l.endMs;
        if (gap > instrumentalGapMs) {
          out.add(LyricLineDto(
            startMs: l.endMs,
            durMs: gap,
            text: '',
            instrumental: true,
          ));
        }
      }
    }

    if (songMs > 0 && songMs - lastEnd > instrumentalGapMs) {
      out.add(LyricLineDto(
        startMs: lastEnd,
        durMs: songMs - lastEnd,
        text: '',
        instrumental: true,
      ));
    }
    return out;
  }

  /// Exports lyrics as LRC `[mm:ss.xx]` with optional [shiftMs].
  static String toLrc(LyricsDto lyrics, {int shiftMs = 0}) {
    if (lyrics.sync == LyricsSyncType.none) {
      return lyrics.lines
          .where((l) => !l.instrumental)
          .map((l) => l.text.trim())
          .join('\n')
          .trim();
    }
    String stamp(int ms) {
      final cs = math.max(0, ms + shiftMs) ~/ 10;
      final m = (cs ~/ 6000).toString().padLeft(2, '0');
      final s = ((cs ~/ 100) % 60).toString().padLeft(2, '0');
      final c = (cs % 100).toString().padLeft(2, '0');
      return '[$m:$s.$c]';
    }

    final out = <String>[];
    for (final line in lyrics.lines) {
      if (line.instrumental || line.text.trim().isEmpty) {
        out.add(stamp(line.startMs));
      } else {
        out.add('${stamp(line.startMs)}${line.text.trim()}');
      }
    }
    return out.join('\n');
  }

  /// Parses TTML/LRC timestamp (`1.5s`, `250ms`, `mm:ss.xx`, `h:mm:ss.fff`) -> ms.
  static int parseTimeMs(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 0;
    const suffixes = [
      ('ms', 1.0),
      ('h', 3600000.0),
      ('m', 60000.0),
      ('s', 1000.0),
    ];
    for (final (suf, mul) in suffixes) {
      if (t.endsWith(suf)) {
        final numPart = t.substring(0, t.length - suf.length);
        final v = double.tryParse(numPart);
        if (v != null) return (v * mul).round();
      }
    }
    final parts = t.split(':').map((p) => double.tryParse(p) ?? 0.0).toList();
    return switch (parts.length) {
      1 => (parts[0] * 1000).round(),
      2 => (parts[0].truncate() * 60000 + parts[1] * 1000).round(),
      3 => (parts[0].truncate() * 3600000 +
              parts[1].truncate() * 60000 +
              parts[2] * 1000)
          .round(),
      _ => 0,
    };
  }

  static String? _attr(XmlElement e, String localName) {
    for (final a in e.attributes) {
      if (a.name.local == localName) return a.value;
    }
    return null;
  }
}

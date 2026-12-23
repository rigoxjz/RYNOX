import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Joins a YouTube DASH video-only MP4 and an audio-only M4A (both
/// fragmented: `moov` + `moof`/`mdat` pairs) into one regular MP4.
///
/// The output is a plain, non-fragmented file with full sample tables and
/// `moov` at the front, so every player (ExoPlayer, AVPlayer, mpv) can seek
/// in it. Sample data is copied as-is (no re-encoding): it only takes as long
/// as reading and writing the two files.
class Mp4Muxer {
  static const int _copyBlock = 1024 * 1024;

  /// Writes `<video + audio>` to [outPath]. Throws [FormatException] when
  /// either input is not a single-track fragmented MP4.
  static Future<void> mux({
    required String videoPath,
    required String audioPath,
    required String outPath,
  }) async {
    final video = await _Source.open(videoPath);
    final audio = await _Source.open(audioPath);
    try {
      final vTrack = await video.readTrack();
      final aTrack = await audio.readTrack();
      if (vTrack.chunks.isEmpty || aTrack.chunks.isEmpty) {
        throw const FormatException('MP4 sin muestras');
      }
      await _write(outPath, video, vTrack, audio, aTrack);
    } finally {
      await video.close();
      await audio.close();
    }
  }

  static Future<void> _write(
    String outPath,
    _Source vSrc,
    _Track v,
    _Source aSrc,
    _Track a,
  ) async {
    // The video's movie timescale becomes the output's.
    final movieScale = v.movieTimescale;
    final vMovieDur = _rescale(v.mediaDuration, v.mediaTimescale, movieScale);
    final aMovieDur = _rescale(a.mediaDuration, a.mediaTimescale, movieScale);

    // Interleave the chunks by time so a player reading front to back gets
    // audio and video together.
    final order = <_Chunk>[...v.chunks, ...a.chunks];
    for (final c in v.chunks) {
      c.track = 0;
    }
    for (final c in a.chunks) {
      c.track = 1;
    }
    order.sort((x, y) {
      final tx =
          x.startTime / (x.track == 0 ? v.mediaTimescale : a.mediaTimescale);
      final ty =
          y.startTime / (y.track == 0 ? v.mediaTimescale : a.mediaTimescale);
      final cmp = tx.compareTo(ty);
      return cmp != 0 ? cmp : x.track.compareTo(y.track);
    });

    final ftyp = _box('ftyp', (b) {
      b.addAscii('isom');
      b.u32(0x200);
      for (final brand in const ['isom', 'iso2', 'avc1', 'mp41']) {
        b.addAscii(brand);
      }
    });

    // co64 entries are fixed size, so moov's size doesn't depend on the
    // offsets: build it once with zeros to measure, then for real.
    Uint8List buildMoov() => _box('moov', (b) {
      b.add(_patchMvhd(v.mvhd, max(vMovieDur, aMovieDur), nextTrackId: 3));
      b.add(
        _rebuildTrak(
          v,
          trackId: 1,
          movieScale: movieScale,
          movieDuration: vMovieDur,
        ),
      );
      b.add(
        _rebuildTrak(
          a,
          trackId: 2,
          movieScale: movieScale,
          movieDuration: aMovieDur,
        ),
      );
    });

    final mdatHeader = 16; // 64-bit size
    final dataStart = ftyp.length + buildMoov().length + mdatHeader;
    var cursor = dataStart;
    var payload = 0;
    for (final c in order) {
      c.outOffset = cursor;
      cursor += c.byteLength;
      payload += c.byteLength;
    }
    final moov = buildMoov();

    final out = await File(outPath).open(mode: FileMode.write);
    try {
      await out.writeFrom(ftyp);
      await out.writeFrom(moov);
      final mdat = _Writer()
        ..u32(1)
        ..addAscii('mdat')
        ..u64(mdatHeader + payload);
      await out.writeFrom(mdat.bytes());
      for (final c in order) {
        final src = c.track == 0 ? vSrc : aSrc;
        await src.copyRange(c.fileOffset, c.byteLength, out);
      }
    } finally {
      await out.close();
    }
  }

  static int max(int a, int b) => a > b ? a : b;

  static int _rescale(int value, int from, int to) =>
      from == to ? value : (value * to / from).round();

  static Uint8List _patchMvhd(
    Uint8List mvhd,
    int duration, {
    required int nextTrackId,
  }) {
    final out = Uint8List.fromList(mvhd);
    final bd = ByteData.sublistView(out);
    final version = out[8];
    if (version == 1) {
      bd.setUint64(8 + 4 + 8 + 8 + 4, duration);
    } else {
      bd.setUint32(8 + 4 + 4 + 4 + 4, math.min(duration, 0xFFFFFFFF));
    }
    bd.setUint32(out.length - 4, nextTrackId);
    return out;
  }

  /// trak with the new track ID, real durations and a full sample table.
  static Uint8List _rebuildTrak(
    _Track t, {
    required int trackId,
    required int movieScale,
    required int movieDuration,
  }) {
    Uint8List walk(Uint8List box) {
      final type = String.fromCharCodes(box.sublist(4, 8));
      switch (type) {
        case 'trak':
        case 'mdia':
        case 'minf':
        case 'edts':
          return _box(type, (b) {
            for (final child in _children(box, 8)) {
              b.add(walk(child));
            }
          });
        case 'tkhd':
          final out = Uint8List.fromList(box);
          final bd = ByteData.sublistView(out);
          if (out[8] == 1) {
            bd.setUint32(8 + 4 + 8 + 8, trackId);
            bd.setUint64(8 + 4 + 8 + 8 + 4 + 4, movieDuration);
          } else {
            bd.setUint32(8 + 4 + 4 + 4, trackId);
            bd.setUint32(8 + 4 + 4 + 4 + 4 + 4, movieDuration);
          }
          return out;
        case 'mdhd':
          final out = Uint8List.fromList(box);
          final bd = ByteData.sublistView(out);
          if (out[8] == 1) {
            bd.setUint64(8 + 4 + 8 + 8 + 4, t.mediaDuration);
          } else {
            bd.setUint32(
              8 + 4 + 4 + 4 + 4,
              math.min(t.mediaDuration, 0xFFFFFFFF),
            );
          }
          return out;
        case 'elst':
          return _patchElst(box, t.movieTimescale, movieScale, movieDuration);
        case 'stbl':
          return _buildStbl(t, _child(box, 'stsd')!);
        default:
          return box;
      }
    }

    return walk(t.trak);
  }

  /// Keeps the edit list (e.g. the video's B-frame delay) in the output's
  /// movie timescale; a zero length means "the whole track".
  static Uint8List _patchElst(
    Uint8List box,
    int fromScale,
    int toScale,
    int movieDuration,
  ) {
    final src = ByteData.sublistView(box);
    final version = box[8];
    final count = src.getUint32(12);
    return _box('elst', (b) {
      b.u8(version);
      b.u24(0);
      b.u32(count);
      var p = 16;
      for (var i = 0; i < count; i++) {
        int segDur, mediaTime;
        if (version == 1) {
          segDur = src.getUint64(p);
          mediaTime = src.getInt64(p + 8);
          p += 16;
        } else {
          segDur = src.getUint32(p);
          mediaTime = src.getInt32(p + 4);
          p += 8;
        }
        final rate = src.getUint32(p);
        p += 4;
        segDur = segDur == 0
            ? movieDuration
            : math.min(_rescale(segDur, fromScale, toScale), movieDuration);
        if (version == 1) {
          b.u64(segDur);
          b.i64(mediaTime);
        } else {
          b.u32(segDur);
          b.i32(mediaTime);
        }
        b.u32(rate);
      }
    });
  }

  static Uint8List _buildStbl(_Track t, Uint8List stsd) {
    final sizes = <int>[];
    final durations = <int>[];
    final ctts = <int>[];
    final sync = <int>[];
    var allSync = true;
    for (final c in t.chunks) {
      for (var i = 0; i < c.sizes.length; i++) {
        sizes.add(c.sizes[i]);
        durations.add(c.durations[i]);
        ctts.add(c.cts[i]);
        if (c.sync[i]) {
          sync.add(sizes.length);
        } else {
          allSync = false;
        }
      }
    }

    return _box('stbl', (b) {
      b.add(stsd);

      b.add(
        _box('stts', (s) {
          final runs = _runs(durations);
          s.u32(0);
          s.u32(runs.length);
          for (final (count, value) in runs) {
            s.u32(count);
            s.u32(value);
          }
        }),
      );

      if (ctts.any((c) => c != 0)) {
        final negative = ctts.any((c) => c < 0);
        b.add(
          _box('ctts', (s) {
            final runs = _runs(ctts);
            s.u8(negative ? 1 : 0);
            s.u24(0);
            s.u32(runs.length);
            for (final (count, value) in runs) {
              s.u32(count);
              s.i32(value);
            }
          }),
        );
      }

      if (!allSync) {
        b.add(
          _box('stss', (s) {
            s.u32(0);
            s.u32(sync.length);
            sync.forEach(s.u32);
          }),
        );
      }

      b.add(
        _box('stsc', (s) {
          final perChunk = [for (final c in t.chunks) c.sizes.length];
          final entries = <(int, int)>[];
          for (var i = 0; i < perChunk.length; i++) {
            if (entries.isEmpty || entries.last.$2 != perChunk[i]) {
              entries.add((i + 1, perChunk[i]));
            }
          }
          s.u32(0);
          s.u32(entries.length);
          for (final (first, count) in entries) {
            s.u32(first);
            s.u32(count);
            s.u32(1); // sample description index
          }
        }),
      );

      b.add(
        _box('stsz', (s) {
          s.u32(0);
          final uniform = sizes.every((x) => x == sizes.first);
          s.u32(uniform ? sizes.first : 0);
          s.u32(sizes.length);
          if (!uniform) sizes.forEach(s.u32);
        }),
      );

      b.add(
        _box('co64', (s) {
          s.u32(0);
          s.u32(t.chunks.length);
          for (final c in t.chunks) {
            s.u64(c.outOffset);
          }
        }),
      );
    });
  }

  static List<(int, int)> _runs(List<int> values) {
    final runs = <(int, int)>[];
    for (final v in values) {
      if (runs.isNotEmpty && runs.last.$2 == v) {
        runs[runs.length - 1] = (runs.last.$1 + 1, v);
      } else {
        runs.add((1, v));
      }
    }
    return runs;
  }

  static Uint8List _box(String type, void Function(_Writer b) body) {
    final w = _Writer();
    body(w);
    final content = w.bytes();
    return (_Writer()
          ..u32(content.length + 8)
          ..addAscii(type)
          ..add(content))
        .bytes();
  }

  /// Child boxes of [box], whose children start at [start].
  static List<Uint8List> _children(Uint8List box, int start) {
    final out = <Uint8List>[];
    final bd = ByteData.sublistView(box);
    var p = start;
    while (p + 8 <= box.length) {
      var size = bd.getUint32(p);
      if (size == 1) size = bd.getUint64(p + 8);
      if (size == 0) size = box.length - p;
      if (size < 8 || p + size > box.length) break;
      out.add(Uint8List.sublistView(box, p, p + size));
      p += size;
    }
    return out;
  }

  static Uint8List? _child(Uint8List box, String type) {
    for (final c in _children(box, 8)) {
      if (String.fromCharCodes(c.sublist(4, 8)) == type) return c;
    }
    return null;
  }

  static Uint8List? _find(Uint8List box, List<String> path) {
    Uint8List? cur = box;
    for (final type in path) {
      cur = _child(cur!, type);
      if (cur == null) return null;
    }
    return cur;
  }
}

/// One run of samples copied as a whole: the samples of one `trun`.
class _Chunk {
  final int fileOffset;
  final int startTime;
  final List<int> sizes;
  final List<int> durations;
  final List<int> cts;
  final List<bool> sync;
  int track = 0;
  int outOffset = 0;

  _Chunk({
    required this.fileOffset,
    required this.startTime,
    required this.sizes,
    required this.durations,
    required this.cts,
    required this.sync,
  });

  int get byteLength => sizes.fold(0, (a, b) => a + b);
}

class _Track {
  final Uint8List mvhd;
  final Uint8List trak;
  final int movieTimescale;
  final int mediaTimescale;
  final List<_Chunk> chunks;

  _Track({
    required this.mvhd,
    required this.trak,
    required this.movieTimescale,
    required this.mediaTimescale,
    required this.chunks,
  });

  int get mediaDuration {
    var total = 0;
    for (final c in chunks) {
      for (final d in c.durations) {
        total += d;
      }
    }
    return total;
  }
}

class _Source {
  final RandomAccessFile _file;
  final int _length;

  _Source._(this._file, this._length);

  static Future<_Source> open(String path) async {
    final f = await File(path).open();
    return _Source._(f, await f.length());
  }

  Future<void> close() => _file.close();

  Future<Uint8List> _read(int offset, int length) async {
    await _file.setPosition(offset);
    final bytes = await _file.read(length);
    if (bytes.length != length) {
      throw const FormatException('MP4 truncado');
    }
    return bytes;
  }

  Future<void> copyRange(int offset, int length, RandomAccessFile out) async {
    var done = 0;
    while (done < length) {
      final n = math.min(Mp4Muxer._copyBlock, length - done);
      await out.writeFrom(await _read(offset + done, n));
      done += n;
    }
  }

  /// Walks the top-level boxes: the init segment's `moov`, then every
  /// `moof` (only its header is read; `mdat` payloads stay on disk).
  Future<_Track> readTrack() async {
    Uint8List? moov;
    final chunks = <_Chunk>[];
    var defaults = const _TrexDefaults(0, 0, 0);
    var pos = 0;
    while (pos + 8 <= _length) {
      final head = ByteData.sublistView(
        await _read(pos, math.min(16, _length - pos)),
      );
      var size = head.getUint32(0);
      final type = String.fromCharCodes([
        head.getUint8(4),
        head.getUint8(5),
        head.getUint8(6),
        head.getUint8(7),
      ]);
      if (size == 1) size = head.getUint64(8);
      if (size == 0) size = _length - pos;
      if (size < 8 || pos + size > _length) break;

      if (type == 'moov') {
        moov = await _read(pos, size);
        final trex = Mp4Muxer._find(moov, const ['mvex', 'trex']);
        if (trex != null) {
          final bd = ByteData.sublistView(trex);
          defaults = _TrexDefaults(
            bd.getUint32(20),
            bd.getUint32(24),
            bd.getUint32(28),
          );
        }
      } else if (type == 'moof') {
        final moof = await _read(pos, size);
        chunks.addAll(_parseMoof(moof, pos, defaults));
      }
      pos += size;
    }

    if (moov == null) throw const FormatException('MP4 sin moov');
    final mvhd = Mp4Muxer._child(moov, 'mvhd');
    final traks = Mp4Muxer._children(
      moov,
      8,
    ).where((b) => String.fromCharCodes(b.sublist(4, 8)) == 'trak').toList();
    if (mvhd == null || traks.length != 1) {
      throw const FormatException('Se esperaba una sola pista');
    }
    final mdhd = Mp4Muxer._find(traks.first, const ['mdia', 'mdhd']);
    if (mdhd == null) throw const FormatException('MP4 sin mdhd');

    int timescaleOf(Uint8List fullBox) {
      final bd = ByteData.sublistView(fullBox);
      return fullBox[8] == 1
          ? bd.getUint32(8 + 4 + 16)
          : bd.getUint32(8 + 4 + 8);
    }

    return _Track(
      mvhd: mvhd,
      trak: traks.first,
      movieTimescale: timescaleOf(mvhd),
      mediaTimescale: timescaleOf(mdhd),
      chunks: chunks,
    );
  }

  List<_Chunk> _parseMoof(Uint8List moof, int moofPos, _TrexDefaults trex) {
    final out = <_Chunk>[];
    for (final traf in Mp4Muxer._children(moof, 8)) {
      if (String.fromCharCodes(traf.sublist(4, 8)) != 'traf') continue;
      final tfhd = Mp4Muxer._child(traf, 'tfhd');
      if (tfhd == null) continue;
      final h = ByteData.sublistView(tfhd);
      final tfFlags = h.getUint32(8) & 0xFFFFFF;
      var p = 16; // after track_ID
      var base = moofPos;
      if (tfFlags & 0x1 != 0) {
        base = h.getUint64(p);
        p += 8;
      }
      if (tfFlags & 0x2 != 0) p += 4;
      var defDur = trex.duration;
      var defSize = trex.size;
      var defFlags = trex.flags;
      if (tfFlags & 0x8 != 0) {
        defDur = h.getUint32(p);
        p += 4;
      }
      if (tfFlags & 0x10 != 0) {
        defSize = h.getUint32(p);
        p += 4;
      }
      if (tfFlags & 0x20 != 0) defFlags = h.getUint32(p);

      var decodeTime = 0;
      final tfdt = Mp4Muxer._child(traf, 'tfdt');
      if (tfdt != null) {
        final t = ByteData.sublistView(tfdt);
        decodeTime = tfdt[8] == 1 ? t.getUint64(12) : t.getUint32(12);
      }

      var dataPos = base;
      for (final trun in Mp4Muxer._children(traf, 8)) {
        if (String.fromCharCodes(trun.sublist(4, 8)) != 'trun') continue;
        final r = ByteData.sublistView(trun);
        final version = trun[8];
        final flags = r.getUint32(8) & 0xFFFFFF;
        final count = r.getUint32(12);
        var q = 16;
        if (flags & 0x1 != 0) {
          dataPos = base + r.getInt32(q);
          q += 4;
        }
        int? firstFlags;
        if (flags & 0x4 != 0) {
          firstFlags = r.getUint32(q);
          q += 4;
        }
        final sizes = <int>[];
        final durations = <int>[];
        final cts = <int>[];
        final sync = <bool>[];
        for (var i = 0; i < count; i++) {
          var dur = defDur, size = defSize, sFlags = defFlags, offset = 0;
          if (flags & 0x100 != 0) {
            dur = r.getUint32(q);
            q += 4;
          }
          if (flags & 0x200 != 0) {
            size = r.getUint32(q);
            q += 4;
          }
          if (flags & 0x400 != 0) {
            sFlags = r.getUint32(q);
            q += 4;
          } else if (i == 0 && firstFlags != null) {
            sFlags = firstFlags;
          }
          if (flags & 0x800 != 0) {
            offset = version == 0 ? r.getUint32(q) : r.getInt32(q);
            q += 4;
          }
          sizes.add(size);
          durations.add(dur);
          cts.add(offset);
          // sample_is_non_sync_sample
          sync.add(sFlags & 0x10000 == 0);
        }
        final chunk = _Chunk(
          fileOffset: dataPos,
          startTime: decodeTime,
          sizes: sizes,
          durations: durations,
          cts: cts,
          sync: sync,
        );
        if (sizes.isNotEmpty) out.add(chunk);
        dataPos += chunk.byteLength;
        decodeTime += durations.fold(0, (a, b) => a + b);
      }
    }
    return out;
  }
}

class _TrexDefaults {
  final int duration;
  final int size;
  final int flags;
  const _TrexDefaults(this.duration, this.size, this.flags);
}

class _Writer {
  final BytesBuilder _b = BytesBuilder(copy: false);
  final ByteData _tmp = ByteData(8);

  void add(List<int> bytes) => _b.add(bytes);
  void addAscii(String s) => _b.add(s.codeUnits);
  void u8(int v) => _b.addByte(v & 0xFF);
  void u24(int v) {
    u8(v >> 16);
    u8(v >> 8);
    u8(v);
  }

  void u32(int v) {
    _tmp.setUint32(0, v);
    _b.add(_tmp.buffer.asUint8List(0, 4).toList());
  }

  void i32(int v) {
    _tmp.setInt32(0, v);
    _b.add(_tmp.buffer.asUint8List(0, 4).toList());
  }

  void u64(int v) {
    _tmp.setUint64(0, v);
    _b.add(_tmp.buffer.asUint8List(0, 8).toList());
  }

  void i64(int v) {
    _tmp.setInt64(0, v);
    _b.add(_tmp.buffer.asUint8List(0, 8).toList());
  }

  Uint8List bytes() => _b.toBytes();
}

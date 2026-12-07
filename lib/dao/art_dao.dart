import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../dto/download_dto.dart';
import '../dto/track_dto.dart';

/// Artwork URL utilities and Apple Music-style palette extraction
/// (ported from ytm-rs/src/model.rs & ytm-rs/src/art.rs).
class ArtDao {
  static const int _size = 64;
  static const int _hueBins = 12;
  static const double _vividScore = 0.05;
  static const double _vividShare = 0.015;
  static const double _accentLuma = 90.0;
  static const double _greyscale = 0.05;

  final http.Client _http;
  final Map<String, ArtPaletteDto> _paletteCache = {};

  ArtDao({http.Client? client}) : _http = client ?? http.Client();

  /// Picks the smallest thumbnail at least [minPx] wide, or the largest available.
  static ThumbDto? pickThumb(List<ThumbDto> thumbs, int minPx) {
    if (thumbs.isEmpty) return null;
    ThumbDto? best;
    for (final t in thumbs) {
      if (t.width >= minPx && (best == null || t.width < best.width)) {
        best = t;
      }
    }
    if (best != null) return best;
    return thumbs.reduce((a, b) => a.width >= b.width ? a : b);
  }

  /// Requests a specific square size from Google's image CDN (`=w{px}-h{px}...`).
  static String sizedUrl(String url, int px) {
    if ((url.contains('googleusercontent.com') || url.contains('ggpht.com'))) {
      final i = url.lastIndexOf('=');
      if (i > 0) {
        final opts = url.substring(i + 1);
        final crop = _hasSquareCrop(opts);
        return '${url.substring(0, i)}=w$px-h$px${crop ? '-p' : ''}-l90-rj';
      }
    }
    return url;
  }

  static bool _hasSquareCrop(String opts) {
    final parts = opts.split('-');
    if (!parts.any((p) => p == 'p' || p == 'c')) return false;
    if (parts.any((p) => p.startsWith('s') && int.tryParse(p.substring(1)) != null)) {
      return true;
    }
    int? w;
    int? h;
    for (final p in parts) {
      if (p.startsWith('w')) w ??= int.tryParse(p.substring(1));
      if (p.startsWith('h')) h ??= int.tryParse(p.substring(1));
    }
    return w != null && h != null && w == h;
  }

  /// Downloaded cover of each song, keyed by its artwork URL without the
  /// size options, so any screen showing that artwork can use the file and
  /// it appears without internet. Kept in sync by DownloadController.
  static final Map<String, String> _offlineCovers = {};

  static String _coverKey(String url) {
    var u = url.trim();
    if (u.startsWith('//')) u = 'https:$u';
    if (u.contains('googleusercontent.com') || u.contains('ggpht.com')) {
      final i = u.lastIndexOf('=');
      if (i > 0) u = u.substring(0, i);
    }
    final q = u.indexOf('?');
    if (q > 0) u = u.substring(0, q);
    // i.ytimg.com/vi/<id>/<quality>.jpg: every quality is the same picture.
    final yt = RegExp(r'ytimg\.com/vi(?:_webp)?/([^/]+)/').firstMatch(u);
    if (yt != null) return 'ytimg:${yt.group(1)}';
    return u.replaceFirst(RegExp(r'^https?://'), '');
  }

  /// Replaces the downloaded-cover lookup with [entries] (all downloads of
  /// the active profile). Entries whose file is missing are skipped.
  static void setOfflineCovers(Iterable<DownloadEntryDto> entries) {
    _offlineCovers.clear();
    for (final e in entries) {
      final path = e.coverPath;
      if (path == null || path.isEmpty) continue;
      try {
        if (!File(path).existsSync()) continue;
      } catch (_) {
        continue;
      }
      for (final t in e.track.thumbs) {
        if (t.url.isNotEmpty) _offlineCovers[_coverKey(t.url)] = path;
      }
    }
  }

  /// Local file of a downloaded song whose artwork is [thumbs], if any.
  static String? offlineCoverFor(List<ThumbDto> thumbs) {
    if (_offlineCovers.isEmpty) return null;
    for (final t in thumbs) {
      if (t.url.isEmpty) continue;
      final hit = _offlineCovers[_coverKey(t.url)];
      if (hit != null) return hit;
    }
    return null;
  }

  static String? bestCoverUrl(List<ThumbDto> thumbs, {int px = 544}) {
    final t = pickThumb(thumbs, 120);
    if (t == null || t.url.isEmpty) return null;
    return sizedUrl(t.url, px);
  }

  /// Extracts Apple Music-style accent & backdrop colors from an artwork URL.
  Future<ArtPaletteDto> extractPaletteFromUrl(String? url) async {
    if (url == null || url.isEmpty) return ArtPaletteDto.fallback;
    final smallUrl = sizedUrl(url, 120);
    final cached = _paletteCache[smallUrl];
    if (cached != null) return cached;

    if (url.startsWith('file://')) {
      try {
        final palette = extractPaletteFromBytes(
          await File(Uri.parse(url).toFilePath()).readAsBytes(),
        );
        _paletteCache[smallUrl] = palette;
        return palette;
      } catch (_) {
        return ArtPaletteDto.fallback;
      }
    }

    try {
      final resp = await _http
          .get(Uri.parse(smallUrl))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final palette = extractPaletteFromBytes(resp.bodyBytes);
        _paletteCache[smallUrl] = palette;
        return palette;
      }
    } catch (_) {}
    return ArtPaletteDto.fallback;
  }

  /// Port of ytm-rs/src/art.rs `analyse()` + `readable()` + backdrop tinting.
  ArtPaletteDto extractPaletteFromBytes(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return ArtPaletteDto.fallback;

    // Square crop (trim 4:3 letterbox or 16:9 sides)
    img.Image cropped = decoded;
    final ratio = decoded.height > 0 ? decoded.width / decoded.height : 1.0;
    if (ratio > 1.6) {
      final side = decoded.height;
      cropped = img.copyCrop(
        decoded,
        x: (decoded.width - side) ~/ 2,
        y: 0,
        width: side,
        height: side,
      );
    } else if (ratio > 1.2) {
      final side = (decoded.height * 0.75).round().clamp(1, decoded.width);
      cropped = img.copyCrop(
        decoded,
        x: (decoded.width - side) ~/ 2,
        y: (decoded.height - side) ~/ 2,
        width: side,
        height: side,
      );
    }

    final small = img.copyResize(cropped, width: _size, height: _size);
    double sumR = 0, sumG = 0, sumB = 0, n = 0, chroma = 0, bucketN = 0;
    final bins = List.generate(_hueBins, (_) => List<double>.filled(5, 0.0));

    for (var y = 0; y < small.height; y++) {
      for (var x = 0; x < small.width; x++) {
        final p = small.getPixel(x, y);
        final r = p.r / 255.0;
        final g = p.g / 255.0;
        final b = p.b / 255.0;
        sumR += r;
        sumG += g;
        sumB += b;
        n += 1.0;

        final maxC = math.max(r, math.max(g, b));
        final minC = math.min(r, math.min(g, b));
        chroma += maxC - minC;
        if (maxC <= 0.45) continue;

        final sat = (maxC - minC) / maxC;
        final score = sat * sat * (1.0 - (maxC - 0.75).abs()) * _smoothstep(0.45, 0.6, maxC);
        if (score > _vividScore) {
          final bin = bins[_hueBin(r, g, b, maxC, minC)];
          bin[0] += r * score;
          bin[1] += g * score;
          bin[2] += b * score;
          bin[3] += score;
          bin[4] += 1.0;
          bucketN += 1.0;
        }
      }
    }

    if (n <= 0) return ArtPaletteDto.fallback;
    final meanR = sumR / n;
    final meanG = sumG / n;
    final meanB = sumB / n;
    final rawColour = (chroma / n + (bucketN / n) * 0.35).clamp(0.0, 1.0);
    final colour = _smoothstep(_greyscale, 0.26, rawColour);
    final luma = 0.299 * meanR + 0.587 * meanG + 0.114 * meanB;
    final neutral = luma > 0.6 ? 140.0 : 210.0;

    List<double>? bestGroup;
    for (var i = 0; i < _hueBins; i++) {
      final g = List<double>.filled(5, 0.0);
      for (final d in [_hueBins - 1, 0, 1]) {
        final b = bins[(i + d) % _hueBins];
        for (var c = 0; c < 5; c++) {
          g[c] += b[c];
        }
      }
      if (bins[i][3] * 4.0 >= g[3] && g[4] / n >= _vividShare) {
        if (bestGroup == null || g[3] > bestGroup[3]) {
          bestGroup = g;
        }
      }
    }

    Color rawAccent;
    if (bestGroup != null && bestGroup[3] > 0) {
      rawAccent = _lift(
        bestGroup[0] / bestGroup[3] * 255.0,
        bestGroup[1] / bestGroup[3] * 255.0,
        bestGroup[2] / bestGroup[3] * 255.0,
        3.5,
      );
    } else if (colour <= 0.0) {
      final g = neutral.round();
      rawAccent = Color.fromARGB(255, g, g, g);
    } else {
      var c = _lift(meanR * 255.0, meanG * 255.0, meanB * 255.0, 3.0);
      final keep = (colour * 2.0).clamp(0.0, 1.0);
      if (keep < 1.0) {
        int fade(double v) => (neutral + (v - neutral) * keep).round().clamp(0, 255);
        c = Color.fromARGB(
          255,
          fade(c.r * 255.0),
          fade(c.g * 255.0),
          fade(c.b * 255.0),
        );
      }
      rawAccent = c;
    }

    final accent = _readable(rawAccent);
    final top = Color.lerp(const Color(0xFF141418), rawAccent, 0.36 * colour + 0.12)!;
    final bottom = Color.lerp(const Color(0xFF0A0A0C), rawAccent, 0.16 * colour + 0.04)!;

    return ArtPaletteDto(
      accent: accent,
      backdropTop: top,
      backdropBottom: bottom,
      brightness: luma,
    );
  }

  static int _hueBin(double r, double g, double b, double maxC, double minC) {
    final d = maxC - minC;
    if (d <= 0) return 0;
    double h;
    if (maxC == r) {
      h = ((g - b) / d) % 6.0;
      if (h < 0) h += 6.0;
    } else if (maxC == g) {
      h = (b - r) / d + 2.0;
    } else {
      h = (r - g) / d + 4.0;
    }
    return ((h / 6.0) * _hueBins).floor().clamp(0, _hueBins - 1);
  }

  static double _smoothstep(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }

  static Color _lift(double r, double g, double b, double gainCap) {
    final maxC = math.max(1.0, math.max(r, math.max(g, b)));
    final k = (220.0 / maxC).clamp(1.0, gainCap);
    return Color.fromARGB(
      255,
      (r * k).clamp(0, 255).round(),
      (g * k).clamp(0, 255).round(),
      (b * k).clamp(0, 255).round(),
    );
  }

  static Color _readable(Color c) {
    final r = c.r * 255.0;
    final g = c.g * 255.0;
    final b = c.b * 255.0;
    final l = 0.299 * r + 0.587 * g + 0.114 * b;
    final t = ((_accentLuma - l) / (255.0 - l)).clamp(0.0, 1.0);
    return Color.fromARGB(
      255,
      (r + (255.0 - r) * t).round().clamp(0, 255),
      (g + (255.0 - g) * t).round().clamp(0, 255),
      (b + (255.0 - b) * t).round().clamp(0, 255),
    );
  }
}


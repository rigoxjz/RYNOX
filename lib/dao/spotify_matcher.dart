import '../dto/spotify_import_dto.dart';
import '../dto/track_dto.dart';

/// Scores how likely a YouTube Music song is the same recording as a Spotify
/// song. Pure Dart and allocation-light so it runs fine on weak phones.
///
/// score = 0.45·title + 0.30·artist + 0.25·duration − variant penalties
class SpotifyMatcher {
  static const double acceptScore = 0.80;
  static const double reviewScore = 0.55;

  /// Words that mark a different version of the song (live, slowed, cover…).
  static const List<String> _variantWords = [
    'live', 'en vivo', 'en directo', 'cover', 'karaoke', 'instrumental',
    'slowed', 'sped up', 'speed up', 'reverb', 'remix', 'acoustic',
    'acustico', 'nightcore', '8d', 'tribute', 'tributo', 'version banda',
  ];

  /// Bracket/dash segments that are only decoration: "(feat. X)",
  /// "(con X)", "- Remastered 2011", "[Explicit]"…
  static final RegExp _decoration = RegExp(
    r'\s*[\(\[][^\)\]]*\b(feat|ft|featuring|con|with|prod|remaster(ed)?|explicit|'
    r'radio edit|album version|original mix|from)\b[^\)\]]*[\)\]]'
    r'|\s+-\s+.*\b(remaster(ed)?|radio edit|album version|explicit|mono|stereo)\b.*$',
    caseSensitive: false,
  );
  /// Album track numbers some uploads keep: "02- Song", "10. Song".
  static final RegExp _trackNumber = RegExp(r'^\s*\d{1,2}\s*[-.)]\s+');
  static final RegExp _nonAlnum = RegExp(r'[^a-z0-9ñ ]+');
  static final RegExp _spaces = RegExp(r'\s+');
  static final RegExp _artistSplit =
      RegExp(r'\s*(?:,|&|\by\b|\bx\b|\band\b|\bfeat\.?|\bft\.?|\bcon\b)\s*');

  static const Map<String, String> _accents = {
    'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a',
    'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
    'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
    'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
    'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u', 'ç': 'c',
  };

  static String foldAccents(String s) {
    final b = StringBuffer();
    for (final ch in s.split('')) {
      b.write(_accents[ch] ?? ch);
    }
    return b.toString();
  }

  /// "Éxtasis (feat. X) - Remastered 2011" -> "extasis".
  static String normalizeTitle(String s) {
    final t = foldAccents(s.toLowerCase())
        .replaceFirst(_trackNumber, '')
        .replaceAll(_decoration, ' ');
    return t.replaceAll(_nonAlnum, ' ').replaceAll(_spaces, ' ').trim();
  }

  static String normalizeName(String s) => foldAccents(s.toLowerCase())
      .replaceAll(_nonAlnum, ' ')
      .replaceAll(_spaces, ' ')
      .trim();

  static List<String> splitArtists(String line) => line
      .toLowerCase()
      .split(_artistSplit)
      .map(normalizeName)
      .where((a) => a.isNotEmpty)
      .toList();

  /// Search text for YouTube Music: clean title + main artist.
  static String searchQuery(SpotifyTrackDto t) {
    // "Mamal***" (censored) searches better as "Mamal".
    final title = t.title.replaceAll(_decoration, '').replaceAll('*', '').trim();
    final artist = t.artists.isNotEmpty ? t.artists.first : '';
    return '$title $artist'.trim();
  }

  static double score(SpotifyTrackDto sp, TrackDto yt) {
    final spTitle = normalizeTitle(sp.title);
    final ytTitle = normalizeTitle(yt.title);
    final rawYtTitle = normalizeName(yt.title);

    final title = _titleSimilarity(spTitle, ytTitle);
    var artist = _artistSimilarity(sp, yt, rawYtTitle);
    final duration = _durationSimilarity(sp.durationSeconds, yt.durationSeconds);
    // Same name and same length to the second is very rarely a different
    // recording: usually the singer's solo alias (Cartel de Santa → Babo).
    if (title >= 0.9 && duration == 1) artist = artist < 0.5 ? 0.5 : artist;

    var total = 0.45 * title + 0.30 * artist + 0.25 * duration;
    if (title < 0.5) total *= 0.5; // a different song name is almost a veto

    final spRaw = normalizeName(sp.title);
    for (final w in _variantWords) {
      if (_hasWord(rawYtTitle, w) && !_hasWord(spRaw, w)) total -= 0.30;
    }
    return total.clamp(0.0, 1.0);
  }

  static ImportMatchStatus statusFor(double score) {
    if (score >= acceptScore) return ImportMatchStatus.matched;
    if (score >= reviewScore) return ImportMatchStatus.review;
    return ImportMatchStatus.notFound;
  }

  static double _titleSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 1;
    if (a.contains(b) || b.contains(a)) return 0.9;
    final ta = a.split(' ').toSet();
    final tb = b.split(' ').toSet();
    final common = ta.intersection(tb).length;
    return (2 * common) / (ta.length + tb.length); // Dice coefficient
  }

  static double _artistSimilarity(SpotifyTrackDto sp, TrackDto yt, String ytTitle) {
    final spArtists = <String>{
      for (final a in sp.artists) ...splitArtists(a),
    };
    if (spArtists.isEmpty) return 0.5;
    final ytArtists = <String>{
      for (final a in yt.artists) ...splitArtists(a.name),
    };
    // YouTube Music often moves guests into the title: "Legacy (con Big Pun)".
    bool present(String a) =>
        ytArtists.contains(a) || ytArtists.any((y) => y.contains(a) || a.contains(y)) ||
        _hasWord(ytTitle, a);

    final main = normalizeName(sp.artists.first);
    final mainParts = splitArtists(sp.artists.first);
    final mainFound = present(main) || mainParts.any(present);
    final found = spArtists.where(present).length;
    if (mainFound) return found == spArtists.length ? 1.0 : 0.9;
    return found > 0 ? 0.6 : 0.0;
  }

  static double _durationSimilarity(int spSec, int? ytSec) {
    if (ytSec == null || ytSec <= 0 || spSec <= 0) return 0.5;
    final d = (spSec - ytSec).abs();
    if (d <= 2) return 1;
    if (d <= 5) return 0.8;
    if (d <= 10) return 0.5;
    if (d <= 20) return 0.2;
    return 0;
  }

  static bool _hasWord(String haystack, String word) {
    if (word.isEmpty) return false;
    final i = haystack.indexOf(word);
    if (i < 0) return false;
    final before = i == 0 || haystack[i - 1] == ' ';
    final end = i + word.length;
    final after = end == haystack.length || haystack[end] == ' ';
    return before && after;
  }
}

/// Recognizes YouTube / YouTube Music links shared to Apolo or pasted in
/// search: a playlist (`list=`) or a single video (`v=`, youtu.be, shorts).
class YoutubeLink {
  static final RegExp _host = RegExp(
      r'https?://(?:www\.|m\.|music\.)?(?:youtube\.com|youtu\.be)/\S+',
      caseSensitive: false);
  static final RegExp _list = RegExp(r'[?&]list=([A-Za-z0-9_-]{10,})');
  static final RegExp _video = RegExp(
      r'(?:[?&]v=|youtu\.be/|/shorts/|/live/)([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])');

  static String? _url(String text) => _host.firstMatch(text)?.group(0);

  static bool isYoutubeLink(String text) => _url(text) != null;

  /// Playlist id, or null. Auto-generated mixes (`RD…`, except YouTube
  /// Music's own `RDCLAK…` playlists) aren't real playlists.
  static String? playlistId(String text) {
    final url = _url(text);
    if (url == null) return null;
    final id = _list.firstMatch(url)?.group(1);
    if (id == null) return null;
    if (id.startsWith('RD') && !id.startsWith('RDCLAK')) return null;
    return id;
  }

  /// YouTube Mix id (`RD…`, not YouTube Music's `RDCLAK…` playlists), or null.
  static String? mixId(String text) {
    final url = _url(text);
    if (url == null) return null;
    final id = _list.firstMatch(url)?.group(1);
    if (id == null || !id.startsWith('RD') || id.startsWith('RDCLAK')) return null;
    return id;
  }

  /// "Me gusta" / "Ver más tarde": private, only visible signed in.
  static bool isPrivateList(String text) {
    return RegExp(r'[?&]list=(LL|WL|LM)(?![A-Za-z0-9_-])')
        .hasMatch(_url(text) ?? '');
  }

  static String? videoId(String text) {
    final url = _url(text);
    if (url == null) return null;
    return _video.firstMatch(url)?.group(1);
  }
}

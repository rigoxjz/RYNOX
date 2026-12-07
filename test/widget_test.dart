import 'package:apple_ytm/dao/art_dao.dart';
import 'package:apple_ytm/dao/lyrics_dao.dart';
import 'package:apple_ytm/dao/stream_dao.dart';
import 'package:apple_ytm/dao/ytm_dao.dart';
import 'package:apple_ytm/dto/lyrics_dto.dart';
import 'package:apple_ytm/dto/track_dto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ArtDao', () {
    test('sizedUrl resizes Google CDN URLs and preserves square crop', () {
      expect(
        ArtDao.sizedUrl('https://lh3.googleusercontent.com/abc=w120-h120-l90-rj', 544),
        'https://lh3.googleusercontent.com/abc=w544-h544-l90-rj',
      );
      expect(
        ArtDao.sizedUrl('https://yt3.ggpht.com/abc=w120-h120-p-l90-rj', 544),
        'https://yt3.ggpht.com/abc=w544-h544-p-l90-rj',
      );
    });
  });

  group('StreamDao', () {
    test('secondHostUrl switches to fallback googlevideo cluster', () {
      const url = 'https://rr1---sn-aaa.googlevideo.com/videoplayback?mn=sn-aaa%2Csn-bbb&fvip=3&itag=140';
      expect(
        StreamDao.secondHostUrl(url),
        'https://rr3---sn-bbb.googlevideo.com/videoplayback?mn=sn-aaa%2Csn-bbb&fvip=3&itag=140',
      );
    });
  });

  group('YtmDao', () {
    test('lyricsNames strips video suffixes, guest credits, and artist prefix', () {
      const track = TrackDto(
        id: 'abc',
        title: 'Daft Punk - Get Lucky (Official Audio) (feat. Pharrell Williams)',
        artists: [MediaLinkDto(name: 'Daft Punk')],
      );
      final (song, artist) = YtmDao.lyricsNames(track);
      expect(song, 'Get Lucky');
      expect(artist, 'Daft Punk');
    });
  });

  group('LyricsDao parsers', () {
    test('parseLrc handles enhanced word-by-word timestamps', () {
      final lines = LyricsDao.parseLrc(
        '[00:01.00]<00:01.00>Hello <00:01.50>world\n[00:03.00]Next line',
        10000,
      );
      expect(lines.length, 2);
      expect(lines[0].startMs, 1000);
      expect(lines[0].parts.length, 2);
      expect(lines[0].parts[0].text, 'Hello ');
      expect(lines[0].parts[0].durMs, 500);
      expect(LyricsDao.deriveSyncType(lines), LyricsSyncType.word);
    });

    test('parseTtml parses Apple-style syllable spans and inserts instrumentals', () {
      const ttml = '''
<tt xml:lang="en">
  <body>
    <div>
      <p begin="00:08.000" end="00:10.000">
        <span begin="00:08.000" end="00:09.000">Hi </span>
        <span begin="00:09.000" end="00:10.000">there</span>
      </p>
    </div>
  </body>
</tt>
''';
      final parsed = LyricsDao.parseTtml(ttml, 20000);
      expect(parsed.wordSynced, isTrue);
      expect(parsed.language, 'en');
      // Leading 8s gap -> instrumental, sung line, trailing 10s gap -> instrumental
      expect(parsed.lines.length, 3);
      expect(parsed.lines[0].instrumental, isTrue);
      expect(parsed.lines[1].text, 'Hi there');
      expect(parsed.lines[2].instrumental, isTrue);
    });
  });
}

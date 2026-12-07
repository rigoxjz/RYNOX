import 'package:flutter_test/flutter_test.dart';
import 'package:apple_ytm/dao/youtube_link.dart';

void main() {
  test('playlist links', () {
    expect(YoutubeLink.playlistId('https://music.youtube.com/playlist?list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI&si=abc'),
        'PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI');
    expect(YoutubeLink.playlistId('mira https://youtube.com/playlist?list=OLAK5uy_kXyz1234567890 chido'),
        'OLAK5uy_kXyz1234567890');
    expect(YoutubeLink.playlistId('https://www.youtube.com/watch?v=kJQP7kiw5Fk&list=RDkJQP7kiw5Fk'), isNull);
    expect(YoutubeLink.playlistId('https://music.youtube.com/playlist?list=RDCLAK5uy_km8j1Msn0n8FTLRIw0krI9k2sf-t1Z4hg'),
        'RDCLAK5uy_km8j1Msn0n8FTLRIw0krI9k2sf-t1Z4hg');
    expect(YoutubeLink.isPrivateList('https://music.youtube.com/playlist?list=LM'), isTrue);
    expect(YoutubeLink.playlistId('https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M'), isNull);
  });

  test('mix links', () {
    expect(YoutubeLink.mixId('https://www.youtube.com/watch?v=kJQP7kiw5Fk&list=RDkJQP7kiw5Fk'), 'RDkJQP7kiw5Fk');
    expect(YoutubeLink.mixId('https://music.youtube.com/watch?v=kJQP7kiw5Fk&list=RDAMVMkJQP7kiw5Fk'), 'RDAMVMkJQP7kiw5Fk');
    expect(YoutubeLink.mixId('https://music.youtube.com/playlist?list=RDCLAK5uy_km8j1Msn0n8FTLRIw0krI9k2sf-t1Z4hg'), isNull);
    expect(YoutubeLink.mixId('https://youtu.be/WCi2DLYE82A?si=mS9Ok7cGNyMHrcLr'), isNull);
    expect(YoutubeLink.videoId('https://youtu.be/WCi2DLYE82A?si=mS9Ok7cGNyMHrcLr'), 'WCi2DLYE82A');
  });

  test('video links', () {
    expect(YoutubeLink.videoId('https://youtu.be/kJQP7kiw5Fk?si=x'), 'kJQP7kiw5Fk');
    expect(YoutubeLink.videoId('https://music.youtube.com/watch?v=kJQP7kiw5Fk&feature=share'), 'kJQP7kiw5Fk');
    expect(YoutubeLink.videoId('https://www.youtube.com/shorts/kJQP7kiw5Fk'), 'kJQP7kiw5Fk');
    expect(YoutubeLink.videoId('despacito'), isNull);
  });
}

import 'package:apple_ytm/dao/spotify_import_dao.dart';
import 'package:apple_ytm/dao/spotify_matcher.dart';
import 'package:apple_ytm/dto/spotify_import_dto.dart';
import 'package:apple_ytm/dto/track_dto.dart';
import 'package:flutter_test/flutter_test.dart';

SpotifyTrackDto sp(String title, List<String> artists, int ms) =>
    SpotifyTrackDto(id: 'x', title: title, artists: artists, durationMs: ms);

TrackDto yt(String title, String artist, int sec) => TrackDto(
      id: title,
      title: title,
      artists: [MediaLinkDto(name: artist)],
      durationSeconds: sec,
    );

void main() {
  group('parsePlaylistId', () {
    test('share link with tracking params', () {
      expect(
        SpotifyImportDao.parsePlaylistId(
            'https://open.spotify.com/playlist/7Kn1NhLnzYXKoihq6IE1YT?si=Y2Bp7uheTJq_b0FoscJYnQ&utm_source=copy-link&pi=tha0ow_BRnmrA&sci=spotify%3Acard-config%3A0eTe9srbGHZXnZt8vcMSdt'),
        '7Kn1NhLnzYXKoihq6IE1YT',
      );
    });
    test('uri and bare id', () {
      expect(SpotifyImportDao.parsePlaylistId('spotify:playlist:7Kn1NhLnzYXKoihq6IE1YT'),
          '7Kn1NhLnzYXKoihq6IE1YT');
      expect(SpotifyImportDao.parsePlaylistId('7Kn1NhLnzYXKoihq6IE1YT'), '7Kn1NhLnzYXKoihq6IE1YT');
    });
    test('rejects other links', () {
      expect(SpotifyImportDao.parsePlaylistId('https://open.spotify.com/track/5P67xC3sc0g3fst0vMODMA'), isNull);
      expect(SpotifyImportDao.parsePlaylistId('hola'), isNull);
    });
  });

  group('score (real YouTube Music results)', () {
    test('exact match', () {
      final s = SpotifyMatcher.score(
          sp('Tomala Cochino', ['Cartel De Santa'], 206506), yt('Tomala cochino', 'Cartel de Santa', 207));
      expect(SpotifyMatcher.statusFor(s), ImportMatchStatus.matched);
    });
    test('guest moved into the title', () {
      final s = SpotifyMatcher.score(
          sp('Legacy', ['KHORIANTOR', 'Big Pun'], 180000), yt('Legacy (con Big Pun)', 'KHORIANTOR', 180));
      expect(SpotifyMatcher.statusFor(s), ImportMatchStatus.matched);
    });
    test('accents, case and "&" artists', () {
      final track = sp('Éxtasis', ['Millonario & W. Corona', 'Cartel De Santa'], 289013);
      final good = SpotifyMatcher.score(track, yt('EXTASIS', 'MILLONARIO', 290));
      final otherArtist = SpotifyMatcher.score(track, yt('Extasis', 'Xteven', 327));
      final slowed = SpotifyMatcher.score(track, yt('ÉXTASIS (Slowed)', 'ERICK CREATOR', 193));
      expect(SpotifyMatcher.statusFor(good), ImportMatchStatus.matched);
      expect(SpotifyMatcher.statusFor(otherArtist), ImportMatchStatus.notFound);
      expect(SpotifyMatcher.statusFor(slowed), ImportMatchStatus.notFound);
      expect(good, greaterThan(otherArtist));
    });
    test('different song by the same artist is rejected', () {
      final s = SpotifyMatcher.score(
          sp('Tomala Cochino', ['Cartel De Santa'], 206506), yt('Sapo', 'Cartel de Santa', 235));
      expect(SpotifyMatcher.statusFor(s), ImportMatchStatus.notFound);
    });
    test('live version is penalised', () {
      final s = SpotifyMatcher.score(
          sp('Sapo', ['Cartel De Santa'], 234154), yt('Sapo (En Vivo)', 'Cartel de Santa', 240));
      expect(s, lessThan(SpotifyMatcher.acceptScore));
    });
    test('singer alias + track number prefix', () {
      final s = SpotifyMatcher.score(
          sp('Si Te Vienen a Contar', ['Cartel De Santa'], 219573), yt('02- Si te Vienen a Contar', 'Babo', 220));
      expect(SpotifyMatcher.statusFor(s), ImportMatchStatus.matched);
    });
    test('same title, other artist, other length stays out', () {
      final s = SpotifyMatcher.score(
          sp('Leve', ['Cartel De Santa'], 225240), yt('Leve', 'Nick Muss', 203));
      expect(SpotifyMatcher.statusFor(s), isNot(ImportMatchStatus.matched));
    });
    test('censored title', () {
      final t = sp('Suena Mamal***', ['Cartel De Santa', 'Campa'], 285000);
      expect(SpotifyMatcher.searchQuery(t), 'Suena Mamal Cartel De Santa');
      final s = SpotifyMatcher.score(t, yt('Suena Mamalona', 'Cartel de Santa', 285));
      expect(SpotifyMatcher.statusFor(s), ImportMatchStatus.matched);
    });
    test('remaster suffix is ignored', () {
      final s = SpotifyMatcher.score(
          sp('Bohemian Rhapsody - Remastered 2011', ['Queen'], 354000), yt('Bohemian Rhapsody', 'Queen', 355));
      expect(SpotifyMatcher.statusFor(s), ImportMatchStatus.matched);
    });
  });
}

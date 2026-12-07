import 'package:flutter/cupertino.dart';

import '../controller/download_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../dao/youtube_link.dart';
import '../dao/ytm_dao.dart';
import '../dto/track_dto.dart';
import 'collection_view.dart';
import 'youtube_import_view.dart';

/// Opens a YouTube / YouTube Music link: a playlist opens in Apolo (where it
/// can be saved to the Library or downloaded), a Mix opens in "Importar de
/// YouTube"; a song plays with its radio.
class YoutubeLinkOpener {
  /// Returns false when [text] isn't a YouTube link we can open.
  static bool open(
    BuildContext context,
    String text, {
    required YtmDao ytmDao,
    required PlayerController player,
    required DownloadController downloads,
  }) {
    if (!YoutubeLink.isYoutubeLink(text)) return false;

    if (YoutubeLink.isPrivateList(text)) {
      _alert(
        context,
        'Lista privada',
        '"Me gusta" y "Ver más tarde" solo los ves con tu cuenta. En YouTube '
            'Music, agrega esas canciones a una playlist pública o no listada '
            'y comparte el link de esa playlist.',
      );
      return true;
    }

    final listId = YoutubeLink.playlistId(text);
    if (listId != null) {
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => CollectionView(
            browseId: 'VL$listId',
            isAlbum: false,
            initialTitle: 'Playlist de YouTube',
            ytmDao: ytmDao,
            player: player,
            downloads: downloads,
          ),
        ),
      );
      return true;
    }

    // A Mix link opens as a Mix that can be saved, not just the first song.
    final playlists = PlaylistScope.maybeOf(context);
    if (YoutubeLink.mixId(text) != null && playlists != null) {
      Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => YoutubeImportView(
            initialLink: text,
            ytmDao: ytmDao,
            playlists: playlists,
            player: player,
            downloads: downloads,
          ),
        ),
      );
      return true;
    }

    final videoId = YoutubeLink.videoId(text);
    if (videoId != null) {
      _playVideo(context, videoId, ytmDao: ytmDao, player: player);
      return true;
    }
    return false;
  }

  static Future<void> _playVideo(
    BuildContext context,
    String videoId, {
    required YtmDao ytmDao,
    required PlayerController player,
  }) async {
    TrackDto? track;
    try {
      track = await ytmDao.fetchTrack(videoId);
    } catch (_) {}
    if (track == null) {
      if (context.mounted) {
        _alert(context, 'No se pudo abrir el link',
            'Revisa tu conexión o que el video siga disponible.');
      }
      return;
    }
    // A single song: Apolo fills the queue with its radio.
    await player.playTrack(track);
  }

  static void _alert(BuildContext context, String title, String body) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(body),
        ),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }
}

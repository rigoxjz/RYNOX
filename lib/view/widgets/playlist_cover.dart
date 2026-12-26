import 'dart:convert';

import 'package:image_picker/image_picker.dart';

import '../../controller/playlist_controller.dart';

/// Lets the user choose a gallery image as the playlist's cover. It is saved
/// inside the playlist, so backup and cloud sync keep it.
Future<void> pickPlaylistCover(
  PlaylistController playlists,
  String playlistId,
) async {
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 480,
    maxHeight: 480,
    imageQuality: 80,
  );
  if (picked == null) return;
  final bytes = await picked.readAsBytes();
  if (bytes.isEmpty) return;
  await playlists.setCover(playlistId, base64Encode(bytes));
}

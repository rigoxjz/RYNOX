import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';
import '../../dto/track_dto.dart';
import 'artwork_image.dart';

/// "Elige qué canciones descargar": every song of a playlist/album with a
/// checkbox. Songs already on the phone show as downloaded and can't be
/// unchecked. Returns the songs to download (only the missing ones), or null
/// when the user cancels.
class TrackSelectionSheet extends StatefulWidget {
  final String title;
  final List<TrackDto> tracks;
  final DownloadController downloads;

  const TrackSelectionSheet({
    super.key,
    required this.title,
    required this.tracks,
    required this.downloads,
  });

  static Future<List<TrackDto>?> show(
    BuildContext context, {
    required String title,
    required List<TrackDto> tracks,
    required DownloadController downloads,
  }) {
    return showCupertinoModalPopup<List<TrackDto>>(
      context: context,
      builder: (_) => TrackSelectionSheet(title: title, tracks: tracks, downloads: downloads),
    );
  }

  @override
  State<TrackSelectionSheet> createState() => _TrackSelectionSheetState();
}

class _TrackSelectionSheetState extends State<TrackSelectionSheet> {
  late final List<TrackDto> _tracks;
  late final Set<String> _downloaded;
  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    final seen = <String>{};
    _tracks = [
      for (final t in widget.tracks)
        if (t.id.isNotEmpty && seen.add(t.id)) t,
    ];
    _downloaded = {
      for (final t in _tracks)
        if (widget.downloads.isDownloaded(t.id)) t.id,
    };
    _selected = {
      for (final t in _tracks)
        if (!_downloaded.contains(t.id)) t.id,
    };
  }

  int get _pendingCount => _tracks.where((t) => !_downloaded.contains(t.id)).length;
  bool get _allSelected => _selected.length == _pendingCount;

  void _toggle(TrackDto t) {
    if (_downloaded.contains(t.id)) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selected.remove(t.id)) _selected.add(t.id);
    });
  }

  void _toggleAll() {
    HapticFeedback.selectionClick();
    setState(() {
      if (_allSelected) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(_tracks.where((t) => !_downloaded.contains(t.id)).map((t) => t.id));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final count = _selected.length;
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.88,
      decoration: BoxDecoration(
        color: AppleMusicTheme.bg(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Row(
                children: [
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  ),
                  Expanded(
                    child: Text(
                      'Elegir canciones',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppleMusicTheme.labelPrimary(context),
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    onPressed: _pendingCount == 0 ? null : _toggleAll,
                    child: Text(_allSelected ? 'Ninguna' : 'Todas'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                [
                  widget.title,
                  '${_tracks.length} canciones',
                  if (_downloaded.isNotEmpty) '${_downloaded.length} ya descargadas',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppleMusicTheme.labelSecondary(context),
                  fontSize: 13,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            Container(height: 0.5, color: AppleMusicTheme.separator(context)),
            Expanded(
              child: ListView.builder(
                itemCount: _tracks.length,
                itemBuilder: (context, i) {
                  final t = _tracks[i];
                  final done = _downloaded.contains(t.id);
                  final on = done || _selected.contains(t.id);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _toggle(t),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: Row(
                        children: [
                          Icon(
                            done
                                ? CupertinoIcons.arrow_down_circle_fill
                                : on
                                    ? CupertinoIcons.checkmark_circle_fill
                                    : CupertinoIcons.circle,
                            size: 24,
                            color: done
                                ? AppleMusicTheme.labelTertiary(context)
                                : on
                                    ? AppleMusicTheme.accent
                                    : AppleMusicTheme.labelTertiary(context),
                          ),
                          const SizedBox(width: 12),
                          ArtworkImage(thumbs: t.thumbs, size: 44, borderRadius: 6, cdnPx: 120),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  t.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: on
                                        ? AppleMusicTheme.labelPrimary(context)
                                        : AppleMusicTheme.labelSecondary(context),
                                    fontSize: 15,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                                Text(
                                  done ? 'Ya descargada · ${t.artistLine}' : t.artistLine,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppleMusicTheme.labelSecondary(context),
                                    fontSize: 12.5,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (t.durationFormatted.isNotEmpty)
                            Text(
                              t.durationFormatted,
                              style: TextStyle(
                                color: AppleMusicTheme.labelTertiary(context),
                                fontSize: 12.5,
                                decoration: TextDecoration.none,
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: CupertinoButton.filled(
                  onPressed: count == 0
                      ? null
                      : () => Navigator.of(context).pop(
                            _tracks.where((t) => _selected.contains(t.id)).toList(),
                          ),
                  child: Text(count == 0
                      ? 'Elige al menos una'
                      : 'Descargar $count ${count == 1 ? 'canción' : 'canciones'}'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

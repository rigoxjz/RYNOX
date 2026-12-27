import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../app/apple_music_theme.dart';
import '../controller/player_controller.dart';
import '../dao/collab_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/playlist_dto.dart';
import '../dto/track_dto.dart';
import 'widgets/artwork_image.dart';

const _failed = 'No se pudo conectar. Revisa el código y tu internet.';

Future<void> _alert(BuildContext context, String message) =>
    showCupertinoDialog<void>(
      context: context,
      builder: (d) => CupertinoAlertDialog(
        content: Text(message),
        actions: [
          CupertinoDialogAction(
              onPressed: () => Navigator.of(d).pop(), child: const Text('OK')),
        ],
      ),
    );

Widget _row(TrackDto t, String subtitle, Widget trailing, VoidCallback onTap) =>
    CupertinoListTile(
      leading: ArtworkImage(thumbs: t.thumbs, size: 44, borderRadius: 8),
      leadingSize: 44,
      title: Text(t.title),
      subtitle: Text(subtitle),
      trailing: trailing,
      onTap: onTap,
    );

/// List of the collaborative playlists: create, join or open one.
class CollabListView extends StatefulWidget {
  final PlayerController player;
  final YtmDao ytmDao;
  final String userName;
  final List<LocalPlaylistDto> localPlaylists;

  const CollabListView({
    super.key,
    required this.player,
    required this.ytmDao,
    required this.userName,
    required this.localPlaylists,
  });

  @override
  State<CollabListView> createState() => _CollabListViewState();
}

class _CollabListViewState extends State<CollabListView> {
  final _dao = CollabDao();
  Map<String, String> _saved = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _dao.saved().then((s) {
      if (mounted) setState(() => _saved = s);
    });
  }

  Future<String?> _ask(String title) async {
    final text = TextEditingController();
    final value = await showCupertinoDialog<String>(
      context: context,
      builder: (d) => CupertinoAlertDialog(
        title: Text(title),
        content: CupertinoTextField(controller: text, autofocus: true),
        actions: [
          CupertinoDialogAction(
              onPressed: () => Navigator.of(d).pop(),
              child: const Text('Cancelar')),
          CupertinoDialogAction(
              onPressed: () => Navigator.of(d).pop(text.text.trim()),
              child: const Text('Aceptar')),
        ],
      ),
    );
    return value == null || value.isEmpty ? null : value;
  }

  Future<void> _open(Future<CollabPlaylist> Function() load) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final list = await load();
      final saved = {..._saved, list.code: list.name};
      await _dao.save(saved);
      if (!mounted) return;
      setState(() => _saved = saved);
      await Navigator.of(context).push(CupertinoPageRoute<void>(
        builder: (_) => _CollabDetail(
          first: list,
          player: widget.player,
          ytmDao: widget.ytmDao,
          userName: widget.userName,
        ),
      ));
    } catch (_) {
      if (mounted) await _alert(context, _failed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() async {
    final from = await showCupertinoModalPopup<LocalPlaylistDto?>(
      context: context,
      builder: (s) => CupertinoActionSheet(
        title: const Text('Crear a partir de'),
        actions: [
          for (final p in widget.localPlaylists)
            CupertinoActionSheetAction(
                onPressed: () => Navigator.of(s).pop(p), child: Text(p.name)),
          CupertinoActionSheetAction(
            onPressed: () => Navigator.of(s).pop(LocalPlaylistDto(
                id: '',
                name: '',
                createdAt: DateTime.now(),
                updatedAt: DateTime.now())),
            child: const Text('Una playlist vacía'),
          ),
        ],
      ),
    );
    if (from == null || !mounted) return;
    final name = from.id.isEmpty ? await _ask('Nombre') : from.name;
    if (name == null) return;
    await _open(() => _dao.create(name, widget.userName, from.tracks));
  }

  Future<void> _join() async {
    final code = await _ask('Código de la playlist');
    if (code != null) await _open(() => _dao.get(code.toUpperCase()));
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar:
          const CupertinoNavigationBar(middle: Text('Colaborativas')),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 160),
          children: [
            if (_busy) const CupertinoActivityIndicator(),
            CupertinoListTile(
              leading: const Icon(CupertinoIcons.plus_circle),
              title: const Text('Crear playlist colaborativa'),
              onTap: _create,
            ),
            CupertinoListTile(
              leading: const Icon(CupertinoIcons.person_add),
              title: const Text('Unirme con un código'),
              onTap: _join,
            ),
            for (final e in _saved.entries)
              CupertinoListTile(
                leading: const Icon(CupertinoIcons.music_note_list,
                    color: AppleMusicTheme.accent),
                title: Text(e.value),
                subtitle: Text(e.key),
                trailing: CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    setState(() => _saved.remove(e.key));
                    _dao.save(_saved);
                  },
                  child: const Icon(CupertinoIcons.xmark, size: 18),
                ),
                onTap: () => _open(() => _dao.get(e.key)),
              ),
          ],
        ),
      ),
    );
  }
}

class _CollabDetail extends StatefulWidget {
  final CollabPlaylist first;
  final PlayerController player;
  final YtmDao ytmDao;
  final String userName;

  const _CollabDetail({
    required this.first,
    required this.player,
    required this.ytmDao,
    required this.userName,
  });

  @override
  State<_CollabDetail> createState() => _CollabDetailState();
}

class _CollabDetailState extends State<_CollabDetail> {
  final _dao = CollabDao();
  final _query = TextEditingController();
  late CollabPlaylist _list = widget.first;
  List<TrackDto> _found = const [];
  Timer? _timer;
  int _edits = 0;

  String get _code => widget.first.code;

  @override
  void initState() {
    super.initState();
    // Brings in what the others changed.
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final before = _edits;
    try {
      final list = await _dao.get(_code);
      // Ignore an answer older than a change made here meanwhile.
      if (mounted && before == _edits) setState(() => _list = list);
    } catch (_) {}
  }

  Future<void> _change(Future<CollabPlaylist> request) async {
    _edits++;
    try {
      final list = await request;
      _edits++;
      if (mounted) setState(() => _list = list);
    } catch (_) {
      if (mounted) await _alert(context, _failed);
    }
  }

  Future<void> _search(String q) async {
    if (q.trim().isEmpty) return setState(() => _found = const []);
    try {
      final r = await widget.ytmDao.searchAll(q.trim());
      if (mounted) setState(() => _found = r.tracks.take(10).toList());
    } catch (_) {
      if (mounted) await _alert(context, _failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tracks = [for (final e in _list.tracks) e.track];
    final ids = {for (final t in tracks) t.id};
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(_list.name),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _code));
            SharePlus.instance.share(ShareParams(
                text: 'Únete a mi playlist "${_list.name}" en Rynox '
                    'con el código $_code'));
          },
          child: const Icon(CupertinoIcons.share, size: 22),
        ),
      ),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 160),
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: CupertinoSearchTextField(
                controller: _query,
                placeholder: 'Buscar canción para agregar',
                onSubmitted: _search,
                onSuffixTap: () {
                  _query.clear();
                  setState(() => _found = const []);
                },
              ),
            ),
            for (final t in _found)
              _row(
                t,
                t.artistLine,
                Icon(ids.contains(t.id)
                    ? CupertinoIcons.check_mark
                    : CupertinoIcons.plus),
                () => _change(_dao.add(_code, widget.userName, [t])),
              ),
            if (tracks.isNotEmpty)
              CupertinoButton(
                onPressed: () => widget.player.playQueue(tracks),
                child: const Text('Reproducir todo'),
              ),
            for (final e in _list.tracks)
              _row(
                e.track,
                '${e.track.artistLine} · ${e.by}',
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => _change(_dao.remove(_code, e.track.id)),
                  child: const Icon(CupertinoIcons.minus_circle, size: 20),
                ),
                () => widget.player.playTrack(e.track),
              ),
          ],
        ),
      ),
    );
  }
}

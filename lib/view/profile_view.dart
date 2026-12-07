import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:image_picker/image_picker.dart';

import '../app/apple_music_theme.dart';
import '../controller/cloud_sync_controller.dart';
import '../controller/download_controller.dart';
import '../controller/play_history_controller.dart';
import '../controller/player_controller.dart';
import '../controller/playlist_controller.dart';
import '../controller/profile_controller.dart';
import '../dao/backup_dao.dart';
import '../dao/taste_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/taste_dto.dart';
import '../dto/track_dto.dart';
import 'artist_picker_view.dart';
import 'artist_view.dart';
import 'cloud_account_view.dart';
import 'widgets/artwork_image.dart';
import 'widgets/profile_switcher_sheet.dart';

/// The profile's own page, like a social profile: photo and name (edited
/// right here), how long they've been on Apolo, their genres, listening
/// numbers, the artists and songs they play the most, and shortcuts to their
/// favourite artists and to switching profile.
class ProfileView extends StatefulWidget {
  final ProfileController profiles;
  final PlayHistoryController history;
  final DownloadController downloads;
  final PlayerController player;
  final YtmDao ytmDao;

  const ProfileView({
    super.key,
    required this.profiles,
    required this.history,
    required this.downloads,
    required this.player,
    required this.ytmDao,
  });

  static Future<void> open(
    BuildContext context, {
    required ProfileController profiles,
    required PlayHistoryController history,
    required DownloadController downloads,
    required PlayerController player,
    required YtmDao ytmDao,
  }) {
    return Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => ProfileView(
          profiles: profiles,
          history: history,
          downloads: downloads,
          player: player,
          ytmDao: ytmDao,
        ),
      ),
    );
  }

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  final ImagePicker _picker = ImagePicker();
  bool _saving = false;

  static const List<String> _months = [
    'enero',
    'febrero',
    'marzo',
    'abril',
    'mayo',
    'junio',
    'julio',
    'agosto',
    'septiembre',
    'octubre',
    'noviembre',
    'diciembre',
  ];

  Future<void> _changePhoto() async {
    if (_saving) return;
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 640,
        maxHeight: 640,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted || bytes.isEmpty) return;
      setState(() => _saving = true);
      final active = widget.profiles.activeProfile;
      final oldPath = active.avatarPath;
      await widget.profiles.saveOnboardingProfile(
        name: active.name,
        avatarBytes: bytes,
      );
      // The photo is always saved as avatar.jpg: drop the cached old one.
      final newPath = widget.profiles.activeProfile.avatarPath;
      for (final p in {?oldPath, ?newPath}) {
        await FileImage(File(p)).evict();
      }
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {
      if (mounted) _toast('No se pudo cambiar la foto.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editName() async {
    final active = widget.profiles.activeProfile;
    final ctrl = TextEditingController(text: active.name);
    final name = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Tu nombre'),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(
            controller: ctrl,
            autofocus: true,
            maxLength: 40,
            textCapitalization: TextCapitalization.words,
            placeholder: 'Nombre de usuario',
            onSubmitted: (v) => Navigator.of(ctx).pop(v),
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty || trimmed == active.name) return;
    if (trimmed.length < 2) {
      _toast('El nombre necesita al menos 2 letras.');
      return;
    }
    await widget.profiles.renameProfile(active.id, trimmed);
    BackupDao.scheduleBackup(reason: 'profile_name');
  }

  void _toast(String text) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        content: Text(text),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _openArtist(String id, String name) {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(
        builder: (_) => ArtistView(
          browseId: id,
          initialName: name,
          ytmDao: widget.ytmDao,
          player: widget.player,
          downloads: widget.downloads,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playlists = PlaylistScope.maybeOf(context);
    return CupertinoPageScaffold(
      backgroundColor: AppleMusicTheme.bg(context),
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Perfil'),
        border: null,
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([
          widget.profiles,
          widget.history,
          widget.downloads,
          TasteDao.active,
          CloudSyncController.instance,
          ?playlists,
        ]),
        builder: (context, _) {
          final stats = _ProfileStats.from(
            widget.history.entries,
            TasteDao.active.value,
          );
          return ListView(
            padding: const EdgeInsets.fromLTRB(0, 100, 0, 140),
            children: [
              _header(context),
              const SizedBox(height: 22),
              _statsRow(
                context,
                stats,
                downloads: widget.downloads.downloads.length,
                playlists: playlists?.playlists.length ?? 0,
              ),
              if (stats.topArtist != null) ...[
                const SizedBox(height: 22),
                _fanCard(context, stats),
              ],
              if (stats.artists.isNotEmpty) ...[
                _sectionTitle(context, 'Artistas que más escuchas'),
                _artistsShelf(context, stats.artists),
              ],
              if (stats.tracks.isNotEmpty) ...[
                _sectionTitle(context, 'Canciones que más repites'),
                for (var i = 0; i < stats.tracks.length; i++)
                  _trackRow(context, stats.tracks, i),
              ],
              if (stats.artists.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(32, 28, 32, 0),
                  child: Text(
                    'Escucha música y aquí aparecerán tus artistas y '
                    'canciones favoritas.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 14,
                    ),
                  ),
                ),
              const SizedBox(height: 26),
              _actions(context),
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 14, 32, 0),
                child: Text(
                  'Tus estadísticas se calculan en este teléfono con las '
                  'últimas canciones que escuchaste.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppleMusicTheme.labelTertiary(context),
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _header(BuildContext context) {
    final active = widget.profiles.activeProfile;
    final avatarPath = active.avatarPath;
    final hasAvatar = avatarPath != null && File(avatarPath).existsSync();
    final since = active.createdAt;
    final taste = TasteDao.active.value;
    final genres = [
      for (final id in taste?.topGenres.take(4) ?? const <String>[])
        ?TasteDao.genreById(id)?.label,
    ];

    return Column(
      children: [
        GestureDetector(
          onTap: _changePhoto,
          child: Stack(
            alignment: Alignment.bottomRight,
            children: [
              Container(
                width: 116,
                height: 116,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active.color,
                  boxShadow: [
                    BoxShadow(
                      color: active.color.withValues(alpha: 0.45),
                      blurRadius: 36,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                alignment: Alignment.center,
                child: _saving
                    ? const CupertinoActivityIndicator(
                        color: CupertinoColors.white,
                      )
                    : hasAvatar
                    ? Image.file(
                        File(avatarPath),
                        width: 116,
                        height: 116,
                        fit: BoxFit.cover,
                      )
                    : Text(
                        active.initials,
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 38,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: AppleMusicTheme.accent,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppleMusicTheme.bg(context),
                    width: 3,
                  ),
                ),
                child: const Icon(
                  CupertinoIcons.camera_fill,
                  color: CupertinoColors.white,
                  size: 15,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        GestureDetector(
          onTap: _editName,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    active.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  CupertinoIcons.pencil,
                  size: 20,
                  color: AppleMusicTheme.labelSecondary(context),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'En Apolo desde ${_months[since.month - 1]} de ${since.year}',
          style: TextStyle(
            color: AppleMusicTheme.labelSecondary(context),
            fontSize: 14,
          ),
        ),
        if (genres.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final g in genres)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppleMusicTheme.accentSoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    g,
                    style: const TextStyle(
                      color: AppleMusicTheme.accent,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _statsRow(
    BuildContext context,
    _ProfileStats stats, {
    required int downloads,
    required int playlists,
  }) {
    Widget cell(String value, String label) => Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              color: AppleMusicTheme.labelPrimary(context),
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              color: AppleMusicTheme.labelSecondary(context),
              fontSize: 12,
            ),
          ),
        ],
      ),
    );

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        color: AppleMusicTheme.surface(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          cell(_compact(stats.plays), 'escuchas'),
          cell(_compact(stats.minutes), 'minutos'),
          cell(_compact(downloads), 'descargas'),
          cell(_compact(playlists), 'playlists'),
        ],
      ),
    );
  }

  static String _compact(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 10000) return '${(n / 1000).round()}k';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
    return '$n';
  }

  Widget _fanCard(BuildContext context, _ProfileStats stats) {
    final top = stats.topArtist!;
    final share = stats.plays == 0
        ? 0
        : (top.plays * 100 / stats.plays).round();
    final title = share >= 40
        ? 'Tu corazón tiene dueño'
        : share >= 20
        ? 'Fan de hueso colorado'
        : 'Tu artista #1';
    return GestureDetector(
      onTap: top.id == null ? null : () => _openArtist(top.id!, top.name),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFFA243C), Color(0xFF8E2DE2)],
          ),
        ),
        child: Row(
          children: [
            ArtworkImage(thumbs: top.thumbs, size: 64, round: true),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xCCFFFFFF),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    top.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: CupertinoColors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                  Text(
                    '$share% de lo que escuchas · ${top.plays} escuchas',
                    style: const TextStyle(
                      color: Color(0xDDFFFFFF),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 26, 20, 10),
    child: Text(
      text,
      style: TextStyle(
        color: AppleMusicTheme.labelPrimary(context),
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
    ),
  );

  Widget _artistsShelf(BuildContext context, List<_ArtistStat> artists) {
    return SizedBox(
      height: 128,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: artists.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, i) {
          final a = artists[i];
          return GestureDetector(
            onTap: a.id == null ? null : () => _openArtist(a.id!, a.name),
            child: SizedBox(
              width: 84,
              child: Column(
                children: [
                  ArtworkImage(thumbs: a.thumbs, size: 84, round: true),
                  const SizedBox(height: 6),
                  Text(
                    a.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${a.plays} escuchas',
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _trackRow(BuildContext context, List<PlayHistoryEntry> tracks, int i) {
    final e = tracks[i];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.player.playQueue([
        for (final t in tracks) t.track,
      ], startIndex: i),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: Text(
                '${i + 1}',
                style: TextStyle(
                  color: AppleMusicTheme.labelSecondary(context),
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ArtworkImage(thumbs: e.track.thumbs, size: 48, borderRadius: 6),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelPrimary(context),
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    e.track.artistLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppleMusicTheme.labelSecondary(context),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              e.plays == 1 ? '1 vez' : '${e.plays} veces',
              style: TextStyle(
                color: AppleMusicTheme.labelSecondary(context),
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actions(BuildContext context) {
    final primary = AppleMusicTheme.labelPrimary(context);
    final count = TasteDao.active.value?.artists.length ?? 0;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: AppleMusicTheme.surface(context),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          CupertinoListTile(
            leading: const Icon(
              CupertinoIcons.person_2_fill,
              color: AppleMusicTheme.accent,
            ),
            title: Text(
              'Tus artistas favoritos',
              style: TextStyle(color: primary),
            ),
            additionalInfo: count > 0 ? Text('$count') : null,
            trailing: const CupertinoListTileChevron(),
            onTap: () => ArtistPickerView.open(
              context,
              ytmDao: widget.ytmDao,
              profiles: widget.profiles,
            ),
          ),
          Container(
            height: 0.5,
            margin: const EdgeInsets.only(left: 56),
            color: AppleMusicTheme.separator(context),
          ),
          CupertinoListTile(
            leading: const Icon(
              CupertinoIcons.person_crop_circle_badge_plus,
              color: AppleMusicTheme.accent,
            ),
            title: Text('Cambiar de perfil', style: TextStyle(color: primary)),
            additionalInfo: widget.profiles.profiles.length > 1
                ? Text('${widget.profiles.profiles.length}')
                : null,
            trailing: const CupertinoListTileChevron(),
            onTap: () =>
                ProfileSwitcherSheet.show(context, profiles: widget.profiles),
          ),
          Container(
            height: 0.5,
            margin: const EdgeInsets.only(left: 56),
            color: AppleMusicTheme.separator(context),
          ),
          CupertinoListTile(
            leading: const Icon(
              CupertinoIcons.cloud_fill,
              color: AppleMusicTheme.accent,
            ),
            title: Text('Cuenta en la nube', style: TextStyle(color: primary)),
            additionalInfo: Text(
              CloudSyncController.instance.signedIn ? 'Conectada' : 'Opcional',
            ),
            trailing: const CupertinoListTileChevron(),
            onTap: () => CloudAccountView.open(context),
          ),
        ],
      ),
    );
  }
}

class _ArtistStat {
  final String? id;
  final String name;
  final List<ThumbDto> thumbs;
  int plays;

  _ArtistStat({
    required this.id,
    required this.name,
    required this.thumbs,
    required this.plays,
  });
}

/// Numbers for the profile page, from the listening history kept on the
/// phone (the last songs played, with how many times each).
class _ProfileStats {
  final int plays;
  final int minutes;
  final List<_ArtistStat> artists;
  final List<PlayHistoryEntry> tracks;

  const _ProfileStats({
    required this.plays,
    required this.minutes,
    required this.artists,
    required this.tracks,
  });

  _ArtistStat? get topArtist => artists.isEmpty ? null : artists.first;

  factory _ProfileStats.from(
    List<PlayHistoryEntry> entries,
    TasteProfileDto? taste,
  ) {
    var plays = 0;
    var seconds = 0;
    final byArtist = <String, _ArtistStat>{};
    // Photos of the artists picked in "Tus artistas favoritos", by name.
    final photos = <String, TasteArtistDto>{
      for (final a in [...?taste?.artists, ...?taste?.related])
        a.name.toLowerCase(): a,
    };
    for (final e in entries) {
      plays += e.plays;
      seconds += e.plays * (e.track.durationSeconds ?? 180);
      if (e.track.artists.isEmpty) continue;
      final artist = e.track.artists.first;
      final name = artist.name.trim();
      if (name.isEmpty) continue;
      final key = name.toLowerCase();
      final known = photos[key];
      final stat = byArtist.putIfAbsent(
        key,
        () => _ArtistStat(
          id: artist.id ?? known?.id,
          name: name,
          // Their photo when we have it, else the cover of their song.
          thumbs: known?.thumbs ?? e.track.thumbs,
          plays: 0,
        ),
      );
      stat.plays += e.plays;
    }
    final artists = byArtist.values.toList()
      ..sort((a, b) => b.plays.compareTo(a.plays));
    final tracks = entries.toList()..sort((a, b) => b.plays.compareTo(a.plays));
    return _ProfileStats(
      plays: plays,
      minutes: seconds ~/ 60,
      artists: artists.take(10).toList(),
      tracks: tracks.take(5).toList(),
    );
  }
}

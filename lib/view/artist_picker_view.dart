import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/profile_controller.dart';
import '../dao/taste_dao.dart';
import '../dao/ytm_dao.dart';
import '../dto/taste_dto.dart';
import '../dto/track_dto.dart';
import 'widgets/artwork_image.dart';

/// "Elige artistas que te gusten": grid of artists grouped by genre. Tapping
/// one selects it and opens its similar artists right after it (pick C-Kan
/// and MC Davo, Cartel de Santa... appear). At least [TasteDao.minArtists]
/// are required; the picks and their genres are saved as the profile's taste
/// and feed "Mix global".
class ArtistPickerView extends StatefulWidget {
  final YtmDao ytmDao;
  final ProfileController profiles;

  /// First run: there's no way back, only "Listo" (or skip when offline).
  final bool mandatory;

  const ArtistPickerView({
    super.key,
    required this.ytmDao,
    required this.profiles,
    this.mandatory = false,
  });

  static Future<void> open(
    BuildContext context, {
    required YtmDao ytmDao,
    required ProfileController profiles,
    bool mandatory = false,
  }) {
    return Navigator.of(context, rootNavigator: true).push(
      CupertinoPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => ArtistPickerView(
          ytmDao: ytmDao,
          profiles: profiles,
          mandatory: mandatory,
        ),
      ),
    );
  }

  /// Shown once, on a fresh install (people updating aren't interrupted;
  /// they find it in Ajustes). Skipped if the profile already has a taste.
  static Future<void> maybeShowFirstRun(
    BuildContext context, {
    required YtmDao ytmDao,
    required ProfileController profiles,
    required bool freshInstall,
  }) async {
    if (await TasteDao.setupDone()) return;
    final existing = await TasteDao.load(profiles.activeProfileId);
    if (!freshInstall || existing != null) {
      await TasteDao.markSetupDone();
      return;
    }
    if (!context.mounted) return;
    await open(context, ytmDao: ytmDao, profiles: profiles, mandatory: true);
  }

  @override
  State<ArtistPickerView> createState() => _ArtistPickerViewState();
}

class _ArtistPickerViewState extends State<ArtistPickerView> {
  static const int _initialPerGenre = 3;
  static const Color _bg = Color(0xFF0B0B0D);

  /// Every artist seen, by browse id (genres merged across sources).
  final Map<String, TasteArtistDto> _known = {};

  /// Artist ids shown under "Todos" and under each genre chip, in order.
  final List<String> _all = [];
  final Map<String, List<String>> _byGenre = {};
  final Set<String> _genreLoaded = {};

  /// Picked ids, in the order they were picked.
  final List<String> _selected = [];

  /// Artists whose similar artists were already fetched.
  final Set<String> _expanded = {};

  final Map<String, Future<TasteArtistDto?>> _resolving = {};

  /// Similar artists YouTube Music gave for each artist (by browse id).
  final Map<String, List<String>> _similarOf = {};

  String? _genre; // null = Todos
  int _pending = 0;
  bool _failed = false;
  bool _saving = false;

  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;
  String _query = '';
  List<String>? _searchResults;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    // Opened from Ajustes: start from what was picked before.
    final saved = await TasteDao.load(widget.profiles.activeProfileId);
    if (saved != null && mounted) {
      setState(() {
        for (final a in saved.artists) {
          _known[a.id] = a;
          if (!_all.contains(a.id)) _all.add(a.id);
          if (!_selected.contains(a.id)) _selected.add(a.id);
          _expanded.add(a.id);
        }
      });
    }
    // A few artists from every genre, interleaved so the grid looks varied.
    final jobs = <(String, String)>[];
    for (var i = 0; i < _initialPerGenre; i++) {
      for (final g in TasteDao.genres) {
        if (i < g.artists.length) jobs.add((g.id, g.artists[i]));
      }
    }
    await _runPool(jobs, (job) async {
      final a = await _resolve(job.$2, job.$1);
      if (a == null || !mounted) return;
      setState(() {
        if (!_all.contains(a.id)) _all.add(a.id);
      });
    });
    if (mounted) setState(() => _failed = _all.isEmpty);
  }

  /// Runs [jobs] at most 6 at a time.
  Future<void> _runPool<T>(List<T> jobs, Future<void> Function(T) run) async {
    var next = 0;
    if (mounted) setState(() => _pending += jobs.length);
    Future<void> worker() async {
      while (next < jobs.length) {
        final job = jobs[next++];
        try {
          await run(job);
        } catch (_) {}
        if (mounted) setState(() => _pending--);
      }
    }

    await Future.wait(List.generate(6, (_) => worker()));
  }

  TasteArtistDto _remember(TasteArtistDto a) {
    final prev = _known[a.id];
    if (prev == null) {
      _known[a.id] = a;
      return a;
    }
    final merged = {...prev.genres, ...a.genres}.toList();
    final out = prev.copyWith(genres: merged);
    _known[a.id] = out;
    return out;
  }

  /// Finds an artist by name on YouTube Music (first artist result).
  Future<TasteArtistDto?> _resolve(String name, String? genreId) {
    final key = name.toLowerCase();
    return _resolving
        .putIfAbsent(key, () async {
          try {
            final cards = await widget.ytmDao.searchCards(
              name,
              filter: SearchFilter.artists,
            );
            final card = cards.firstWhere(
              (c) =>
                  c.target.kind == TargetKind.artist &&
                  (c.target.id ?? '').isNotEmpty,
            );
            return TasteArtistDto(
              id: card.target.id!,
              name: card.title,
              thumbs: card.thumbs,
              genres: [?genreId],
            );
          } catch (_) {
            return null;
          }
        })
        .then(
          (a) => a == null
              ? null
              : _remember(
                  genreId == null || a.genres.contains(genreId)
                      ? a
                      : a.copyWith(genres: [...a.genres, genreId]),
                ),
        );
  }

  Future<void> _openGenre(String? id) async {
    HapticFeedback.selectionClick();
    setState(() => _genre = id);
    if (id == null || _genreLoaded.contains(id)) return;
    _genreLoaded.add(id);
    final g = TasteDao.genreById(id)!;
    _byGenre[id] = [];
    await _runPool(g.artists, (name) async {
      final a = await _resolve(name, id);
      if (a == null || !mounted) return;
      setState(() {
        final list = _byGenre[id]!;
        if (!list.contains(a.id)) list.add(a.id);
      });
    });
    // Beyond the hand-picked ones: whatever YouTube Music lists for the genre.
    try {
      final cards = await widget.ytmDao.searchCards(
        g.query,
        filter: SearchFilter.artists,
      );
      if (!mounted) return;
      setState(() {
        final list = _byGenre[id]!;
        for (final c in cards) {
          final cid = c.target.id;
          if (c.target.kind != TargetKind.artist ||
              cid == null ||
              cid.isEmpty) {
            continue;
          }
          _remember(
            TasteArtistDto(
              id: cid,
              name: c.title,
              thumbs: c.thumbs,
              genres: [id],
            ),
          );
          if (!list.contains(cid)) list.add(cid);
        }
      });
    } catch (_) {}
  }

  void _onSearchChanged(String text) {
    _debounce?.cancel();
    final q = text.trim();
    if (q.isEmpty) {
      setState(() {
        _query = '';
        _searchResults = null;
        _searching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 380), () => _search(q));
  }

  Future<void> _search(String q) async {
    setState(() {
      _query = q;
      _searching = true;
    });
    try {
      final cards = await widget.ytmDao.searchCards(
        q,
        filter: SearchFilter.artists,
      );
      if (!mounted || _query != q) return;
      final ids = <String>[];
      for (final c in cards) {
        final id = c.target.id;
        if (c.target.kind != TargetKind.artist || id == null || id.isEmpty) {
          continue;
        }
        _remember(TasteArtistDto(id: id, name: c.title, thumbs: c.thumbs));
        if (!ids.contains(id)) ids.add(id);
      }
      setState(() {
        _searchResults = ids;
        _searching = false;
      });
    } catch (_) {
      if (mounted && _query == q) {
        setState(() {
          _searchResults = const [];
          _searching = false;
        });
      }
    }
  }

  /// The list the grid is showing right now.
  List<String> get _visible {
    if (_searchResults != null) return _searchResults!;
    if (_genre != null) return _byGenre[_genre] ?? const [];
    return _all;
  }

  Future<void> _toggle(String id) async {
    final picked = _selected.contains(id);
    HapticFeedback.lightImpact();
    setState(() {
      if (picked) {
        _selected.remove(id);
      } else {
        _selected.add(id);
        // Picked from search or a genre: also show it under "Todos".
        if (!_all.contains(id)) _all.insert(0, id);
      }
    });
    if (picked || _expanded.contains(id)) return;
    _expanded.add(id);
    await _insertSimilar(id);
  }

  /// Puts the artist's "Fans también escuchan" right after it.
  Future<void> _insertSimilar(String id) async {
    final parent = _known[id];
    if (parent == null) return;
    try {
      final page = await widget.ytmDao.fetchArtist(id);
      if (!mounted) return;
      final similar = <String>[];
      for (final c in page.similar) {
        final sid = c.target.id;
        if (c.target.kind != TargetKind.artist || sid == null || sid.isEmpty) {
          continue;
        }
        if (sid == id) continue;
        final prev = _known[sid];
        _known[sid] = TasteArtistDto(
          id: sid,
          name: prev?.name ?? c.title,
          thumbs: (prev?.thumbs.isNotEmpty ?? false) ? prev!.thumbs : c.thumbs,
          genres: {...?prev?.genres, ...parent.genres}.toList(),
          similarTo: prev?.similarTo ?? id,
        );
        if (!similar.contains(sid)) similar.add(sid);
      }
      _similarOf[id] = similar;
      if (similar.isEmpty) return;
      setState(() {
        // All of them go right after the picked artist; ones already shown
        // elsewhere (and not picked) move next to it so the group is visible.
        void insertInto(List<String> list) {
          final group = similar.where((s) => !_selected.contains(s)).toList();
          list.removeWhere(group.contains);
          final at = list.indexOf(id);
          list.insertAll(at < 0 ? list.length : at + 1, group);
        }

        insertInto(_all);
        final g = _genre;
        if (g != null && _byGenre[g] != null) insertInto(_byGenre[g]!);
        if (_searchResults != null) {
          _searchResults = [..._searchResults!];
          insertInto(_searchResults!);
        }
      });
    } catch (_) {}
  }

  Future<void> _finish() async {
    if (_saving) return;
    setState(() => _saving = true);
    final artists = [
      for (final id in _selected)
        if (_known[id] != null) _known[id]!,
    ];
    // The circle Mix global draws from: similar artists of the picks and of
    // those, all from YouTube Music (reuses the lists already fetched).
    final known = <String, List<TasteArtistDto>>{
      for (final e in _similarOf.entries)
        e.key: [
          for (final sid in e.value)
            if (_known[sid] != null) _known[sid]!,
        ],
    };
    var taste = TasteProfileDto.fromArtists(artists);
    try {
      final circle = await TasteDao.buildCircle(
        widget.ytmDao,
        artists,
        known: known,
      );
      taste = taste.withCircle(circle.related, circle.extended);
    } catch (_) {
      // Offline: Mix global fills the circle in when it builds.
    }
    try {
      await TasteDao.save(widget.profiles.activeProfileId, taste);
    } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _skip() async {
    await TasteDao.markSetupDone();
    if (mounted) Navigator.of(context).pop();
  }

  void _retry() {
    setState(() {
      _failed = false;
      _resolving.clear();
    });
    unawaited(_start());
  }

  @override
  Widget build(BuildContext context) {
    final count = _selected.length;
    final ready = count >= TasteDao.minArtists;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return PopScope(
      canPop: !widget.mandatory,
      child: CupertinoPageScaffold(
        backgroundColor: _bg,
        child: Stack(
          children: [
            CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverSafeArea(
                  bottom: false,
                  sliver: SliverToBoxAdapter(child: _header()),
                ),
                if (_searchResults == null)
                  SliverToBoxAdapter(child: _genreChips()),
                const SliverToBoxAdapter(child: SizedBox(height: 14)),
                ..._gridSlivers(),
                SliverToBoxAdapter(child: SizedBox(height: 120 + bottomInset)),
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _bottomBar(count, ready, bottomInset),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Elige artistas que te gusten',
                  style: TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                    height: 1.1,
                  ),
                ),
              ),
              if (!widget.mandatory)
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(32, 32),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Icon(
                    CupertinoIcons.xmark_circle_fill,
                    color: Color(0x66FFFFFF),
                    size: 28,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Elige al menos 10. Cuando tocas uno te mostramos artistas parecidos, '
            'y con eso armamos tu Mix global.',
            style: TextStyle(
              color: Color(0xAAFFFFFF),
              fontSize: 14,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 14),
          CupertinoSearchTextField(
            controller: _searchCtrl,
            placeholder: 'Buscar artistas',
            onChanged: _onSearchChanged,
            style: const TextStyle(color: CupertinoColors.white),
            backgroundColor: const Color(0xFF1F1F23),
            itemColor: const Color(0x99FFFFFF),
          ),
        ],
      ),
    );
  }

  Widget _genreChips() {
    Widget chip(String? id, String label) {
      final active = _genre == id;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: GestureDetector(
          onTap: () => _openGenre(id),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: active ? AppleMusicTheme.accent : const Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: active ? CupertinoColors.white : const Color(0xDDFFFFFF),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 14, 12, 0),
        children: [
          chip(null, 'Todos'),
          for (final g in TasteDao.genres) chip(g.id, g.label),
        ],
      ),
    );
  }

  List<Widget> _gridSlivers() {
    final ids = _visible;
    final loading = _searching || (ids.isEmpty && _pending > 0);

    if (_failed && _searchResults == null && _genre == null) {
      return [SliverToBoxAdapter(child: _offlineBox())];
    }
    if (ids.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 60),
            child: Center(
              child: loading
                  ? const CupertinoActivityIndicator(radius: 14)
                  : Text(
                      _searchResults != null
                          ? 'Sin resultados para “$_query”'
                          : 'Nada por aquí todavía',
                      style: const TextStyle(color: Color(0x99FFFFFF)),
                    ),
            ),
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 14,
            crossAxisSpacing: 10,
            childAspectRatio: 0.78,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) {
              final a = _known[ids[i]]!;
              return _ArtistTile(
                key: ValueKey(a.id),
                artist: a,
                selected: _selected.contains(a.id),
                onTap: () => _toggle(a.id),
              );
            },
            childCount: ids.length,
            findChildIndexCallback: (key) {
              final i = ids.indexOf((key as ValueKey<String>).value);
              return i < 0 ? null : i;
            },
          ),
        ),
      ),
      if (_pending > 0 && _searchResults == null)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(top: 18),
            child: CupertinoActivityIndicator(),
          ),
        ),
    ];
  }

  Widget _offlineBox() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 60, 28, 0),
      child: Column(
        children: [
          const Icon(
            CupertinoIcons.wifi_slash,
            color: Color(0x88FFFFFF),
            size: 42,
          ),
          const SizedBox(height: 12),
          const Text(
            'No pudimos cargar artistas.\nRevisa tu conexión.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 15),
          ),
          const SizedBox(height: 16),
          CupertinoButton.filled(
            onPressed: _retry,
            child: const Text('Reintentar'),
          ),
          if (widget.mandatory)
            CupertinoButton(
              onPressed: _skip,
              child: const Text(
                'Omitir por ahora',
                style: TextStyle(color: Color(0x99FFFFFF)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _bottomBar(int count, bool ready, double bottomInset) {
    final missing = TasteDao.minArtists - count;
    return IgnorePointer(
      ignoring: false,
      child: Container(
        padding: EdgeInsets.fromLTRB(20, 28, 20, 14 + bottomInset),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x000B0B0D), Color(0xF20B0B0D), _bg],
            stops: [0, 0.4, 1],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Text(
                ready
                    ? '$count artistas seleccionados'
                    : missing == 1
                    ? 'Elige 1 más'
                    : 'Elige $missing más',
                key: ValueKey(count),
                style: const TextStyle(color: Color(0xBBFFFFFF), fontSize: 13),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: CupertinoButton(
                color: ready ? AppleMusicTheme.accent : const Color(0xFF2A2A2E),
                disabledColor: const Color(0xFF2A2A2E),
                borderRadius: BorderRadius.circular(26),
                onPressed: ready && !_saving ? _finish : null,
                child: _saving
                    ? const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CupertinoActivityIndicator(
                            color: CupertinoColors.white,
                          ),
                          SizedBox(width: 10),
                          Text(
                            'Armando tu Mix global…',
                            style: TextStyle(
                              color: CupertinoColors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      )
                    : Text(
                        'Listo',
                        style: TextStyle(
                          color: ready
                              ? CupertinoColors.white
                              : const Color(0x66FFFFFF),
                          fontWeight: FontWeight.w700,
                          fontSize: 17,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArtistTile extends StatelessWidget {
  final TasteArtistDto artist;
  final bool selected;
  final VoidCallback onTap;

  const _ArtistTile({
    super.key,
    required this.artist,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Fades and grows in once, when the tile first appears (e.g. similar
    // artists opening after a pick).
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(scale: 0.85 + 0.15 * t, child: child),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, c) {
            final size = c.maxWidth - 8;
            return Column(
              children: [
                AnimatedScale(
                  scale: selected ? 0.92 : 1,
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected
                                ? AppleMusicTheme.accent
                                : const Color(0x00000000),
                            width: 2.5,
                          ),
                        ),
                        child: ArtworkImage(
                          thumbs: artist.thumbs,
                          size: size - 11,
                          round: true,
                          cdnPx: 226,
                        ),
                      ),
                      Positioned(
                        right: 2,
                        bottom: 2,
                        child: AnimatedScale(
                          scale: selected ? 1 : 0,
                          duration: const Duration(milliseconds: 180),
                          curve: Curves.easeOutBack,
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: AppleMusicTheme.accent,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFF0B0B0D),
                                width: 2,
                              ),
                            ),
                            child: const Icon(
                              CupertinoIcons.checkmark_alt,
                              size: 15,
                              color: CupertinoColors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  artist.name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected
                        ? CupertinoColors.white
                        : const Color(0xDDFFFFFF),
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    height: 1.15,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/download_controller.dart';
import '../../controller/lyrics_controller.dart';
import '../../controller/player_controller.dart';
import '../../dto/lyrics_dto.dart';
import '../../dto/track_dto.dart';
import 'community_lyrics_banner.dart';

/// Modal sheet that lets the user paste or write custom lyrics (including
/// `[Verso]` / `[Coro]` sections), interactively tap-to-sync each line to
/// the playing audio, and save both the synced lyrics and the song locally.
class CustomLyricsEditorSheet extends StatefulWidget {
  final TrackDto track;
  final PlayerController player;
  final LyricsController lyrics;
  final DownloadController? downloads;

  const CustomLyricsEditorSheet({
    super.key,
    required this.track,
    required this.player,
    required this.lyrics,
    this.downloads,
  });

  static Future<void> show(
    BuildContext context, {
    required TrackDto track,
    required PlayerController player,
    required LyricsController lyrics,
    DownloadController? downloads,
  }) {
    return showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => CustomLyricsEditorSheet(
        track: track,
        player: player,
        lyrics: lyrics,
        downloads: downloads,
      ),
    );
  }

  @override
  State<CustomLyricsEditorSheet> createState() =>
      _CustomLyricsEditorSheetState();
}

class _CustomLyricsEditorSheetState extends State<CustomLyricsEditorSheet> {
  final TextEditingController _textCtrl = TextEditingController();
  final ScrollController _syncScroll = ScrollController();

  bool _syncStep = false;
  bool _stripSectionTags = true;
  bool _saving = false;
  String? _error;

  List<String> _lines = [];
  List<int?> _timestampsMs = [];
  int _cursor = 0;

  static final RegExp _sectionTagPattern = RegExp(
    r'^\[(?:verso|coro|estribillo|puente|intro|outro|pre-?coro|solo|instrumental|verse|chorus|bridge|hook).*?\]$',
    caseSensitive: false,
  );

  @override
  void initState() {
    super.initState();
    final existing = widget.lyrics.activeLyrics;
    if (existing != null && existing.lines.isNotEmpty) {
      final text = existing.lines
          .where((l) => !l.instrumental && l.text.trim().isNotEmpty)
          .map((l) => l.text.trim())
          .join('\n');
      _textCtrl.text = text;
    }
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    _syncScroll.dispose();
    super.dispose();
  }

  List<String> _parseInputLines() {
    final raw = _textCtrl.text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty);
    if (_stripSectionTags) {
      return raw.where((l) => !_sectionTagPattern.hasMatch(l)).toList();
    }
    return raw.toList();
  }

  void _goToSyncStep() {
    final parsed = _parseInputLines();
    if (parsed.isEmpty) {
      setState(() => _error = 'Pega o escribe al menos una línea de letra.');
      return;
    }
    setState(() {
      _error = null;
      _lines = parsed;
      _timestampsMs = List<int?>.filled(parsed.length, null);
      _cursor = 0;
      _syncStep = true;
    });
  }

  void _stampCurrentLine() {
    if (_cursor >= _lines.length) return;
    final posMs = widget.player.position.inMilliseconds;
    setState(() {
      _timestampsMs[_cursor] = posMs;
      if (_cursor < _lines.length) {
        _cursor++;
      }
    });
    _scrollSyncList();
  }

  void _undoLastStamp() {
    if (_cursor <= 0) return;
    setState(() {
      _cursor--;
      _timestampsMs[_cursor] = null;
    });
    _scrollSyncList();
  }

  void _autoDistributeRemaining() {
    if (_lines.isEmpty) return;
    final totalMs = widget.player.duration.inMilliseconds > 0
        ? widget.player.duration.inMilliseconds
        : (_lines.length * 4000);
    final startIdx = _cursor.clamp(0, _lines.length - 1);
    final startMs = startIdx > 0 && _timestampsMs[startIdx - 1] != null
        ? _timestampsMs[startIdx - 1]! + 2500
        : widget.player.position.inMilliseconds;
    final remainingCount = _lines.length - startIdx;
    final spanMs = (totalMs - startMs).clamp(remainingCount * 1500, totalMs);
    final stepMs = (spanMs / remainingCount).round();

    setState(() {
      for (var i = startIdx; i < _lines.length; i++) {
        _timestampsMs[i] = startMs + (i - startIdx) * stepMs;
      }
      _cursor = _lines.length;
    });
  }

  void _scrollSyncList() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_syncScroll.hasClients) return;
      final target = (_cursor * 44.0 - 80).clamp(
        0.0,
        _syncScroll.position.maxScrollExtent,
      );
      _syncScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _save({required bool synced}) async {
    if (_saving) return;
    final linesToSave = synced ? _lines : _parseInputLines();
    if (linesToSave.isEmpty) {
      setState(() => _error = 'Pega o escribe al menos una línea de letra.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final hasAnyTimestamp =
          synced && _timestampsMs.any((t) => t != null);
      final totalMs = widget.player.duration.inMilliseconds;

      final dtoLines = <LyricLineDto>[];
      if (hasAnyTimestamp) {
        // Fill any unmarked trailing lines sequentially
        final resolved = List<int>.filled(linesToSave.length, 0);
        var lastMs = 0;
        for (var i = 0; i < linesToSave.length; i++) {
          final ts = _timestampsMs[i];
          if (ts != null) {
            lastMs = ts;
            resolved[i] = ts;
          } else {
            lastMs += 3000;
            resolved[i] = lastMs;
          }
        }
        for (var i = 0; i < linesToSave.length; i++) {
          final start = resolved[i];
          final nextStart = i + 1 < linesToSave.length
              ? resolved[i + 1]
              : (totalMs > start ? totalMs : start + 4000);
          final dur = (nextStart - start).clamp(500, 30000);
          dtoLines.add(
            LyricLineDto(
              startMs: start,
              durMs: dur,
              text: linesToSave[i],
            ),
          );
        }
      } else {
        for (final text in linesToSave) {
          dtoLines.add(LyricLineDto(startMs: 0, durMs: 0, text: text));
        }
      }

      // Offer the community only songs that no lyrics provider covers.
      final noOtherLyrics = widget.lyrics.lyricsSet.sources.every(
        (src) =>
            src.provider == LyricsProvider.custom ||
            src.provider == LyricsProvider.community,
      );

      final customDto = LyricsDto(
        lines: dtoLines,
        sync: hasAnyTimestamp ? LyricsSyncType.line : LyricsSyncType.none,
        provider: LyricsProvider.custom,
      );

      await widget.lyrics.saveCustomLyrics(widget.track, customDto);

      // Ensure the song itself is also saved locally so custom lyrics + audio
      // stay available offline.
      if (widget.downloads != null &&
          !widget.downloads!.isDownloaded(widget.track.id)) {
        unawaited(widget.downloads!.downloadTrack(widget.track));
      }

      if (!mounted) return;
      final rootContext = Navigator.of(context, rootNavigator: true).context;
      Navigator.of(context).pop();
      if (noOtherLyrics && rootContext.mounted) {
        await shareLyricsWithCommunity(
          rootContext,
          widget.lyrics,
          widget.track,
          customDto,
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'No se pudo guardar la letra.';
      });
    }
  }

  String _fmtMs(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final m = (clamped ~/ 60000).toString().padLeft(2, '0');
    final s = ((clamped % 60000) ~/ 1000).toString().padLeft(2, '0');
    final d = ((clamped % 1000) ~/ 100).toString();
    return '$m:$s.$d';
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad =
        MediaQuery.of(context).viewInsets.bottom +
        MediaQuery.of(context).padding.bottom;

    return Container(
      height: MediaQuery.of(context).size.height * 0.86,
      decoration: const BoxDecoration(
        color: AppleMusicTheme.surfaceDark,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: Color(0x28FFFFFF), width: 0.8),
        ),
      ),
      padding: EdgeInsets.fromLTRB(18, 12, 18, bottomPad + 16),
      child: Column(
        children: [
          Container(
            width: 40,
            height: 5,
            decoration: BoxDecoration(
              color: const Color(0x44FFFFFF),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (_syncStep)
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  onPressed: () => setState(() => _syncStep = false),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(CupertinoIcons.chevron_back, size: 18),
                      SizedBox(width: 2),
                      Text('Editar', style: TextStyle(fontSize: 15)),
                    ],
                  ),
                )
              else
                const SizedBox(width: 56),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      _syncStep ? 'Sincronizar letra' : 'Letra propia',
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      widget.track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0x99FFFFFF),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                onPressed: () => Navigator.of(context).pop(),
                child: const Text(
                  'Cerrar',
                  style: TextStyle(color: Color(0xAAFFFFFF), fontSize: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _error!,
                style: const TextStyle(
                  color: CupertinoColors.systemRed,
                  fontSize: 13,
                ),
              ),
            ),
          Expanded(
            child: _syncStep ? _buildSyncStep() : _buildPasteStep(),
          ),
        ],
      ),
    );
  }

  Widget _buildPasteStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Pega o escribe la letra de la canción. Después podrás sincronizar cada línea al ritmo del audio.',
          style: TextStyle(color: Color(0xAAFFFFFF), fontSize: 13),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: CupertinoTextField(
            controller: _textCtrl,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            padding: const EdgeInsets.all(14),
            placeholder: '[Verso]\nEscribe o pega tu letra aquí...',
            placeholderStyle: const TextStyle(color: Color(0x55FFFFFF)),
            style: const TextStyle(
              color: CupertinoColors.white,
              fontSize: 15,
              height: 1.4,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFF141416),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x26FFFFFF)),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Omitir etiquetas ([Verso], [Coro], etc.)',
                style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 13),
              ),
            ),
            CupertinoSwitch(
              value: _stripSectionTags,
              activeTrackColor: AppleMusicTheme.accent,
              onChanged: (v) => setState(() => _stripSectionTags = v),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(vertical: 13),
                color: const Color(0x24FFFFFF),
                borderRadius: BorderRadius.circular(12),
                onPressed: _saving ? null : () => _save(synced: false),
                child: const Text(
                  'Guardar sin sync',
                  style: TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(vertical: 13),
                color: AppleMusicTheme.accent,
                borderRadius: BorderRadius.circular(12),
                onPressed: _goToSyncStep,
                child: const Text(
                  'Sincronizar con audio →',
                  style: TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSyncStep() {
    return ListenableBuilder(
      listenable: widget.player,
      builder: (context, _) {
        final pos = widget.player.position;
        final done = _cursor >= _lines.length;

        return Column(
          children: [
            // Mini audio transport bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF141416),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0x22FFFFFF)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _fmtMs(pos.inMilliseconds),
                    style: const TextStyle(
                      color: AppleMusicTheme.accent,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        onPressed: () => widget.player.seek(Duration.zero),
                        child: const Icon(
                          CupertinoIcons.backward_end_fill,
                          color: CupertinoColors.white,
                          size: 18,
                        ),
                      ),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        onPressed: () {
                          final target = pos - const Duration(seconds: 5);
                          widget.player.seek(
                            target < Duration.zero ? Duration.zero : target,
                          );
                        },
                        child: const Text(
                          '-5s',
                          style: TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: Size.zero,
                        onPressed: widget.player.togglePlayPause,
                        child: Icon(
                          widget.player.isPlaying
                              ? CupertinoIcons.pause_circle_fill
                              : CupertinoIcons.play_circle_fill,
                          color: CupertinoColors.white,
                          size: 32,
                        ),
                      ),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        onPressed: () => widget.player.seek(
                          pos + const Duration(seconds: 5),
                        ),
                        child: const Text(
                          '+5s',
                          style: TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // Lines list
            Expanded(
              child: ListView.builder(
                controller: _syncScroll,
                itemCount: _lines.length,
                itemBuilder: (context, i) {
                  final isCurrent = i == _cursor;
                  final ts = _timestampsMs[i];
                  return GestureDetector(
                    onTap: () => setState(() => _cursor = i),
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? AppleMusicTheme.accent.withValues(alpha: 0.22)
                            : const Color(0x14FFFFFF),
                        borderRadius: BorderRadius.circular(10),
                        border: isCurrent
                            ? Border.all(color: AppleMusicTheme.accent)
                            : null,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 62,
                            child: Text(
                              ts != null ? _fmtMs(ts) : '--:--.-',
                              style: TextStyle(
                                color: ts != null
                                    ? AppleMusicTheme.accent
                                    : const Color(0x66FFFFFF),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              _lines[i],
                              style: TextStyle(
                                color: isCurrent
                                    ? CupertinoColors.white
                                    : const Color(0xCCFFFFFF),
                                fontSize: isCurrent ? 15 : 14,
                                fontWeight: isCurrent
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  color: const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(12),
                  onPressed: _cursor > 0 ? _undoLastStamp : null,
                  child: const Icon(
                    CupertinoIcons.arrow_uturn_left,
                    color: CupertinoColors.white,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    color: done
                        ? const Color(0xFF30D158)
                        : AppleMusicTheme.accent,
                    borderRadius: BorderRadius.circular(14),
                    onPressed: done
                        ? (_saving ? null : () => _save(synced: true))
                        : _stampCurrentLine,
                    child: _saving
                        ? const CupertinoActivityIndicator(
                            color: CupertinoColors.white,
                          )
                        : Text(
                            done
                                ? 'Guardar letra y canción'
                                : 'Marcar línea (${_cursor + 1}/${_lines.length})',
                            style: const TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  minimumSize: Size.zero,
                  onPressed: _autoDistributeRemaining,
                  child: const Text(
                    'Auto-espaciar restantes',
                    style: TextStyle(color: Color(0xAAFFFFFF), fontSize: 13),
                  ),
                ),
                if (!done && _timestampsMs.any((t) => t != null))
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    minimumSize: Size.zero,
                    onPressed: _saving ? null : () => _save(synced: true),
                    child: const Text(
                      'Guardar ahora',
                      style: TextStyle(
                        color: AppleMusicTheme.accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

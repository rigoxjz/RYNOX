import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/player_controller.dart';
import '../controller/together_controller.dart';
import '../dto/track_dto.dart';
import '../dao/ytm_dao.dart';

class TogetherView extends StatefulWidget {
  final TogetherController together;
  final String userName;

  const TogetherView({super.key, required this.together, required this.userName});

  static void open(
    BuildContext context, {
    required PlayerController player,
    required YtmDao ytmDao,
    required String userName,
  }) {
    Navigator.of(context).push(CupertinoPageRoute<void>(
      builder: (_) => TogetherView(
        together: TogetherController.of(player, ytmDao),
        userName: userName,
      ),
    ));
  }

  @override
  State<TogetherView> createState() => _TogetherViewState();
}

class _TogetherViewState extends State<TogetherView> {
  final _codeField = TextEditingController();
  bool _copied = false;

  TogetherController get _t => widget.together;

  @override
  void dispose() {
    _codeField.dispose();
    super.dispose();
  }

  static const _title = TextStyle(
    color: AppleMusicTheme.labelPrimaryDark,
    fontSize: 17,
    fontWeight: FontWeight.w600,
  );
  static const _soft = TextStyle(color: AppleMusicTheme.labelSecondaryDark, fontSize: 14);

  Widget _card(Widget child) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: AppleMusicTheme.surfaceDark,
          borderRadius: BorderRadius.circular(18),
        ),
        child: child,
      );

  Widget _button(String label, VoidCallback? onTap, {bool filled = true}) => SizedBox(
        width: double.infinity,
        child: CupertinoButton(
          color: filled ? AppleMusicTheme.accent : AppleMusicTheme.surfaceElevatedDark,
          borderRadius: BorderRadius.circular(14),
          onPressed: onTap,
          child: Text(label, style: _title),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppleMusicTheme.backgroundDark,
      navigationBar: const CupertinoNavigationBar(
        backgroundColor: AppleMusicTheme.backgroundDark,
        middle: Text('Rynox Together'),
      ),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: _t,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(20),
            children: _t.code == null ? _lobby() : _room(),
          ),
        ),
      ),
    );
  }

  Widget _control(IconData icon, VoidCallback onTap) => CupertinoButton(
        onPressed: onTap,
        child: Icon(icon, color: AppleMusicTheme.accent, size: 28),
      );

  void _openSearch() {
    var results = <TrackDto>[];
    var message = 'Escribe y pulsa buscar';
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, update) => Container(
          height: MediaQuery.sizeOf(sheet).height * 0.8,
          padding: const EdgeInsets.all(16),
          color: AppleMusicTheme.surfaceDark,
          child: Column(children: [
            CupertinoSearchTextField(
              autofocus: true,
              style: const TextStyle(color: AppleMusicTheme.labelPrimaryDark),
              onSubmitted: (q) async {
                update(() => message = 'Buscando…');
                try {
                  results = await _t.search(q);
                  message = results.isEmpty ? 'Sin resultados' : 'Toca + para agregar';
                } catch (_) {
                  message = 'No se pudo buscar';
                }
                if (sheet.mounted) update(() {});
              },
            ),
            const SizedBox(height: 8),
            Text(message, style: _soft),
            Expanded(
              child: ListView(children: [
                for (final track in results)
                  Row(children: [
                    Expanded(
                      child: Text('${track.title}\n${track.artists.map((a) => a.name).join(', ')}',
                          maxLines: 2, overflow: TextOverflow.ellipsis, style: _soft),
                    ),
                    _control(CupertinoIcons.play_circle, () {
                      _t.command('playNow', track: track);
                      Navigator.of(sheet).pop();
                    }),
                    _control(CupertinoIcons.plus_circle, () {
                      _t.command('add', track: track);
                      update(() => message = 'Agregada: ${track.title}');
                    }),
                  ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  List<Widget> _lobby() {
    final busy = _t.status == TogetherStatus.connecting;
    return [
      const Icon(CupertinoIcons.person_2_fill, size: 64, color: AppleMusicTheme.accent),
      const SizedBox(height: 12),
      const Text('Escuchen juntos', textAlign: TextAlign.center,
          style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: AppleMusicTheme.labelPrimaryDark)),
      const SizedBox(height: 6),
      const Text('Suena en el teléfono del anfitrión. Todos eligen la música.',
          textAlign: TextAlign.center, style: _soft),
      const SizedBox(height: 24),
      if (_t.error != null)
        _card(Text(_t.error!, style: const TextStyle(color: AppleMusicTheme.accent))),
      _button(busy ? 'Conectando…' : 'Crear sala', busy ? null : () => _t.create(widget.userName)),
      const SizedBox(height: 18),
      _card(Column(children: [
        const Text('¿Te invitaron?', style: _title),
        const SizedBox(height: 12),
        CupertinoTextField(
          controller: _codeField,
          placeholder: '000000',
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: const TextStyle(fontSize: 30, letterSpacing: 8, color: AppleMusicTheme.labelPrimaryDark),
          decoration: BoxDecoration(
            color: AppleMusicTheme.surfaceElevatedDark,
            borderRadius: BorderRadius.circular(12),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        _button('Unirme', busy || _codeField.text.length != 6
            ? null
            : () {
                FocusScope.of(context).unfocus();
                _t.join(_codeField.text, widget.userName);
              }),
      ])),
    ];
  }

  List<Widget> _room() {
    final code = _t.code!;
    final track = _t.roomTrack;
    final thumb = track?['thumb'] as String?;
    final connected = _t.status == TogetherStatus.connected;
    const fallback = Icon(CupertinoIcons.music_note, color: AppleMusicTheme.accent, size: 36);
    return [
      _card(Column(children: [
        Text(
          connected ? '● Conectado' : (_t.status == TogetherStatus.reconnecting ? '○ Reconectando…' : '○ Conectando…'),
          style: TextStyle(color: connected ? CupertinoColors.activeGreen : AppleMusicTheme.gold),
        ),
        const SizedBox(height: 10),
        const Text('Código de invitación', style: _soft),
        Text('${code.substring(0, 3)} ${code.substring(3)}',
            style: const TextStyle(fontSize: 46, fontWeight: FontWeight.w800, letterSpacing: 4, color: AppleMusicTheme.labelPrimaryDark)),
        CupertinoButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (mounted) setState(() => _copied = true);
          },
          child: Text(_copied ? 'Copiado' : 'Copiar código'),
        ),
      ])),
      _card(Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 64,
            height: 64,
            child: thumb == null
                ? fallback
                : Image.network(thumb, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(track == null ? 'Aún no suena nada' : '${track['title']}',
                maxLines: 2, overflow: TextOverflow.ellipsis, style: _title),
            Text(
              track == null
                  ? (_t.isHost ? 'Pon una canción en Rynox' : 'Esperando al anfitrión')
                  : (track['artists'] as List? ?? const []).join(', '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: _soft,
            ),
          ]),
        ),
        if (track != null)
          Icon(_t.playing ? CupertinoIcons.play_fill : CupertinoIcons.pause_fill,
              color: AppleMusicTheme.accent),
      ])),
      if (_t.error != null) _card(Text(_t.error!, style: _soft)),
      if (_t.notice != null) _card(Text(_t.notice!, style: _soft)),
      if (!_t.isHost) ...[
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _control(CupertinoIcons.backward_fill, () => _t.command('prev')),
          _control(_t.playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
              () => _t.command('toggle')),
          _control(CupertinoIcons.forward_fill, () => _t.command('next')),
        ]),
        const SizedBox(height: 14),
        _button('Agregar música', connected ? _openSearch : null),
        const SizedBox(height: 14),
      ],
      if (_t.queue.length > 1)
        _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('A continuación', style: _title),
          for (var i = 1; i < _t.queue.length; i++)
            Row(children: [
              Expanded(
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  alignment: Alignment.centerLeft,
                  onPressed: _t.isHost ? null : () => _t.command('jump', index: i),
                  child: Text('${_t.queue[i]['title']}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: _soft),
                ),
              ),
              if (!_t.isHost)
                _control(CupertinoIcons.minus_circle, () => _t.command('remove', index: i)),
            ]),
        ])),
      _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('En la sala (${_t.members.length}/6)', style: _title),
        for (final m in _t.members)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: AppleMusicTheme.accentSoft, shape: BoxShape.circle),
                child: Text(m.name.isEmpty ? '?' : m.name.characters.first.toUpperCase(), style: _title),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(m.away ? '${m.name} (desconectado)' : m.name, style: m.away ? _soft : _title)),
              if (m.host) const Text('★ Anfitrión', style: TextStyle(color: AppleMusicTheme.gold, fontSize: 13)),
            ]),
          ),
      ])),
      _button(_t.isHost ? 'Terminar sala' : 'Abandonar sala', () {
        setState(() => _copied = false);
        _t.leave();
      }, filled: false),
    ];
  }
}

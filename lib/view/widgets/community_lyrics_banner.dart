import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/lyrics_controller.dart';
import '../../dao/community_lyrics_dao.dart';
import '../../dao/error_report_dao.dart';
import '../../dao/notification_dao.dart';
import '../../dto/lyrics_dto.dart';
import '../../dto/track_dto.dart';

/// Strip above the lyrics:
/// - community lyrics → author photo + name, votes (or "pending" for the author);
/// - the user's own lyrics on a song nobody else has → invite to share them.
class CommunityLyricsBanner extends StatelessWidget {
  final LyricsController lyrics;
  final TrackDto? track;

  const CommunityLyricsBanner({super.key, required this.lyrics, required this.track});

  @override
  Widget build(BuildContext context) {
    final c = lyrics.community ?? lyrics.mySubmission;
    if (c != null) return _communityCard(context, c);
    final active = lyrics.activeLyrics;
    if (lyrics.canShareActiveLyrics && track != null && active != null) {
      return _shareCard(context, track!, active);
    }
    return const SizedBox.shrink();
  }

  Widget _shell({required Widget child}) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
          decoration: BoxDecoration(
            color: const Color(0x1FFFFFFF),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0x1AFFFFFF), width: 0.6),
          ),
          child: child,
        ),
      );

  Widget _communityCard(BuildContext context, CommunityLyricsDto c) {
    final String subtitle;
    Color subtitleColor = const Color(0xB3FFFFFF);
    if (c.status == 'pendiente') {
      subtitle = 'Pendiente de revisión · solo tú la ves';
      subtitleColor = AppleMusicTheme.gold;
    } else if (c.status == 'rechazada') {
      subtitle = 'No aprobada${c.rejectReason != null && c.rejectReason!.isNotEmpty ? ': ${c.rejectReason}' : ''}';
      subtitleColor = const Color(0xFFFF8A80);
    } else if (c.status == 'en_revision') {
      subtitle = 'En revisión por votos en contra';
      subtitleColor = AppleMusicTheme.gold;
    } else {
      subtitle = c.isMine ? 'Tu letra · gracias por compartirla' : 'por ${c.authorName}';
    }

    return _shell(
      child: Row(
        children: [
          AuthorAvatar(name: c.authorName, url: c.authorAvatarUrl, size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'LETRA DE LA COMUNIDAD',
                  style: TextStyle(
                    color: AppleMusicTheme.gold,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: subtitleColor, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          if (c.isApproved) ...[
            _VoteButton(
              up: true,
              count: c.votesUp,
              selected: c.myVote == 1,
              enabled: c.canVote,
              onTap: () => _vote(context, 1),
            ),
            const SizedBox(width: 4),
            _VoteButton(
              up: false,
              count: c.votesDown,
              selected: c.myVote == -1,
              enabled: c.canVote,
              onTap: () => _vote(context, -1),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _vote(BuildContext context, int vote) async {
    HapticFeedback.selectionClick();
    final error = await lyrics.voteCommunity(vote);
    if (error != null && context.mounted) {
      _alert(context, 'No se pudo votar', error);
    }
  }

  Widget _shareCard(BuildContext context, TrackDto track, LyricsDto active) {
    return _shell(
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(color: Color(0x26FFFFFF), shape: BoxShape.circle),
            child: const Icon(CupertinoIcons.person_2_fill, size: 17, color: CupertinoColors.white),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Comparte tu letra',
                  style: TextStyle(color: CupertinoColors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 1),
                Text(
                  'Nadie más tiene letra de esta canción',
                  style: TextStyle(color: Color(0xB3FFFFFF), fontSize: 12),
                ),
              ],
            ),
          ),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            minimumSize: Size.zero,
            color: AppleMusicTheme.accent,
            borderRadius: BorderRadius.circular(14),
            onPressed: () => shareLyricsWithCommunity(context, lyrics, track, active),
            child: const Text(
              'Compartir',
              style: TextStyle(color: CupertinoColors.white, fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks for confirmation and uploads [l] as community lyrics (pending review).
Future<void> shareLyricsWithCommunity(
  BuildContext context,
  LyricsController lyrics,
  TrackDto track,
  LyricsDto l,
) async {
  final ok = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: const Text('¿Compartir con la comunidad?'),
      content: const Text(
        '\nTu letra aparecerá con tu nombre y foto de perfil para quienes escuchen '
        'esta canción. Antes de publicarse la revisa el equipo de Apolo.',
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Ahora no'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Compartir'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    final msg = await lyrics.shareWithCommunity(track, l);
    if (!context.mounted) return;
    final askNotif = !await NotificationDao.hasPermission();
    if (!context.mounted) return;
    await _alert(
      context,
      '¡Gracias! 🎶',
      askNotif ? '$msg\n\nPermite las notificaciones y te avisaremos cuando la revisemos.' : msg,
    );
    // Ask right after sharing, when the reason for it is obvious.
    if (askNotif) await NotificationDao.requestPermission();
  } catch (e, st) {
    final validation =
        e is CommunityLyricsException && e is! CommunityLyricsServerException;
    if (!validation) {
      ErrorReportDao.report(e, st, tipo: 'letras_comunidad', extra: {
        'video_id': track.id,
        'lineas': l.lines.length,
        'sincronizada': l.sync.name,
      });
    }
    if (context.mounted) {
      _alert(
        context,
        'No se pudo compartir',
        e is CommunityLyricsServerException
            ? 'El servidor tuvo un problema. Ya nos llegó el reporte; intenta más tarde.'
            : e is CommunityLyricsException
                ? e.message
                : 'Revisa tu conexión e intenta de nuevo.',
      );
    }
  }
}

Future<void> _alert(BuildContext context, String title, String message) {
  return showCupertinoDialog<void>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        CupertinoDialogAction(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK')),
      ],
    ),
  );
}

class _VoteButton extends StatelessWidget {
  final bool up;
  final int count;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _VoteButton({
    required this.up,
    required this.count,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? (up ? const Color(0xFF30D158) : const Color(0xFFFF6961))
        : (enabled ? CupertinoColors.white : const Color(0x80FFFFFF));
    return Semantics(
      button: true,
      label: up ? 'Votar a favor, $count votos' : 'Votar en contra, $count votos',
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.18) : const Color(0x14FFFFFF),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                up
                    ? (selected ? CupertinoIcons.hand_thumbsup_fill : CupertinoIcons.hand_thumbsup)
                    : (selected ? CupertinoIcons.hand_thumbsdown_fill : CupertinoIcons.hand_thumbsdown),
                size: 16,
                color: color,
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Round profile photo from a URL, falling back to the name's initial.
class AuthorAvatar extends StatelessWidget {
  final String name;
  final String? url;
  final double size;

  const AuthorAvatar({super.key, required this.name, this.url, this.size = 34});

  @override
  Widget build(BuildContext context) {
    final initial = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: AppleMusicTheme.accent, shape: BoxShape.circle),
      child: Text(
        name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase(),
        style: TextStyle(color: CupertinoColors.white, fontSize: size * 0.44, fontWeight: FontWeight.w700),
      ),
    );
    if (url == null || url!.isEmpty) return initial;
    return ClipOval(
      child: Image.network(
        url!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => initial,
        loadingBuilder: (_, child, progress) => progress == null ? child : initial,
      ),
    );
  }
}

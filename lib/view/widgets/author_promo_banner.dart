import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../dto/track_dto.dart';
import 'artwork_image.dart';

/// Large Apple Music-style modal popup recommending a random song from the
/// Apolo Music author's YouTube channel (`@hadesmmiii-y9r`).
class AuthorPromoModal extends StatelessWidget {
  final TrackDto track;
  final VoidCallback onPlay;

  const AuthorPromoModal({
    super.key,
    required this.track,
    required this.onPlay,
  });

  static Future<void> show(
    BuildContext context, {
    required TrackDto track,
    required VoidCallback onPlay,
  }) {
    return showCupertinoDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => AuthorPromoModal(track: track, onPlay: onPlay),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 380),
          decoration: BoxDecoration(
            color: AppleMusicTheme.surfaceDark,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(
              color: AppleMusicTheme.accent.withValues(alpha: 0.45),
              width: 1.1,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x99000000),
                blurRadius: 36,
                offset: Offset(0, 14),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppleMusicTheme.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0x55FA243C),
                        width: 0.8,
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.sparkles,
                          color: AppleMusicTheme.accent,
                          size: 13,
                        ),
                        SizedBox(width: 5),
                        Text(
                          'Autor de la app Apolo Music',
                          style: TextStyle(
                            color: AppleMusicTheme.accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: Size.zero,
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Icon(
                      CupertinoIcons.xmark_circle_fill,
                      color: Color(0x77FFFFFF),
                      size: 24,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: AppleMusicTheme.accent.withValues(alpha: 0.25),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ArtworkImage(
                  thumbs: track.thumbs,
                  size: 196,
                  borderRadius: 18,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'CANCIÓN RECOMENDADA',
                style: TextStyle(
                  color: Color(0x88FFFFFF),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                track.title,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Hades Mexa (@hadesmmiii-y9r)',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xAAFFFFFF),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: CupertinoButton(
                  color: AppleMusicTheme.accent,
                  borderRadius: BorderRadius.circular(14),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  onPressed: () {
                    Navigator.of(context).pop();
                    onPlay();
                  },
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        CupertinoIcons.play_fill,
                        color: CupertinoColors.white,
                        size: 18,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Escuchar ahora',
                        style: TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(vertical: 8),
                minimumSize: Size.zero,
                onPressed: () => Navigator.of(context).pop(),
                child: const Text(
                  'Ahora no',
                  style: TextStyle(
                    color: Color(0x88FFFFFF),
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

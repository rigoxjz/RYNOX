import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/apple_music_theme.dart';

/// Official Apolo Music / Software Escobedo WhatsApp Channel helper and
/// first-launch community invitation modal.
class WhatsAppCommunity {
  static const String channelUrl =
      'https://whatsapp.com/channel/0029Vb9djFBHVvTZLep5at0k';
  static const Color whatsappGreen = Color(0xFF25D366);

  static Future<bool> openChannel() async {
    final uri = Uri.parse(channelUrl);
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (launched) return true;
    } catch (_) {}
    // Fallback: copy link to clipboard if no handler opened
    await Clipboard.setData(const ClipboardData(text: channelUrl));
    return false;
  }

  /// Shows a friendly invitation to join the official WhatsApp Channel the very
  /// first time the user opens Apolo Music.
  static Future<void> maybeShowFirstLaunchInvite(BuildContext context) async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final flagFile = File('${appDir.path}/whatsapp_invite_seen.flag');
      if (await flagFile.exists()) return;
      await flagFile.writeAsString(DateTime.now().toIso8601String(), flush: true);
    } catch (_) {
      return;
    }

    if (!context.mounted) return;
    await showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => const _WhatsAppInviteSheet(),
    );
  }
}

class _WhatsAppInviteSheet extends StatelessWidget {
  const _WhatsAppInviteSheet();

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Container(
      decoration: const BoxDecoration(
        color: AppleMusicTheme.surfaceDark,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(
          top: BorderSide(color: Color(0x22FFFFFF), width: 0.8),
        ),
      ),
      padding: EdgeInsets.fromLTRB(24, 14, 24, bottomPad + 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 5,
            decoration: BoxDecoration(
              color: const Color(0x44FFFFFF),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(height: 22),
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 74,
                height: 74,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFFFF4D6D),
                      Color(0xFFFA243C),
                      Color(0xFFC9184A),
                    ],
                  ),
                ),
                padding: const EdgeInsets.all(16),
                child: SvgPicture.asset(
                  'iconos-svg/app/icono-app.svg',
                  colorFilter: const ColorFilter.mode(
                    CupertinoColors.white,
                    BlendMode.srcIn,
                  ),
                ),
              ),
              Positioned(
                right: -8,
                bottom: -8,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: WhatsAppCommunity.whatsappGreen,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppleMusicTheme.surfaceDark,
                      width: 2.5,
                    ),
                  ),
                  child: const Icon(
                    CupertinoIcons.chat_bubble_text_fill,
                    color: CupertinoColors.white,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const Text(
            '¡Bienvenido a Apolo Music!',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: CupertinoColors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Únete a nuestra comunidad oficial en WhatsApp para enterarte de nuevas versiones, funciones, mejoras y avisos importantes.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppleMusicTheme.labelSecondaryDark,
              fontSize: 14.5,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            child: CupertinoButton(
              color: WhatsAppCommunity.whatsappGreen,
              borderRadius: BorderRadius.circular(14),
              padding: const EdgeInsets.symmetric(vertical: 14),
              onPressed: () async {
                Navigator.of(context).pop();
                await WhatsAppCommunity.openChannel();
              },
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    CupertinoIcons.chat_bubble_2_fill,
                    color: CupertinoColors.white,
                    size: 19,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'Unirme al Canal de WhatsApp',
                    style: TextStyle(
                      color: CupertinoColors.white,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(vertical: 8),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(
              'Ahora no',
              style: TextStyle(
                color: AppleMusicTheme.labelSecondaryDark,
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}


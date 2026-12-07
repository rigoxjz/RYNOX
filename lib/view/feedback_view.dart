import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../dao/feedback_dao.dart';
import '../dao/update_dao.dart';

/// Independent Apple Music-style screen where users can send recommendations
/// or bug reports using their email and a comment directly to API-Validador.
class FeedbackView extends StatefulWidget {
  const FeedbackView({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const FeedbackView()),
    );
  }

  @override
  State<FeedbackView> createState() => _FeedbackViewState();
}

class _FeedbackViewState extends State<FeedbackView> {
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _commentCtrl = TextEditingController();

  FeedbackType _tipo = FeedbackType.recomendacion;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _emailCtrl.text.trim();
    final comment = _commentCtrl.text.trim();

    final emailOk = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);
    if (!emailOk) {
      setState(() => _error = 'Ingresa un correo electrónico válido.');
      return;
    }
    if (comment.length < 5) {
      setState(() => _error = 'Escribe un comentario de al menos 5 caracteres.');
      return;
    }

    HapticFeedback.lightImpact();
    setState(() {
      _sending = true;
      _error = null;
    });

    try {
      final msg = await FeedbackDao.submit(
        tipo: _tipo,
        correo: email,
        comentario: comment,
      );
      if (!mounted) return;
      _commentCtrl.clear();
      setState(() => _sending = false);

      await showCupertinoDialog<void>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('¡Mensaje enviado!'),
          content: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(msg),
          ),
          actions: [
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Listo'),
            ),
          ],
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      final raw = e.toString().replaceFirst('Exception: ', '');
      final friendly = (raw.contains('SocketException') ||
              raw.contains('Failed host lookup') ||
              raw.contains('ClientException'))
          ? 'Sin conexión a internet. Verifica tu red e intenta de nuevo.'
          : raw;
      setState(() {
        _sending = false;
        _error = friendly;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = AppleMusicTheme.bg(context);
    final surface = AppleMusicTheme.surface(context);
    final primary = AppleMusicTheme.labelPrimary(context);
    final secondary = AppleMusicTheme.labelSecondary(context);
    final tertiary = AppleMusicTheme.labelTertiary(context);
    final sep = AppleMusicTheme.separator(context);

    return CupertinoPageScaffold(
      backgroundColor: bg,
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Soporte y Sugerencias'),
      ),
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 112, 20, 140),
          children: [
            Text(
              'Tu opinión mejora Apolo',
              style: TextStyle(
                color: primary,
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Envíanos tus recomendaciones o repórtanos cualquier error que encuentres para darle seguimiento.',
              style: TextStyle(
                color: secondary,
                fontSize: 14,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 22),

            // Tipo selector
            SizedBox(
              width: double.infinity,
              child: CupertinoSlidingSegmentedControl<FeedbackType>(
                groupValue: _tipo,
                backgroundColor: surface,
                thumbColor: AppleMusicTheme.accent,
                onValueChanged: (v) {
                  if (v != null) {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _tipo = v;
                      _error = null;
                    });
                  }
                },
                children: {
                  FeedbackType.recomendacion: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Recomendación',
                      style: TextStyle(
                        color: _tipo == FeedbackType.recomendacion
                            ? CupertinoColors.white
                            : primary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  FeedbackType.error: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Reporte de error',
                      style: TextStyle(
                        color: _tipo == FeedbackType.error
                            ? CupertinoColors.white
                            : primary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                },
              ),
            ),

            const SizedBox(height: 22),
            Text(
              'TU CORREO ELECTRÓNICO',
              style: TextStyle(
                color: secondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 8),
            CupertinoTextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              placeholder: 'ejemplo@correo.com',
              placeholderStyle: TextStyle(color: tertiary),
              style: TextStyle(color: primary, fontSize: 15.5),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: sep, width: 0.8),
              ),
            ),

            const SizedBox(height: 18),
            Text(
              _tipo == FeedbackType.error
                  ? 'DESCRIBE EL ERROR Y CÓMO REPRODUCIRLO'
                  : 'TU RECOMENDACIÓN O IDEA',
              style: TextStyle(
                color: secondary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
            const SizedBox(height: 8),
            CupertinoTextField(
              controller: _commentCtrl,
              maxLines: 6,
              minLines: 5,
              maxLength: 2000,
              placeholder: _tipo == FeedbackType.error
                  ? 'Ej. Al entrar a un artista y abrir su playlist…'
                  : 'Ej. Me gustaría poder ordenar mis playlists por fecha…',
              placeholderStyle: TextStyle(color: tertiary),
              style: TextStyle(color: primary, fontSize: 15.5),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: sep, width: 0.8),
              ),
            ),

            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0x33FF3B30),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0x66FF453A), width: 0.7),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: Color(0xFFFF8A80),
                    fontSize: 13,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              child: CupertinoButton.filled(
                borderRadius: BorderRadius.circular(14),
                padding: const EdgeInsets.symmetric(vertical: 14),
                onPressed: _sending ? null : _submit,
                child: _sending
                    ? const CupertinoActivityIndicator(color: CupertinoColors.white)
                    : Text(
                        _tipo == FeedbackType.error
                            ? 'Enviar reporte de error'
                            : 'Enviar recomendación',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Se adjuntará automáticamente la versión de Apolo (${UpdateDao.currentVersion}) para ayudarte más rápido.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppleMusicTheme.labelTertiaryDark,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


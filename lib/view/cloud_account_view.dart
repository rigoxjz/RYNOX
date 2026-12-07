import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../app/apple_music_theme.dart';
import '../controller/cloud_sync_controller.dart';
import '../dao/supabase_dao.dart';

/// Cuenta opcional en la nube: iniciar sesión / crear cuenta y ver el estado
/// del respaldo (nombre, foto, Favoritos, playlists e historial).
class CloudAccountView extends StatefulWidget {
  const CloudAccountView({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => const CloudAccountView()),
    );
  }

  @override
  State<CloudAccountView> createState() => _CloudAccountViewState();
}

class _CloudAccountViewState extends State<CloudAccountView> {
  final CloudSyncController _cloud = CloudSyncController.instance;
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();

  bool _signup = false;
  bool _busy = false;
  bool _needsConfirm = false;
  String? _error;
  String? _info;

  @override
  void initState() {
    super.initState();
    final current = _cloud.activeProfileName;
    if (current.isNotEmpty && current != 'Principal') {
      _nameCtrl.text = current;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final email = _emailCtrl.text.trim();
    final pass = _passCtrl.text;
    final name = _nameCtrl.text.trim();

    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _error = 'Ingresa un correo electrónico válido.');
      return;
    }
    if (pass.length < 6) {
      setState(() => _error = 'La contraseña debe tener al menos 6 caracteres.');
      return;
    }
    if (_signup && name.length < 2) {
      setState(() => _error = 'Ingresa un nombre de usuario (mínimo 2 caracteres).');
      return;
    }

    HapticFeedback.lightImpact();
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
      _needsConfirm = false;
    });

    try {
      if (_signup) {
        final started = await _cloud.signUp(
          email: email,
          password: pass,
          name: name,
        );
        if (!mounted) return;
        if (!started) {
          setState(() {
            _signup = false;
            _needsConfirm = true;
            _passCtrl.clear();
            _info = 'Te enviamos un correo de confirmación a $email. '
                'Ábrelo, confirma tu cuenta y luego inicia sesión aquí.';
          });
        }
      } else {
        await _cloud.signIn(email: email, password: pass);
      }
    } on SupabaseException catch (e) {
      if (!mounted) return;
      setState(() {
        _needsConfirm = e.code == 'email_not_confirmed';
        _error = CloudSyncController.friendlyError(e);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = CloudSyncController.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    final email = _emailCtrl.text.trim();
    if (email.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _cloud.resendConfirmation(email);
      if (!mounted) return;
      setState(() => _info = 'Te reenviamos el correo de confirmación a $email.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = CloudSyncController.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmSignOut() async {
    final ok = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Cerrar sesión'),
        content: const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'Tus favoritos, playlists e historial se quedan en este teléfono '
            'y en tu cuenta. Solo se deja de sincronizar.',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cerrar sesión'),
          ),
        ],
      ),
    );
    if (ok == true) await _cloud.signOut();
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppleMusicTheme.bg(context),
      navigationBar: const CupertinoNavigationBar(
        middle: Text('Cuenta en la nube'),
        border: null,
      ),
      child: SafeArea(
        child: ListenableBuilder(
          listenable: _cloud,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
            children: _cloud.signedIn
                ? _signedInChildren(context)
                : _signedOutChildren(context),
          ),
        ),
      ),
    );
  }

  // ───────────────────────── Sin sesión ─────────────────────────

  List<Widget> _signedOutChildren(BuildContext context) {
    final secondary = AppleMusicTheme.labelSecondary(context);
    return [
      Icon(
        CupertinoIcons.cloud_fill,
        size: 54,
        color: AppleMusicTheme.accent,
      ),
      const SizedBox(height: 12),
      Text(
        'Respalda tu música',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: AppleMusicTheme.labelPrimary(context),
          fontSize: 22,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        'Es opcional. Con una cuenta guardamos tu nombre y foto, tus '
        'favoritos, tus playlists y tu historial para que los recuperes en '
        'otro teléfono.',
        textAlign: TextAlign.center,
        style: TextStyle(color: secondary, fontSize: 14, height: 1.35),
      ),
      const SizedBox(height: 22),
      CupertinoSlidingSegmentedControl<bool>(
        groupValue: _signup,
        children: const {
          false: Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Entrar'),
          ),
          true: Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Crear cuenta'),
          ),
        },
        onValueChanged: (v) {
          if (v == null || _busy) return;
          setState(() {
            _signup = v;
            _error = null;
            _info = null;
          });
        },
      ),
      const SizedBox(height: 16),
      if (_signup) ...[
        _field(
          context,
          controller: _nameCtrl,
          placeholder: 'Nombre de usuario',
          icon: CupertinoIcons.person_fill,
          capitalization: TextCapitalization.words,
        ),
        const SizedBox(height: 10),
      ],
      _field(
        context,
        controller: _emailCtrl,
        placeholder: 'Correo electrónico',
        icon: CupertinoIcons.mail_solid,
        keyboard: TextInputType.emailAddress,
      ),
      const SizedBox(height: 10),
      _field(
        context,
        controller: _passCtrl,
        placeholder: 'Contraseña (mínimo 6 caracteres)',
        icon: CupertinoIcons.lock_fill,
        obscure: true,
        onSubmitted: (_) => _submit(),
      ),
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(
          _error!,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppleMusicTheme.accent,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
      if (_info != null) ...[
        const SizedBox(height: 12),
        Text(
          _info!,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppleMusicTheme.labelPrimary(context),
            fontSize: 13.5,
            height: 1.35,
          ),
        ),
      ],
      if (_needsConfirm) ...[
        const SizedBox(height: 6),
        CupertinoButton(
          padding: const EdgeInsets.symmetric(vertical: 6),
          onPressed: _busy ? null : _resend,
          child: const Text('Reenviar correo de confirmación'),
        ),
      ],
      const SizedBox(height: 16),
      CupertinoButton(
        color: AppleMusicTheme.accent,
        borderRadius: BorderRadius.circular(14),
        padding: const EdgeInsets.symmetric(vertical: 14),
        onPressed: _busy ? null : _submit,
        child: _busy
            ? const CupertinoActivityIndicator(color: CupertinoColors.white)
            : Text(
                _signup ? 'Crear cuenta' : 'Iniciar sesión',
                style: const TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
      ),
      const SizedBox(height: 14),
      Text(
        'La app funciona igual sin cuenta. Tu contraseña la guarda Supabase, '
        'nunca este teléfono.',
        textAlign: TextAlign.center,
        style: TextStyle(color: secondary, fontSize: 12),
      ),
    ];
  }

  // ───────────────────────── Con sesión ─────────────────────────

  List<Widget> _signedInChildren(BuildContext context) {
    final primary = AppleMusicTheme.labelPrimary(context);
    final secondary = AppleMusicTheme.labelSecondary(context);
    final linkedName = _cloud.linkedProfileName;

    String status;
    Color statusColor = secondary;
    if (!_cloud.linkedIsActive) {
      status = 'Cambia al perfil «$linkedName» para sincronizar.';
    } else if (_cloud.syncing) {
      status = 'Sincronizando…';
    } else if (_cloud.lastError != null) {
      status = _cloud.lastError!;
      statusColor = AppleMusicTheme.accent;
    } else if (_cloud.lastSyncedAt != null) {
      status = 'Última sincronización: ${_formatTime(_cloud.lastSyncedAt!)}';
    } else {
      status = 'Listo para sincronizar.';
    }

    return [
      Icon(
        CupertinoIcons.checkmark_seal_fill,
        size: 54,
        color: AppleMusicTheme.accent,
      ),
      const SizedBox(height: 12),
      Text(
        'Sesión iniciada',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: primary,
          fontSize: 22,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        _cloud.email ?? '',
        textAlign: TextAlign.center,
        style: TextStyle(color: secondary, fontSize: 14),
      ),
      const SizedBox(height: 22),
      Container(
        decoration: BoxDecoration(
          color: AppleMusicTheme.surface(context),
          borderRadius: BorderRadius.circular(14),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row(context, CupertinoIcons.person_crop_circle,
                'Perfil sincronizado', linkedName.isEmpty ? '—' : linkedName),
            const SizedBox(height: 12),
            _row(context, CupertinoIcons.cloud_upload, 'Se respalda',
                'Nombre y foto, favoritos, playlists e historial'),
            const SizedBox(height: 14),
            Text(
              status,
              style: TextStyle(color: statusColor, fontSize: 13, height: 1.3),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      CupertinoButton(
        color: AppleMusicTheme.accent,
        borderRadius: BorderRadius.circular(14),
        padding: const EdgeInsets.symmetric(vertical: 14),
        onPressed: (_cloud.syncing || !_cloud.linkedIsActive)
            ? null
            : () => _cloud.sync(),
        child: _cloud.syncing
            ? const CupertinoActivityIndicator(color: CupertinoColors.white)
            : const Text(
                'Sincronizar ahora',
                style: TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
      ),
      const SizedBox(height: 6),
      CupertinoButton(
        onPressed: _confirmSignOut,
        child: const Text(
          'Cerrar sesión',
          style: TextStyle(color: CupertinoColors.destructiveRed),
        ),
      ),
    ];
  }

  Widget _row(BuildContext context, IconData icon, String title, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: AppleMusicTheme.accent, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: AppleMusicTheme.labelSecondary(context),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  color: AppleMusicTheme.labelPrimary(context),
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _field(
    BuildContext context, {
    required TextEditingController controller,
    required String placeholder,
    required IconData icon,
    bool obscure = false,
    TextInputType? keyboard,
    TextCapitalization capitalization = TextCapitalization.none,
    ValueChanged<String>? onSubmitted,
  }) {
    return CupertinoTextField(
      controller: controller,
      placeholder: placeholder,
      placeholderStyle: TextStyle(
        color: AppleMusicTheme.labelTertiary(context),
      ),
      style: TextStyle(
        color: AppleMusicTheme.labelPrimary(context),
        fontSize: 16,
      ),
      obscureText: obscure,
      keyboardType: keyboard,
      autocorrect: false,
      enableSuggestions: !obscure,
      textCapitalization: capitalization,
      prefix: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Icon(icon, color: AppleMusicTheme.labelSecondary(context), size: 18),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: AppleMusicTheme.surface(context),
        borderRadius: BorderRadius.circular(14),
      ),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      onSubmitted: onSubmitted,
    );
  }

  static String _formatTime(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
    final hm = '${two(t.hour)}:${two(t.minute)}';
    return sameDay ? 'hoy a las $hm' : '${two(t.day)}/${two(t.month)}/${t.year} $hm';
  }
}

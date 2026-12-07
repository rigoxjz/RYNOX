import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/profile_controller.dart';
import '../../dao/backup_dao.dart';

/// Mandatory first-run profile setup. Requires a username; the gallery-picked
/// avatar photo is optional. Informs the user that the name (and the photo, if
/// added) are sent to softwarescobedo.com.mx for app usage statistics.
class UserOnboardingDialog {
  static const String _flagName = 'apolo_user_setup.flag';

  /// The setup is asked only once per install (or once ever, when a backup is
  /// restored). It counts as done if EITHER the completion flag exists OR the
  /// loaded profile already has a custom name, so a missing flag file or a slow
  /// profile load can never re-open the mandatory sheet.
  static Future<bool> isCompleted(ProfileController profiles) async {
    try {
      // Make sure profiles.json was actually read before judging the profile;
      // otherwise the empty fallback profile ('Principal') is seen.
      await profiles.ensureProfilesLoaded();

      final appDir = await getApplicationDocumentsDirectory();
      final flag = File('${appDir.path}/$_flagName');
      final flagExists = await flag.exists();

      final hasCompleteProfile = profiles.profiles.any(
        (p) =>
            p.name.trim().isNotEmpty &&
            (p.name.trim() != 'Principal' ||
                (p.avatarPath != null && File(p.avatarPath!).existsSync())),
      );

      if (hasCompleteProfile && !flagExists) {
        // Self-heal: persist the flag so future launches skip the check.
        await flag.writeAsString(DateTime.now().toIso8601String(), flush: true);
        BackupDao.scheduleBackup(reason: 'user_setup_flag');
      }
      return flagExists || hasCompleteProfile;
    } catch (_) {}
    return false;
  }

  static Future<void> maybeShowMandatorySetup(
    BuildContext context, {
    required ProfileController profiles,
  }) async {
    if (await isCompleted(profiles)) return;
    if (!context.mounted) return;

    await showCupertinoModalPopup<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UserOnboardingSheet(profiles: profiles),
    );
  }
}

class _UserOnboardingSheet extends StatefulWidget {
  final ProfileController profiles;

  const _UserOnboardingSheet({required this.profiles});

  @override
  State<_UserOnboardingSheet> createState() => _UserOnboardingSheetState();
}

class _UserOnboardingSheetState extends State<_UserOnboardingSheet> {
  final TextEditingController _nameCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  Uint8List? _avatarBytes;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final current = widget.profiles.activeProfile.name;
    if (current.trim().isNotEmpty && current != 'Principal') {
      _nameCtrl.text = current;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFromGallery() async {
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
      if (!mounted) return;
      setState(() {
        _avatarBytes = bytes;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo abrir la galería. Intenta nuevamente.';
      });
    }
  }

  Future<void> _submit() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.length < 2) {
      setState(() {
        _error = 'Ingresa un nombre de usuario (mínimo 2 caracteres).';
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      await widget.profiles.saveOnboardingProfile(
        name: name,
        avatarBytes: _avatarBytes,
      );
      final appDir = await getApplicationDocumentsDirectory();
      await File('${appDir.path}/${UserOnboardingDialog._flagName}')
          .writeAsString(DateTime.now().toIso8601String(), flush: true);
      await BackupDao.backupAll(reason: 'user_onboarding');

      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Error al guardar tu perfil. Inténtalo de nuevo.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).viewInsets.bottom +
        MediaQuery.of(context).padding.bottom;

    return PopScope(
      canPop: false,
      child: Container(
        decoration: const BoxDecoration(
          color: AppleMusicTheme.surfaceDark,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(
            top: BorderSide(color: Color(0x28FFFFFF), width: 0.8),
          ),
        ),
        padding: EdgeInsets.fromLTRB(24, 16, 24, bottomPad + 22),
        child: SingleChildScrollView(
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
              const SizedBox(height: 18),
              const Text(
                'Configura tu perfil',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Solo el nombre es obligatorio. La foto es opcional.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xAAFFFFFF),
                  fontSize: 13.5,
                ),
              ),
              const SizedBox(height: 18),

              // Gallery Avatar Picker
              GestureDetector(
                onTap: _pickFromGallery,
                child: Column(
                  children: [
                    Container(
                      width: 102,
                      height: 102,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF232328),
                        border: Border.all(
                          color: _avatarBytes != null
                              ? AppleMusicTheme.accent
                              : const Color(0x55FFFFFF),
                          width: 2.2,
                        ),
                      ),
                      child: _avatarBytes != null
                          ? ClipOval(
                              child: Image.memory(
                                _avatarBytes!,
                                width: 102,
                                height: 102,
                                fit: BoxFit.cover,
                              ),
                            )
                          : const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  CupertinoIcons.photo_on_rectangle,
                                  color: CupertinoColors.white,
                                  size: 32,
                                ),
                                SizedBox(height: 4),
                                Text(
                                  'Galería',
                                  style: TextStyle(
                                    color: Color(0xBBFFFFFF),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                    ),
                    const SizedBox(height: 8),
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      color: const Color(0x24FFFFFF),
                      borderRadius: BorderRadius.circular(14),
                      onPressed: _pickFromGallery,
                      child: Text(
                        _avatarBytes == null
                            ? 'Seleccionar foto (opcional)'
                            : 'Cambiar foto de perfil',
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // Username Input
              CupertinoTextField(
                controller: _nameCtrl,
                placeholder: 'Nombre de usuario *',
                placeholderStyle: const TextStyle(color: Color(0x66FFFFFF)),
                style: const TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
                prefix: const Padding(
                  padding: EdgeInsets.only(left: 12),
                  child: Icon(
                    CupertinoIcons.person_fill,
                    color: Color(0xAAFFFFFF),
                    size: 18,
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                decoration: BoxDecoration(
                  color: const Color(0xFF1F1F24),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0x33FFFFFF),
                    width: 0.8,
                  ),
                ),
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                onSubmitted: (_) => _submit(),
              ),

              const SizedBox(height: 14),

              // Explicit telemetry & privacy notice
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0x180A84FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0x440A84FF),
                    width: 0.8,
                  ),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      CupertinoIcons.info_circle_fill,
                      color: CupertinoColors.systemBlue,
                      size: 18,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Tu nombre de usuario (y tu foto, si decides agregarla) se envían de forma segura a softwarescobedo.com.mx para estadísticas de uso de la app.',
                        style: TextStyle(
                          color: Color(0xCCFFFFFF),
                          fontSize: 12.5,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              if (_error != null) ...[
                const SizedBox(height: 10),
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

              const SizedBox(height: 18),

              SizedBox(
                width: double.infinity,
                child: CupertinoButton(
                  color: AppleMusicTheme.accent,
                  borderRadius: BorderRadius.circular(14),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  onPressed: _saving ? null : _submit,
                  child: _saving
                      ? const CupertinoActivityIndicator(
                          color: CupertinoColors.white,
                        )
                      : const Text(
                          'Guardar y continuar',
                          style: TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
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


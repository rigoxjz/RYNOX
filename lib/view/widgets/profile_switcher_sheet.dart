import 'dart:io';

import 'package:flutter/cupertino.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/profile_controller.dart';
import '../../dao/profile_dao.dart';
import '../../dto/profile_dto.dart';

/// Compact circular profile avatar button shown in navigation bars.
class ProfileAvatarButton extends StatelessWidget {
  final ProfileController profiles;
  final VoidCallback onTap;

  const ProfileAvatarButton({
    super.key,
    required this.profiles,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: profiles,
      builder: (context, _) {
        final active = profiles.activeProfile;
        final avatarPath = active.avatarPath;
        final hasAvatar =
            avatarPath != null && File(avatarPath).existsSync();
        return GestureDetector(
          onTap: onTap,
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: active.color,
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0x44FFFFFF), width: 1),
            ),
            child: hasAvatar
                ? ClipOval(
                    child: Image.file(
                      File(avatarPath),
                      width: 30,
                      height: 30,
                      fit: BoxFit.cover,
                    ),
                  )
                : Center(
                    child: Text(
                      active.initials,
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// Apple Music-style modal sheet to switch, create, rename, or delete
/// isolated local profiles (each profile has its own private downloads).
class ProfileSwitcherSheet extends StatelessWidget {
  final ProfileController profiles;

  const ProfileSwitcherSheet({super.key, required this.profiles});

  static Future<void> show(
    BuildContext context, {
    required ProfileController profiles,
  }) {
    return showCupertinoModalPopup<void>(
      context: context,
      builder: (_) => ProfileSwitcherSheet(profiles: profiles),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return ListenableBuilder(
      listenable: profiles,
      builder: (context, _) {
        final list = profiles.profiles;
        final activeId = profiles.activeProfileId;

        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.78,
          ),
          decoration: const BoxDecoration(
            color: AppleMusicTheme.surfaceDark,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(0, 10, 0, bottomPad + 16),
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 4),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Perfiles',
                              style: TextStyle(
                                color: CupertinoColors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.4,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Cada perfil mantiene sus descargas y música aisladas.',
                              style: TextStyle(
                                color: AppleMusicTheme.labelSecondaryDark,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Icon(
                          CupertinoIcons.xmark_circle_fill,
                          color: AppleMusicTheme.labelSecondaryDark,
                          size: 26,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final p = list[i];
                      final isActive = p.id == activeId;
                      return GestureDetector(
                        onTap: () async {
                          await profiles.selectProfile(p.id);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: isActive
                                ? AppleMusicTheme.surfaceElevatedDark
                                : const Color(0xFF141416),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isActive
                                  ? AppleMusicTheme.accent
                                  : const Color(0x22FFFFFF),
                              width: isActive ? 1.4 : 0.7,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: p.color,
                                  shape: BoxShape.circle,
                                ),
                                child: Center(
                                  child: Text(
                                    p.initials,
                                    style: const TextStyle(
                                      color: CupertinoColors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: CupertinoColors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      isActive
                                          ? 'Perfil activo'
                                          : 'Toca para cambiar de perfil',
                                      style: TextStyle(
                                        color: isActive
                                            ? AppleMusicTheme.accent
                                            : AppleMusicTheme.labelSecondaryDark,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isActive)
                                const Icon(
                                  CupertinoIcons.checkmark_circle_fill,
                                  color: AppleMusicTheme.accent,
                                  size: 22,
                                ),
                              CupertinoButton(
                                padding: const EdgeInsets.only(left: 6),
                                minimumSize: const Size(32, 32),
                                onPressed: () => _showProfileOptions(context, p),
                                child: const Icon(
                                  CupertinoIcons.ellipsis,
                                  color: AppleMusicTheme.labelSecondaryDark,
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: CupertinoButton.filled(
                      borderRadius: BorderRadius.circular(14),
                      onPressed: () => _showCreateDialog(context),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(CupertinoIcons.person_add_solid, size: 18),
                          SizedBox(width: 8),
                          Text(
                            'Nuevo Perfil',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showCreateDialog(BuildContext context, {ProfileDto? editing}) {
    final ctrl = TextEditingController(text: editing?.name ?? '');
    var selectedColor = editing?.colorValue ??
        ProfileDao.paletteColors[profiles.profiles.length % ProfileDao.paletteColors.length];

    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => CupertinoAlertDialog(
          title: Text(editing == null ? 'Crear perfil' : 'Editar perfil'),
          content: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(
              children: [
                CupertinoTextField(
                  controller: ctrl,
                  placeholder: 'Ej. Ing. Escobedo, Familia...',
                  autofocus: true,
                  style: const TextStyle(color: CupertinoColors.white),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2C2C2E),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final c in ProfileDao.paletteColors)
                      GestureDetector(
                        onTap: () => setState(() => selectedColor = c),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(c),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selectedColor == c
                                  ? CupertinoColors.white
                                  : CupertinoColors.transparent,
                              width: 2.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () async {
                final name = ctrl.text.trim();
                if (name.isEmpty) return;
                Navigator.pop(ctx);
                if (editing == null) {
                  await profiles.createProfile(name, colorValue: selectedColor);
                } else {
                  await profiles.renameProfile(
                    editing.id,
                    name,
                    colorValue: selectedColor,
                  );
                }
              },
              child: Text(editing == null ? 'Crear' : 'Guardar'),
            ),
          ],
        ),
      ),
    );
  }

  void _showProfileOptions(BuildContext context, ProfileDto profile) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(profile.name),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _showCreateDialog(context, editing: profile);
            },
            child: const Text('Renombrar / cambiar color'),
          ),
          if (profiles.profiles.length > 1)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.pop(ctx);
                _confirmDelete(context, profile);
              },
              child: const Text('Eliminar perfil y sus descargas'),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancelar'),
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, ProfileDto profile) {
    showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('¿Eliminar "${profile.name}"?'),
        content: const Text(
          'Se eliminarán todas las canciones descargadas que pertenecen únicamente a este perfil.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.pop(ctx);
              await profiles.deleteProfile(profile.id);
            },
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
  }
}


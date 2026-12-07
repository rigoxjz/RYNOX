import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../app/apple_music_theme.dart';
import '../../controller/player_controller.dart';
import 'desktop_player_bar.dart';

/// One entry of the desktop sidebar.
class DesktopNavItem {
  final IconData icon;
  final String label;
  const DesktopNavItem(this.icon, this.label);
}

/// Desktop interface (Linux / Windows): sidebar on the left, the selected
/// section in the middle (each with its own navigation stack, like the phone
/// tabs) and a full-width player bar at the bottom.
///
/// Keyboard: Space play/pause · Ctrl+F Buscar · Ctrl+←/→ previous/next ·
/// Ctrl+↑/↓ volume · Ctrl+1/2/3 sections.
class DesktopShell extends StatefulWidget {
  final CupertinoTabController tabController;
  final List<GlobalKey<NavigatorState>> navKeys;
  final List<DesktopNavItem> items;
  final Widget Function(BuildContext context, int index) pageBuilder;
  final void Function(int index) onSelect;
  final PlayerController player;
  final VoidCallback onOpenNowPlaying;
  final int searchIndex;

  const DesktopShell({
    super.key,
    required this.tabController,
    required this.navKeys,
    required this.items,
    required this.pageBuilder,
    required this.onSelect,
    required this.player,
    required this.onOpenNowPlaying,
    required this.searchIndex,
  });

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  /// Sections are built the first time they're opened (like the phone tabs).
  final Set<int> _built = {};

  void _select(int index) {
    widget.tabController.index = index;
    widget.onSelect(index);
  }

  void _nudgeVolume(double delta) =>
      widget.player.setVolume(widget.player.volume + delta);

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () {
          if (widget.player.currentTrack != null) {
            widget.player.togglePlayPause();
          }
        },
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause):
            widget.player.togglePlayPause,
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext):
            widget.player.skipNext,
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious):
            widget.player.skipPrevious,
        const SingleActivator(LogicalKeyboardKey.arrowRight, control: true):
            widget.player.skipNext,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true):
            widget.player.skipPrevious,
        const SingleActivator(LogicalKeyboardKey.arrowUp, control: true): () =>
            _nudgeVolume(0.05),
        const SingleActivator(LogicalKeyboardKey.arrowDown, control: true):
            () => _nudgeVolume(-0.05),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _select(widget.searchIndex),
        for (var i = 0; i < widget.items.length && i < 9; i++)
          SingleActivator(
            LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
            control: true,
          ): () => _select(i),
      },
      child: Focus(
        autofocus: true,
        child: ColoredBox(
          color: AppleMusicTheme.bg(context),
          child: Column(
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListenableBuilder(
                      listenable: widget.tabController,
                      builder: (context, _) => _Sidebar(
                        items: widget.items,
                        selected: widget.tabController.index,
                        onSelect: _select,
                      ),
                    ),
                    Container(width: 0.5, color: AppleMusicTheme.separator(context)),
                    Expanded(
                      child: ListenableBuilder(
                        listenable: widget.tabController,
                        builder: (context, _) {
                          final current = widget.tabController.index;
                          _built.add(current);
                          return IndexedStack(
                            index: current,
                            children: [
                              for (var i = 0; i < widget.items.length; i++)
                                _built.contains(i)
                                    ? TickerMode(
                                        enabled: i == current,
                                        child: CupertinoTabView(
                                          navigatorKey: widget.navKeys[i],
                                          builder: (ctx) =>
                                              widget.pageBuilder(ctx, i),
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              ListenableBuilder(
                listenable: widget.player,
                builder: (context, _) => DesktopPlayerBar(
                  player: widget.player,
                  onOpenNowPlaying: widget.onOpenNowPlaying,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  final List<DesktopNavItem> items;
  final int selected;
  final ValueChanged<int> onSelect;

  const _Sidebar({
    required this.items,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 224,
      color: AppleMusicTheme.surface(context).withValues(alpha: 0.55),
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 22),
            child: Row(
              children: [
                SvgPicture.asset('iconos-svg/app/icono-app.svg', width: 28, height: 28),
                const SizedBox(width: 10),
                Text(
                  'Apolo',
                  style: TextStyle(
                    color: AppleMusicTheme.labelPrimary(context),
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < items.length; i++)
            _SidebarTile(
              item: items[i],
              selected: i == selected,
              onTap: () => onSelect(i),
            ),
        ],
      ),
    );
  }
}

class _SidebarTile extends StatefulWidget {
  final DesktopNavItem item;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarTile({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  @override
  State<_SidebarTile> createState() => _SidebarTileState();
}

class _SidebarTileState extends State<_SidebarTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final bg = selected
        ? AppleMusicTheme.surfaceElevated(context)
        : _hover
            ? AppleMusicTheme.surfaceElevated(context).withValues(alpha: 0.5)
            : const Color(0x00000000);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                widget.item.icon,
                size: 19,
                color: selected
                    ? AppleMusicTheme.accent
                    : AppleMusicTheme.labelSecondary(context),
              ),
              const SizedBox(width: 12),
              Text(
                widget.item.label,
                style: TextStyle(
                  color: AppleMusicTheme.labelPrimary(context),
                  fontSize: 14.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

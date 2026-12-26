import 'package:flutter/cupertino.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Phosphor icon (MIT) from `iconos-svg/premium/`; follows the IconTheme.
class RyIcon extends StatelessWidget {
  final String name;
  final double? size;
  final Color? color;

  const RyIcon(this.name, {super.key, this.size, this.color});

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final side = size ?? theme.size ?? 24;
    final tint = color ?? theme.color ?? CupertinoColors.white;
    return SvgPicture.asset(
      'iconos-svg/premium/$name.svg',
      width: side,
      height: side,
      colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
    );
  }
}

/// Round translucent header button.
class RyCircleButton extends StatelessWidget {
  final String icon;
  final String label;
  final VoidCallback onPressed;

  const RyCircleButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(38, 38),
        onPressed: onPressed,
        child: Container(
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0x1FFFFFFF),
            border: Border.all(color: const Color(0x24FFFFFF), width: 0.5),
          ),
          child: RyIcon(icon, size: 21, color: CupertinoColors.white),
        ),
      ),
    );
  }
}

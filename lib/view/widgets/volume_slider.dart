import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../controller/volume_controller.dart';

/// Apple Music-style device volume slider (same look & feel as the
/// playback scrubber): speaker icons, thickening track while dragging,
/// tap-to-set and live sync with the hardware volume buttons.
class VolumeSlider extends StatefulWidget {
  final bool compact;

  const VolumeSlider({super.key, this.compact = false});

  @override
  State<VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends State<VolumeSlider> {
  final DeviceVolumeController _ctrl = DeviceVolumeController.instance;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _ctrl.attach();
  }

  @override
  void dispose() {
    if (_dragging) _ctrl.endDrag();
    _ctrl.detach();
    super.dispose();
  }

  void _set(double localDx, double width) {
    final before = _ctrl.volume;
    final v = (localDx / width).clamp(0.0, 1.0);
    if ((v == 0.0 && before > 0.0) || (v == 1.0 && before < 1.0)) {
      HapticFeedback.selectionClick();
    }
    _ctrl.setVolume(v);
  }

  @override
  Widget build(BuildContext context) {
    final iconSize = widget.compact ? 13.0 : 15.0;
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        if (!_ctrl.available) return const SizedBox.shrink();
        final vol = _ctrl.volume;
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 36 : 28),
          child: Row(
            children: [
              Icon(
                CupertinoIcons.speaker_fill,
                size: iconSize,
                color: const Color(0x99FFFFFF),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth.clamp(1.0, double.infinity);
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (d) {
                        HapticFeedback.selectionClick();
                        _ctrl.beginDrag();
                        _set(d.localPosition.dx, width);
                      },
                      onTapUp: (_) => _ctrl.endDrag(),
                      onTapCancel: () {
                        if (!_dragging) _ctrl.endDrag();
                      },
                      onHorizontalDragStart: (d) {
                        _ctrl.beginDrag();
                        setState(() => _dragging = true);
                        _set(d.localPosition.dx, width);
                      },
                      onHorizontalDragUpdate: (d) =>
                          _set(d.localPosition.dx, width),
                      onHorizontalDragEnd: (_) {
                        setState(() => _dragging = false);
                        _ctrl.endDrag();
                      },
                      onHorizontalDragCancel: () {
                        setState(() => _dragging = false);
                        _ctrl.endDrag();
                      },
                      child: SizedBox(
                        height: widget.compact ? 24 : 28,
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            curve: Curves.easeOutCubic,
                            height: _dragging
                                ? (widget.compact ? 8.0 : 9.5)
                                : (widget.compact ? 4.5 : 5.5),
                            width: double.infinity,
                            decoration: BoxDecoration(
                              color: const Color(0x38FFFFFF),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: TweenAnimationBuilder<double>(
                              tween: Tween<double>(end: vol),
                              duration: _dragging
                                  ? Duration.zero
                                  : const Duration(milliseconds: 180),
                              curve: Curves.easeOutCubic,
                              builder: (context, v, _) => Align(
                                alignment: Alignment.centerLeft,
                                child: FractionallySizedBox(
                                  widthFactor: v.clamp(0.0, 1.0),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: _dragging
                                          ? CupertinoColors.white
                                          : const Color(0xD9FFFFFF),
                                      borderRadius: BorderRadius.circular(6),
                                      boxShadow: _dragging
                                          ? const [
                                              BoxShadow(
                                                color: Color(0x66FFFFFF),
                                                blurRadius: 10,
                                              ),
                                            ]
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                CupertinoIcons.speaker_3_fill,
                size: iconSize,
                color: const Color(0x99FFFFFF),
              ),
            ],
          ),
        );
      },
    );
  }
}

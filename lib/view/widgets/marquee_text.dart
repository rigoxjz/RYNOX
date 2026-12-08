import 'package:flutter/widgets.dart';

/// One-line text that scrolls horizontally, in a loop, when it doesn't fit.
/// If it fits it is a plain [Text]; the scroll starts after a short pause so
/// the beginning stays readable.
class MarqueeText extends StatefulWidget {
  final String text;
  final TextStyle style;

  /// Scroll speed in logical pixels per second.
  final double velocity;

  /// Space between the end of the text and its repetition.
  final double gap;

  /// Rest time before each lap.
  final Duration pause;

  const MarqueeText({
    super.key,
    required this.text,
    required this.style,
    this.velocity = 34,
    this.gap = 48,
    this.pause = const Duration(milliseconds: 1800),
  });

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  String? _config;
  double _pauseFraction = 0;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _start(String key, double textWidth) {
    if (_config == key) return;
    _config = key;
    final travelMs = ((textWidth + widget.gap) / widget.velocity * 1000).round();
    final totalMs = travelMs + widget.pause.inMilliseconds;
    _c.duration = Duration(milliseconds: totalMs);
    _pauseFraction = widget.pause.inMilliseconds / totalMs;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _config == key) _c.repeat();
    });
  }

  void _stop() {
    if (_config == null) return;
    _config = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _config == null) _c.stop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final textWidth = painter.width;
        final textHeight = painter.height;
        painter.dispose();

        final maxWidth = constraints.maxWidth;
        if (!maxWidth.isFinite || textWidth <= maxWidth + 0.5) {
          _stop();
          return Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: style,
          );
        }

        _start(
          '${widget.text}|${maxWidth.round()}|${style.fontSize}',
          textWidth,
        );
        final travel = textWidth + widget.gap;
        final line = Text(
          widget.text,
          maxLines: 1,
          softWrap: false,
          style: style,
        );

        return SizedBox(
          width: maxWidth,
          height: textHeight,
          child: ClipRect(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (rect) => const LinearGradient(
                colors: [
                  Color(0xFFFFFFFF),
                  Color(0xFFFFFFFF),
                  Color(0x00FFFFFF),
                ],
                stops: [0, 0.93, 1],
              ).createShader(rect),
              child: AnimatedBuilder(
                animation: _c,
                builder: (context, child) {
                  final t = _c.value;
                  final p = t < _pauseFraction
                      ? 0.0
                      : (t - _pauseFraction) / (1 - _pauseFraction);
                  return OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: 0,
                    maxWidth: double.infinity,
                    child: Transform.translate(
                      offset: Offset(-p * travel, 0),
                      child: child,
                    ),
                  );
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [line, SizedBox(width: widget.gap), line],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

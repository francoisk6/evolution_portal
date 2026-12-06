import 'package:flutter/material.dart';

/// Shows [value] formatted by [format], counting up (or down) from the
/// previous value when it changes. The first build shows the value at once
/// unless [animateFirst] is set.
class CountUpText extends StatefulWidget {
  final double value;
  final String Function(double v) format;
  final TextStyle? style;
  final Duration duration;
  final bool animateFirst;
  final int? maxLines;
  final TextOverflow? overflow;

  const CountUpText({
    super.key,
    required this.value,
    required this.format,
    this.style,
    this.duration = const Duration(milliseconds: 700),
    this.animateFirst = true,
    this.maxLines,
    this.overflow,
  });

  @override
  State<CountUpText> createState() => _CountUpTextState();
}

class _CountUpTextState extends State<CountUpText> {
  late double _from = widget.animateFirst ? 0 : widget.value;

  @override
  void didUpdateWidget(covariant CountUpText old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _from = old.value;
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      key: ValueKey(widget.value),
      tween: Tween(begin: _from, end: widget.value),
      duration: widget.duration,
      curve: Curves.easeOutCubic,
      builder: (context, v, _) => Text(
        // Always end on the exact value (no rounding drift).
        widget.format(v == widget.value ? widget.value : v),
        style: widget.style,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      ),
    );
  }
}

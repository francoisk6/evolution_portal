import 'package:flutter/material.dart';

class PageBackground extends StatelessWidget {
  const PageBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Barely-there left-to-right wash of the page colour (was a fixed
    // off-white to white), so it follows the design and dark mode.
    final bg = Theme.of(context).scaffoldBackgroundColor;
    final edge = Color.alphaBlend(
      Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.02),
      bg,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [edge, bg],
        ),
      ),
      child: child,
    );
  }
}

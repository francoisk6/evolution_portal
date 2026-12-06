import 'package:flutter/material.dart';

import '../app/app_theme.dart';

/// Soft grey placeholder shapes shown while a page loads (V2), so the page
/// keeps its layout and nothing jumps when the data arrives. One gentle
/// pulse drives every box under a [SkeletonPulse].
class SkeletonPulse extends StatefulWidget {
  final Widget child;
  const SkeletonPulse({super.key, required this.child});

  @override
  State<SkeletonPulse> createState() => _SkeletonPulseState();
}

class _SkeletonPulseState extends State<SkeletonPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 1, end: .55)
          .animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
      child: widget.child,
    );
  }
}

/// One placeholder box.
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 12,
    this.radius = 8,
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Color.alphaBlend(
            c.muted.withValues(alpha: .14), Theme.of(context).colorScheme.surface),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// Placeholder for a list of cards (Activity / Wallet rows).
class SkeletonList extends StatelessWidget {
  final int rows;
  final EdgeInsetsGeometry padding;
  const SkeletonList({
    super.key,
    this.rows = 6,
    this.padding = const EdgeInsets.all(12),
  });

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final cs = Theme.of(context).colorScheme;
    return SkeletonPulse(
      child: Padding(
        padding: padding,
        child: Column(
          children: [
            for (var i = 0; i < rows; i++)
              Container(
                margin: EdgeInsets.only(bottom: c.gap(10)),
                padding: EdgeInsets.all(c.gap(14)),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.border),
                ),
                child: Row(
                  children: [
                    const SkeletonBox(width: 40, height: 40, radius: 12),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(width: i.isEven ? 160 : 120, height: 12),
                          const SizedBox(height: 8),
                          SkeletonBox(width: i.isEven ? 100 : 140, height: 10),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        SkeletonBox(width: 64, height: 12),
                        SizedBox(height: 8),
                        SkeletonBox(width: 48, height: 16, radius: 99),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder for a grid of tiles (Home categories, brand cards).
class SkeletonGrid extends StatelessWidget {
  final int count;
  final double tileWidth;
  final double tileHeight;
  const SkeletonGrid({
    super.key,
    this.count = 8,
    this.tileWidth = 150,
    this.tileHeight = 120,
  });

  @override
  Widget build(BuildContext context) {
    return SkeletonPulse(
      child: LayoutBuilder(builder: (context, c) {
        final cols = (c.maxWidth / tileWidth).floor().clamp(2, 8);
        final w = (c.maxWidth - (cols - 1) * 12) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (var i = 0; i < count; i++)
              SkeletonBox(width: w, height: tileHeight, radius: 18),
          ],
        );
      }),
    );
  }
}

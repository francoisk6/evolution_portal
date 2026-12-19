import 'package:flutter/material.dart';

import 'dash_style.dart';

/// White (or dark) card every dashboard block sits on.
class DashCard extends StatelessWidget {
  static const double pad = 20;
  final DashStyle style;
  final Widget child;
  final Color? color;
  final Color? borderColor;
  const DashCard({
    super.key,
    required this.style,
    required this.child,
    this.color,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(pad - 1),
        decoration: BoxDecoration(
          color: color ?? style.surface,
          borderRadius: BorderRadius.circular(style.radius),
          border: Border.all(color: borderColor ?? style.line),
        ),
        child: child,
      );
}

class DashTitle extends StatelessWidget {
  final DashStyle style;
  final String title;
  final String? note;
  final double size;
  const DashTitle(this.title,
      {super.key, required this.style, this.note, this.size = 16});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title,
              style: style.text.copyWith(
                  fontSize: size,
                  height: 1.3,
                  fontWeight:
                      size > 16 ? FontWeight.w800 : FontWeight.w700)),
          if (note != null)
            Text(note!,
                style: style.text.copyWith(fontSize: 13, color: style.muted)),
        ],
      );
}

/// Coloured key and its name (and share), for chart legends.
class DashLegend extends StatelessWidget {
  final DashStyle style;
  final List<(Color, String, String?)> items;
  final bool line;
  const DashLegend(this.items,
      {super.key, required this.style, this.line = false});

  @override
  Widget build(BuildContext context) {
    final t = style.text.copyWith(fontSize: 13);
    return Wrap(
      spacing: 16,
      runSpacing: 6,
      children: [
        for (final (color, name, extra) in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: line ? 16 : 10,
                height: line ? 3 : 10,
                decoration: BoxDecoration(
                    color: color, borderRadius: BorderRadius.circular(3)),
              ),
              const SizedBox(width: 8),
              Text(name, style: t.copyWith(color: style.muted)),
              if (extra != null) ...[
                const SizedBox(width: 5),
                Text(extra, style: t.copyWith(fontWeight: FontWeight.w700)),
              ],
            ],
          ),
      ],
    );
  }
}

class DashChoice {
  final String label;
  final bool on;
  final VoidCallback pick;
  const DashChoice(this.label, this.on, this.pick);
}

/// A row of choices in one frame, one of them on. Wraps when it is narrow.
class DashSegments extends StatelessWidget {
  final List<DashChoice> items;
  final DashStyle style;
  final Color onColor;
  final Color onInk;
  final double height;
  const DashSegments(
    this.items, {
    super.key,
    required this.style,
    required this.onColor,
    required this.onInk,
    this.height = 40,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: style.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: style.line),
        ),
        child: Wrap(
          spacing: 2,
          runSpacing: 2,
          children: [
            for (final i in items)
              _Tap(
                selected: i.on,
                onTap: i.pick,
                color: i.on ? onColor : Colors.transparent,
                radius: 12,
                height: height,
                padding: EdgeInsets.symmetric(
                    horizontal:
                        MediaQuery.sizeOf(context).width < 480 ? 9 : 13),
                child: Text(i.label,
                    style: style.text.copyWith(
                        fontSize: 13.5,
                        fontWeight: i.on ? FontWeight.w700 : FontWeight.w600,
                        color: i.on ? onInk : style.ink)),
              ),
          ],
        ),
      );
}

/// Separate outlined choices (chart builder).
class DashPills extends StatelessWidget {
  final String title;
  final List<DashChoice> items;
  final DashStyle style;
  const DashPills(this.title, this.items, {super.key, required this.style});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: style.text.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final i in items)
              _Tap(
                selected: i.on,
                onTap: i.pick,
                color: i.on ? cs.primary : Colors.transparent,
                border: i.on ? cs.primary : style.line,
                radius: 12,
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Text(i.label,
                    style: style.text.copyWith(
                        fontWeight: FontWeight.w600,
                        color: i.on ? cs.onPrimary : style.ink)),
              ),
          ],
        ),
      ],
    );
  }
}

class _Tap extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  final Color color;
  final Color? border;
  final double radius;
  final double height;
  final EdgeInsets padding;
  final Widget child;
  const _Tap({
    required this.selected,
    required this.onTap,
    required this.color,
    this.border,
    required this.radius,
    required this.height,
    required this.padding,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: color,
        shape: RoundedRectangleBorder(
            borderRadius: r,
            side: border == null ? BorderSide.none : BorderSide(color: border!)),
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: Container(
            height: height,
            padding: padding,
            child: Center(widthFactor: 1, child: child),
          ),
        ),
      ),
    );
  }
}

/// Filter drop-down in the same frame as the segments.
class DashSelect<T> extends StatelessWidget {
  final DashStyle style;
  final String tooltip;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  const DashSelect({
    super.key,
    required this.style,
    required this.tooltip,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Semantics(
        label: tooltip,
        child: Container(
          height: 48,
          constraints: const BoxConstraints(maxWidth: 240),
          padding: const EdgeInsets.only(left: 14, right: 8),
          decoration: BoxDecoration(
            color: style.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: style.line),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              menuMaxHeight: 420,
              borderRadius: BorderRadius.circular(12),
              style: style.text.copyWith(fontWeight: FontWeight.w600),
              iconEnabledColor: style.muted,
              // The closed button shrinks to its own label, not the longest.
              selectedItemBuilder: (_) => [
                for (final (_, label) in options)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Text(label,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  )
              ],
              items: [
                for (final (v, label) in options)
                  DropdownMenuItem<T>(value: v, child: Text(label))
              ],
              onChanged: (v) => onChanged(v as T),
            ),
          ),
        ),
      );
}

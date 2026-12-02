import 'package:flutter/material.dart';

/// One option in a [V2ChipRow].
class V2ChipOption {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const V2ChipOption(this.label, {required this.selected, required this.onTap});
}

/// V2 soft chip row (category chips on Home, quick filters on Activity and
/// Wallet): tinted when selected, scrolls sideways on narrow screens.
class V2ChipRow extends StatelessWidget {
  final List<V2ChipOption> options;
  final EdgeInsetsGeometry padding;
  const V2ChipRow({
    super.key,
    required this.options,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: padding,
        children: [
          for (final o in options)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(o.label),
                selected: o.selected,
                showCheckmark: false,
                onSelected: (_) => o.onTap(),
                labelStyle: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: o.selected ? cs.primary : cs.onSurface,
                ),
                side: BorderSide(
                  color: o.selected
                      ? cs.primary.withValues(alpha: .30)
                      : Colors.transparent,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Quick date ranges used by the V2 history pages. `days` = how many days
/// back from today the range starts (0 = today only).
class V2DateRange {
  final String label;
  final int days;
  const V2DateRange(this.label, this.days);

  static const today = V2DateRange('Today', 0);
  static const week = V2DateRange('7 days', 6);
  static const month = V2DateRange('30 days', 29);
  static const all = [today, week, month];

  static DateTime _d(DateTime t) => DateTime(t.year, t.month, t.day);

  DateTime get from => _d(DateTime.now()).subtract(Duration(days: days));
  DateTime get to => _d(DateTime.now());

  /// Which quick range the current filter matches, or null (custom / default).
  static V2DateRange? match(DateTime? from, DateTime? to) {
    if (from == null) return null;
    final now = _d(DateTime.now());
    if (to != null && _d(to) != now) return null;
    final back = now.difference(_d(from)).inDays;
    for (final r in all) {
      if (r.days == back) return r;
    }
    return null;
  }
}

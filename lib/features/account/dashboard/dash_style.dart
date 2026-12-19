import 'package:flutter/material.dart';

import '../../../app/app_theme.dart';
import '../../../data/models/dashboard_overview.dart';

/// Colours for the dashboard charts. The series colours were checked for
/// colour-blind separation in this order, on these surfaces: do not reorder.
@immutable
class DashStyle {
  final Color surface;
  final Color ink;
  final Color muted;
  final Color line;
  final Color grid;
  final Color axis;
  final Color track;
  final Color soft;

  /// This year.
  final Color blue;

  /// Last year.
  final Color prev;
  final Color loss;
  final Color up;
  final Color down;

  /// Service groups: four named, then "Other".
  final List<Color> cat;

  /// Busiest hours, few to many.
  final List<Color> seq;
  final double radius;
  final TextStyle text;

  const DashStyle({
    required this.surface,
    required this.ink,
    required this.muted,
    required this.line,
    required this.grid,
    required this.axis,
    required this.track,
    required this.soft,
    required this.blue,
    required this.prev,
    required this.loss,
    required this.up,
    required this.down,
    required this.cat,
    required this.seq,
    required this.radius,
    required this.text,
  });

  static const _catLight = [
    Color(0xFF257DE0),
    Color(0xFFF47230),
    Color(0xFF00B894),
    Color(0xFFF2A600),
    Color(0xFFEE7FAC),
  ];
  static const _catDark = [
    Color(0xFF338CED),
    Color(0xFFE76624),
    Color(0xFF00A888),
    Color(0xFFD28E05),
    Color(0xFFE24D8B),
  ];
  static const _seqLight = [
    Color(0xFFEAF1FA),
    Color(0xFFCCE3FD),
    Color(0xFF9DC8F7),
    Color(0xFF519CED),
    Color(0xFF2370CD),
    Color(0xFF0F4A96),
  ];
  static const _seqDark = [
    Color(0xFF222B38),
    Color(0xFF1B3A63),
    Color(0xFF1757AC),
    Color(0xFF2370CD),
    Color(0xFF519CED),
    Color(0xFF9DC8F7),
  ];

  factory DashStyle.of(BuildContext context) {
    final th = Theme.of(context);
    final ac = AppColors.of(context);
    final dark = th.brightness == Brightness.dark;
    final ink = th.colorScheme.onSurface;
    return DashStyle(
      surface: th.colorScheme.surface,
      ink: ink,
      // The app's muted grey is too light for small chart text on white.
      muted: dark ? const Color(0xFFA3ACBB) : const Color(0xFF5F6878),
      line: ac.border,
      grid: ac.border,
      axis: dark ? const Color(0xFF4A5364) : const Color(0xFFBCC4D0),
      track: dark ? const Color(0xFF262E3A) : const Color(0xFFEEF2F7),
      soft: ac.softSurface,
      blue: dark ? const Color(0xFF338CED) : const Color(0xFF257DE0),
      prev: dark ? const Color(0xFF667085) : const Color(0xFFAEB7C5),
      loss: dark ? const Color(0xFFEB6263) : const Color(0xFFEC4647),
      up: ac.success,
      down: ac.failed,
      cat: dark ? _catDark : _catLight,
      seq: dark ? _seqDark : _seqLight,
      radius: ac.isV2 ? 20 : 16,
      text: (th.textTheme.bodyMedium ?? const TextStyle()).copyWith(
          color: ink, fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }

  /// The main chart sits on a dark panel in every design and theme.
  factory DashStyle.panel(BuildContext context) {
    final base = DashStyle.of(context);
    const ink = Color(0xFFE6EAF1);
    return DashStyle(
      surface: const Color(0xFF13171E),
      ink: ink,
      muted: const Color(0xFFB4BCC9),
      line: const Color(0xFF2A313D),
      grid: const Color(0xFF232A36),
      axis: const Color(0xFF4A5364),
      track: const Color(0xFF1B212B),
      soft: const Color(0xFF1F2A3C),
      blue: const Color(0xFF5B9DF5),
      prev: const Color(0xFF7C879B),
      loss: const Color(0xFFEB6263),
      up: const Color(0xFF4ADE80),
      down: const Color(0xFFF87171),
      cat: _catDark,
      seq: _seqDark,
      radius: base.radius,
      text: base.text.copyWith(color: ink),
    );
  }
}

/// Number formats for one report currency.
class DashFormat {
  final String currency;
  const DashFormat(this.currency);

  static String _commas(num v) {
    final s = v.round().abs().toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  static String _compact(double a) {
    if (a >= 1e9) return '${(a / 1e9).toStringAsFixed(a >= 1e10 ? 1 : 2)}B';
    if (a >= 1e6) return '${(a / 1e6).toStringAsFixed(a >= 1e7 ? 1 : 2)}M';
    if (a >= 1e4) return '${(a / 1e3).toStringAsFixed(a >= 1e5 ? 0 : 1)}K';
    return _commas(a);
  }

  String _unit(String sign, String n) =>
      currency == 'USD' ? '$sign\$$n' : '$sign$n $currency';

  /// The unit a list names once above it instead of on every row.
  String unitOf(DashMetric m) =>
      m == DashMetric.orders || currency == 'USD' ? '' : currency;

  String value(double v, DashMetric m, {bool unit = true}) {
    final sign = v < 0 && v.abs() >= .5 ? '−' : '';
    if (m == DashMetric.orders) return '$sign${_commas(v)}';
    if (!unit && currency != 'USD') return '$sign${_compact(v.abs())}';
    return _unit(sign, _compact(v.abs()));
  }

  /// An average order, where cents matter.
  String average(double v) => currency == 'USD'
      ? '\$${v.toStringAsFixed(2)}'
      : _unit('', _compact(v.abs()));

  /// Axis label; the LBP unit is left out to keep the axis narrow.
  String tick(double v, DashMetric m) {
    String trim(double x, int d) {
      final s = x.toStringAsFixed(d);
      return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
    }

    final a = v.abs();
    final s = a >= 1e9
        ? '${trim(a / 1e9, 2)}B'
        : a >= 1e6
            ? '${trim(a / 1e6, 2)}M'
            : a >= 1e4
                ? '${trim(a / 1e3, 1)}K'
                : a >= 1000
                    ? _commas(a)
                    : trim(a, 1);
    final sign = v < 0 ? '−' : '';
    return m != DashMetric.orders && currency == 'USD' ? '$sign\$$s' : '$sign$s';
  }

  static String change(double cur, double prev) {
    if (prev == 0) return cur == 0 ? '0%' : 'new';
    final x = (cur - prev) / prev.abs() * 100;
    final a = x.abs();
    return '${x >= 0 ? '+' : '−'}${a.toStringAsFixed(a < 9.95 ? 1 : 0)}%';
  }
}

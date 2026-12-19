import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../data/models/dashboard_overview.dart';
import 'dash_charts.dart';
import 'dash_style.dart';

/// The loaded figures in the form the cards need. No widgets here, except
/// [userChart], which every saved chart and the builder preview share.
class DashView {
  final DashboardOverview d;
  final DashFormat f;
  final DashMetric m;

  /// Comparison is switched on and last year has figures.
  final bool cmp;

  DashView(this.d, this.m, {required bool compare})
      : f = DashFormat(d.currency),
        cmp = compare && d.hasPrev;

  static final _dMon = DateFormat('d MMM');
  static final _dMonY = DateFormat('d MMM yyyy');
  static final _wdMon = DateFormat('EEE d MMM');

  String metricName(DashMetric x) => switch (x) {
        DashMetric.sales => 'Sales',
        DashMetric.profit => d.ownProfit ? 'My profit' : 'Profit',
        DashMetric.orders => 'Orders',
      };
  String get metricLow => metricName(m).toLowerCase();

  List<DashMetric> get metrics => [
        DashMetric.sales,
        if (d.canProfit) DashMetric.profit,
        DashMetric.orders,
      ];

  double cur(DashRow r) => r.cur[m.index];
  double prev(DashRow r) => r.prev[m.index];

  bool get _oneMonth => d.series.isNotEmpty &&
      d.series.first.start.month == d.series.last.start.month &&
      d.series.first.start.year == d.series.last.start.year;

  String _hh(int h) => '${(h % 24).toString().padLeft(2, '0')}:00';

  /// Axis tick and tooltip title of each step.
  late final List<(String, String)> labels = [
    for (final s in d.series)
      switch (d.unit) {
        'hour' => (
            _hh(s.start.hour),
            '${_hh(s.start.hour)} to ${_hh(s.start.hour + 1)}'
          ),
        'week' => (_dMon.format(s.start), 'Week from ${_dMon.format(s.start)}'),
        'month' => (
            DateFormat('MMM').format(s.start),
            DateFormat('MMMM yyyy').format(s.start)
          ),
        _ => (
            _oneMonth ? '${s.start.day}' : _dMon.format(s.start),
            _wdMon.format(s.start)
          ),
      }
  ];

  String get part => !d.running
      ? ''
      : switch (d.unit) {
          'hour' => 'this hour so far',
          'week' => 'this week so far',
          'month' => 'this month so far',
          _ => 'today so far',
        };

  List<TimePoint> points(DashMetric x, {bool running = false}) {
    var a = 0.0, b = 0.0;
    return [
      for (var i = 0; i < d.series.length; i++)
        TimePoint(
          labels[i].$1,
          labels[i].$2,
          running ? a += d.series[i].cur[x.index] : d.series[i].cur[x.index],
          running ? b += d.series[i].prev[x.index] : d.series[i].prev[x.index],
        )
    ];
  }

  String get curYear => '${d.to.year}';
  String get prevYear => '${d.prevTo?.year ?? d.to.year - 1}';

  String get lastYearRange {
    final a = d.prevFrom, b = d.prevTo;
    if (a == null || b == null) return 'last year';
    if (a == b) return _dMonY.format(a);
    return a.year == b.year
        ? '${_dMon.format(a)} to ${_dMonY.format(b)}'
        : '${_dMonY.format(a)} to ${_dMonY.format(b)}';
  }

  String get rangeName {
    if (d.from == d.to) return d.running ? 'Today so far' : _dMonY.format(d.to);
    if (d.from.day == 1 &&
        d.from.month == d.to.month &&
        d.from.year == d.to.year) {
      if (d.running) return '${DateFormat('MMMM').format(d.from)} so far';
      if (d.to.day == DateTime(d.to.year, d.to.month + 1, 0).day) {
        return DateFormat('MMMM yyyy').format(d.from);
      }
    }
    if (d.running && d.from.month == 1 && d.from.day == 1) {
      return 'This year so far';
    }
    return '${_dMon.format(d.from)} to ${_dMonY.format(d.to)}';
  }

  /// The whole page in one sentence.
  String get summary {
    final t = d.total[m.index], p = d.prevTotal[m.index];
    final head = '$rangeName: $metricLow of ${f.value(t, m)}';
    if (!cmp) {
      final lead = _best(d.services, cur);
      return '$head.${lead == null ? '' : ' ${lead.label} leads.'}';
    }
    if (p == 0) return '$head. Nothing on $lastYearRange.';
    final x = ((t - p) / p.abs() * 100);
    // Name what explains the result: the biggest gain, or the biggest loss.
    final up = t >= p;
    final best = _best(
        d.services, (r) => up ? cur(r) - prev(r) : prev(r) - cur(r));
    final tail = best == null
        ? ''
        : ' ${best.label} ${up ? 'added' : 'fell'} the most.';
    final word = x.abs() < .5
        ? 'level with'
        : '${x.abs().round()}% ${x > 0 ? 'above' : 'below'}';
    return '$head, $word $lastYearRange.$tail';
  }

  DashRow? _best(List<DashRow> rows, double Function(DashRow) v) {
    DashRow? out;
    for (final r in rows) {
      if (v(r) > 0 && (out == null || v(r) > v(out))) out = r;
    }
    return out;
  }

  List<DashRow> top(List<DashRow> rows, int n, [DashMetric? x]) {
    final i = (x ?? m).index;
    final out = [for (final r in rows) if (r.cur[i] > 0) r]
      ..sort((a, b) => b.cur[i].compareTo(a.cur[i]));
    return out.take(n).toList();
  }

  /// Biggest gains first, biggest losses last: eight services at most.
  List<(String, double)> get movers {
    final all = [
      for (final r in d.services)
        if ((cur(r) - prev(r)).abs() > 0) (r.label, cur(r) - prev(r))
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return all.length <= 8
        ? all
        : [...all.take(4), ...all.skip(all.length - 4)];
  }

  /// Four service groups with a colour of their own; the rest share "Other".
  /// Fixed by name, so a filter never recolours a group.
  late final List<String> mainGroups = () {
    final known = {for (final g in d.groupOptions) g.toUpperCase(): g};
    final out = <String>[];
    for (final k in const ['TELECOM', 'INTERNET', 'GAMING', 'CHATING', 'CHAT']) {
      if (out.length < 4 && known.containsKey(k)) out.add(known[k]!);
    }
    for (final g in d.groupOptions) {
      if (out.length < 4 && !out.contains(g)) out.add(g);
    }
    return out;
  }();

  /// "Other" goes by its own name when it is a single group.
  late final List<String> mixNames = () {
    final rest = [
      for (final r in d.groups)
        if (!mainGroups.contains(r.label) &&
            (r.cur.any((v) => v != 0) || r.prev.any((v) => v != 0)))
          r.label
    ];
    return [...mainGroups, rest.length == 1 ? rest.first : 'Other'];
  }();

  /// The groups as the page colours them: the main four and the rest.
  List<DashRow> get _mixRows => [
        for (var j = 0; j < mixNames.length; j++)
          DashRow(
            mixNames[j],
            [
              for (final x in DashMetric.values)
                _sum(j, (r) => r.cur[x.index])
            ],
            [
              for (final x in DashMetric.values)
                _sum(j, (r) => r.prev[x.index])
            ],
          )
      ];

  double _sum(int j, double Function(DashRow) v) => d.groups
      .where((r) => (groupColor(r.label) ?? mixNames.length - 1) == j)
      .fold(0, (a, r) => a + v(r));

  int? groupColor(String label) {
    final i = mainGroups.indexOf(label);
    return i < 0 ? null : i;
  }

  late final List<List<double>> mix = [
    for (final s in d.series)
      () {
        final out = List<double>.filled(mixNames.length, 0);
        s.groups.forEach((g, v) {
          out[groupColor(g) ?? mixNames.length - 1] += v[m.index];
        });
        return out;
      }()
  ];

  // ───────────────────────── user charts ─────────────────────────

  static const dimensionNames = {
    'time': 'Time',
    'group': 'Service group',
    'service': 'Service',
    'brand': 'Brand',
    'weekday': 'Weekday',
    'hour': 'Hour of day',
    'dealer': 'Dealer',
    'provider': 'Provider',
  };

  List<String> get dimensions => [
        'time',
        'group',
        'service',
        'brand',
        'weekday',
        'hour',
        if (d.canDealers) 'dealer',
        if (d.canProviders) 'provider',
      ];

  bool canShow(DashChart c) =>
      dimensions.contains(c.dimension) &&
      (c.measure != DashMetric.profit || d.canProfit);

  String chartName(DashChart c) {
    if (c.name.trim().isNotEmpty) return c.name.trim();
    final by = c.dimension == 'time'
        ? 'over time'
        : 'by ${dimensionNames[c.dimension]!.toLowerCase()}';
    return '${metricName(c.measure)} $by';
  }

  List<DashRow> _rowsOf(String dimension) => switch (dimension) {
        'group' => d.groups,
        'service' => d.services,
        'brand' => d.brands,
        'weekday' => d.weekdays,
        'hour' => d.hours,
        'dealer' => d.dealers,
        'provider' => d.providers,
        _ => const [],
      };

  Widget userChart(DashChart c, double w, DashStyle s) {
    final kind = c.effectiveKind;
    final withPrev = c.compare && d.hasPrev;
    final kit = ChartKit(s, f, c.measure);
    final i = c.measure.index;
    const names = ('This year', 'Last year');

    if (c.dimension == 'time') {
      final pts = points(c.measure);
      if (kind == 'table') {
        return DashTable(style: s, compare: withPrev, rows: [
          for (final p in pts.take(d.steps)) (p.title, p.cur, p.prev)
        ], format: (v) => f.value(v, c.measure));
      }
      return ChartView(
        style: s,
        scene: kit.time(
          w: w,
          h: 240,
          points: pts,
          kind: kind,
          compare: withPrev,
          filled: d.steps,
          part: part,
          curName: names.$1,
          prevName: names.$2,
        ),
      );
    }

    final all = _rowsOf(c.dimension);
    final rows = c.isRanked ? top(all, c.top, c.measure) : all;
    if (rows.isEmpty || rows.every((r) => r.cur[i] == 0 && r.prev[i] == 0)) {
      return SizedBox(
        height: 120,
        child: Center(
          child: Text('No completed orders in this period.',
              style: s.text.copyWith(color: s.muted)),
        ),
      );
    }
    switch (kind) {
      case 'bars':
        return ChartView(
            style: s, scene: kit.bars(w, rows, compare: withPrev));
      case 'donut':
        return ChartView(
          style: s,
          scene: c.dimension == 'group'
              ? kit.donut(w, _mixRows, d.total[i], colorOf: mixNames.indexOf)
              : kit.donut(w, all, d.total[i]),
        );
      case 'table':
        return DashTable(
          style: s,
          compare: withPrev,
          rows: [for (final r in rows) (r.label, r.cur[i], r.prev[i])],
          format: (v) => f.value(v, c.measure),
        );
      default:
        return ChartView(
          style: s,
          scene: kit.time(
            w: w,
            h: 240,
            points: [
              for (final r in rows)
                TimePoint(
                  r.label,
                  c.dimension == 'hour'
                      ? '${r.label}:00 to ${_hh((int.tryParse(r.label) ?? 0) + 1)}'
                      : r.label,
                  r.cur[i],
                  r.prev[i],
                )
            ],
            kind: 'columns',
            compare: withPrev,
            filled: rows.length,
            curName: names.$1,
            prevName: names.$2,
            names: c.isRanked,
          ),
        );
    }
  }
}

/// The same figures as a chart, as a table.
class DashTable extends StatelessWidget {
  final DashStyle style;
  final bool compare;
  final List<(String, double, double)> rows;
  final String Function(double) format;
  final double maxHeight;
  const DashTable({
    super.key,
    required this.style,
    required this.compare,
    required this.rows,
    required this.format,
    this.maxHeight = 300,
  });

  @override
  Widget build(BuildContext context) {
    Widget cell(String t, {bool head = false, bool first = false}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
          child: Text(
            t,
            textAlign: first ? TextAlign.left : TextAlign.right,
            style: style.text.copyWith(
              fontSize: 13,
              fontWeight: head || first ? FontWeight.w600 : FontWeight.w400,
              color: head ? style.muted : style.ink,
            ),
          ),
        );
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        primary: false,
        child: Table(
          columnWidths: const {0: FlexColumnWidth(1.6)},
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          border: TableBorder(
              horizontalInside: BorderSide(color: style.line)),
          children: [
            TableRow(children: [
              cell('', head: true, first: true),
              cell('This year', head: true),
              if (compare) cell('Last year', head: true),
              if (compare) cell('Change', head: true),
            ]),
            for (final (name, c, p) in rows)
              TableRow(children: [
                cell(name, first: true),
                cell(format(c)),
                if (compare) cell(format(p)),
                if (compare) cell(DashFormat.change(c, p)),
              ]),
          ],
        ),
      ),
    );
  }
}

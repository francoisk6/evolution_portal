import 'package:flutter/foundation.dart';

/// Index into every value triple the server sends: [sales, profit, orders].
enum DashMetric { sales, profit, orders }

List<double> _triple(dynamic v) {
  final out = <double>[0, 0, 0];
  if (v is List) {
    for (var i = 0; i < 3 && i < v.length; i++) {
      final x = v[i];
      out[i] = x is num ? x.toDouble() : (double.tryParse('$x') ?? 0);
    }
  }
  return out;
}

Map<String, dynamic> _map(dynamic v) =>
    v is Map ? v.cast<String, dynamic>() : const <String, dynamic>{};

List<Map<String, dynamic>> _maps(dynamic v) => v is List
    ? [for (final x in v) if (x is Map) x.cast<String, dynamic>()]
    : const [];

int _int(dynamic v) => v is num ? v.toInt() : (int.tryParse('$v') ?? 0);

DateTime? _date(dynamic v) => v == null ? null : DateTime.tryParse('$v');

/// One line of a list (brand, dealer, weekday...): this period and the same
/// period last year.
@immutable
class DashRow {
  final String label;
  final List<double> cur;
  final List<double> prev;
  const DashRow(this.label, this.cur, this.prev);

  factory DashRow.fromJson(Map<String, dynamic> m) =>
      DashRow('${m['label'] ?? ''}', _triple(m['cur']), _triple(m['prev']));
}

/// One step of the main chart: an hour, day, week or month.
@immutable
class DashStep {
  final DateTime start;
  final List<double> cur;
  final List<double> prev;
  final Map<String, List<double>> groups;
  const DashStep(this.start, this.cur, this.prev, this.groups);
}

@immutable
class DashOption {
  final int id;
  final String label;
  const DashOption(this.id, this.label);
}

/// GET account/dashboard/overview/
@immutable
class DashboardOverview {
  final String currency;
  final DateTime from;
  final DateTime to;
  final DateTime? prevFrom;
  final DateTime? prevTo;
  final bool hasPrev;
  final DateTime? dataFrom;

  /// hour | day | week | month
  final String unit;

  /// How many steps have data so far; the rest of the chart is in the future.
  final int steps;

  /// The last of [steps] is still running (today, this week...).
  final bool running;

  final bool canProfit;
  final bool ownProfit;
  final bool canDealers;
  final bool canProviders;

  final List<String> groupOptions;
  final List<DashOption> dealerOptions;

  final List<double> total;
  final List<double> prevTotal;
  final List<DashStep> series;
  final List<DashRow> brands;
  final List<DashRow> services;
  final List<DashRow> groups;
  final List<DashRow> weekdays;
  final List<DashRow> hours;
  final List<DashRow> dealers;

  /// Superusers only: the server sends nothing for anyone else.
  final List<DashRow> providers;
  final int? activeDealers;

  final DateTime heatFrom;
  final DateTime heatTo;

  /// Average orders, Monday first, twelve 2-hour blocks a day.
  final List<List<double>> heat;

  final int completed;
  final int inProgress;
  final int failed;

  /// How many of [failed] were reconciled; null when the server does not say.
  final int? failedReconciled;

  const DashboardOverview({
    required this.currency,
    required this.from,
    required this.to,
    required this.prevFrom,
    required this.prevTo,
    required this.hasPrev,
    required this.dataFrom,
    required this.unit,
    required this.steps,
    required this.running,
    required this.canProfit,
    required this.ownProfit,
    required this.canDealers,
    required this.canProviders,
    required this.groupOptions,
    required this.dealerOptions,
    required this.total,
    required this.prevTotal,
    required this.series,
    required this.brands,
    required this.services,
    required this.groups,
    required this.weekdays,
    required this.hours,
    required this.dealers,
    required this.providers,
    required this.activeDealers,
    required this.heatFrom,
    required this.heatTo,
    required this.heat,
    required this.completed,
    required this.inProgress,
    required this.failed,
    this.failedReconciled,
  });

  factory DashboardOverview.fromJson(Map<String, dynamic> json) {
    final meta = _map(json['meta']);
    final data = _map(json['data']);
    final options = _map(json['options']);
    final can = _map(meta['can']);
    final totals = _map(data['totals']);
    final heat = _map(data['heat']);
    final health = _map(data['health']);
    List<DashRow> rows(String k) =>
        [for (final m in _maps(data[k])) DashRow.fromJson(m)];
    final to = _date(meta['to']) ?? DateTime.now();

    return DashboardOverview(
      currency: '${meta['currency'] ?? 'USD'}',
      from: _date(meta['from']) ?? to,
      to: to,
      prevFrom: _date(meta['prev_from']),
      prevTo: _date(meta['prev_to']),
      hasPrev: meta['has_prev'] == true,
      dataFrom: _date(meta['data_from']),
      unit: '${meta['unit'] ?? 'day'}',
      steps: _int(meta['steps']),
      running: meta['running'] == true,
      canProfit: can['profit'] == true,
      ownProfit: can['own_profit'] == true,
      canDealers: can['dealers'] == true,
      canProviders: can['providers'] == true,
      groupOptions: [
        if (options['groups'] is List)
          for (final g in options['groups'] as List) '$g'
      ],
      dealerOptions: [
        for (final m in _maps(options['dealers']))
          DashOption(_int(m['id']), '${m['label'] ?? ''}')
      ],
      total: _triple(totals['cur']),
      prevTotal: _triple(totals['prev']),
      series: [
        for (final m in _maps(data['series']))
          DashStep(
            _date(m['start']) ?? to,
            _triple(m['cur']),
            _triple(m['prev']),
            {for (final e in _map(m['groups']).entries) e.key: _triple(e.value)},
          )
      ],
      brands: rows('brands'),
      services: rows('services'),
      groups: rows('groups'),
      weekdays: rows('weekdays'),
      hours: rows('hours'),
      dealers: rows('dealers'),
      providers: rows('providers'),
      activeDealers:
          data['active_dealers'] == null ? null : _int(data['active_dealers']),
      heatFrom: _date(heat['from']) ?? to,
      heatTo: _date(heat['to']) ?? to,
      heat: [
        if (heat['cells'] is List)
          for (final r in heat['cells'] as List)
            [
              if (r is List)
                for (final x in r) x is num ? x.toDouble() : 0.0
            ]
      ],
      completed: _int(health['completed']),
      inProgress: _int(health['in_progress']),
      failed: _int(health['failed']),
      failedReconciled: health['failed_reconciled'] == null
          ? null
          : _int(health['failed_reconciled']),
    );
  }
}

/// A chart the user built, saved on the server so it follows them to every
/// device. [id] is null until it is saved.
@immutable
class DashChart {
  final int? id;
  final String name;
  final DashMetric measure;

  /// time | group | service | brand | weekday | hour | dealer | provider
  final String dimension;

  /// area | line | columns | bars | donut | table
  final String kind;
  final int top;
  final bool compare;

  const DashChart({
    this.id,
    this.name = '',
    this.measure = DashMetric.sales,
    this.dimension = 'service',
    this.kind = 'bars',
    this.top = 5,
    this.compare = true,
  });

  factory DashChart.fromJson(Map<String, dynamic> m) => DashChart(
        id: m['id'] == null ? null : _int(m['id']),
        name: '${m['name'] ?? ''}',
        measure: DashMetric.values.firstWhere((e) => e.name == m['measure'],
            orElse: () => DashMetric.sales),
        dimension: '${m['dimension'] ?? 'service'}',
        kind: '${m['kind'] ?? 'bars'}',
        top: _int(m['top'] ?? 5),
        compare: m['compare'] != false,
      );

  Map<String, dynamic> toJson() => {
        'name': name.trim(),
        'measure': measure.name,
        'dimension': dimension,
        'kind': effectiveKind,
        'top': top,
        'compare': compare,
      };

  DashChart copyWith({
    String? name,
    DashMetric? measure,
    String? dimension,
    String? kind,
    int? top,
    bool? compare,
  }) =>
      DashChart(
        id: id,
        name: name ?? this.name,
        measure: measure ?? this.measure,
        dimension: dimension ?? this.dimension,
        kind: kind ?? this.kind,
        top: top ?? this.top,
        compare: compare ?? this.compare,
      );

  static List<String> kindsFor(String dimension) {
    switch (dimension) {
      case 'time':
        return const ['area', 'line', 'columns', 'table'];
      case 'weekday':
      case 'hour':
        return const ['columns', 'table'];
      default:
        return const ['bars', 'columns', 'donut', 'table'];
    }
  }

  /// [kind], or the first one that suits [dimension].
  String get effectiveKind {
    final ks = kindsFor(dimension);
    return ks.contains(kind) ? kind : ks.first;
  }

  bool get isRanked =>
      dimension != 'time' && dimension != 'weekday' && dimension != 'hour';
}

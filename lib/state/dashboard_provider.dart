import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/dashboard_overview.dart';
import '../services/api_service.dart';
import 'currency_provider.dart';

enum DashPeriod { day, month, sixMonths, yearToDate, custom }

class DashFilters {
  final DashPeriod period;

  /// Days back from today (daily) / months back from this month (monthly).
  final int dayOffset;
  final int monthOffset;
  final DateTime? customFrom;
  final DateTime? customTo;
  final String? group;
  final int? dealerId;

  /// Null follows the currency selected in the app.
  final String? currency;

  const DashFilters({
    this.period = DashPeriod.month,
    this.dayOffset = 0,
    this.monthOffset = 0,
    this.customFrom,
    this.customTo,
    this.group,
    this.dealerId,
    this.currency,
  });

  DashFilters copyWith({
    DashPeriod? period,
    int? dayOffset,
    int? monthOffset,
    DateTime? customFrom,
    DateTime? customTo,
    String? Function()? group,
    int? Function()? dealerId,
    String? currency,
  }) =>
      DashFilters(
        period: period ?? this.period,
        dayOffset: dayOffset ?? this.dayOffset,
        monthOffset: monthOffset ?? this.monthOffset,
        customFrom: customFrom ?? this.customFrom,
        customTo: customTo ?? this.customTo,
        group: group == null ? this.group : group(),
        dealerId: dealerId == null ? this.dealerId : dealerId(),
        currency: currency ?? this.currency,
      );

  /// First day, last day, and the last day drawn on the main chart.
  (DateTime, DateTime, DateTime) range() {
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    switch (period) {
      case DashPeriod.day:
        final d = DateTime(n.year, n.month, n.day - dayOffset);
        return (d, d, d);
      case DashPeriod.month:
        final a = DateTime(n.year, n.month - monthOffset, 1);
        final end = DateTime(a.year, a.month + 1, 0);
        return (a, end.isAfter(today) ? today : end, end);
      case DashPeriod.sixMonths:
        // Same day six months ago, kept inside its month (31 Aug -> 28 Feb).
        final last = DateTime(n.year, n.month - 5, 0);
        final day = n.day > last.day ? last.day : n.day;
        return (DateTime(last.year, last.month, day + 1), today, today);
      case DashPeriod.yearToDate:
        return (DateTime(n.year, 1, 1), today, today);
      case DashPeriod.custom:
        final b = customTo ?? today;
        return (customFrom ?? DateTime(b.year, b.month, b.day - 29), b, b);
    }
  }
}

class DashboardState {
  final DashFilters filters;
  final DashboardOverview? data;
  final bool loading;
  final String? error;
  final List<DashChart> charts;

  const DashboardState({
    this.filters = const DashFilters(),
    this.data,
    this.loading = false,
    this.error,
    this.charts = const [],
  });

  DashboardState copyWith({
    DashFilters? filters,
    DashboardOverview? data,
    bool? loading,
    String? Function()? error,
    List<DashChart>? charts,
  }) =>
      DashboardState(
        filters: filters ?? this.filters,
        data: data ?? this.data,
        loading: loading ?? this.loading,
        error: error == null ? this.error : error(),
        charts: charts ?? this.charts,
      );
}

String _ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class DashboardNotifier extends StateNotifier<DashboardState> {
  final Ref ref;
  DashboardNotifier(this.ref) : super(const DashboardState());

  /// Only the newest request may update the page: filters can change while an
  /// older one is still on its way.
  int _request = 0;

  Future<void> open() => Future.wait([refresh(), loadCharts()]);

  void setFilters(DashFilters f) {
    state = state.copyWith(filters: f);
    refresh();
  }

  Future<void> refresh() async {
    final mine = ++_request;
    final f = state.filters;
    final (from, to, chartTo) = f.range();
    state = state.copyWith(loading: true, error: () => null);
    try {
      final json = await ApiService.instance.getDashboardOverview(
        dateFrom: _ymd(from),
        dateTo: _ymd(to),
        chartTo: _ymd(chartTo),
        reportCurrency: f.currency ?? ref.read(currencyProvider).selected.code,
        group: f.group,
        userId: f.dealerId,
      );
      if (!mounted || mine != _request) return;
      state = state.copyWith(
          data: DashboardOverview.fromJson(json), loading: false);
    } catch (e) {
      if (!mounted || mine != _request) return;
      state = state.copyWith(
        loading: false,
        error: () => e.toString().replaceFirst('Exception: ', '').trim(),
      );
    }
  }

  Future<void> loadCharts() async {
    try {
      final list = await ApiService.instance.getDashboardCharts();
      if (!mounted) return;
      state = state
          .copyWith(charts: [for (final m in list) DashChart.fromJson(m)]);
    } catch (_) {
      // The page still works without saved charts; the main request reports
      // a lost connection.
    }
  }

  /// Throws with the server's message when the chart cannot be saved.
  Future<void> saveChart(DashChart c) async {
    final saved = DashChart.fromJson(
        await ApiService.instance.saveDashboardChart(c.id, c.toJson()));
    if (!mounted) return;
    state = state.copyWith(
      charts: c.id == null
          ? [...state.charts, saved]
          : [for (final x in state.charts) x.id == c.id ? saved : x],
    );
  }

  Future<void> removeChart(DashChart c) async {
    await ApiService.instance.deleteDashboardChart(c.id!);
    if (!mounted) return;
    state = state
        .copyWith(charts: [for (final x in state.charts) if (x.id != c.id) x]);
  }
}

/// autoDispose: one user's figures must not greet the next one to sign in.
final dashboardProvider =
    StateNotifierProvider.autoDispose<DashboardNotifier, DashboardState>(
        (ref) => DashboardNotifier(ref));

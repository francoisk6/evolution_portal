import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/models/dashboard_overview.dart';
import '../../state/currency_provider.dart';
import '../../state/dashboard_provider.dart';
import '../../utils/notify.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/page_action_bar.dart' show PageAction, PageActions;
import '../../widgets/skeleton.dart';
import 'dashboard/dash_builder.dart';
import 'dashboard/dash_cards.dart';
import 'dashboard/dash_parts.dart';
import 'dashboard/dash_style.dart';
import 'dashboard/dash_view.dart';

/// Sales, profit and orders for a chosen period, next to the same period last
/// year, plus the charts the user built. What each user may see (profit,
/// dealers, providers) is decided by the server.
class MyDashboardPage extends ConsumerStatefulWidget {
  const MyDashboardPage({super.key});

  @override
  ConsumerState<MyDashboardPage> createState() => _MyDashboardPageState();
}

class _MyDashboardPageState extends ConsumerState<MyDashboardPage> {
  static const double _gap = 16;

  DashMetric _metric = DashMetric.sales;
  String _kind = 'area';
  bool _compare = true;

  /// The chart being built or edited; null when the builder is closed.
  DashChart? _draft;
  final _chartsKey = GlobalKey();

  DashboardNotifier get _state => ref.read(dashboardProvider.notifier);

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) _state.open();
    });
  }

  void _edit(DashChart c) {
    setState(() => _draft = c);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _chartsKey.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(ctx,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOut,
          alignment: .02);
    });
  }

  static String _message(Object e) =>
      e.toString().replaceFirst('Exception: ', '').trim();

  Future<void> _save(DashChart c) async {
    try {
      await _state.saveChart(c);
      if (mounted) setState(() => _draft = null);
    } catch (e) {
      if (mounted) showError(context, _message(e));
      rethrow;
    }
  }

  Future<void> _remove(DashChart c, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove this chart?'),
        content: Text('"$name" will be removed from your dashboard.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _state.removeChart(c);
      if (mounted && _draft?.id == c.id) setState(() => _draft = null);
    } catch (e) {
      if (mounted) showError(context, _message(e));
    }
  }

  Future<void> _pickDates(DashFilters f, DateTime? first) async {
    final now = DateTime.now();
    final (a, b, _) = f.range();
    final start = first ?? DateTime(now.year - 3);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: start,
      lastDate: now,
      initialDateRange: DateTimeRange(
          start: a.isBefore(start) ? start : a, end: b.isAfter(now) ? now : b),
      builder: (ctx, child) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 620),
          child: child,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _state.setFilters(f.copyWith(
      period: DashPeriod.custom,
      customFrom: picked.start,
      customTo: picked.end,
    ));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<CurrencyState>(currencyProvider, (prev, next) {
      if (prev?.selectedId != next.selectedId &&
          ref.read(dashboardProvider).filters.currency == null) {
        _state.refresh();
      }
    });
    // A failed refresh keeps the old figures on screen, so say it failed.
    ref.listen<DashboardState>(dashboardProvider, (prev, next) {
      if (next.error != null &&
          next.error != prev?.error &&
          next.data != null) {
        showError(context, 'Dashboard not updated: ${next.error}');
      }
    });

    final st = ref.watch(dashboardProvider);
    return PageActions(
      top: true,
      actions: [
        PageAction(
            label: 'Refresh',
            icon: Icons.refresh,
            onTap: () => _state.refresh()),
      ],
      child: RefreshIndicator(
        onRefresh: () => _state.refresh(),
        child: LayoutBuilder(builder: (context, box) {
          final pad = box.maxWidth < 600 ? 12.0 : 20.0;
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(pad, 8, pad, 32),
            // Measured in here: the app's scrollbar takes room of its own.
            child: LayoutBuilder(builder: (context, inner) {
              final w = inner.maxWidth.clamp(0.0, 1400.0);
              return Center(
                child: SizedBox(width: w, child: _content(st, w)),
              );
            }),
          );
        }),
      ),
    );
  }

  Widget _content(DashboardState st, double w) {
    final s = DashStyle.of(context);
    final d = st.data;
    final metric = d != null && !d.canProfit && _metric == DashMetric.profit
        ? DashMetric.sales
        : _metric;
    final v = d == null ? null : DashView(d, metric, compare: _compare);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(s, v, w),
        const SizedBox(height: _gap),
        _filters(st, s, w),
        if (_compare && d != null && !d.hasPrev)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('There are no sales from last year to compare with.',
                style: s.text.copyWith(fontSize: 13, color: s.muted)),
          ),
        const SizedBox(height: 20),
        if (v == null)
          st.error != null
              ? EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: 'Dashboard not loaded',
                  message: st.error,
                  actionLabel: 'Try again',
                  actionIcon: Icons.refresh,
                  onAction: () => _state.open(),
                )
              : const _Loading()
        else
          // New figures on the way: keep the old ones in place, dimmed.
          AnimatedOpacity(
            opacity: st.loading ? .5 : 1,
            duration: const Duration(milliseconds: 150),
            child: _body(v, s, w, st.charts),
          ),
      ],
    );
  }

  Widget _header(DashStyle s, DashView? v, double w) {
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DashTitle('Dashboard', style: s, size: w < 600 ? 24 : 28),
        const SizedBox(height: 4),
        Text(v?.summary ?? 'Loading your figures…',
            style: s.text.copyWith(fontSize: w < 600 ? 14.5 : 16)),
      ],
    );
    final button = FilledButton(
      style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
      onPressed: v == null ? null : () => _edit(const DashChart()),
      child: const Text('Create a chart'),
    );
    if (w < 600) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [title, const SizedBox(height: 12), button],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(child: title),
        const SizedBox(width: 16),
        button,
      ],
    );
  }

  Widget _filters(DashboardState st, DashStyle s, double w) {
    final f = st.filters;
    final d = st.data;
    final cs = Theme.of(context).colorScheme;
    final stepper =
        f.period == DashPeriod.day || f.period == DashPeriod.month;
    final offset = f.period == DashPeriod.day ? f.dayOffset : f.monthOffset;
    void step(int by) => _state.setFilters(f.period == DashPeriod.day
        ? f.copyWith(dayOffset: offset + by)
        : f.copyWith(monthOffset: offset + by));
    final (from, to, _) = f.range();
    final short = DateFormat('d MMM yyyy');

    BoxDecoration frame() => BoxDecoration(
          color: s.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: s.line),
        );
    final bold = s.text.copyWith(fontWeight: FontWeight.w600);

    final currencies = {
      for (final c in ref.watch(currencyProvider).all) c.code,
      ref.watch(currencyProvider).selected.code,
    };
    final currency =
        f.currency ?? ref.watch(currencyProvider).selected.code;
    final groups = d?.groupOptions ?? const <String>[];
    final dealers = d?.dealerOptions ?? const <DashOption>[];

    return Wrap(
      spacing: 12,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DashSegments(
          [
            for (final (p, label) in const [
              (DashPeriod.day, 'Daily'),
              (DashPeriod.month, 'Monthly'),
              (DashPeriod.sixMonths, 'Last 6 months'),
              (DashPeriod.yearToDate, 'Year to date'),
              (DashPeriod.custom, 'Custom dates'),
            ])
              DashChoice(
                label,
                f.period == p,
                () => p == DashPeriod.custom
                    ? _pickDates(f, d?.dataFrom)
                    : _state.setFilters(
                        f.copyWith(period: p, dayOffset: 0, monthOffset: 0)),
              ),
          ],
          style: s,
          onColor: cs.primary,
          onInk: cs.onPrimary,
        ),
        if (stepper)
          Container(
            height: 48,
            decoration: frame(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Previous',
                  onPressed: () => step(1),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 120),
                  child: Text(
                    f.period == DashPeriod.day
                        ? DateFormat('EEE d MMM yyyy').format(from)
                        : DateFormat('MMMM yyyy').format(from),
                    textAlign: TextAlign.center,
                    style: bold,
                  ),
                ),
                IconButton(
                  tooltip: 'Next',
                  onPressed: offset == 0 ? null : () => step(-1),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
        if (f.period == DashPeriod.custom)
          Material(
            color: s.surface,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: s.line)),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => _pickDates(f, d?.dataFrom),
              child: SizedBox(
                height: 48,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.date_range_rounded, size: 18, color: s.muted),
                      const SizedBox(width: 8),
                      Text('${short.format(from)} to ${short.format(to)}',
                          style: bold),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Material(
          color: s.surface,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: s.line)),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => setState(() => _compare = !_compare),
            child: SizedBox(
              height: 48,
              child: Padding(
                padding: const EdgeInsets.only(left: 6, right: 16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: _compare,
                      onChanged: (x) => setState(() => _compare = x ?? false),
                    ),
                    Text('Compare with last year', style: bold),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (groups.isNotEmpty)
          DashSelect<String?>(
            style: s,
            tooltip: 'Service group',
            value: groups.contains(f.group) ? f.group : null,
            options: [(null, 'All services'), for (final g in groups) (g, g)],
            onChanged: (g) => _state.setFilters(f.copyWith(group: () => g)),
          ),
        if (dealers.isNotEmpty)
          DashSelect<int?>(
            style: s,
            tooltip: 'Dealer',
            value: dealers.any((x) => x.id == f.dealerId) ? f.dealerId : null,
            options: [
              (null, 'All dealers'),
              for (final x in dealers) (x.id, x.label)
            ],
            onChanged: (x) => _state.setFilters(f.copyWith(dealerId: () => x)),
          ),
        DashSelect<String>(
          style: s,
          tooltip: 'Currency',
          value: currency,
          options: [
            for (final c in {...currencies, currency}) (c, c)
          ],
          onChanged: (c) => _state.setFilters(f.copyWith(currency: c)),
        ),
      ],
    );
  }

  Widget _body(DashView v, DashStyle s, double w, List<DashChart> charts) {
    final d = v.d;
    final two = w >= 900;
    final wide = two ? ((w - _gap) * .62).floorToDouble() : w;
    final side = two ? w - _gap - wide : w;

    /// Two cards next to each other at equal height, or stacked.
    Widget pair(Widget Function(double) a, Widget? b) => b == null
        ? a(w)
        : two
            ? IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: wide, child: a(wide)),
                    const SizedBox(width: _gap),
                    SizedBox(width: side, child: b),
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [a(w), const SizedBox(height: _gap), b],
              );

    final tops = <Widget>[
      DashTop5(v: v, s: s, title: 'Brands', rows: d.brands),
      DashTop5(v: v, s: s, title: 'Services', rows: d.services),
      if (d.canDealers)
        DashTop5(v: v, s: s, title: 'Dealers', rows: d.dealers)
      else
        DashTop5(v: v, s: s, title: 'Service groups', rows: d.groups),
      if (d.canProviders)
        DashTop5(
            v: v,
            s: s,
            title: 'Providers',
            rows: d.providers,
            superOnly: true),
    ];
    final columns = w >= tops.length * 250 + (tops.length - 1) * _gap
        ? tops.length
        : w >= 560 && tops.length == 4
            ? 2
            : 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DashHero(
          v: v,
          width: w,
          kind: _kind,
          onMetric: (m) => setState(() => _metric = m),
          onKind: (k) => setState(() => _kind = k),
        ),
        const SizedBox(height: 24),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DashTitle('Top 5 by ${v.metricLow}', style: s, size: 20),
            if (v.cmp)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 3,
                    height: 14,
                    decoration: BoxDecoration(
                        color: s.ink, borderRadius: BorderRadius.circular(2)),
                  ),
                  const SizedBox(width: 8),
                  Text('Same period last year',
                      style: s.text.copyWith(fontSize: 13, color: s.muted)),
                ],
              ),
            if (v.f.unitOf(v.m).isNotEmpty)
              Text('Amounts in ${v.f.unitOf(v.m)}',
                  style: s.text.copyWith(fontSize: 13, color: s.muted)),
          ],
        ),
        const SizedBox(height: 12),
        _grid(tops, columns),
        const SizedBox(height: _gap),
        pair((x) => DashMix(v: v, s: s, width: x),
            v.cmp ? DashMovers(v: v, s: s) : null),
        const SizedBox(height: _gap),
        pair((x) => DashHeat(v: v, s: s, width: x), DashHealth(v: v, s: s)),
        const SizedBox(height: 24),
        _myCharts(v, s, w, charts),
      ],
    );
  }

  /// Equal columns; cards in a row share the tallest one's height.
  Widget _grid(List<Widget> cards, int columns) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < cards.length; i += columns) ...[
            if (i > 0) const SizedBox(height: _gap),
            if (columns == 1)
              cards[i]
            else
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var j = i; j < i + columns; j++) ...[
                      if (j > i) const SizedBox(width: _gap),
                      Expanded(
                          child: j < cards.length
                              ? cards[j]
                              : const SizedBox.shrink()),
                    ],
                  ],
                ),
              ),
          ],
        ],
      );

  Widget _myCharts(
      DashView v, DashStyle s, double w, List<DashChart> charts) {
    final shown = [for (final c in charts) if (v.canShow(c)) c];
    final columns = w >= 860 && shown.length > 1 ? 2 : 1;
    final cardW = columns == 2 ? (w - _gap) / 2 : w;
    final draft = _draft;

    return Column(
      key: _chartsKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: DashTitle('My charts',
                  size: 20,
                  note: 'Only you see these. They follow the period and '
                      'filters at the top.',
                  style: s),
            ),
            if (draft == null) ...[
              const SizedBox(width: 12),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    side: BorderSide(color: s.line)),
                onPressed: () => _edit(const DashChart()),
                child: const Text('Create a chart'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (draft != null) ...[
          DashBuilder(
            key: ValueKey(draft.id),
            v: v,
            s: s,
            width: w,
            initial: draft,
            onSave: _save,
            onCancel: () => setState(() => _draft = null),
          ),
          const SizedBox(height: _gap),
        ],
        if (shown.isEmpty && draft == null)
          Text(
              'No charts yet. Create one and it stays here every time you '
              'open the dashboard.',
              style: s.text.copyWith(color: s.muted)),
        _grid([
          for (final c in shown)
            DashCard(
              style: s,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DashUserChart(
                      v: v,
                      s: s,
                      chart: c,
                      width: cardW - 2 * DashCard.pad),
                  if (columns > 1) const Spacer(),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            side: BorderSide(color: s.line)),
                        onPressed: () => _edit(c),
                        child: const Text('Edit'),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            foregroundColor: s.muted),
                        onPressed: () => _remove(c, v.chartName(c)),
                        child: const Text('Remove'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ], columns),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const SkeletonPulse(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SkeletonBox(height: 420, radius: 20),
            SizedBox(height: 20),
            SkeletonBox(height: 260, radius: 20),
            SizedBox(height: 16),
            SkeletonBox(height: 320, radius: 20),
          ],
        ),
      );
}

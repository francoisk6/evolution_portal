import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app_theme.dart';
import '../state/daily_summary_provider.dart';
import '../state/session_provider.dart';
import '../utils/money_format.dart';
import 'skeleton.dart';
import 'v2_chips.dart';

/// V2 Wallet: completed sales (or profit) per day over 7 or 30 days, one
/// currency at a time. One series, so one soft hue and no legend; tap or
/// hover a bar for its day, amount and order count. Collapsible (kept on
/// this device). Hidden on an older backend without the daily endpoint.
class SalesTrendCard extends ConsumerStatefulWidget {
  const SalesTrendCard({super.key});

  @override
  ConsumerState<SalesTrendCard> createState() => _SalesTrendCardState();
}

enum _Metric { sales, profit }

class _SalesTrendCardState extends ConsumerState<SalesTrendCard> {
  static const _kOpen = 'bal.chart_open';
  int _days = 7;
  _Metric _metric = _Metric.sales;
  String? _currency;
  int? _selected;
  bool _open = true;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final v = p.getBool(_kOpen);
      if (v != null && mounted) setState(() => _open = v);
    }).catchError((_) {});
  }

  Future<void> _toggleOpen() async {
    setState(() => _open = !_open);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kOpen, _open);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(dailySummaryProvider(_days));
    final hideProfit =
        ref.watch(sessionProvider.select((s) => s.hideDealerPrice));
    final ac = AppColors.of(context);
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    // An older backend (404) or an error: no card at all.
    if (async.hasError) return const SizedBox.shrink();

    final data = async.valueOrNull;
    final series = data?.currencies ?? const <DailySeries>[];
    DailySeries? s;
    if (series.isNotEmpty) {
      s = series.firstWhere((e) => e.currency == _currency,
          orElse: () => series.first);
    }
    final canProfit = s != null &&
        (s.hasAdminProfit || (s.hasProfit && !hideProfit));
    final metric = canProfit ? _metric : _Metric.sales;

    double valueOf(DailyPoint p) => metric == _Metric.sales
        ? p.sales
        : (p.adminProfit ?? (hideProfit ? null : p.profit) ?? 0);

    final values = s?.days.map(valueOf).toList() ?? const <double>[];
    final total = values.fold<double>(0, (a, b) => a + b);
    final orders = s?.days.fold<int>(0, (a, d) => a + d.count) ?? 0;
    final cur = s?.currency ?? '';
    String money(double v) =>
        '$cur ${MoneyFormat.format(v, currencyCode: cur)}';

    final sel = (_selected != null && s != null && _selected! < s.days.length)
        ? _selected
        : null;
    final dayFmt = DateFormat('EEE d MMM');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: EdgeInsets.fromLTRB(14, ac.gap(10), 8, ac.gap(12)),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ac.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.bar_chart_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  metric == _Metric.sales ? 'Sales trend' : 'Profit trend',
                  style:
                      text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (_open && s != null)
                Text(
                  '${money(total)} · $orders ${orders == 1 ? 'order' : 'orders'}',
                  style: text.bodySmall?.copyWith(color: ac.muted),
                ),
              IconButton(
                tooltip: _open ? 'Hide chart' : 'Show chart',
                visualDensity: VisualDensity.compact,
                onPressed: _toggleOpen,
                icon: Icon(_open
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded),
              ),
            ],
          ),
          if (_open) ...[
            V2ChipRow(options: [
              V2ChipOption('7 days',
                  selected: _days == 7,
                  onTap: () => setState(() {
                        _days = 7;
                        _selected = null;
                      })),
              V2ChipOption('30 days',
                  selected: _days == 30,
                  onTap: () => setState(() {
                        _days = 30;
                        _selected = null;
                      })),
              if (canProfit) ...[
                V2ChipOption('Sales',
                    selected: metric == _Metric.sales,
                    onTap: () => setState(() => _metric = _Metric.sales)),
                V2ChipOption('Profit',
                    selected: metric == _Metric.profit,
                    onTap: () => setState(() => _metric = _Metric.profit)),
              ],
              if (series.length > 1)
                for (final c in series)
                  V2ChipOption(c.currency,
                      selected: c.currency == s?.currency,
                      onTap: () => setState(() {
                            _currency = c.currency;
                            _selected = null;
                          })),
            ]),
            const SizedBox(height: 8),
            if (data == null)
              const SkeletonPulse(child: SkeletonBox(height: 130, radius: 12))
            else if (s == null || total == 0 && orders == 0)
              SizedBox(
                height: 90,
                child: Center(
                  child: Text('No completed sales in the last $_days days.',
                      style: text.bodySmall?.copyWith(color: ac.muted)),
                ),
              )
            else ...[
              // Tooltip line: the tapped/hovered day, else the period.
              SizedBox(
                height: 18,
                child: Text(
                  sel == null
                      ? 'Tap a bar for its day'
                      : '${dayFmt.format(s.days[sel].date)} · ${money(values[sel])} · ${s.days[sel].count} ${s.days[sel].count == 1 ? 'order' : 'orders'}',
                  style: text.bodySmall?.copyWith(
                    color: sel == null ? ac.muted : cs.onSurface,
                    fontWeight: sel == null ? null : FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              _Bars(
                values: values,
                selected: sel,
                color: cs.primary,
                baseline: ac.border,
                onSelect: (i) => setState(() => _selected = i),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(DateFormat('d MMM').format(s.days.first.date),
                      style: text.labelSmall?.copyWith(color: ac.muted)),
                  const Spacer(),
                  Text('Today',
                      style: text.labelSmall?.copyWith(color: ac.muted)),
                  const SizedBox(width: 6),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _Bars extends StatelessWidget {
  final List<double> values;
  final int? selected;
  final Color color;
  final Color baseline;
  final ValueChanged<int?> onSelect;

  const _Bars({
    required this.values,
    required this.selected,
    required this.color,
    required this.baseline,
    required this.onSelect,
  });

  int? _indexAt(double dx, double width) {
    if (values.isEmpty || width <= 0) return null;
    final i = (dx / (width / values.length)).floor();
    return i.clamp(0, values.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth - 6;
      return MouseRegion(
        onHover: (e) => onSelect(_indexAt(e.localPosition.dx, w)),
        onExit: (_) => onSelect(null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => onSelect(_indexAt(d.localPosition.dx, w)),
          onHorizontalDragUpdate: (d) =>
              onSelect(_indexAt(d.localPosition.dx, w)),
          child: SizedBox(
            height: 110,
            width: w,
            child: CustomPaint(
              painter: _BarsPainter(
                values: values,
                selected: selected,
                color: color,
                baseline: baseline,
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _BarsPainter extends CustomPainter {
  final List<double> values;
  final int? selected;
  final Color color;
  final Color baseline;

  _BarsPainter({
    required this.values,
    required this.selected,
    required this.color,
    required this.baseline,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final maxV = values.fold<double>(0, (a, b) => b > a ? b : a);
    final slot = size.width / values.length;
    // Thin bars: at most 18px, a 2px+ gap between neighbours.
    final barW = (slot * .62).clamp(2.0, 18.0);
    final h = size.height - 1;

    for (var i = 0; i < values.length; i++) {
      final v = values[i] < 0 ? 0.0 : values[i];
      if (v <= 0 || maxV <= 0) continue;
      final bh = (v / maxV * h).clamp(2.0, h);
      final x = i * slot + (slot - barW) / 2;
      final r = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, h - bh, barW, bh),
        topLeft: const Radius.circular(4),
        topRight: const Radius.circular(4),
      );
      final active = selected == null || selected == i;
      canvas.drawRRect(
        r,
        Paint()..color = color.withValues(alpha: active ? .78 : .30),
      );
    }
    canvas.drawLine(
      Offset(0, h + .5),
      Offset(size.width, h + .5),
      Paint()
        ..color = baseline
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _BarsPainter old) =>
      old.values != values ||
      old.selected != selected ||
      old.color != color ||
      old.baseline != baseline;
}

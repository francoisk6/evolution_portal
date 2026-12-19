import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../data/models/dashboard_overview.dart';
import 'dash_charts.dart';
import 'dash_parts.dart';
import 'dash_style.dart';
import 'dash_view.dart';

/// Totals (tap one to switch every chart to it) over the main chart.
class DashHero extends StatelessWidget {
  final DashView v;
  final double width;
  final String kind; // area | columns | running | table
  final ValueChanged<DashMetric> onMetric;
  final ValueChanged<String> onKind;
  const DashHero({
    super.key,
    required this.v,
    required this.width,
    required this.kind,
    required this.onMetric,
    required this.onKind,
  });

  @override
  Widget build(BuildContext context) {
    final s = DashStyle.panel(context);
    final small = width < 560;
    final pad = small ? 14.0 : 24.0;
    final inner = width - 2 * pad - 2;
    final d = v.d;
    final running = kind == 'running';
    final name = v.metricName(v.m);

    Widget kpi(DashMetric x) {
      final on = x == v.m;
      final c = d.total[x.index], p = d.prevTotal[x.index];
      final r = BorderRadius.circular(16);
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: Material(
            color: on ? s.soft : Colors.transparent,
            shape: RoundedRectangleBorder(
                borderRadius: r,
                side: BorderSide(color: on ? s.blue : s.line)),
            child: InkWell(
              borderRadius: r,
              onTap: () => onMetric(x),
              child: Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: small ? 10 : 16, vertical: small ? 10 : 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(v.metricName(x),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: s.text.copyWith(
                            fontWeight: FontWeight.w600, color: s.muted)),
                    SizedBox(
                      height: small ? 26 : 42,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(v.f.value(c, x),
                            style: s.text.copyWith(
                                fontSize: small ? 20 : 32,
                                height: 1.3,
                                letterSpacing: -.5,
                                fontWeight: FontWeight.w800)),
                      ),
                    ),
                    if (v.cmp)
                      Text.rich(
                        TextSpan(children: [
                          TextSpan(
                              text: DashFormat.change(c, p),
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: c >= p ? s.up : s.down)),
                          if (!small)
                            TextSpan(text: ' from ${v.f.value(p, x)} last year'),
                        ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: s.text.copyWith(fontSize: 13, color: s.muted),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final pts = v.points(v.m, running: running);
    return Container(
      padding: EdgeInsets.all(pad),
      decoration: BoxDecoration(
        color: s.surface,
        borderRadius: BorderRadius.circular(s.radius),
        border: Border.all(color: s.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, x) in v.metrics.indexed) ...[
                  if (i > 0) SizedBox(width: small ? 8 : 12),
                  kpi(x),
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 12,
            children: [
              Wrap(
                spacing: 18,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DashTitle(running ? '$name, running total' : '$name per ${d.unit}',
                      style: s),
                  if (v.cmp && kind != 'table')
                    DashLegend([
                      (s.blue, v.curYear, null),
                      (s.prev, v.prevYear, null),
                    ], style: s, line: true),
                ],
              ),
              DashSegments(
                [
                  for (final (k, label) in const [
                    ('area', 'Trend'),
                    ('columns', 'Columns'),
                    ('running', 'Running total'),
                    ('table', 'Table'),
                  ])
                    DashChoice(label, kind == k, () => onKind(k)),
                ],
                style: s,
                onColor: const Color(0xFF2F3A4C),
                onInk: Colors.white,
                height: 38,
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (kind == 'table')
            DashTable(
              style: s,
              compare: v.cmp,
              maxHeight: 340,
              rows: [for (final p in pts.take(d.steps)) (p.title, p.cur, p.prev)],
              format: (x) => v.f.value(x, v.m),
            )
          else
            ChartView(
              style: s,
              scene: ChartKit(s, v.f, v.m).time(
                w: inner,
                h: small ? 240 : 320,
                points: pts,
                kind: running ? 'area' : kind,
                compare: v.cmp,
                filled: d.steps,
                part: running ? '' : v.part,
                curName: v.curYear,
                prevName: v.prevYear,
              ),
            ),
        ],
      ),
    );
  }
}

class DashTop5 extends StatelessWidget {
  final DashView v;
  final DashStyle s;
  final String title;
  final List<DashRow> rows;
  final bool superOnly;
  const DashTop5({
    super.key,
    required this.v,
    required this.s,
    required this.title,
    required this.rows,
    this.superOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    final top = v.top(rows, 5);
    final max = top.fold<double>(
        1e-9,
        (a, r) =>
            math.max(a, math.max(v.cur(r), v.cmp ? v.prev(r) : 0)));
    return DashCard(
      style: s,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: DashTitle(title, style: s)),
              if (superOnly)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
                  decoration: BoxDecoration(
                      color: s.soft, borderRadius: BorderRadius.circular(99)),
                  child: Text('Super admin only',
                      style: s.text.copyWith(
                          fontSize: 12, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          if (top.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Text('No completed orders in this period.',
                  style: s.text.copyWith(color: s.muted)),
            ),
          for (final r in top) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: r.label,
                    waitDuration: const Duration(milliseconds: 600),
                    child: Text(r.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: s.text.copyWith(fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 8),
                Text(v.f.value(v.cur(r), v.m, unit: false),
                    style: s.text.copyWith(fontWeight: FontWeight.w700)),
                if (v.cmp)
                  SizedBox(
                    width: 54,
                    child: Text(
                      DashFormat.change(v.cur(r), v.prev(r)),
                      textAlign: TextAlign.right,
                      style: s.text.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: v.prev(r) == 0
                              ? s.muted
                              : v.cur(r) >= v.prev(r)
                                  ? s.up
                                  : s.down),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 16,
              width: double.infinity,
              child: CustomPaint(
                painter: _BulletPainter(
                  s,
                  math.max(0, v.cur(r)) / max,
                  v.cmp && v.prev(r) > 0 ? v.prev(r) / max : null,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Bar for this year on a track, with a mark for last year.
class _BulletPainter extends CustomPainter {
  final DashStyle s;
  final double cur;
  final double? prev;
  const _BulletPainter(this.s, this.cur, this.prev);

  @override
  void paint(Canvas c, Size z) {
    RRect bar(double w) => RRect.fromRectAndCorners(
        Rect.fromLTWH(0, 3, w, 10),
        topRight: const Radius.circular(4),
        bottomRight: const Radius.circular(4));
    c.drawRRect(bar(z.width), Paint()..color = s.track);
    c.drawRRect(bar(math.max(1, z.width * cur)), Paint()..color = s.blue);
    if (prev == null) return;
    final x = (z.width * prev!).clamp(1.5, z.width - 1.5);
    void mark(double w, Color color) => c.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x - w / 2, 0, w, z.height),
            const Radius.circular(2)),
        Paint()..color = color);
    mark(7, s.surface);
    mark(3, s.ink);
  }

  @override
  bool shouldRepaint(covariant _BulletPainter o) =>
      o.cur != cur || o.prev != prev || o.s.surface != s.surface;
}

class DashMix extends StatelessWidget {
  final DashView v;
  final DashStyle s;
  final double width;
  const DashMix(
      {super.key, required this.v, required this.s, required this.width});

  @override
  Widget build(BuildContext context) {
    final sums = [
      for (var j = 0; j < v.mixNames.length; j++)
        v.mix.fold<double>(0, (a, r) => a + r[j])
    ];
    final total = sums.fold<double>(0, (a, b) => a + math.max(0, b));
    return DashCard(
      style: s,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DashTitle('${v.metricName(v.m)} by service group', style: s),
          const SizedBox(height: 12),
          if (total <= 0)
            Text('No completed orders in this period.',
                style: s.text.copyWith(color: s.muted)),
          DashLegend([
            for (var j = 0; j < sums.length; j++)
              if (sums[j] > 0)
                (
                  s.cat[j],
                  v.mixNames[j],
                  '${(sums[j] / total * 100).round()}%'
                )
          ], style: s),
          const SizedBox(height: 14),
          ChartView(
            style: s,
            scene: ChartKit(s, v.f, v.m).stack(
              w: width - 2 * DashCard.pad,
              h: 280,
              labels: v.labels,
              names: v.mixNames,
              values: v.mix,
            ),
          ),
        ],
      ),
    );
  }
}

class DashMovers extends StatelessWidget {
  final DashView v;
  final DashStyle s;
  const DashMovers({super.key, required this.v, required this.s});

  @override
  Widget build(BuildContext context) {
    final rows = v.movers;
    final max = rows.fold<double>(1e-9, (a, r) => math.max(a, r.$2.abs()));
    return DashCard(
      style: s,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DashTitle('What moved since last year',
              note: 'Change in ${v.metricLow} for each service'
                  '${v.f.unitOf(v.m).isEmpty ? '' : ', in ${v.f.unitOf(v.m)}'}',
              style: s),
          const SizedBox(height: 14),
          if (rows.isEmpty)
            Text('No change.', style: s.text.copyWith(color: s.muted)),
          for (final (name, x) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: s.text.copyWith(fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                        height: 22,
                        child: CustomPaint(
                            painter: _SwingPainter(s, x / max),
                            size: Size.infinite)),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 78,
                    child: Text('${x > 0 ? '+' : ''}${v.f.value(x, v.m, unit: false)}',
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        style: s.text.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Gain to the right of the middle line, loss to the left.
class _SwingPainter extends CustomPainter {
  final DashStyle s;
  final double x; // -1..1
  const _SwingPainter(this.s, this.x);

  @override
  void paint(Canvas c, Size z) {
    final mid = z.width / 2;
    c.drawLine(Offset(mid, 0), Offset(mid, z.height),
        Paint()..color = s.axis);
    final w = math.max(1.0, x.abs() * mid);
    const r = Radius.circular(4);
    final gain = x >= 0;
    c.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(gain ? mid : mid - w, 5, w, 12),
          topRight: gain ? r : Radius.zero,
          bottomRight: gain ? r : Radius.zero,
          topLeft: gain ? Radius.zero : r,
          bottomLeft: gain ? Radius.zero : r,
        ),
        Paint()..color = gain ? s.blue : s.loss);
  }

  @override
  bool shouldRepaint(covariant _SwingPainter o) =>
      o.x != x || o.s.surface != s.surface;
}

class DashHeat extends StatelessWidget {
  final DashView v;
  final DashStyle s;
  final double width;
  const DashHeat(
      {super.key, required this.v, required this.s, required this.width});

  @override
  Widget build(BuildContext context) {
    final day = DateFormat('d MMM');
    final small = s.text.copyWith(fontSize: 13, color: s.muted);
    return DashCard(
      style: s,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              runSpacing: 8,
              children: [
                DashTitle('Busiest hours',
                    note: 'Average orders, ${day.format(v.d.heatFrom)} to '
                        '${day.format(v.d.heatTo)}',
                    style: s),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Fewer', style: small),
                    const SizedBox(width: 6),
                    for (final c in s.seq)
                      Container(
                        width: 18,
                        height: 10,
                        margin: const EdgeInsets.only(right: 4),
                        decoration: BoxDecoration(
                            color: c, borderRadius: BorderRadius.circular(3)),
                      ),
                    const SizedBox(width: 2),
                    Text('More', style: small),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          ChartView(
            style: s,
            scene: ChartKit(s, v.f, v.m)
                .heat(width - 2 * DashCard.pad, v.d.heat),
          ),
        ],
      ),
    );
  }
}

class DashHealth extends StatelessWidget {
  final DashView v;
  final DashStyle s;
  const DashHealth({super.key, required this.v, required this.s});

  @override
  Widget build(BuildContext context) {
    final d = v.d;
    final all = d.completed + d.inProgress + d.failed;
    final settled = d.failedReconciled;
    const red = Color(0xFFDC3C3D);
    final parts = [
      ('Completed', d.completed, s.blue),
      ('In progress', d.inProgress, const Color(0xFFFBB315)),
      if (settled == null)
        ('Failed', d.failed, red)
      else ...[
        ('Failed, reconciled', settled, s.prev),
        ('Failed, not reconciled', math.max(0, d.failed - settled), red),
      ],
    ];
    Widget row(Widget left, String right, {bool rule = true}) => Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: rule
              ? BoxDecoration(border: Border(bottom: BorderSide(color: s.line)))
              : null,
          child: Row(children: [
            Expanded(child: left),
            Text(right,
                style: s.text.copyWith(fontWeight: FontWeight.w700)),
          ]),
        );
    Text muted(String t) => Text(t, style: s.text.copyWith(color: s.muted));
    final orders = d.total[DashMetric.orders.index];
    String n(int x) => v.f.value(x.toDouble(), DashMetric.orders);
    return DashCard(
      style: s,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DashTitle('Order health', style: s),
          const SizedBox(height: 12),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 10,
            children: [
              Text(
                  all == 0
                      ? '–'
                      : '${(d.completed / all * 100).toStringAsFixed(1)}%',
                  style: s.text.copyWith(
                      fontSize: 32,
                      height: 1.2,
                      letterSpacing: -.5,
                      fontWeight: FontWeight.w800)),
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: muted('of orders completed'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (all > 0)
            Row(
              children: [
                for (final (i, p) in parts.where((p) => p.$2 > 0).indexed)
                  Flexible(
                    // Keeps a handful of failures visible beside thousands.
                    flex: math.max((p.$2 / all * 1000).round(), 15),
                    child: Container(
                      height: 8,
                      margin: EdgeInsets.only(left: i == 0 ? 0 : 2),
                      decoration: BoxDecoration(
                          color: p.$3, borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
              ],
            ),
          const SizedBox(height: 8),
          for (final (name, count, color) in parts)
            row(
              Row(children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                      color: color, borderRadius: BorderRadius.circular(3)),
                ),
                const SizedBox(width: 10),
                Text(name, style: s.text),
              ]),
              n(count),
            ),
          row(muted('Average order'),
              orders == 0 ? '–' : v.f.average(d.total[0] / orders),
              rule: d.activeDealers != null),
          if (d.activeDealers != null)
            row(muted('Dealers who ordered'), n(d.activeDealers!), rule: false),
        ],
      ),
    );
  }
}

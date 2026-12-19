import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../data/models/dashboard_overview.dart';
import 'dash_style.dart';

typedef Draw = void Function(Canvas canvas);

class TipLine {
  final Color? color;
  final String value;
  final String label;
  const TipLine(this.color, this.value, this.label);
}

/// An area that answers to the pointer, with what it shows.
class ChartHit {
  final Rect rect;
  final double tipX;
  final double tipY;
  final String title;
  final List<TipLine> lines;
  final List<Draw> lift;
  const ChartHit({
    required this.rect,
    required this.tipX,
    this.tipY = 8,
    required this.title,
    required this.lines,
    this.lift = const [],
  });
}

/// A finished drawing: every chart on the page is one of these.
class ChartScene {
  final Size size;
  final List<Draw> marks;
  final List<ChartHit> hits;
  final String label;
  const ChartScene(this.size, this.marks, this.hits, this.label);
}

/// One series of labels and values for [ChartKit.time].
class TimePoint {
  final String tick;
  final String title;
  final double cur;
  final double prev;
  const TimePoint(this.tick, this.title, this.cur, this.prev);
}

class ChartKit {
  final DashStyle s;
  final DashFormat f;
  final DashMetric m;
  const ChartKit(this.s, this.f, this.m);

  static Paint _fill(Color c) => Paint()..color = c;
  static Paint _stroke(Color c, double w) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  TextPainter _tp(String t,
          {double size = 12,
          FontWeight w = FontWeight.w500,
          Color? color,
          double maxWidth = double.infinity}) =>
      TextPainter(
        text: TextSpan(
            text: t,
            style: s.text.copyWith(
                fontSize: size,
                height: 1.2,
                fontWeight: w,
                color: color ?? s.muted)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(0, maxWidth));

  /// [ax] 0 = left edge at x, .5 = centred, 1 = right edge. y is the middle.
  Draw _text(TextPainter tp, double x, double y, [double ax = 0]) =>
      (c) => tp.paint(c, Offset(x - tp.width * ax, y - tp.height / 2));

  static (double step, double top) _nice(double max) {
    final x = math.max(max, 1e-9) / 4;
    final e = math.pow(10, (math.log(x) / math.ln10).floor()).toDouble();
    final r = x / e;
    final step = (r <= 1
            ? 1.0
            : r <= 2
                ? 2.0
                : r <= 2.5
                    ? 2.5
                    : r <= 5
                        ? 5.0
                        : 10.0) *
        e;
    return (step, (max / step - 1e-9).ceil() * step);
  }

  /// [names]: the ticks are names, so each one is shown, slanted if needed.
  _Axes _axes(double w, double h, double max, double min, List<String> ticks,
      bool band, {bool names = false}) {
    final (step, top0) = _nice(math.max(max, -min));
    final top = max <= 0 && min >= 0 ? step * 4 : math.max(top0, step);
    // A reversed order can pull one day below zero: keep it on the chart.
    final bottom = min < 0 ? (min / step).floor() * step : 0.0;
    final labels = <(double, TextPainter)>[];
    var left = 0.0;
    for (var v = bottom; v <= top + step * .01; v += step) {
      // Nothing to scale by: label the base line only.
      final none = max <= 0 && min >= 0 && v > step * .01;
      final tp = _tp(none ? '' : f.tick(v.abs() < step * .01 ? 0 : v, m));
      left = math.max(left, tp.width);
      labels.add((v, tp));
    }
    left += 10;
    final tps = [
      for (final t in ticks) _tp(t, maxWidth: names ? 88 : double.infinity)
    ];
    final widest = tps.fold<double>(0, (x, t) => math.max(x, t.width));
    final slant = names &&
        ticks.isNotEmpty &&
        widest + 8 > (w - 10 - left) / ticks.length;
    final a = _Axes(
      plot: Rect.fromLTRB(left, 10, w - 10, h - (slant ? 72 : 26)),
      top: top,
      bottom: bottom,
      n: ticks.length,
      band: band,
    );
    for (final (v, tp) in labels) {
      final y = a.y(v).roundToDouble() + .5;
      final zero = v.abs() < step * .01;
      a.marks.add((c) => c.drawLine(Offset(a.plot.left, y),
          Offset(a.plot.right, y), _stroke(zero ? s.axis : s.grid, 1)));
      a.marks.add(_text(tp, left - 8, y, 1));
    }
    if (slant) {
      for (var i = 0; i < tps.length; i++) {
        final tp = tps[i], x = a.x(i);
        a.marks.add((c) {
          c.save();
          c.translate(x + 4, a.plot.bottom + 10);
          c.rotate(-math.pi / 4.5);
          tp.paint(c, Offset(-tp.width, -tp.height / 2));
          c.restore();
        });
      }
      return a;
    }
    final each = ticks.isEmpty
        ? 1
        : math.max(1, (ticks.length * (widest + 12) / a.plot.width).ceil());
    for (var i = 0; i < tps.length; i += each) {
      final x =
          a.x(i).clamp(a.plot.left + tps[i].width / 2 - 4, w - tps[i].width / 2);
      a.marks.add(_text(tps[i], x.toDouble(), h - 10, .5));
    }
    return a;
  }

  Draw _column(double x, double w, double y0, double y1, Color color) {
    final up = y1 <= y0;
    final r = Radius.circular(math.min(4, math.min(w / 2, (y0 - y1).abs())));
    final rr = RRect.fromRectAndCorners(
      Rect.fromLTRB(x, math.min(y0, y1), x + w, math.max(y0, y1)),
      topLeft: up ? r : Radius.zero,
      topRight: up ? r : Radius.zero,
      bottomLeft: up ? Radius.zero : r,
      bottomRight: up ? Radius.zero : r,
    );
    return (c) => c.drawRRect(rr, _fill(color));
  }

  Draw _dot(double x, double y, double r, Color color) => (c) {
        c.drawCircle(Offset(x, y), r + 1.5, _fill(s.surface));
        c.drawCircle(Offset(x, y), r, _fill(color));
      };

  /// This year against last year: area, line or columns. Points from [filled]
  /// on are in the future; [part] names the last step while it is running.
  ChartScene time({
    required double w,
    required double h,
    required List<TimePoint> points,
    required String kind,
    required bool compare,
    required int filled,
    String part = '',
    required String curName,
    required String prevName,
    bool names = false,
  }) {
    final n = points.length;
    filled = filled.clamp(0, n);
    var hi = 0.0, lo = 0.0;
    for (var i = 0; i < n; i++) {
      if (i < filled) {
        hi = math.max(hi, points[i].cur);
        lo = math.min(lo, points[i].cur);
      }
      if (compare) {
        hi = math.max(hi, points[i].prev);
        lo = math.min(lo, points[i].prev);
      }
    }
    final band = kind == 'columns';
    final a = _axes(w, h, hi, lo, [for (final p in points) p.tick], band,
        names: names);
    final marks = a.marks;
    final hits = <ChartHit>[];
    final y0 = a.y(0);

    if (band) {
      final bw = math.min(
          24.0, compare ? (a.slot * .72 - 2) / 2 : a.slot * .66);
      for (var i = 0; i < n; i++) {
        final x = a.x(i);
        if (compare && points[i].prev != 0) {
          marks.add(
              _column(x - bw - 1, bw, y0, a.y(points[i].prev), s.prev));
        }
        if (i < filled && points[i].cur != 0) {
          marks.add(_column(compare ? x + 1 : x - bw / 2, bw, y0,
              a.y(points[i].cur), s.blue));
        }
      }
    } else {
      Path line(int upTo, double Function(TimePoint) v) {
        final p = Path();
        for (var i = 0; i < upTo; i++) {
          final o = Offset(a.x(i), a.y(v(points[i])));
          i == 0 ? p.moveTo(o.dx, o.dy) : p.lineTo(o.dx, o.dy);
        }
        return p;
      }

      if (compare && n > 0) {
        final p = line(n, (e) => e.prev);
        marks.add((c) => c.drawPath(p, _stroke(s.prev, 2)));
      }
      final solid = part.isNotEmpty && filled > 2 ? filled - 1 : filled;
      if (filled > 0) {
        final p = line(solid, (e) => e.cur);
        if (kind == 'area' && solid > 1) {
          final fill = Path.from(p)
            ..lineTo(a.x(solid - 1), y0)
            ..lineTo(a.x(0), y0)
            ..close();
          marks.add(
              (c) => c.drawPath(fill, _fill(s.blue.withValues(alpha: .14))));
        }
        marks.add((c) => c.drawPath(p, _stroke(s.blue, 2)));
        final ex = a.x(filled - 1), ey = a.y(points[filled - 1].cur);
        if (solid < filled) {
          // An unfinished day is not a drop: fade it and say so.
          final from = Offset(a.x(solid - 1), a.y(points[solid - 1].cur));
          marks.add((c) => c.drawLine(
              from, Offset(ex, ey), _stroke(s.blue.withValues(alpha: .4), 2)));
          final tp = _tp(part, w: FontWeight.w600, color: s.ink);
          final right = ex + 14 + tp.width > w;
          final tx = right ? ex - 14 - tp.width : ex + 14;
          final ty = math.min(ey, y0 - 12);
          marks.add((c) => c.drawRRect(
              RRect.fromRectAndRadius(
                  Rect.fromCenter(
                      center: Offset(tx + tp.width / 2, ty),
                      width: tp.width + 8,
                      height: tp.height + 2),
                  const Radius.circular(4)),
              _fill(s.surface.withValues(alpha: .8))));
          marks.add(_text(tp, tx, ty));
        }
        marks.add((c) => c.drawCircle(
            Offset(ex, ey), 10, _fill(s.blue.withValues(alpha: .22))));
        marks.add(_dot(ex, ey, 4.5, s.blue));
      }
    }

    for (var i = 0; i < n; i++) {
      final p = points[i], x = a.x(i);
      final on = i < filled;
      final hw = band ? a.slot : a.plot.width / math.max(1, n - 1);
      hits.add(ChartHit(
        rect: Rect.fromLTWH(x - hw / 2, 0, hw, h),
        tipX: x,
        title: p.title,
        lines: [
          if (on) TipLine(s.blue, f.value(p.cur, m), curName),
          if (compare) TipLine(s.prev, f.value(p.prev, m), prevName),
          if (on && compare)
            TipLine(null, DashFormat.change(p.cur, p.prev), 'change'),
          if (!on && !compare) const TipLine(null, '–', 'not yet'),
        ],
        lift: band
            ? [
                (c) => c.drawRect(
                    Rect.fromLTWH(
                        x - hw / 2, a.plot.top, hw, a.plot.height),
                    _fill(s.ink.withValues(alpha: .07)))
              ]
            : [
                (c) => c.drawLine(Offset(x, a.plot.top),
                    Offset(x, a.plot.bottom), _stroke(s.axis, 1)),
                if (compare) _dot(x, a.y(p.prev), 4, s.prev),
                if (on) _dot(x, a.y(p.cur), 4.5, s.blue),
              ],
      ));
    }
    return ChartScene(Size(w, h), marks, hits,
        '${_kindName(kind)} of $curName${compare ? ' compared with $prevName' : ''}');
  }

  static String _kindName(String k) => k == 'columns' ? 'Column chart' : 'Line chart';

  /// Columns split by service group. [names] and the style's colours match.
  ChartScene stack({
    required double w,
    required double h,
    required List<(String, String)> labels,
    required List<String> names,
    required List<List<double>> values,
  }) {
    final totals = [
      for (final r in values) r.fold<double>(0, (a, b) => a + math.max(0, b))
    ];
    final a = _axes(w, h, totals.fold<double>(0, math.max), 0,
        [for (final l in labels) l.$1], true);
    final hits = <ChartHit>[];
    final bw = math.min(24.0, a.slot * .7);
    for (var i = 0; i < values.length; i++) {
      final r = values[i];
      final x = a.x(i) - bw / 2;
      var y = a.y(0);
      final last = r.lastIndexWhere((v) => v > 0);
      for (var j = 0; j < r.length; j++) {
        final hh = r[j] <= 0 ? 0.0 : a.y(0) - a.y(r[j]);
        if (hh <= 0) continue;
        y -= hh;
        final body = math.max(.5, hh - (y + hh >= a.y(0) - .1 || hh < 3 ? 0 : 2));
        final top = y;
        a.marks.add(j == last
            ? _column(x, bw, top + body, top, s.cat[j])
            : (c) =>
                c.drawRect(Rect.fromLTWH(x, top, bw, body), _fill(s.cat[j])));
      }
      hits.add(ChartHit(
        rect: Rect.fromLTWH(a.x(i) - a.slot / 2, 0, a.slot, h),
        tipX: a.x(i),
        title: labels[i].$2,
        lines: [
          for (var j = r.length - 1; j >= 0; j--)
            if (r[j] != 0) TipLine(s.cat[j], f.value(r[j], m), names[j]),
          if (r.every((v) => v == 0)) const TipLine(null, 'No orders', ''),
        ],
        lift: [
          (c) => c.drawRect(
              Rect.fromLTWH(
                  a.x(i) - a.slot / 2, a.plot.top, a.slot, a.plot.height),
              _fill(s.ink.withValues(alpha: .06)))
        ],
      ));
    }
    return ChartScene(
        Size(w, h), a.marks, hits, 'Stacked columns by service group');
  }

  /// Average orders per weekday (rows) and 2-hour block (columns).
  ChartScene heat(double w, List<List<double>> cells) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const left = 40.0, ch = 32.0, g = 3.0;
    final cw = (w - left) / 12;
    const h = 7 * ch + 22;
    final marks = <Draw>[];
    final hits = <ChartHit>[];
    var max = 0.0;
    for (final r in cells) {
      for (final v in r) {
        max = math.max(max, v);
      }
    }
    String hh(int q) => '${(q % 24).toString().padLeft(2, '0')}:00';
    for (var d = 0; d < 7 && d < cells.length; d++) {
      final y = d * ch;
      marks.add(_text(
          _tp(days[d], w: FontWeight.w600), 0, y + (ch - g) / 2));
      for (var q = 0; q < 12 && q < cells[d].length; q++) {
        final v = cells[d][q];
        final k = max <= 0 ? 0 : math.min(5, (v / max * 6).floor());
        final rr = RRect.fromRectAndRadius(
            Rect.fromLTWH(left + q * cw, y, cw - g, ch - g),
            const Radius.circular(4));
        marks.add((c) => c.drawRRect(rr, _fill(s.seq[k])));
        hits.add(ChartHit(
          rect: Rect.fromLTWH(left + q * cw, y, cw, ch),
          tipX: left + (q + .5) * cw,
          tipY: (y - 20).clamp(0.0, h - 70),
          title: '${days[d]}, ${hh(q * 2)} to ${hh(q * 2 + 2)}',
          lines: [
            TipLine(s.seq[k], v < 10 ? v.toStringAsFixed(1) : '${v.round()}',
                'orders on average')
          ],
          lift: [(c) => c.drawRRect(rr, _stroke(s.ink, 2))],
        ));
      }
    }
    for (var q = 0; q < 12; q += w < 420 ? 3 : 2) {
      marks.add(_text(_tp(hh(q * 2)), left + q * cw, h - 8));
    }
    return ChartScene(Size(w, h), marks, hits,
        'Average orders by weekday and time of day');
  }

  /// Ranked bars; the mark on each bar is the same period last year.
  ChartScene bars(double w, List<DashRow> rows, {required bool compare}) {
    const rh = 34.0, bh = 14.0;
    final i0 = m.index;
    final lw = math.min(160.0, w * .34);
    var max = 1e-9;
    for (final r in rows) {
      max = math.max(max, math.max(r.cur[i0], compare ? r.prev[i0] : 0));
    }
    final values = [
      for (final r in rows)
        _tp(f.value(r.cur[i0], m),
            size: 13, w: FontWeight.w700, color: s.ink)
    ];
    final vw = values.fold<double>(0, (a, t) => math.max(a, t.width)) + 12;
    final pw = math.max(20.0, w - lw - vw);
    final h = math.max(60.0, rows.length * rh);
    final marks = <Draw>[];
    final hits = <ChartHit>[];
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      final y = i * rh + 10;
      final bw = math.max(1.0, math.max(0, r.cur[i0]) / max * pw);
      final px = lw + math.max(0, r.prev[i0]) / max * pw;
      marks.add(_text(
          _tp(r.label,
              size: 13, w: FontWeight.w600, color: s.ink, maxWidth: lw - 10),
          0,
          y + bh / 2));
      marks.add((c) => c.drawRRect(
          RRect.fromRectAndCorners(Rect.fromLTWH(lw, y, bw, bh),
              topRight: const Radius.circular(4),
              bottomRight: const Radius.circular(4)),
          _fill(s.blue)));
      if (compare && r.prev[i0] > 0) {
        marks.add(_lastYearMark(px, y - 3, bh + 6));
      }
      // In a column of their own: beside last year's mark they would read as
      // last year's figure.
      marks.add(_text(values[i], w, y + bh / 2, 1));
      hits.add(ChartHit(
        rect: Rect.fromLTWH(0, i * rh, w, rh),
        tipX: lw + pw / 2,
        tipY: (i * rh + 34).clamp(0.0, math.max(0.0, h - 96)),
        title: r.label,
        lines: [
          TipLine(s.blue, f.value(r.cur[i0], m), 'this year'),
          if (compare) ...[
            TipLine(s.ink, f.value(r.prev[i0], m), 'last year'),
            TipLine(null, DashFormat.change(r.cur[i0], r.prev[i0]), 'change'),
          ],
        ],
      ));
    }
    return ChartScene(Size(w, h), marks, hits, 'Ranked bars');
  }

  Draw _lastYearMark(double x, double y, double h) => (c) {
        c.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTWH(x - 3.5, y, 7, h),
                const Radius.circular(2)),
            _fill(s.surface));
        c.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTWH(x - 1.5, y, 3, h),
                const Radius.circular(2)),
            _fill(s.ink));
      };

  /// Shares of the total: the four largest and the rest. [colorOf] keeps a
  /// service group in the colour it has elsewhere on the page.
  ChartScene donut(double w, List<DashRow> rows, double total,
      {int? Function(String label)? colorOf}) {
    const r1 = 96.0, r0 = 64.0;
    final i0 = m.index;
    final sorted = [for (final r in rows) if (r.cur[i0] > 0) (r.label, r.cur[i0])]
      ..sort((a, b) => a.$1 == 'Other'
          ? 1
          : b.$1 == 'Other'
              ? -1
              : b.$2.compareTo(a.$2));
    final parts = sorted.take(4).toList();
    final shown = parts.fold<double>(0, (a, p) => a + p.$2);
    final whole = math.max(total, sorted.fold<double>(0, (a, p) => a + p.$2));
    if (whole - shown > whole * .001) {
      parts.add((sorted.length == 5 && (whole - shown - sorted[4].$2).abs() < whole * .001
          ? sorted[4].$1
          : 'Other', whole - shown));
    }
    final side = w >= 400;
    const cx = r1 + 4;
    const cy = 125.0;
    final h = side ? 250.0 : 250.0 + 12 + parts.length * 28;
    final marks = <Draw>[];
    final hits = <ChartHit>[];
    final used = <int>{};
    var a0 = -math.pi / 2;
    for (var i = 0; i < parts.length; i++) {
      final (name, v) = parts[i];
      final share = whole <= 0 ? 0.0 : v / whole;
      var ci = name == 'Other' ? 4 : (colorOf?.call(name) ?? i);
      if (used.contains(ci)) {
        ci = [0, 1, 2, 3, 4].firstWhere((x) => !used.contains(x),
            orElse: () => 4);
      }
      used.add(ci);
      final color = s.cat[ci];
      final sweep = share * math.pi * 2;
      final start = a0;
      marks.add((c) => c.drawArc(
          Rect.fromCircle(
              center: const Offset(cx, cy), radius: (r1 + r0) / 2),
          start + (parts.length > 1 ? .012 : 0),
          math.max(.004, sweep - (parts.length > 1 ? .024 : 0)),
          false,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = r1 - r0));
      a0 += sweep;
      final lx = side ? 2 * r1 + 36 : 0.0;
      final ly = side ? cy - parts.length * 17 + i * 34 + 17 : 262 + i * 28.0;
      final end = side ? math.min(w, lx + 240) : w;
      final pct = _tp('${(share * 100).round()}%',
          size: 13, w: FontWeight.w700, color: s.ink);
      marks.add((c) => c.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(lx, ly - 5, 10, 10),
              const Radius.circular(3)),
          _fill(color)));
      marks.add(_text(
          _tp(name,
              size: 13,
              w: FontWeight.w600,
              color: s.ink,
              maxWidth: end - lx - 28 - pct.width),
          lx + 18,
          ly));
      marks.add(_text(pct, end, ly, 1));
      hits.add(ChartHit(
        rect: Rect.fromLTRB(lx, ly - 14, end, ly + 14),
        tipX: lx + 40,
        tipY: side ? (ly - 80).clamp(0.0, h - 60) : 180,
        title: name,
        lines: [
          TipLine(color, f.value(v, m), '${(share * 100).round()}% of total')
        ],
      ));
    }
    marks.add(_text(
        _tp(f.value(whole, m),
            size: 19, w: FontWeight.w800, color: s.ink, maxWidth: r0 * 2 - 12),
        cx,
        cy - 5,
        .5));
    marks.add(_text(_tp('total'), cx, cy + 15, .5));
    return ChartScene(Size(w, h), marks, hits, 'Donut chart of shares');
  }
}

class _Axes {
  final Rect plot;
  final double top;
  final double bottom;
  final int n;
  final bool band;
  final List<Draw> marks = [];
  _Axes({
    required this.plot,
    required this.top,
    required this.bottom,
    required this.n,
    required this.band,
  });

  double get slot => plot.width / math.max(1, n);
  double y(double v) =>
      plot.bottom - (v - bottom) / (top - bottom) * plot.height;
  double x(int i) => band
      ? plot.left + slot * (i + .5)
      : n < 2
          ? plot.center.dx
          : plot.left + plot.width * i / (n - 1);
}

/// Draws a [ChartScene] and shows its tooltip on hover, tap or sideways drag.
class ChartView extends StatefulWidget {
  final ChartScene scene;
  final DashStyle style;
  const ChartView({super.key, required this.scene, required this.style});

  @override
  State<ChartView> createState() => _ChartViewState();
}

class _ChartViewState extends State<ChartView> {
  int? _at;

  @override
  void didUpdateWidget(covariant ChartView old) {
    super.didUpdateWidget(old);
    if (_at != null && _at! >= widget.scene.hits.length) _at = null;
  }

  void _find(Offset p) {
    final i = widget.scene.hits.indexWhere((h) => h.rect.contains(p));
    if (i >= 0 && i != _at) setState(() => _at = i);
  }

  @override
  Widget build(BuildContext context) {
    final sc = widget.scene;
    final hit = _at == null ? null : sc.hits[_at!];
    const tipW = 196.0;
    double left = 0;
    if (hit != null) {
      final right = hit.tipX > sc.size.width / 2;
      left = (hit.tipX + (right ? -tipW - 12 : 12))
          .clamp(0.0, math.max(0.0, sc.size.width - tipW))
          .toDouble();
    }
    return Semantics(
      label: sc.label,
      image: true,
      child: MouseRegion(
        onHover: (e) => _find(e.localPosition),
        onExit: (_) => setState(() => _at = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _find(d.localPosition),
          onHorizontalDragUpdate: (d) => _find(d.localPosition),
          child: SizedBox.fromSize(
            size: sc.size,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                        painter: _ScenePainter(sc, hit?.lift ?? const [])),
                  ),
                ),
                if (hit != null)
                  Positioned(
                    left: left,
                    top: hit.tipY,
                    width: tipW,
                    child: IgnorePointer(
                        child: _Tip(hit: hit, style: widget.style)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScenePainter extends CustomPainter {
  final ChartScene scene;
  final List<Draw> lift;
  const _ScenePainter(this.scene, this.lift);

  @override
  void paint(Canvas canvas, Size size) {
    for (final d in scene.marks) {
      d(canvas);
    }
    for (final d in lift) {
      d(canvas);
    }
  }

  @override
  bool shouldRepaint(covariant _ScenePainter old) =>
      !identical(old.scene, scene) || !identical(old.lift, lift);
}

class _Tip extends StatelessWidget {
  final ChartHit hit;
  final DashStyle style;
  const _Tip({required this.hit, required this.style});

  @override
  Widget build(BuildContext context) {
    final t = style.text.copyWith(fontSize: 13);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
            style.ink.withValues(alpha: .04), style.surface),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: style.axis),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: .18),
              blurRadius: 24,
              offset: const Offset(0, 8)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(hit.title, style: t.copyWith(color: style.muted)),
          const SizedBox(height: 4),
          for (final l in hit.lines)
            Row(
              children: [
                Container(
                  width: 12,
                  height: 3,
                  decoration: BoxDecoration(
                      color: l.color ?? Colors.transparent,
                      borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(width: 8),
                Text(l.value, style: t.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(l.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.copyWith(color: style.muted)),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

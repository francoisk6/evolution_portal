import 'package:flutter/material.dart';

import '../../../data/models/dashboard_overview.dart';
import 'dash_parts.dart';
import 'dash_style.dart';
import 'dash_view.dart';

/// Name, controls and a live preview for one user chart.
class DashBuilder extends StatefulWidget {
  final DashView v;
  final DashStyle s;
  final double width;
  final DashChart initial;

  /// Completes when the chart is saved; throws when it is not.
  final Future<void> Function(DashChart) onSave;
  final VoidCallback onCancel;
  const DashBuilder({
    super.key,
    required this.v,
    required this.s,
    required this.width,
    required this.initial,
    required this.onSave,
    required this.onCancel,
  });

  @override
  State<DashBuilder> createState() => _DashBuilderState();
}

class _DashBuilderState extends State<DashBuilder> {
  late DashChart c = widget.initial;
  late final _name = TextEditingController(text: widget.initial.name);
  bool _saving = false;

  static const _kinds = {
    'area': 'Area',
    'line': 'Line',
    'columns': 'Columns',
    'bars': 'Bars',
    'donut': 'Donut',
    'table': 'Table',
  };

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _set(DashChart next) => setState(() => c = next);

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.onSave(c.copyWith(name: _name.text));
    } catch (_) {
      // Already shown by the page; keep the form so nothing is lost.
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.v, s = widget.s;
    final cs = Theme.of(context).colorScheme;
    final wide = widget.width >= 760;
    final inner = widget.width - 2 * DashCard.pad;
    final formW = wide ? (inner - 24) * .38 : inner;
    final viewW = wide ? inner - 24 - formW : inner;
    final kind = c.effectiveKind;
    final auto = v.chartName(c.copyWith(name: ''));

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Chart name',
            style: s.text.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        TextField(
          controller: _name,
          maxLength: 80,
          onChanged: (_) => setState(() {}),
          decoration:
              InputDecoration(hintText: auto, counterText: '', isDense: true),
        ),
        const SizedBox(height: 18),
        DashPills('What to measure', [
          for (final m in v.metrics)
            DashChoice(v.metricName(m), c.measure == m,
                () => _set(c.copyWith(measure: m))),
        ], style: s),
        const SizedBox(height: 18),
        DashPills('Split by', [
          for (final k in v.dimensions)
            DashChoice(DashView.dimensionNames[k]!, c.dimension == k,
                () => _set(c.copyWith(dimension: k))),
        ], style: s),
        const SizedBox(height: 18),
        DashPills('Chart type', [
          for (final k in DashChart.kindsFor(c.dimension))
            DashChoice(
                _kinds[k]!, kind == k, () => _set(c.copyWith(kind: k))),
        ], style: s),
        if (c.isRanked && kind != 'donut') ...[
          const SizedBox(height: 18),
          DashPills('How many', [
            for (final n in const [5, 10])
              DashChoice('Top $n', c.top == n, () => _set(c.copyWith(top: n))),
          ], style: s),
        ],
        if (kind != 'donut') ...[
          const SizedBox(height: 18),
          DashPills('Last year', [
            DashChoice('Compare', c.compare,
                () => _set(c.copyWith(compare: true))),
            DashChoice('Do not compare', !c.compare,
                () => _set(c.copyWith(compare: false))),
          ], style: s),
        ],
        const SizedBox(height: 20),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: _saving ? null : _save,
              child: Text(_saving
                  ? 'Saving…'
                  : c.id == null
                      ? 'Add to my dashboard'
                      : 'Save changes'),
            ),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: _saving ? null : widget.onCancel,
              child: const Text('Cancel'),
            ),
          ],
        ),
      ],
    );

    final bg = Theme.of(context).brightness == Brightness.dark
        ? s.track
        : s.soft.withValues(alpha: .45);
    final preview = Container(
      width: viewW,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: bg, borderRadius: BorderRadius.circular(s.radius - 4)),
      child: DashUserChart(
          v: v,
          s: s,
          chart: c.copyWith(name: _name.text),
          width: viewW - 32),
    );

    return DashCard(
      style: s,
      borderColor: cs.primary,
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: formW, child: form),
                const SizedBox(width: 24),
                preview,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [preview, const SizedBox(height: 18), form],
            ),
    );
  }
}

/// Title, legend and drawing of one user chart.
class DashUserChart extends StatelessWidget {
  final DashView v;
  final DashStyle s;
  final DashChart chart;
  final double width;
  const DashUserChart({
    super.key,
    required this.v,
    required this.s,
    required this.chart,
    required this.width,
  });

  @override
  Widget build(BuildContext context) {
    final kind = chart.effectiveKind;
    final legend = chart.compare &&
        v.d.hasPrev &&
        kind != 'donut' &&
        kind != 'table';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: width,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 6,
            children: [
              DashTitle(v.chartName(chart), style: s),
              if (legend)
                DashLegend([
                  (s.blue, 'This year', null),
                  (kind == 'bars' ? s.ink : s.prev, 'Last year', null),
                ], style: s, line: true),
            ],
          ),
        ),
        const SizedBox(height: 14),
        v.userChart(chart, width, s),
      ],
    );
  }
}

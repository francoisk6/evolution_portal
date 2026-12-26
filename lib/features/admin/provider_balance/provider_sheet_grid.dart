import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/app_theme.dart';
import '../../../data/models/provider_balance.dart';
import '../../../widgets/gutter_scrollbar.dart';

const _rowHeight = 42.0;

/// The month as a spreadsheet. Enter and the up/down arrows move within a
/// column, Tab moves across. The page owns the rows; the grid only reports edits.
class ProviderSheetGrid extends StatefulWidget {
  final String opening;
  final bool openingEditable;
  final List<SheetRow> rows;
  final String total;
  final bool enabled;
  final ValueChanged<String> onOpening;
  final void Function(SheetRow row, String field) onChanged;
  final ValueChanged<SheetRow> onPickDate;
  final ValueChanged<SheetRow> onDelete;

  const ProviderSheetGrid({
    super.key,
    required this.opening,
    required this.openingEditable,
    required this.rows,
    required this.total,
    required this.enabled,
    required this.onOpening,
    required this.onChanged,
    required this.onPickDate,
    required this.onDelete,
  });

  @override
  State<ProviderSheetGrid> createState() => _ProviderSheetGridState();
}

class _ProviderSheetGridState extends State<ProviderSheetGrid> {
  final _scroll = ScrollController();
  final _nodes = <String, FocusNode>{};

  FocusNode _node(String key, String field) =>
      _nodes.putIfAbsent('$key/$field', FocusNode.new);

  @override
  void didUpdateWidget(ProviderSheetGrid old) {
    super.didUpdateWidget(old);
    final keep = {for (final r in widget.rows) r.key, 'opening'};
    final gone = [
      for (final k in _nodes.keys)
        if (!keep.contains(k.substring(0, k.lastIndexOf('/')))) k
    ];
    if (gone.isEmpty) return;
    // Their text fields still hold these nodes until this frame is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final k in gone) {
        _nodes.remove(k)?.dispose();
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _move(int index, String field, int step) {
    final to = index + step;
    if (to < 0 || to >= widget.rows.length) return;
    _node(widget.rows[to].key, field).requestFocus();
  }

  Widget _cell(double width, Widget child, {Color? color, bool last = false}) {
    final line = BorderSide(color: AppColors.of(context).border);
    return Container(
      width: width,
      height: _rowHeight,
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: color,
        border: Border(bottom: line, right: last ? BorderSide.none : line),
      ),
      child: child,
    );
  }

  Widget _text(String value,
          {bool right = false, Color? color, FontWeight? weight}) =>
      Container(
        alignment: right ? Alignment.centerRight : Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 13,
                color: color,
                fontWeight: weight,
                fontFeatures: const [FontFeature.tabularFigures()])),
      );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      const fixed = 44.0 + 120 + 110 + 100 + 44;
      final width = box.maxWidth < 780 ? 780.0 : box.maxWidth;
      final flex = width - fixed;
      final w = [44.0, flex * .46, flex * .54, 120.0, 110.0, 100.0, 44.0];
      return GutterScrollbar(
        controller: _scroll,
        axis: Axis.horizontal,
        child: SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: Column(children: [
            _header(w),
            _openingRow(w),
            for (var i = 0; i < widget.rows.length; i++)
              _row(w, i, widget.rows[i]),
            _totalRow(w),
          ]),
        ),
      );
    });
  }

  Widget _header(List<double> w) {
    final colors = AppColors.of(context);
    Widget h(int i, String t, {bool right = false}) =>
        _cell(w[i], _text(t, right: right, weight: FontWeight.w700),
            color: colors.softSurface, last: i == 6);
    return Row(children: [
      h(0, ''),
      h(1, 'Date or period'),
      h(2, 'Note'),
      h(3, 'Amount', right: true),
      h(4, 'Our orders', right: true),
      h(5, 'Difference', right: true),
      h(6, ''),
    ]);
  }

  Widget _number(double width, int n) {
    final colors = AppColors.of(context);
    return _cell(width, Center(child: Text('$n', style: TextStyle(fontSize: 12, color: colors.muted))),
        color: colors.softSurface);
  }

  Widget _openingRow(List<double> w) => Row(children: [
        _number(w[0], 1),
        _cell(w[1], _text('')),
        _cell(w[2], _text('From previous month')),
        _cell(
          w[3],
          widget.openingEditable
              ? _GridField(
                  key: const ValueKey('opening'),
                  value: widget.opening,
                  label: 'Opening balance',
                  node: _node('opening', 'amount'),
                  enabled: widget.enabled,
                  money: true,
                  onChanged: widget.onOpening,
                  onMove: (step) => step > 0 ? _move(-1, 'amount', 1) : null,
                )
              : _text(widget.opening, right: true),
        ),
        _cell(w[4], _text('')),
        _cell(w[5], _text('')),
        _cell(w[6], _text(''), last: true),
      ]);

  Widget _row(List<double> w, int i, SheetRow r) {
    final colors = AppColors.of(context);
    final amount = parseCents(r.amount), system = parseCents(r.system);
    final gap = amount == null || system == null ? null : amount - system;
    final off = gap != null && gap.abs() > 5;
    final orders = r.kind == kindOrders;
    final hint = r.auto ? 'Automatic' : kindLabel(r.kind);
    // An automatic day keeps its date; only its amount can be typed over.
    final canDate = widget.enabled && !r.auto;
    return Row(key: ValueKey(r.key), children: [
      _number(w[0], i + 2),
      _cell(
        w[1],
        InkWell(
          onTap: canDate ? () => widget.onPickDate(r) : null,
          child: r.from == null
              ? _text('Choose a date', color: colors.pending)
              : _text(showSpan(r.from, r.to)),
        ),
      ),
      _cell(
        w[2],
        r.auto
            ? _text(hint, color: colors.muted)
            : _GridField(
                value: r.note,
                label: 'Note',
                hint: hint,
                node: _node(r.key, 'note'),
                enabled: widget.enabled,
                onChanged: (v) => widget.onChanged(r.edit(note: v), 'note'),
                onMove: (step) => _move(i, 'note', step),
              ),
      ),
      _cell(
        w[3],
        _GridField(
          value: r.amount,
          label: 'Amount',
          hint: '0.00',
          node: _node(r.key, 'amount'),
          enabled: widget.enabled,
          money: true,
          onChanged: (v) => widget.onChanged(r.edit(amount: v), 'amount'),
          onMove: (step) => _move(i, 'amount', step),
        ),
        color: amount == null ? colors.failedBg : null,
      ),
      _cell(w[4], _text(r.system ?? '', right: true, color: colors.muted)),
      _cell(
        w[5],
        _text(gap == null ? '' : centsText(gap),
            right: true,
            weight: FontWeight.w600,
            color: off ? colors.pending : colors.success),
        color: off ? colors.pendingBg : null,
      ),
      _cell(
        w[6],
        r.auto
            ? const SizedBox.shrink()
            : IconButton(
                tooltip: orders ? 'Use our orders again' : 'Delete row',
                iconSize: 18,
                onPressed: widget.enabled ? () => widget.onDelete(r) : null,
                icon: Icon(orders ? Icons.restart_alt : Icons.delete_outline),
              ),
        last: true,
      ),
    ]);
  }

  Widget _totalRow(List<double> w) {
    final soft = AppColors.of(context).softSurface;
    return Row(children: [
      _number(w[0], widget.rows.length + 2),
      _cell(w[1], _text('Sheet balance', weight: FontWeight.w700), color: soft),
      _cell(w[2], _text(''), color: soft),
      _cell(w[3], _text(widget.total, right: true, weight: FontWeight.w800),
          color: soft),
      _cell(w[4], _text(''), color: soft),
      _cell(w[5], _text(''), color: soft),
      _cell(w[6], _text(''), color: soft, last: true),
    ]);
  }
}

/// A borderless cell editor that follows [value] when it changes from outside
/// (undo, reload) without disturbing the cursor while typing.
class _GridField extends StatefulWidget {
  final String value, label;
  final String? hint;
  final FocusNode node;
  final bool enabled, money;
  final ValueChanged<String> onChanged;
  final ValueChanged<int> onMove;

  const _GridField({
    super.key,
    required this.value,
    required this.label,
    this.hint,
    required this.node,
    required this.enabled,
    this.money = false,
    required this.onChanged,
    required this.onMove,
  });

  @override
  State<_GridField> createState() => _GridFieldState();
}

class _GridFieldState extends State<_GridField> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(_GridField old) {
    super.didUpdateWidget(old);
    if (_text.text != widget.value) _text.text = widget.value;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cents = widget.money ? parseCents(widget.value) : null;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            widget.onMove(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            widget.onMove(-1),
      },
      child: Semantics(
        label: widget.label,
        child: TextField(
          controller: _text,
          focusNode: widget.node,
          enabled: widget.enabled,
          textAlign: widget.money ? TextAlign.right : TextAlign.left,
          keyboardType: widget.money
              ? const TextInputType.numberWithOptions(
                  signed: true, decimal: true)
              : TextInputType.text,
          inputFormatters: widget.money
              ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,+-]'))]
              : [LengthLimitingTextInputFormatter(255)],
          style: TextStyle(
            fontSize: 13,
            color: cents != null && cents < 0
                ? AppColors.of(context).failed
                : scheme.onSurface,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          decoration: InputDecoration(
            hintText: widget.hint,
            hintStyle: TextStyle(
                fontSize: 13, color: AppColors.of(context).muted),
            isDense: true,
            filled: false,
            contentPadding:
                const EdgeInsets.fromLTRB(10, 14, 10, 10),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.zero,
              borderSide: BorderSide(color: scheme.primary, width: 2),
            ),
          ),
          onChanged: widget.onChanged,
          onEditingComplete: () => widget.onMove(1),
        ),
      ),
    );
  }
}

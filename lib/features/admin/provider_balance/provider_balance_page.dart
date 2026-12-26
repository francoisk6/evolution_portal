import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../app/app_theme.dart';
import '../../../data/models/provider_balance.dart';
import '../../../services/provider_balance_service.dart';
import '../../../state/session_provider.dart';
import '../../../utils/csv_file_picker.dart';
import '../../../utils/notify.dart';
import 'provider_import_dialog.dart';
import 'provider_sheet_grid.dart';

/// Our running balance with a provider, one sheet per month, checked daily
/// against the provider's live balance.
class ProviderBalancePage extends ConsumerStatefulWidget {
  const ProviderBalancePage({super.key});

  @override
  ConsumerState<ProviderBalancePage> createState() =>
      _ProviderBalancePageState();
}

typedef _Edit = ({String opening, List<SheetRow> rows});

class _ProviderBalancePageState extends ConsumerState<ProviderBalancePage> {
  final _service = ProviderBalanceService.instance;

  List<ProviderInfo> _providers = const [];
  ProviderInfo? _provider;
  late String _month = _thisMonth;
  ProviderSheetData? _sheet;
  List<ProviderCheckResult> _checks = const [];

  // The grid as edited; `_sheet` stays as last saved.
  String _opening = '0.00';
  List<SheetRow> _rows = const [];
  final _undo = <_Edit>[];
  String? _lastEdited; // one undo step per cell, not per keystroke
  int _newRows = 0;

  bool _loading = true, _saving = false, _checking = false, _importing = false;
  String? _error;

  static String get _thisMonth => DateFormat('yyyy-MM').format(DateTime.now());

  bool get _busy => _loading || _saving || _checking || _importing;

  @override
  void initState() {
    super.initState();
    Future.microtask(_start);
  }

  Future<void> _start() async {
    if (!ref.read(sessionProvider).isSuperuser) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _service.providers();
      if (!mounted) return;
      _providers = list;
      _provider = list.isEmpty ? null : list.first;
    } catch (e) {
      if (mounted) setState(() => _error = _service.errorText(e));
    }
    if (!mounted) return;
    if (_provider == null) {
      setState(() => _loading = false);
    } else {
      await _load();
    }
  }

  Future<void> _load() async {
    final provider = _provider!, month = _month;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final (sheet, checks) = await (
        _service.sheet(provider.id, month),
        _service.checks(provider.id),
      ).wait;
      if (!mounted) return;
      _checks = checks;
      _show(sheet);
    } on ParallelWaitError catch (e) {
      final errors = e.errors as (AsyncError?, AsyncError?);
      final first = errors.$1 ?? errors.$2;
      if (mounted) setState(() => _error = _service.errorText(first!.error));
    } catch (e) {
      if (mounted) setState(() => _error = _service.errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _show(ProviderSheetData sheet) => setState(() {
        _sheet = sheet;
        _month = sheet.month;
        _opening = sheet.opening;
        _rows = sheet.rows;
        _undo.clear();
        _lastEdited = null;
      });

  // ───────────────── edits ─────────────────

  List<SheetRow> get _changed {
    final saved = {for (final r in _sheet?.rows ?? const <SheetRow>[]) r.key: r};
    return [
      for (final r in _rows)
        if (saved[r.key] == null || !saved[r.key]!.sameAs(r)) r
    ];
  }

  List<int> get _deleted {
    final kept = {for (final r in _rows) r.id};
    return [
      for (final r in _sheet?.rows ?? const <SheetRow>[])
        if (r.id != null && !kept.contains(r.id)) r.id!
    ];
  }

  bool get _dirty =>
      _sheet != null &&
      (_opening != _sheet!.opening || _changed.isNotEmpty || _deleted.isNotEmpty);

  bool get _valid =>
      parseCents(_opening) != null &&
      _rows.every((r) =>
          parseCents(r.amount) != null &&
          (r.kind != kindOrders || r.from != null));

  /// The server's exact closing plus what was changed here since.
  String get _total {
    final sheet = _sheet;
    if (sheet == null) return '0.00';
    int sum(String opening, List<SheetRow> rows) => rows.fold(
        parseCents(opening) ?? 0, (t, r) => t + (parseCents(r.amount) ?? 0));
    return centsText((parseCents(sheet.closing) ?? 0) +
        sum(_opening, _rows) -
        sum(sheet.opening, sheet.rows));
  }

  void _edit(VoidCallback change, {String? cell}) {
    if (cell == null || cell != _lastEdited) {
      _undo.add((opening: _opening, rows: _rows));
    }
    _lastEdited = cell;
    setState(change);
  }

  void _replace(SheetRow row, String field) => _edit(
      () => _rows = [for (final r in _rows) r.key == row.key ? row : r],
      cell: '${row.key}/$field');

  void _add(String kind) {
    final now = DateTime.now();
    final today = DateFormat('yyyy-MM-dd').format(now);
    final day = _month == _thisMonth ? today : '$_month-01';
    _edit(() => _rows = [
          ..._rows,
          SheetRow(
            key: 'new-${_newRows++}',
            kind: kind,
            from: day,
            to: day,
            note: kind == kindTopup ? 'ADD BALANCE' : '',
          ),
        ]);
  }

  void _undoLast() {
    if (_undo.isEmpty) return;
    final last = _undo.removeLast();
    setState(() {
      _opening = last.opening;
      _rows = last.rows;
      _lastEdited = null;
    });
  }

  Future<void> _pickDate(SheetRow row) async {
    final first = DateTime.parse('$_month-01');
    final last = DateTime(first.year, first.month + 1, 0);
    final from = DateTime.tryParse(row.from ?? '') ?? first;
    final f = DateFormat('yyyy-MM-dd');
    if (row.kind == kindOrders) {
      final span = await showDateRangePicker(
        context: context,
        firstDate: first,
        lastDate: last,
        initialDateRange: DateTimeRange(
            start: from, end: DateTime.tryParse(row.to ?? '') ?? from),
      );
      if (span == null || !mounted) return;
      _replace(row.edit(from: f.format(span.start), to: f.format(span.end)),
          'date');
    } else {
      final day = await showDatePicker(
          context: context,
          firstDate: first,
          lastDate: last,
          initialDate: from);
      if (day == null || !mounted) return;
      _replace(row.edit(from: f.format(day), to: f.format(day)), 'date');
    }
  }

  // ───────────────── server actions ─────────────────

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final sheet = await _service.save(
        _provider!.id,
        _month,
        rows: _changed,
        deleted: _deleted,
        opening: _sheet!.openingEditable && _opening != _sheet!.opening
            ? _opening.replaceAll(',', '').trim()
            : null,
      );
      if (!mounted) return;
      _show(sheet);
      showSuccess(context, 'Saved');
    } catch (e) {
      if (mounted) showError(context, _service.errorText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _checkNow() async {
    setState(() => _checking = true);
    try {
      await _service.checkNow(_provider!.id);
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (mounted) showError(context, _service.errorText(e));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _import() async {
    if (!kIsWeb) {
      showError(context, 'Open the portal in a browser to import an Excel file.');
      return;
    }
    if (!await _leaveEdits()) return;
    final file = await pickXlsxFile();
    if (file == null || !mounted) return;
    setState(() => _importing = true);
    ImportPreview? preview;
    try {
      preview =
          await _service.preview(_provider!.id, file.bytes, file.filename);
    } catch (e) {
      if (mounted) showError(context, _service.errorText(e));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
    if (preview == null || !mounted) return;
    final saved = await showDialog<ProviderSheetData>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ProviderImportDialog(
        provider: _provider!,
        bytes: file.bytes,
        filename: file.filename,
        first: preview!,
      ),
    );
    if (saved == null || !mounted) return;
    _show(saved);
    showSuccess(context, 'Imported');
  }

  /// True when there is nothing unsaved, or the user agrees to drop it.
  Future<bool> _leaveEdits() async {
    if (!_dirty) return true;
    final drop = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard your changes?'),
        content: const Text('The changes on this sheet are not saved.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep editing')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Discard')),
        ],
      ),
    );
    return drop == true && mounted;
  }

  Future<void> _switch(VoidCallback change) async {
    if (!await _leaveEdits()) return;
    setState(() {
      change();
      _sheet = null;
      _rows = const [];
      _undo.clear();
    });
    await _load();
  }

  // ───────────────── view ─────────────────

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(sessionProvider).isSuperuser) {
      return const Center(
          child: Text('Provider balance is available for superusers only.'));
    }
    final sheet = _sheet;
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 1100;
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
            wide ? 20 : 12, 12, wide ? 20 : 12, 96),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(),
            const SizedBox(height: 12),
            if (_loading || _checking || _importing || _saving)
              const LinearProgressIndicator(),
            if (_error != null) _errorCard(),
            if (sheet == null && !_loading && _error == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('No provider is set up yet.')),
              ),
            if (sheet != null) ...[
              _summary(sheet),
              const SizedBox(height: 16),
              if (!sheet.exists)
                _empty(sheet)
              else if (wide)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: _grid(sheet)),
                  const SizedBox(width: 16),
                  SizedBox(width: 290, child: _side(sheet)),
                ])
              else ...[
                _grid(sheet),
                const SizedBox(height: 16),
                _side(sheet),
              ],
            ],
          ],
        ),
      );
    });
  }

  Widget _card(Widget child, {EdgeInsets padding = const EdgeInsets.all(16)}) =>
      Container(
        padding: padding,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.of(context).border),
        ),
        child: child,
      );

  Widget _errorCard() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: _card(Row(children: [
          Expanded(
              child: Text(_error!,
                  style: TextStyle(color: AppColors.of(context).failed))),
          TextButton(
              onPressed: _provider == null ? _start : _load,
              child: const Text('Try again')),
        ])),
      );

  Widget _header() {
    final months = {_thisMonth, _month, ...?_sheet?.months}.toList()
      ..sort((a, b) => b.compareTo(a));
    final canAct = !_busy && _provider != null;
    return Wrap(
      spacing: 12,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Provider balance',
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w800)),
        if (_provider != null)
          DropdownButton<int>(
            value: _provider!.id,
            onChanged: _busy
                ? null
                : (id) => _switch(() =>
                    _provider = _providers.firstWhere((p) => p.id == id)),
            items: [
              for (final p in _providers)
                DropdownMenuItem(
                    value: p.id, child: Text('${p.name}, ${p.currency}')),
            ],
          ),
        DropdownButton<String>(
          value: _month,
          onChanged: canAct ? (m) => _switch(() => _month = m!) : null,
          items: [
            for (final m in months)
              DropdownMenuItem(
                  value: m,
                  child: Text(
                      DateFormat('MMMM yyyy').format(DateTime.parse('$m-01')))),
          ],
        ),
        OutlinedButton.icon(
          onPressed: canAct ? _import : null,
          icon: const Icon(Icons.upload_file_outlined, size: 18),
          label: const Text('Import Excel'),
        ),
        Tooltip(
          message: _dirty ? 'Save your changes first' : '',
          child: OutlinedButton.icon(
            onPressed: canAct && !_dirty && (_sheet?.months.isNotEmpty ?? false)
                ? _checkNow
                : null,
            icon: const Icon(Icons.sync, size: 18),
            label: Text(_checking ? 'Checking…' : 'Check now'),
          ),
        ),
        FilledButton.icon(
          onPressed: canAct && _dirty && _valid ? _save : null,
          icon: const Icon(Icons.save_outlined, size: 18),
          label: Text(_saving ? 'Saving…' : 'Save changes'),
        ),
      ],
    );
  }

  static String _time(DateTime? t) =>
      t == null ? '' : DateFormat('d MMM, HH:mm').format(t);

  /// A nightly check shows the day it closes; a manual one shows when it ran.
  static String _checkDay(ProviderCheckResult c) => c.automatic && c.day != null
      ? DateFormat('d MMM').format(c.day!)
      : _time(c.at);

  (String, Color) _checkText(ProviderCheckResult c) {
    final colors = AppColors.of(context);
    if (c.unreadable) return ('Could not read', colors.pending);
    if (c.match) return ('Match', colors.success);
    return ('Off by ${c.difference}', colors.failed);
  }

  Widget _summary(ProviderSheetData sheet) {
    final colors = AppColors.of(context);
    final check = sheet.lastCheck;
    Widget figure(String label, String value, {Color? color}) => SizedBox(
          width: 210,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 13, color: colors.muted)),
            Text(value,
                style: TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w800, color: color)),
          ]),
        );
    // The three figures of a check belong together: they were read at once.
    return _card(Wrap(spacing: 24, runSpacing: 14, children: [
      if (sheet.exists) figure('Sheet balance', _total),
      figure('${sheet.provider.name} at last check', check?.provider ?? '–'),
      figure('Difference at last check', check?.difference ?? '–',
          color: check == null ? null : _checkText(check).$2),
      SizedBox(
        width: 280,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            check == null
                ? 'Not checked yet'
                : check.unreadable
                    ? '${sheet.provider.name} balance could not be read'
                    : check.match
                        ? 'Sheet and provider match'
                        : 'Sheet and provider do not match',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            '${check == null ? '' : '${check.automatic ? 'For ${_checkDay(check)}, checked' : 'Checked'} '
                    '${_time(check.at)}, sheet was ${check.sheet}. '}'
            'Runs every night at 03:00 Beirut time, for the day before.',
            style: TextStyle(fontSize: 13, color: colors.muted),
          ),
        ]),
      ),
    ]));
  }

  Widget _empty(ProviderSheetData sheet) {
    final canStart = _month == _thisMonth && sheet.months.isNotEmpty;
    return _card(
      Column(children: [
        Text(canStart
            ? 'This month has no sheet yet. It opens with the last balance.'
            : 'There is no sheet for this month. Import it from Excel.'),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy ? null : (canStart ? _save : _import),
          child: Text(canStart ? 'Start this month' : 'Import Excel'),
        ),
      ]),
      padding: const EdgeInsets.all(32),
    );
  }

  Widget _grid(ProviderSheetData sheet) => _card(
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ProviderSheetGrid(
            opening: _opening,
            openingEditable: sheet.openingEditable,
            rows: _rows,
            total: _total,
            enabled: !_busy,
            onOpening: (v) => _edit(() => _opening = v, cell: 'opening'),
            onChanged: _replace,
            onPickDate: _pickDate,
            onDelete: (row) => _edit(() => _rows = [
                  for (final r in _rows)
                    if (r.key != row.key) r
                ]),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(
                  onPressed: _busy ? null : () => _add(kindTopup),
                  child: const Text('Add top-up')),
              OutlinedButton(
                  onPressed: _busy ? null : () => _add(kindCorrection),
                  child: const Text('Add correction')),
              TextButton(
                  onPressed: _busy || _undo.isEmpty ? null : _undoLast,
                  child: const Text('Undo')),
            ]),
          ),
        ]),
        padding: EdgeInsets.zero,
      );

  Widget _side(ProviderSheetData sheet) {
    final colors = AppColors.of(context);
    Widget title(String t) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(t,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title('To review'),
        if (sheet.review.isEmpty)
          Text('Nothing to review.',
              style: TextStyle(fontSize: 13, color: colors.muted)),
        for (final r in sheet.review)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '#${r.transactionId}, ${showDay(r.date)}, ${r.amount}\n'
              '${r.brand}\n'
              '${r.reason} (${r.status}). '
              '${r.counted ? 'Counted as cost.' : 'Not counted.'}',
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
          ),
      ])),
      const SizedBox(height: 16),
      _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title('Daily checks'),
        if (_checks.isEmpty)
          Text('No checks yet.',
              style: TextStyle(fontSize: 13, color: colors.muted)),
        for (final c in _checks.take(10))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Expanded(
                  child:
                      Text(_checkDay(c), style: const TextStyle(fontSize: 13))),
              Text(_checkText(c).$1,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _checkText(c).$2)),
            ]),
          ),
      ])),
    ]);
  }
}

import 'package:flutter/material.dart';

import '../../../app/app_theme.dart';
import '../../../data/models/provider_balance.dart';
import '../../../services/provider_balance_service.dart';

/// Shows what the workbook holds before anything is stored. Pops with the saved
/// sheet, or null when cancelled.
class ProviderImportDialog extends StatefulWidget {
  final ProviderInfo provider;
  final List<int> bytes;
  final String filename;
  final ImportPreview first;

  const ProviderImportDialog({
    super.key,
    required this.provider,
    required this.bytes,
    required this.filename,
    required this.first,
  });

  @override
  State<ProviderImportDialog> createState() => _ProviderImportDialogState();
}

class _ProviderImportDialogState extends State<ProviderImportDialog> {
  final _service = ProviderBalanceService.instance;
  late ImportPreview _preview = widget.first;
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      if (mounted) setState(() => _error = _service.errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickTab(String tab) => _run(() async {
        final p = await _service.preview(
            widget.provider.id, widget.bytes, widget.filename,
            tab: tab);
        if (mounted) setState(() => _preview = p);
      });

  Future<void> _save() => _run(() async {
        final sheet = await _service.import(
            widget.provider.id, widget.bytes, widget.filename, _preview.tab);
        if (mounted) Navigator.pop(context, sheet);
      });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final p = _preview;
    final stored = p.rows.where((r) => !r.automatic).length;
    return AlertDialog(
      title: const Text('Check the import before saving'),
      content: SizedBox(
        width: 860,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${widget.filename}, ${widget.provider.name}, '
                  '${widget.provider.currency}'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownButton<String>(
                    value: p.tab,
                    onChanged: _busy ? null : (t) => _pickTab(t!),
                    items: [
                      for (final t in p.tabs)
                        DropdownMenuItem(value: t, child: Text('Tab $t')),
                    ],
                  ),
                  Text('Opening ${p.opening}'),
                  Text('Total ${p.total}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('Excel total ${p.excelTotal ?? 'not found'}'),
                ],
              ),
              for (final e in [...p.errors, if (_error != null) _error!])
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(e, style: TextStyle(color: colors.failed)),
                ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowHeight: 40,
                  dataRowMinHeight: 38,
                  dataRowMaxHeight: 44,
                  columnSpacing: 24,
                  columns: const [
                    DataColumn(label: Text('Row')),
                    DataColumn(label: Text('Date')),
                    DataColumn(label: Text('Type')),
                    DataColumn(label: Text('Note')),
                    DataColumn(label: Text('Amount'), numeric: true),
                    DataColumn(label: Text('Our orders'), numeric: true),
                    DataColumn(label: Text('Result')),
                  ],
                  rows: [
                    for (final r in p.rows)
                      DataRow(cells: [
                        DataCell(Text('${r.excelRow}')),
                        DataCell(Text(r.automatic
                            ? 'From ${showDay(r.from)}'
                            : showSpan(r.from, r.to))),
                        DataCell(Text(kindLabel(r.kind))),
                        DataCell(Text(r.note)),
                        DataCell(Text(r.amount)),
                        DataCell(Text(r.system ?? '')),
                        DataCell(Text(
                          r.warning ??
                              (r.automatic ? 'Becomes automatic' : 'Ready'),
                          style: TextStyle(
                              color: r.warning != null
                                  ? colors.pending
                                  : colors.success),
                        )),
                      ]),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                [
                  if (p.replaces > 0)
                    'This replaces the ${p.replaces} rows imported before.',
                  if (p.keeps > 0)
                    'The ${p.keeps} rows added in the app are kept. Check that '
                        'the file does not contain them too.',
                  'Text to the right of the amounts is not imported.',
                ].join(' '),
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || !p.canSave ? null : _save,
          child: Text(_busy ? 'Working…' : 'Save $stored rows'),
        ),
      ],
    );
  }
}

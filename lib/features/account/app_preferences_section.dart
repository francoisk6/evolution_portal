import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_theme.dart';
import '../../state/current_balance_provider.dart';
import '../../state/saved_numbers_provider.dart';
import '../../state/session_provider.dart';
import '../../utils/money_format.dart';
import '../../utils/notify.dart';
import '../../utils/system_notify.dart';
import '../../widgets/save_number_dialog.dart';

/// Device / account conveniences shown under Design and Theme on Profile:
/// spacing and low-balance warnings (V2 only, since only V2 uses them),
/// order-finished alerts (web) and the saved-numbers manager.
/// Everything here applies immediately; none of it waits for "Save".
class AppPreferencesSection extends ConsumerStatefulWidget {
  const AppPreferencesSection({super.key});

  @override
  ConsumerState<AppPreferencesSection> createState() =>
      _AppPreferencesSectionState();
}

class _AppPreferencesSectionState extends ConsumerState<AppPreferencesSection> {
  String _permission = systemNotifyPermission;

  Future<void> _askPermission() async {
    final p = await requestSystemNotifyPermission();
    if (mounted) setState(() => _permission = p);
  }

  Future<void> _editLowBalance(String currency, double? current) async {
    final ctl = TextEditingController(
      text: current == null
          ? ''
          : (current % 1 == 0 ? current.toInt().toString() : '$current'),
    );
    final result = await showDialog<_LimitResult>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Low balance warning · $currency'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))
          ],
          decoration: const InputDecoration(
            labelText: 'Warn me when the balance is below',
            helperText: 'Leave empty to turn the warning off',
            isDense: true,
          ),
          onSubmitted: (v) =>
              Navigator.pop(ctx, _LimitResult(double.tryParse(v.trim()))),
        ),
        actions: [
          if (current != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, const _LimitResult(null)),
              child: const Text('Turn off'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
                ctx, _LimitResult(double.tryParse(ctl.text.trim()))),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    ctl.dispose();
    if (result == null) return;
    await ref.read(sessionProvider).setLowBalance(currency, result.limit);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final isV2 = session.appDesign == AppDesign.v2;
    final ac = AppColors.of(context);
    final text = Theme.of(context).textTheme;
    final saved = ref.watch(savedNumbersProvider);

    final currencies = <String>[
      for (final b
          in ref.watch(currentBalanceProvider).valueOrNull?.items ?? const [])
        if (b.currency.trim().isNotEmpty) b.currency.trim().toUpperCase(),
    ];
    // A limit set for a currency the account no longer holds stays visible
    // so it can be turned off.
    for (final c in session.lowBalance.keys) {
      if (!currencies.contains(c)) currencies.add(c);
    }

    Widget header(String label) => Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 4),
          child: Text(label, style: text.labelLarge?.copyWith(color: ac.muted)),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isV2) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<bool>(
            key: ValueKey('compact-${session.compact}'),
            initialValue: session.compact,
            items: const [
              DropdownMenuItem(value: false, child: Text('Comfortable')),
              DropdownMenuItem(value: true, child: Text('Compact')),
            ],
            onChanged: (v) {
              if (v != null) ref.read(sessionProvider).setCompact(v);
            },
            decoration: const InputDecoration(
              labelText: 'Spacing',
              helperText: 'Compact fits more on the screen · this device',
              isDense: true,
            ),
          ),
          if (currencies.isNotEmpty) ...[
            header('Low balance warning (this device)'),
            for (final c in currencies)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: Text(c),
                subtitle: Text(
                  session.lowBalance[c] == null
                      ? 'Off'
                      : 'Warn below $c ${MoneyFormat.format(session.lowBalance[c]!, currencyCode: c)}',
                ),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () => _editLowBalance(c, session.lowBalance[c]),
              ),
          ],
        ],
        if (systemNotifySupported) ...[
          header('Notifications'),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: session.orderAlerts,
            onChanged: (v) => ref.read(sessionProvider).setOrderAlerts(v),
            title: const Text('Alert me when an order finishes'),
            subtitle: Text(
              _permission == 'denied'
                  ? 'Blocked by the browser. Allow notifications for this site in the browser settings.'
                  : 'Only while the app is in another tab or minimised',
            ),
          ),
          if (session.orderAlerts && _permission == 'default')
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _askPermission,
                icon: const Icon(Icons.notifications_active_outlined, size: 18),
                label: const Text('Allow notifications'),
              ),
            ),
        ],
        if (saved.supported) ...[
          header('Shortcuts'),
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.bookmark_outline),
            title: const Text('Saved numbers'),
            subtitle: Text(saved.items.isEmpty
                ? 'None yet'
                : '${saved.items.length} saved'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => const SavedNumbersDialog(),
            ),
          ),
        ],
      ],
    );
  }
}

class _LimitResult {
  final double? limit;
  const _LimitResult(this.limit);
}

/// List, add, rename and delete the account's saved numbers.
class SavedNumbersDialog extends ConsumerStatefulWidget {
  const SavedNumbersDialog({super.key});

  @override
  ConsumerState<SavedNumbersDialog> createState() => _SavedNumbersDialogState();
}

class _SavedNumbersDialogState extends ConsumerState<SavedNumbersDialog> {
  String _q = '';

  Future<void> _add() async {
    final ctl = TextEditingController();
    final number = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add a number'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(labelText: 'Number', isDense: true),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('Next')),
        ],
      ),
    );
    ctl.dispose();
    if (number == null || number.isEmpty || !mounted) return;
    await showSaveNumberDialog(context, ref, number: number);
  }

  Future<void> _delete(SavedNumber n) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete saved number?'),
        content: Text(n.display),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(savedNumbersProvider.notifier).remove(n.id);
    } catch (e) {
      if (mounted) {
        showError(context, '$e'.replaceFirst('Exception: ', ''));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(savedNumbersProvider);
    final ac = AppColors.of(context);
    final q = _q.trim().toLowerCase();
    final items = q.isEmpty
        ? state.items
        : state.items
            .where((e) =>
                e.name.toLowerCase().contains(q) ||
                normalizeNumber(e.number).contains(normalizeNumber(q)))
            .toList();

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('Saved numbers')),
          IconButton(
            tooltip: 'Add a number',
            onPressed: _add,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          children: [
            if (state.items.length > 6)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextField(
                  onChanged: (v) => setState(() => _q = v),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search name or number',
                    isDense: true,
                  ),
                ),
              ),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Text(
                        state.items.isEmpty
                            ? 'No saved numbers yet.\nSave one from a purchase or with the bookmark next to a number field.'
                            : 'No match.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: ac.muted),
                      ),
                    )
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final n = items[i];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(n.name.isEmpty ? n.number : n.name),
                          subtitle: n.name.isEmpty ? null : Text(n.number),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Rename',
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () => showSaveNumberDialog(
                                    context, ref,
                                    number: n.number, name: n.name),
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                icon:
                                    const Icon(Icons.delete_outline, size: 18),
                                onPressed: () => _delete(n),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

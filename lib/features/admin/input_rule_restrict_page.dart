import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_env.dart';
import '../../data/models/input_rule_restrict.dart';
import '../../services/input_rule_restrict_service.dart';
import '../../state/session_provider.dart';

/// Admin ▸ Alfa/Touch restriction (superuser, main workspace only).
///
/// Lists ACTIVE Alfa/Touch brands that have no number rule yet and tags them.
/// The server picks the field (phone field, else first param) and never
/// changes a brand that is already tagged.
class InputRuleRestrictPage extends ConsumerStatefulWidget {
  const InputRuleRestrictPage({super.key});

  @override
  ConsumerState<InputRuleRestrictPage> createState() =>
      _InputRuleRestrictPageState();
}

class _InputRuleRestrictPageState extends ConsumerState<InputRuleRestrictPage> {
  bool _loading = false;
  bool _applying = false;
  String? _error;
  InputRuleRestrictPlan? _plan;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final plan = await InputRuleRestrictService.instance.preview();
      if (!mounted) return;
      setState(() => _plan = plan);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _apply(List<InputRuleRestrictItem> toTag) async {
    final blocking = (_plan?.rules ?? const <InputRuleInfo>[])
        .where((r) => r.enforcement == 'block')
        .map((r) => r.label)
        .toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Apply restriction?'),
        content: Text(
          'Tag ${toTag.length} active brand(s) with their Alfa/Touch number rule.'
          '${blocking.isEmpty ? '' : '\n\n${blocking.join(' / ')} is set to block: '
              'wrong-carrier numbers will be refused immediately.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _applying = true);
    try {
      final result = await InputRuleRestrictService.instance
          .apply(toTag.map((i) => i.brandId).toList());
      if (!mounted) return;
      setState(() {
        if (result.plan != null) _plan = result.plan;
      });
      final skipped = result.skippedIds.isEmpty
          ? ''
          : ' · ${result.skippedIds.length} skipped (changed meanwhile)';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Tagged ${result.taggedCount} brand(s)$skipped')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_friendlyError(e))),
      );
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  String _friendlyError(Object e) {
    final text = e.toString().replaceFirst('Exception: ', '').trim();
    if (text.contains('401')) return 'Unauthorized. Please login again.';
    if (text.contains('403')) {
      return 'Superuser access on the main workspace is required.';
    }
    return text.isEmpty ? 'Request failed.' : text;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final isMain =
        AppEnv.selectedWorkspace.slug == AppEnv.defaultWorkspace.slug;
    if (!session.isSuperuser || !isMain) {
      return const SafeArea(
        child: Center(
          child: Text(
              'Alfa/Touch restriction is available to superusers on the main workspace only.'),
        ),
      );
    }

    final plan = _plan;
    final toTag = plan?.withAction('tag') ?? const <InputRuleRestrictItem>[];
    final tagged =
        plan?.withAction('already_tagged') ?? const <InputRuleRestrictItem>[];
    final noParams =
        plan?.withAction('no_params') ?? const <InputRuleRestrictItem>[];
    final problems = plan?.items
            .where((i) =>
                i.action == 'conflict' || i.action == 'rule_missing')
            .toList() ??
        const <InputRuleRestrictItem>[];

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Alfa/Touch restriction',
                    style: Theme.of(context)
                        .textTheme
                        .headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: (_loading || _applying) ? null : _load,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Active brands only. Uses the phone field, or the first field '
              'when there is none. Brands already tagged are not changed.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (_loading && plan == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null && plan == null)
              Card(
                child: ListTile(
                  leading: Icon(Icons.error_outline,
                      color: Theme.of(context).colorScheme.error),
                  title: Text(_error!),
                  trailing: TextButton(
                      onPressed: _load, child: const Text('Retry')),
                ),
              )
            else if (plan != null) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in plan.rules)
                    Chip(label: Text('${r.label} · ${r.enforcement}')),
                  Chip(label: Text('To tag: ${toTag.length}')),
                  Chip(label: Text('Already tagged: ${tagged.length}')),
                  Chip(label: Text('No input: ${noParams.length}')),
                  if (problems.isNotEmpty)
                    Chip(label: Text('Needs review: ${problems.length}')),
                ],
              ),
              const SizedBox(height: 12),
              if (toTag.isEmpty)
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.verified_outlined),
                    title: Text(
                        'All active Alfa/Touch brands are restricted.'),
                  ),
                )
              else ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: _applying ? null : () => _apply(toTag),
                    icon: _applying
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.rule),
                    label: Text('Apply to ${toTag.length} brand(s)'),
                  ),
                ),
                const SizedBox(height: 8),
                _ItemsCard(
                    title: 'To tag', items: toTag, initiallyExpanded: true),
              ],
              if (problems.isNotEmpty)
                _ItemsCard(title: 'Needs review', items: problems),
              if (tagged.isNotEmpty)
                _ItemsCard(title: 'Already tagged', items: tagged),
              if (noParams.isNotEmpty)
                _ItemsCard(title: 'No input (vouchers)', items: noParams),
            ],
          ],
        ),
      ),
    );
  }
}

class _ItemsCard extends StatelessWidget {
  final String title;
  final List<InputRuleRestrictItem> items;
  final bool initiallyExpanded;

  const _ItemsCard({
    required this.title,
    required this.items,
    this.initiallyExpanded = false,
  });

  String _detail(InputRuleRestrictItem i) {
    switch (i.action) {
      case 'tag':
      case 'already_tagged':
        final source = i.paramSource == 'first' ? ' (first field)' : '';
        return '${(i.rule ?? '').toUpperCase()} on "${i.param ?? ''}"$source';
      case 'conflict':
        return 'Matches both Alfa and Touch';
      case 'rule_missing':
        return 'Rule "${i.rule ?? ''}" does not exist';
      default:
        return 'No input field';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        title: Text('$title (${items.length})'),
        children: [
          for (final i in items)
            ListTile(
              dense: true,
              title: Text(i.brandName),
              subtitle: Text('${i.sector} · ${i.product}\n${_detail(i)}'),
              isThreeLine: true,
              trailing: Text('#${i.brandId}',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
        ],
      ),
    );
  }
}

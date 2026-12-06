import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/app_theme.dart';
import '../data/models/transaction_history.dart';
import '../features/account/transaction_history_page.dart'
    show TransactionDetailOpener;
import '../routing/route_names.dart';
import '../services/transaction_service.dart';
import '../state/favorite_brands_provider.dart';
import '../state/groups_provider.dart';
import '../state/purchase_prefill_provider.dart';
import '../state/saved_numbers_provider.dart';
import '../state/transaction_history_provider.dart';
import '../utils/money_format.dart';
import 'status_pill.dart';

bool _open = false;

/// One search box for everything: catalogue (brand groups), starred brands,
/// saved numbers and orders (by number, name, order # or brand; last 90
/// days, through the history list's own `q` search). Opened from the top
/// bar or with Ctrl/Cmd+K.
Future<void> showGlobalSearch(BuildContext context) async {
  if (_open) return;
  _open = true;
  try {
    await showDialog<void>(
      context: context,
      builder: (_) => const _GlobalSearchDialog(),
    );
  } finally {
    _open = false;
  }
}

class _GlobalSearchDialog extends ConsumerStatefulWidget {
  const _GlobalSearchDialog();

  @override
  ConsumerState<_GlobalSearchDialog> createState() =>
      _GlobalSearchDialogState();
}

class _GlobalSearchDialogState extends ConsumerState<_GlobalSearchDialog>
    with TransactionDetailOpener<_GlobalSearchDialog> {
  final _ctl = TextEditingController();
  Timer? _debounce;
  String _q = '';
  List<TransactionListItem>? _orders;
  bool _ordersLoading = false;
  String? _ordersError;
  int _seq = 0;

  static const _orderDays = 90;

  @override
  void initState() {
    super.initState();
    // Catalogue may not be loaded yet when searching from another page.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(groupsProvider.notifier).refresh(force: false);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctl.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    setState(() => _q = v.trim());
    _debounce?.cancel();
    if (_q.length < 3) {
      setState(() {
        _orders = null;
        _ordersLoading = false;
        _ordersError = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), _searchOrders);
  }

  Future<void> _searchOrders() async {
    final q = _q;
    final seq = ++_seq;
    setState(() {
      _ordersLoading = true;
      _ordersError = null;
    });
    try {
      final now = DateTime.now();
      String ymd(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
      final resp = await TransactionService.instance.list(
        dateFrom: ymd(now.subtract(const Duration(days: _orderDays))),
        dateTo: ymd(now),
        limit: 6,
        includeSummary: false,
        includeFilters: false,
        includeBalance: false,
        q: q,
      );
      if (!mounted || seq != _seq) return;
      setState(() {
        _orders = resp.items;
        _ordersLoading = false;
      });
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _orders = const [];
        _ordersLoading = false;
        _ordersError = '$e'.replaceFirst('Exception: ', '');
      });
    }
  }

  bool _matches(String hay, List<String> tokens) {
    final h = hay.toLowerCase();
    return tokens.every(h.contains);
  }

  /// Activity filtered by [q] over the same 90 days.
  void _allOrders(String q) {
    final n = ref.read(transactionHistoryProvider.notifier);
    final f = ref.read(transactionHistoryProvider).filters;
    final now = DateTime.now();
    n.setFilters(f.copyWith(
      q: q,
      from: DateTime(now.year, now.month, now.day)
          .subtract(const Duration(days: _orderDays)),
      to: DateTime(now.year, now.month, now.day),
      statusGroup: null,
      status: null,
    ));
    Navigator.of(context).pop();
    GoRouter.of(context).go(R.transactions);
    n.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final ac = AppColors.of(context);
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final tokens = _q
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final mq = MediaQuery.of(context);

    // Catalogue groups
    final sections = ref.watch(groupsProvider).valueOrNull ?? const [];
    final groups = <(HomeSection, HomeDetail)>[];
    if (tokens.isNotEmpty) {
      for (final s in sections) {
        for (final d in s.details) {
          if (_matches('${s.name} ${d.name} ${d.search}', tokens)) {
            groups.add((s, d));
          }
        }
      }
    }
    final stars = tokens.isEmpty
        ? const <FavoriteBrand>[]
        : ref
            .watch(favoriteBrandsProvider)
            .items
            .where((f) =>
                f.canOpen && _matches('${f.label} ${f.productLabel}', tokens))
            .toList();
    final qn = normalizeNumber(_q);
    final numbers = tokens.isEmpty
        ? const <SavedNumber>[]
        : ref.watch(savedNumbersProvider).items.where((e) {
            return _matches(e.name, tokens) ||
                (qn.length >= 2 && normalizeNumber(e.number).contains(qn));
          }).toList();

    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(t.toUpperCase(),
              style: text.labelSmall?.copyWith(
                  color: ac.muted,
                  letterSpacing: .8,
                  fontWeight: FontWeight.w700)),
        );

    Color statusColor(String s) {
      final v = s.trim().toLowerCase();
      if (v == 'done' || v == 'accept' || v == 'accepted' || v == 'active') {
        return ac.success;
      }
      if (v == 'wait' || v == 'pending' || v == 'initiated') return ac.pending;
      if (v == 'reconciled') return cs.primary;
      return ac.failed;
    }

    final children = <Widget>[];
    if (tokens.isEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        child: Text(
          'Type a brand, a phone or account number, a saved name or an '
          'order number.',
          style: text.bodySmall?.copyWith(color: ac.muted),
        ),
      ));
    } else {
      if (stars.isNotEmpty) {
        children.add(header('Starred'));
        for (final f in stars.take(5)) {
          children.add(ListTile(
            dense: true,
            leading: const Icon(Icons.star_rounded, color: Color(0xFFF2B53A)),
            title: Text(f.label, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () {
              Navigator.of(context).pop();
              ref.read(purchasePrefillProvider.notifier).state = null;
              GoRouter.of(context).go(brandPageLink(
                groupDetailId: f.groupDetailId!,
                groupSubdetailId: f.groupSubdetailId,
                brandId: f.brandId,
              ));
            },
          ));
        }
      }
      if (groups.isNotEmpty) {
        children.add(header('Brands'));
        for (final (s, d) in groups.take(8)) {
          children.add(ListTile(
            dense: true,
            leading: Icon(Icons.storefront_outlined, color: cs.primary),
            title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(s.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: ac.muted)),
            onTap: () {
              Navigator.of(context).pop();
              GoRouter.of(context).go('${R.onlineBrands}/${d.id}');
            },
          ));
        }
      }
      if (numbers.isNotEmpty) {
        children.add(header('Saved numbers'));
        for (final e in numbers.take(5)) {
          children.add(ListTile(
            dense: true,
            leading: Icon(Icons.bookmark_rounded, color: cs.primary),
            title: Text(e.name.isEmpty ? e.number : e.name,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: e.name.isEmpty
                ? null
                : Text(e.number, style: TextStyle(color: ac.muted)),
            trailing: Text('Orders',
                style: text.bodySmall?.copyWith(color: cs.primary)),
            onTap: () => _allOrders(e.number),
          ));
        }
      }
      children.add(header('Orders · last $_orderDays days'));
      if (_q.length < 3) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text('Type at least 3 characters to search orders.',
              style: text.bodySmall?.copyWith(color: ac.muted)),
        ));
      } else if (_ordersLoading && _orders == null) {
        children.add(const Padding(
          padding: EdgeInsets.all(14),
          child: Center(
              child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))),
        ));
      } else if (_ordersError != null) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text(_ordersError!, style: TextStyle(color: ac.failed)),
        ));
      } else if ((_orders ?? const []).isEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text('No orders match.',
              style: text.bodySmall?.copyWith(color: ac.muted)),
        ));
      } else {
        for (final o in _orders!) {
          final amount = MoneyFormat.tryParse(o.amounts.customer);
          final sub = [
            if (o.client.number.trim().isNotEmpty) o.client.number.trim(),
            '#${o.id}',
            DateFormat('d MMM HH:mm').format(o.ts.toLocal()),
          ].join(' · ');
          children.add(ListTile(
            dense: true,
            leading: Icon(Icons.receipt_long_outlined, color: ac.muted),
            title: Text(
                o.context.brandLabel.isEmpty
                    ? 'Order #${o.id}'
                    : o.context.brandLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
            subtitle: Text(sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: ac.muted)),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (amount != null)
                  Text(
                      '${o.currency} ${MoneyFormat.format(amount, currencyCode: o.currency)}',
                      style: text.bodySmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                StatusPill(status: o.status, color: statusColor(o.status)),
              ],
            ),
            onTap: () => openTransactionDetail(o.id),
          ));
        }
        children.add(Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: TextButton.icon(
              onPressed: () => _allOrders(_q),
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              label: const Text('See all in Activity'),
            ),
          ),
        ));
      }
      if (stars.isEmpty &&
          groups.isEmpty &&
          numbers.isEmpty &&
          (_orders?.isEmpty ?? false) &&
          !_ordersLoading) {
        children.insert(
          0,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Text('Nothing found for "$_q".',
                style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          ),
        );
      }
    }

    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: EdgeInsets.fromLTRB(
          12, mq.size.height < 700 ? 12 : 64, 12, 12),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: 600, maxHeight: mq.size.height * .8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: TextField(
                controller: _ctl,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _onChanged,
                onSubmitted: (v) {
                  if (v.trim().length >= 3) _allOrders(v.trim());
                },
                decoration: InputDecoration(
                  hintText: 'Search brands, numbers, orders…',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
              ),
            ),
            if (_ordersLoading && _orders != null)
              const LinearProgressIndicator(minHeight: 2),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 8),
                children: children,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

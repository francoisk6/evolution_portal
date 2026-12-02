import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../app/app_theme.dart';
import '../routing/route_names.dart';
import '../state/current_balance_provider.dart';
import '../state/page_refresh_provider.dart';
import '../state/pending_orders_provider.dart';
import '../state/session_provider.dart';

/// Width from which V2 swaps the bottom bar for a side menu.
const double kSideNavMinWidth = 900;

/// True when the shell should show [SideNav] instead of [BottomNav].
bool useSideNav(BuildContext context, AppDesign design) =>
    design == AppDesign.v2 &&
    MediaQuery.sizeOf(context).width >= kSideNavMinWidth;

/// Returns tab index for core tabs; null for "other" pages.
int? _indexFor(String loc) {
  if (loc.startsWith(R.home)) return 0;
  if (loc.startsWith(R.transactions)) return 1;
  if (loc.startsWith(R.accountBalanceHistory)) return 2;
  return null; // not a core tab → show no highlight
}

/// Shared tap handling for both navs: tabs 0-2 navigate, 3 refreshes.
void _onSelect(BuildContext context, WidgetRef ref, int i, int? current) {
  if (i == 3) {
    ref.read(currentBalanceProvider.notifier).refreshBalances(force: true);
    ref.read(pageRefreshPulseProvider.notifier).state++;
    return;
  }
  if (i == current) return; // already there
  switch (i) {
    case 0:
      context.go(R.home);
      break;
    case 1:
      context.go(R.transactions);
      break;
    case 2:
      context.go(R.accountBalanceHistory);
      break;
  }
}

class _Dest {
  final IconData icon;
  final IconData selected;
  final String v1Label;
  final String v2Label;
  final String tooltip;
  const _Dest(this.icon, this.selected, this.v1Label, this.v2Label, this.tooltip);
}

const _dests = [
  _Dest(Icons.home_outlined, Icons.home, 'Home', 'Home', 'Home'),
  _Dest(Icons.receipt_long_outlined, Icons.receipt_long, 'T-History',
      'Activity', 'Transaction History'),
  _Dest(Icons.balance, Icons.balance, 'B-History', 'Wallet', 'Balance History'),
  _Dest(Icons.refresh_outlined, Icons.refresh, 'Refresh', 'Refresh', 'Refresh'),
];

/// Icon with a soft pending-orders count (index 1 = transactions tab only).
Widget _navIcon(BuildContext context, IconData icon, int index, int pending) {
  final child = Icon(icon);
  if (index != 1 || pending <= 0) return child;
  final ac = AppColors.of(context);
  return Badge(
    label: Text(pending > 99 ? '99+' : '$pending'),
    backgroundColor: ac.pendingBg,
    textColor: ac.pending,
    child: child,
  );
}

class BottomNav extends ConsumerWidget {
  final String location;
  const BottomNav({super.key, required this.location});

  // V1: icons only, tight. V2: labels shown, so a little taller.
  static const double _v1Height = 48;
  static const double _v2Height = 62;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v2 = ref.watch(sessionProvider.select((s) => s.appDesign)) ==
        AppDesign.v2;
    final idx = _indexFor(location);
    final selectedIndex = idx ?? 0;
    final pending = ref.watch(pendingOrdersProvider.select((s) => s.count));

    final nav = NavigationBar(
      height: v2 ? _v2Height : _v1Height,
      selectedIndex: selectedIndex,
      // V1 keeps icons only (labels stay for accessibility + tooltips).
      labelBehavior: v2
          ? NavigationDestinationLabelBehavior.alwaysShow
          : NavigationDestinationLabelBehavior.alwaysHide,
      onDestinationSelected: (i) => _onSelect(context, ref, i, idx),
      destinations: [
        for (var i = 0; i < _dests.length; i++)
          NavigationDestination(
            icon: _navIcon(context, _dests[i].icon, i, pending),
            selectedIcon: _navIcon(context, _dests[i].selected, i, pending),
            label: v2 ? _dests[i].v2Label : _dests[i].v1Label,
            tooltip: pending > 0 && i == 1
                ? '${_dests[i].tooltip} · $pending processing'
                : _dests[i].tooltip,
          ),
      ],
    );

    // Tighter touch padding: icons stay the same size, the bar feels slimmer.
    final compactTheme = Theme(
      data: Theme.of(context).copyWith(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: const VisualDensity(vertical: -2),
      ),
      child: nav,
    );

    final bar = idx == null
        // When not on a core tab, hide the visual selection.
        ? NavigationBarTheme(
            data: const NavigationBarThemeData(
              indicatorColor: Colors.transparent,
              labelTextStyle: WidgetStatePropertyAll(TextStyle()),
              iconTheme: WidgetStatePropertyAll(IconThemeData()),
            ),
            child: compactTheme,
          )
        : compactTheme;

    if (!v2) return bar;
    // V2 separates the bar from the page with a hairline instead of a shadow.
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.of(context).border)),
      ),
      child: bar,
    );
  }
}

/// V2 on wide screens: the same four destinations as a labelled side menu.
class SideNav extends ConsumerWidget {
  final String location;
  const SideNav({super.key, required this.location});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final idx = _indexFor(location);
    final pending = ref.watch(pendingOrdersProvider.select((s) => s.count));
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(right: BorderSide(color: AppColors.of(context).border)),
      ),
      child: NavigationRail(
        extended: true,
        minExtendedWidth: 200,
        backgroundColor: Colors.transparent,
        selectedIndex: idx,
        onDestinationSelected: (i) => _onSelect(context, ref, i, idx),
        destinations: [
          for (var i = 0; i < _dests.length; i++)
            NavigationRailDestination(
              icon: _navIcon(context, _dests[i].icon, i, pending),
              selectedIcon: _navIcon(context, _dests[i].selected, i, pending),
              label: Text(_dests[i].v2Label),
            ),
        ],
      ),
    );
  }
}

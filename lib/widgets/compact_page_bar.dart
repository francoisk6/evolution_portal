import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../routing/route_names.dart';
import '../state/current_balance_provider.dart';
import '../state/page_refresh_provider.dart';
import 'page_action_bar.dart' show PageAction;
import 'page_nav.dart';
import 'v2_chips.dart' show V2ChipOption;

/// A phone held sideways: about 400 dp tall, too short for the app bar,
/// balance strip, chips and bottom nav plus a list. Tablets (short side
/// 600 dp or more) keep the normal layout. On desktop / desktop browsers
/// only a small, short window counts (under 980 x 500 dp), so a full-width
/// window made short by docked DevTools stays normal.
bool isPhoneLandscape(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  if (size.width <= size.height) return false;
  final mobile = defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  if (mobile) return size.shortestSide < 600;
  return size.height < 500 && size.width < 980;
}

/// True while a page has asked AppScaffold to hide its chrome (app bar,
/// balance strip, Back strip, bottom / side nav, floating buttons).
final ValueNotifier<bool> appChromeHidden = ValueNotifier<bool>(false);

/// Hides the app chrome and the system status / navigation bars while
/// [hide] is true (swipe from the edge to see them for a moment). Restores
/// both when [hide] turns false or the page goes away.
class HideAppChrome extends StatefulWidget {
  final bool hide;
  final Widget child;

  const HideAppChrome({super.key, required this.hide, required this.child});

  @override
  State<HideAppChrome> createState() => _HideAppChromeState();
}

class _HideAppChromeState extends State<HideAppChrome> {
  // The page that hid the chrome; only it may show it again (an outgoing
  // page's dispose must not undo what the incoming page set).
  static _HideAppChromeState? _owner;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant HideAppChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hide != widget.hide) _schedule();
  }

  void _schedule() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.hide) {
        _hide();
      } else {
        _show();
      }
    });
  }

  void _hide() {
    if (_owner == this) return;
    _owner = this;
    appChromeHidden.value = true;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  void _show() {
    if (_owner != this) return;
    _owner = null;
    appChromeHidden.value = false;
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
  }

  @override
  void dispose() {
    _show();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A drop-down chip in [CompactPageBar]: shows [label], lists [options].
class CompactBarMenu {
  final String label;

  /// Tinted when a non-default value is picked.
  final bool active;
  final List<V2ChipOption> options;

  const CompactBarMenu({
    required this.label,
    required this.options,
    this.active = false,
  });
}

/// The one slim (40 dp) bar a history page shows instead of the app chrome
/// on a phone in landscape: Back, title, filter menus, row count, actions.
class CompactPageBar extends ConsumerWidget {
  final String title;
  final List<CompactBarMenu> menus;

  /// Plain chips after the menus (e.g. the active search, tap to clear).
  final List<V2ChipOption> chips;
  final String? countLabel;

  /// Shown as icons (label as tooltip), after Refresh.
  final List<PageAction> actions;

  const CompactPageBar({
    super.key,
    required this.title,
    this.menus = const [],
    this.chips = const [],
    this.countLabel,
    this.actions = const [],
  });

  static const double height = 40;

  void _back(BuildContext context) {
    final cfg = pageNav.value;
    if (cfg?.onBack != null) {
      cfg!.onBack!();
      return;
    }
    final to = cfg?.backTo;
    context.go(to == null || to.trim().isEmpty ? R.home : to);
  }

  // Same as the bottom nav's Refresh.
  void _refresh(WidgetRef ref) {
    ref.read(currentBalanceProvider.notifier).refreshBalances(force: true);
    ref.read(pageRefreshPulseProvider.notifier).state++;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final soft = cs.onSurface.withValues(alpha: .65);

    Widget icon(IconData i, String tip, VoidCallback onTap) => IconButton(
          icon: Icon(i, size: 20),
          tooltip: tip,
          onPressed: onTap,
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        );

    Widget pill(String text, bool active, {bool arrow = false}) => Container(
          height: 30,
          padding: EdgeInsets.only(left: 10, right: arrow ? 4 : 10),
          decoration: BoxDecoration(
            color: active
                ? cs.primary.withValues(alpha: .14)
                : cs.onSurface.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: active
                  ? cs.primary.withValues(alpha: .30)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: active ? cs.primary : cs.onSurface,
                ),
              ),
              if (arrow)
                Icon(Icons.arrow_drop_down,
                    size: 18, color: active ? cs.primary : soft),
            ],
          ),
        );

    Widget menu(CompactBarMenu m) => PopupMenuButton<int>(
          tooltip: '',
          position: PopupMenuPosition.under,
          onSelected: (i) => m.options[i].onTap(),
          itemBuilder: (_) => [
            for (var i = 0; i < m.options.length; i++)
              PopupMenuItem<int>(
                value: i,
                height: 40,
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: m.options[i].selected
                          ? Icon(Icons.check, size: 18, color: cs.primary)
                          : null,
                    ),
                    Text(m.options[i].label),
                  ],
                ),
              ),
          ],
          child: pill(m.label, m.active, arrow: true),
        );

    return SizedBox(
      height: height,
      child: Row(
        children: [
          icon(Icons.arrow_back, 'Back', () => _back(context)),
          const SizedBox(width: 4),
          Text(
            title,
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final m in menus)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Center(child: menu(m)),
                  ),
                for (final c in chips)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Center(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(15),
                        onTap: c.onTap,
                        child: pill(c.label, c.selected),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (countLabel != null) ...[
            const SizedBox(width: 8),
            Text(countLabel!,
                style: TextStyle(fontSize: 12, color: soft)),
            const SizedBox(width: 4),
          ],
          icon(Icons.refresh, 'Refresh', () => _refresh(ref)),
          for (final a in actions) icon(a.icon, a.label, a.onTap),
        ],
      ),
    );
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/transaction_history.dart';
import '../services/transaction_service.dart';
import 'pending_orders_provider.dart';
import 'session_provider.dart';

/// Last few orders for the V2 Home "Live activity" column (wide screens).
/// Loaded on Home open / Refresh and again whenever a tracked order
/// finishes; orders still processing are handed to the pending tracker, which
/// does the live status checks. `null` = not loaded (column shows nothing).
class RecentActivityNotifier
    extends StateNotifier<List<TransactionListItem>?> {
  RecentActivityNotifier(this._ref) : super(null) {
    _ref.listen<bool>(sessionProvider.select((s) => s.loggedIn), (p, n) {
      if (!n) state = null;
    });
    _ref.listen<int>(pendingOrdersProvider.select((s) => s.settledSeq),
        (p, n) {
      if (p != null && n != p && state != null) refresh();
    });
  }

  final Ref _ref;
  bool _busy = false;

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      final now = DateTime.now();
      final resp = await TransactionService.instance.list(
        dateFrom: _ymd(now.subtract(const Duration(days: 6))),
        dateTo: _ymd(now),
        limit: 20,
        includeSummary: false,
        includeFilters: false,
        includeBalance: false,
      );
      if (!mounted) return;
      state = resp.items;
      final tracker = _ref.read(pendingOrdersProvider.notifier);
      for (final e in resp.items) {
        final number = e.client.number.trim();
        tracker.track(e.id, e.status,
            label: number.isNotEmpty ? number : e.context.brandLabel,
            placedAt: e.ts,
            byEmail: e.byEmail);
      }
    } catch (_) {
      // Keep what was shown.
    } finally {
      _busy = false;
    }
  }

  /// Status changes from the tracker, patched in place.
  void applyStatuses(Map<int, String> fresh) {
    final cur = state;
    if (cur == null || fresh.isEmpty) return;
    var changed = false;
    final next = cur.map((e) {
      final s = fresh[e.id];
      if (s == null || s == e.status) return e;
      changed = true;
      return e.withStatus(s);
    }).toList();
    if (changed) state = next;
  }
}

final recentActivityProvider = StateNotifierProvider<RecentActivityNotifier,
    List<TransactionListItem>?>((ref) => RecentActivityNotifier(ref));

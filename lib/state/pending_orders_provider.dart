import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/transaction_service.dart';
import 'recent_activity_provider.dart';
import 'session_provider.dart';
import 'transaction_history_provider.dart';

/// Statuses the backend may still move (sweep / order check).
bool isInProgressStatus(String status) => TransactionHistoryNotifier
    .inProgressStatuses
    .contains(status.trim().toLowerCase());

bool isSuccessStatus(String status) {
  final s = status.trim().toLowerCase();
  return s == 'done' ||
      s == 'accept' ||
      s == 'accepted' ||
      s == 'active' ||
      s == 'success';
}

class PendingOrder {
  final int id;
  final String status;

  /// Short human label for the toast: receiver number or brand.
  final String label;
  final DateTime trackedAt;

  /// Listed by the server as processing today (Home "N processing"): kept
  /// past the usual tracking age while the server still lists it.
  final bool pinned;

  /// A by-email order: an admin completes it by hand, maybe hours later, so
  /// it is followed until it finishes instead of being dropped after
  /// [PendingOrdersNotifier._maxTracked].
  final bool byEmail;

  const PendingOrder({
    required this.id,
    required this.status,
    required this.label,
    required this.trackedAt,
    this.pinned = false,
    this.byEmail = false,
  });

  PendingOrder withStatus(String s) => PendingOrder(
      id: id,
      status: s,
      label: label,
      trackedAt: trackedAt,
      pinned: pinned,
      byEmail: byEmail);

  PendingOrder withPinned(bool p) => PendingOrder(
      id: id,
      status: status,
      label: label,
      trackedAt: trackedAt,
      pinned: p,
      byEmail: byEmail);

  PendingOrder withByEmail() => PendingOrder(
      id: id,
      status: status,
      label: label,
      trackedAt: trackedAt,
      pinned: pinned,
      byEmail: true);
}

class SettledOrder {
  final int id;
  final String status;
  final String label;
  final bool ok;
  const SettledOrder({
    required this.id,
    required this.status,
    required this.label,
    required this.ok,
  });
}

class PendingOrdersState {
  final Map<int, PendingOrder> orders;

  /// Orders that left "in progress" in the latest check, and a counter that
  /// bumps each time so listeners can react once per batch.
  final List<SettledOrder> lastSettled;
  final int settledSeq;

  const PendingOrdersState({
    this.orders = const {},
    this.lastSettled = const [],
    this.settledSeq = 0,
  });

  int get count => orders.length;
}

/// App-wide live status for orders still in progress.
///
/// Orders are tracked from a purchase just placed and from in-progress rows
/// the Transactions page loads. While any are tracked, their status is
/// re-read through the light status endpoint (ids only, pure DB read):
/// every 10 s for the first 5 minutes, then every 30 s, and nothing at all
/// once none are pending. By-email orders are followed until they finish
/// (an admin may take hours), and picked up when up to 7 days old. Finished orders patch the Transactions list in
/// place and are reported once through [PendingOrdersState.lastSettled].
class PendingOrdersNotifier extends StateNotifier<PendingOrdersState> {
  PendingOrdersNotifier(this._ref) : super(const PendingOrdersState()) {
    _ref.listen<bool>(sessionProvider.select((s) => s.loggedIn),
        (prev, next) {
      if (!next) clear();
    });
  }

  final Ref _ref;
  Timer? _timer;
  bool _busy = false;

  static const _fast = Duration(seconds: 10);
  static const _slow = Duration(seconds: 30);
  static const _fastWindow = Duration(minutes: 5);

  /// Rows older than this are not picked up (long-stuck rows would poll
  /// forever); tracked orders are dropped after [_maxTracked].
  static const _maxRowAge = Duration(hours: 24);
  static const _maxByEmailRowAge = Duration(days: 7);
  static const _maxTracked = Duration(hours: 2);

  void track(int id, String status,
      {String label = '', DateTime? placedAt, bool byEmail = false}) {
    if (!mounted || id <= 0 || !isInProgressStatus(status)) return;
    if (placedAt != null &&
        DateTime.now().difference(placedAt.toLocal()) >
            (byEmail ? _maxByEmailRowAge : _maxRowAge)) {
      return;
    }
    final cur = state.orders[id];
    if (cur != null) {
      // Already followed (e.g. from the purchase reply, before the list
      // said it is by-email): just mark it so it isn't dropped.
      if (!byEmail || cur.byEmail) return;
      state = PendingOrdersState(
        orders: {...state.orders, id: cur.withByEmail()},
        lastSettled: state.lastSettled,
        settledSeq: state.settledSeq,
      );
      return;
    }
    state = PendingOrdersState(
      orders: {
        ...state.orders,
        id: PendingOrder(
          id: id,
          status: status,
          label: label.trim(),
          trackedAt: DateTime.now(),
          byEmail: byEmail,
        ),
      },
      lastSettled: state.lastSettled,
      settledSeq: state.settledSeq,
    );
    _schedule();
  }

  /// Orders the server reports as processing today (from the today summary).
  /// Each is followed live and pinned, so the Activity badge matches the
  /// Home card's "N processing" - including old ones such as by-email orders
  /// waiting for an admin. Orders the server no longer lists are unpinned
  /// (not dropped): the status checks still report them finishing.
  void syncServerProcessing(
      List<({int id, String status, String label})> orders) {
    if (!mounted) return;
    final listed = {for (final o in orders) o.id};
    final next = Map<int, PendingOrder>.of(state.orders);
    var changed = false;
    for (final o in orders) {
      if (o.id <= 0 || !isInProgressStatus(o.status)) continue;
      final cur = next[o.id];
      if (cur == null) {
        next[o.id] = PendingOrder(
          id: o.id,
          status: o.status,
          label: o.label,
          trackedAt: DateTime.now(),
          pinned: true,
        );
        changed = true;
      } else if (!cur.pinned) {
        next[o.id] = cur.withPinned(true);
        changed = true;
      }
    }
    for (final e in next.entries.toList()) {
      if (e.value.pinned && !listed.contains(e.key)) {
        next[e.key] = e.value.withPinned(false);
        changed = true;
      }
    }
    if (!changed) return;
    state = PendingOrdersState(
      orders: next,
      lastSettled: state.lastSettled,
      settledSeq: state.settledSeq,
    );
    _schedule();
  }

  void clear() {
    _timer?.cancel();
    _timer = null;
    if (!mounted) return;
    state = const PendingOrdersState();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!mounted || state.orders.isEmpty) return;
    final now = DateTime.now();
    final anyFresh =
        state.orders.values.any((o) => now.difference(o.trackedAt) < _fastWindow);
    _timer = Timer(anyFresh ? _fast : _slow, _tick);
  }

  Future<void> _tick() async {
    if (!mounted || _busy || state.orders.isEmpty) return;
    _busy = true;
    try {
      final now = DateTime.now();
      final ids = state.orders.keys.take(200).toList();
      final fresh = await TransactionService.instance.statuses(ids);
      if (!mounted) return;

      _ref.read(transactionHistoryProvider.notifier).applyStatuses(fresh);
      _ref.read(recentActivityProvider.notifier).applyStatuses(fresh);

      final next = Map<int, PendingOrder>.of(state.orders);
      final settled = <SettledOrder>[];
      for (final id in ids) {
        final o = next[id];
        if (o == null) continue;
        final s = fresh[id];
        if (s == null) {
          // Not visible any more (e.g. removed before a provider call).
          next.remove(id);
        } else if (isInProgressStatus(s)) {
          next[id] = o.withStatus(s);
          if (!o.pinned &&
              !o.byEmail &&
              now.difference(o.trackedAt) > _maxTracked) {
            next.remove(id);
          }
        } else {
          next.remove(id);
          settled.add(SettledOrder(
              id: id, status: s, label: o.label, ok: isSuccessStatus(s)));
        }
      }
      state = PendingOrdersState(
        orders: next,
        lastSettled: settled.isEmpty ? state.lastSettled : settled,
        settledSeq: settled.isEmpty ? state.settledSeq : state.settledSeq + 1,
      );
    } catch (_) {
      // Offline or an older backend without the endpoint: try next round.
    } finally {
      _busy = false;
      _schedule();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

final pendingOrdersProvider =
    StateNotifierProvider<PendingOrdersNotifier, PendingOrdersState>(
        (ref) => PendingOrdersNotifier(ref));

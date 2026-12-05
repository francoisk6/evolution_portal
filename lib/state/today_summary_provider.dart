import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/api_service.dart';
import '../utils/money_format.dart';
import 'pending_orders_provider.dart';
import 'session_provider.dart';

class TodayCurrency {
  final String currency;
  final int count;
  final double customer;

  /// D Profit; null when the server hides dealer price / profit.
  final double? profit;

  /// A Profit (dealer - cost); sent only to admins.
  final double? adminProfit;

  const TodayCurrency({
    required this.currency,
    required this.count,
    required this.customer,
    this.profit,
    this.adminProfit,
  });
}

/// One order behind the "N processing" pill.
class TodayProcessingOrder {
  final int id;
  final String label;
  final String time;
  final String status;
  const TodayProcessingOrder({
    required this.id,
    required this.label,
    required this.time,
    required this.status,
  });
}

class TodaySummary {
  final int count;
  final int processing;
  final List<TodayCurrency> currencies;

  /// Empty on an older backend that doesn't send them.
  final List<TodayProcessingOrder> processingOrders;
  const TodaySummary({
    required this.count,
    required this.processing,
    required this.currencies,
    this.processingOrders = const [],
  });

  factory TodaySummary.fromJson(Map<String, dynamic> m) {
    int i(dynamic v) => int.tryParse('${v ?? 0}') ?? 0;
    final list = <TodayCurrency>[];
    final raw = m['currencies'];
    if (raw is List) {
      for (final c in raw) {
        if (c is! Map) continue;
        final code = '${c['currency'] ?? ''}'.trim();
        if (code.isEmpty) continue;
        list.add(TodayCurrency(
          currency: code,
          count: i(c['count']),
          customer: MoneyFormat.tryParse('${c['customer_price'] ?? 0}') ?? 0,
          profit: c['d_profit'] == null
              ? null
              : MoneyFormat.tryParse('${c['d_profit']}'),
          adminProfit: c['a_profit'] == null
              ? null
              : MoneyFormat.tryParse('${c['a_profit']}'),
        ));
      }
    }
    final orders = <TodayProcessingOrder>[];
    final rawOrders = m['processing_orders'];
    if (rawOrders is List) {
      for (final o in rawOrders) {
        if (o is! Map) continue;
        final id = i(o['id']);
        if (id <= 0) continue;
        orders.add(TodayProcessingOrder(
          id: id,
          label: '${o['label'] ?? ''}'.trim(),
          time: '${o['time'] ?? ''}'.trim(),
          status: '${o['status'] ?? ''}'.trim(),
        ));
      }
    }
    return TodaySummary(
      count: i(m['count']),
      processing: i(m['processing']),
      currencies: list,
      processingOrders: orders,
    );
  }
}

/// Today's completed sales for the V2 Home card. Loaded on demand (Home open,
/// Refresh) and again whenever a tracked order finishes; no polling of its
/// own. `null` = not available (logged out, offline or an older backend
/// without the endpoint) and the card is simply not shown.
class TodaySummaryNotifier extends StateNotifier<TodaySummary?> {
  TodaySummaryNotifier(this._ref) : super(null) {
    _ref.listen<bool>(sessionProvider.select((s) => s.loggedIn), (prev, next) {
      if (!next) state = null;
    });
    _ref.listen<int>(pendingOrdersProvider.select((s) => s.settledSeq),
        (prev, next) {
      if (prev != null && next != prev) refresh();
    });
  }

  final Ref _ref;
  bool _busy = false;

  Future<void> refresh() async {
    if (_busy) return;
    _busy = true;
    try {
      final m = await ApiService.instance.getTransactionsToday();
      final data = m['data'] is Map<String, dynamic>
          ? m['data'] as Map<String, dynamic>
          : m;
      if (!mounted) return;
      final t = TodaySummary.fromJson(data);
      state = t;
      // Follow every order the server says is processing, so the Activity
      // badge always matches "N processing". Skipped on an older backend
      // that doesn't send the list (nothing to sync).
      if (data['processing_orders'] is List) {
        _ref.read(pendingOrdersProvider.notifier).syncServerProcessing([
          for (final o in t.processingOrders)
            (id: o.id, status: o.status, label: o.label),
        ]);
      }
    } catch (_) {
      // Keep whatever was shown; first-load failure leaves the card hidden.
    } finally {
      _busy = false;
    }
  }
}

final todaySummaryProvider =
    StateNotifierProvider<TodaySummaryNotifier, TodaySummary?>(
        (ref) => TodaySummaryNotifier(ref));

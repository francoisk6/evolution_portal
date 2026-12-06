import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/api_service.dart';
import '../utils/money_format.dart';

class DailyPoint {
  final DateTime date;
  final int count;
  final double sales;

  /// D Profit; null when the server hides dealer figures.
  final double? profit;

  /// A Profit; admins only.
  final double? adminProfit;

  const DailyPoint({
    required this.date,
    required this.count,
    required this.sales,
    this.profit,
    this.adminProfit,
  });
}

class DailySeries {
  final String currency;
  final int count;
  final List<DailyPoint> days;
  const DailySeries(
      {required this.currency, required this.count, required this.days});

  bool get hasProfit => days.any((d) => d.profit != null);
  bool get hasAdminProfit => days.any((d) => d.adminProfit != null);
}

class DailySummary {
  final int days;
  final List<DailySeries> currencies;
  const DailySummary({required this.days, required this.currencies});

  factory DailySummary.fromJson(Map<String, dynamic> m) {
    double? num(dynamic v) => v == null ? null : MoneyFormat.tryParse('$v');
    final list = <DailySeries>[];
    for (final c in (m['currencies'] as List?) ?? const []) {
      if (c is! Map) continue;
      final code = '${c['currency'] ?? ''}'.trim();
      if (code.isEmpty) continue;
      final pts = <DailyPoint>[];
      for (final d in (c['days'] as List?) ?? const []) {
        if (d is! Map) continue;
        final dt = DateTime.tryParse('${d['date'] ?? ''}');
        if (dt == null) continue;
        pts.add(DailyPoint(
          date: dt,
          count: int.tryParse('${d['count'] ?? 0}') ?? 0,
          sales: num(d['customer_price']) ?? 0,
          profit: num(d['d_profit']),
          adminProfit: num(d['a_profit']),
        ));
      }
      list.add(DailySeries(
        currency: code,
        count: int.tryParse('${c['count'] ?? 0}') ?? 0,
        days: pts,
      ));
    }
    return DailySummary(
      days: int.tryParse('${m['days'] ?? 0}') ?? 0,
      currencies: list,
    );
  }
}

/// Completed sales per day (Wallet chart). Keyed by the number of days.
final dailySummaryProvider =
    FutureProvider.autoDispose.family<DailySummary, int>((ref, days) async {
  final m = await ApiService.instance.getTransactionsDaily(days: days);
  return DailySummary.fromJson(m);
});

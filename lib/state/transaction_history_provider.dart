import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/transaction_history.dart';
import '../services/transaction_service.dart';

class _Unset {
  const _Unset();
}

const _txUnset = _Unset();

class TransactionFilters {
  final DateTime? from;
  final DateTime? to;
  final String? currency;
  final String? status;

  /// Quick chip: 'processing' | 'done' | 'failed' (server status_group).
  final String? statusGroup;
  final String? q;
  final int limit;
  final int? userId;
  final int? sectorId;
  final int? categoryId;
  final int? productId;
  final int? brandId;
  final bool? brandNotNull;

  const TransactionFilters({
    this.from,
    this.to,
    this.currency,
    this.status,
    this.statusGroup,
    this.q,
    this.limit = 50,
    this.userId,
    this.sectorId,
    this.categoryId,
    this.productId,
    this.brandId,
    this.brandNotNull,
  });

  TransactionFilters copyWith({
    Object? from = _txUnset,
    Object? to = _txUnset,
    Object? currency = _txUnset,
    Object? status = _txUnset,
    Object? statusGroup = _txUnset,
    Object? q = _txUnset,
    int? limit,
    Object? userId = _txUnset,
    Object? sectorId = _txUnset,
    Object? categoryId = _txUnset,
    Object? productId = _txUnset,
    Object? brandId = _txUnset,
    Object? brandNotNull = _txUnset,
  }) {
    return TransactionFilters(
      from: from is _Unset ? this.from : from as DateTime?,
      to: to is _Unset ? this.to : to as DateTime?,
      currency: currency is _Unset ? this.currency : currency as String?,
      status: status is _Unset ? this.status : status as String?,
      statusGroup:
          statusGroup is _Unset ? this.statusGroup : statusGroup as String?,
      q: q is _Unset ? this.q : q as String?,
      limit: limit ?? this.limit,
      userId: userId is _Unset ? this.userId : userId as int?,
      sectorId: sectorId is _Unset ? this.sectorId : sectorId as int?,
      categoryId: categoryId is _Unset ? this.categoryId : categoryId as int?,
      productId: productId is _Unset ? this.productId : productId as int?,
      brandId: brandId is _Unset ? this.brandId : brandId as int?,
      brandNotNull: brandNotNull is _Unset
          ? this.brandNotNull
          : brandNotNull as bool?,
    );
  }

  TransactionFilters applyBackendSelected(TransactionFilterSelected selected) {
    return TransactionFilters(
      from: from,
      to: to,
      limit: limit,
      currency: selected.currency,
      status: selected.status,
      statusGroup: statusGroup,
      q: selected.q,
      userId: selected.userId,
      sectorId: selected.sectorId,
      categoryId: selected.categoryId,
      productId: selected.productId,
      brandId: selected.brandId,
      brandNotNull: selected.brandNotNull,
    );
  }
}

class TransactionHistoryState {
  final TransactionMeta? meta;
  final TransactionSummary? summary;
  final TransactionFilterData? filterData;
  final List<TransactionListItem> items;
  final bool isInitialLoading;
  final bool isRefreshing;
  final bool isLoadingMore;
  final bool hasMore;
  final String? cursor;
  final TransactionFilters filters;
  final String? errorMessage;

  const TransactionHistoryState({
    this.meta,
    this.summary,
    this.filterData,
    this.items = const [],
    this.isInitialLoading = false,
    this.isRefreshing = false,
    this.isLoadingMore = false,
    this.hasMore = true,
    this.cursor,
    this.filters = const TransactionFilters(),
    this.errorMessage,
  });

  bool get loading => isInitialLoading || isRefreshing || isLoadingMore;

  TransactionFilterAvailable? get availableFilters => filterData?.available;

  TransactionHistoryState copyWith({
    Object? meta = _txUnset,
    Object? summary = _txUnset,
    Object? filterData = _txUnset,
    List<TransactionListItem>? items,
    bool? isInitialLoading,
    bool? isRefreshing,
    bool? isLoadingMore,
    bool? hasMore,
    Object? cursor = _txUnset,
    TransactionFilters? filters,
    Object? errorMessage = _txUnset,
  }) {
    return TransactionHistoryState(
      meta: meta is _Unset ? this.meta : meta as TransactionMeta?,
      summary: summary is _Unset ? this.summary : summary as TransactionSummary?,
      filterData: filterData is _Unset
          ? this.filterData
          : filterData as TransactionFilterData?,
      items: items ?? this.items,
      isInitialLoading: isInitialLoading ?? this.isInitialLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMore: hasMore ?? this.hasMore,
      cursor: cursor is _Unset ? this.cursor : cursor as String?,
      filters: filters ?? this.filters,
      errorMessage:
          errorMessage is _Unset ? this.errorMessage : errorMessage as String?,
    );
  }
}

class TransactionHistoryNotifier extends StateNotifier<TransactionHistoryState> {
  TransactionHistoryNotifier() : super(const TransactionHistoryState());

  void setFilters(TransactionFilters next) {
    final sanitized = _sanitizeFilters(next, state.availableFilters);
    state = state.copyWith(
      filters: sanitized,
      items: const [],
      hasMore: true,
      cursor: null,
      meta: null,
      summary: null,
      errorMessage: null,
    );
  }

  Future<void> refresh() async => fetch(reset: true);

  /// Statuses the backend may still move (sweep / order check).
  static const inProgressStatuses = {'wait', 'pending', 'initiated'};

  bool get hasInProgressItems => state.items
      .any((e) => inProgressStatuses.contains(e.status.trim().toLowerCase()));

  /// Light refresh: asks only for the status of rows still in progress and
  /// patches those rows in place. The list, its pages and the summary are
  /// left as they are. Errors are swallowed (an older backend without the
  /// endpoint just means no live updates).
  Future<void> refreshInProgressStatuses() async {
    if (state.loading) return;
    final ids = state.items
        .where((e) =>
            inProgressStatuses.contains(e.status.trim().toLowerCase()))
        .map((e) => e.id)
        .take(200)
        .toList();
    if (ids.isEmpty) return;

    final Map<int, String> fresh;
    try {
      fresh = await TransactionService.instance.statuses(ids);
    } catch (_) {
      return;
    }
    applyStatuses(fresh);
  }

  /// Patches loaded rows whose status changed (also fed by the app-wide
  /// pending-orders tracker). Rows not loaded are ignored.
  void applyStatuses(Map<int, String> fresh) {
    if (!mounted || fresh.isEmpty) return;

    var changed = false;
    final next = state.items.map((e) {
      final s = fresh[e.id];
      if (s == null || s == e.status) return e;
      changed = true;
      return e.withStatus(s);
    }).toList();
    if (changed) state = state.copyWith(items: next);
  }

  bool _liveBusy = false;

  /// True when the selected period ends today or later (or is open), so new
  /// orders can still land in it. Older periods never need a live reload.
  bool get periodIncludesToday {
    final to = state.filters.to;
    if (to == null) return true;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return !DateTime(to.year, to.month, to.day).isBefore(today);
  }

  /// Quiet reload for the live grid: fetches page 1 with the current filters
  /// and folds it into what is shown - new orders go on top, rows already
  /// shown are replaced, pages loaded further down and the scroll position
  /// stay. The totals are refreshed too. No spinner: errors are swallowed and
  /// the next round tries again. Skipped while any other load is running.
  Future<void> liveRefresh() async {
    if (!mounted || _liveBusy || state.loading) return;
    _liveBusy = true;
    final filtersAtStart = state.filters;
    try {
      final now = DateTime.now();
      final f = state.filters;
      final df = f.from ?? now.subtract(const Duration(days: 1));
      final dt = f.to ?? now;
      final resp = await TransactionService.instance.list(
        dateFrom: _ymd(df),
        dateTo: _ymd(dt),
        limit: f.limit,
        includeSummary: true,
        includeFilters: false,
        includeBalance: false,
        currency: (f.currency?.trim().isEmpty ?? true) ? null : f.currency,
        status: (f.status?.trim().isEmpty ?? true) ? null : f.status,
        statusGroup: f.statusGroup,
        q: (f.q?.trim().isEmpty ?? true) ? null : f.q,
        userId: f.userId,
        sectorId: f.sectorId,
        categoryId: f.categoryId,
        productId: f.productId,
        brandId: f.brandId,
        brandNotNull: f.brandNotNull,
      );
      // Filters changed or a normal load started meanwhile: that load wins.
      if (!mounted ||
          state.loading ||
          !identical(state.filters, filtersAtStart)) {
        return;
      }

      final cur = state.items;
      if (cur.isEmpty) {
        state = state.copyWith(
          meta: resp.meta,
          summary: resp.summary ?? state.summary,
          items: _mergeItems(const [], resp.items),
          hasMore: resp.meta.hasMore,
          cursor: resp.meta.nextCursor,
        );
        return;
      }

      final shown = {for (final e in cur) e.id};
      final fresh = {for (final e in resp.items) e.id: e};
      final added = resp.items.where((e) => !shown.contains(e.id)).toList();
      var replaced = false;
      final kept = cur.map((e) {
        final n = fresh[e.id];
        if (n == null) return e;
        replaced = true;
        return n;
      }).toList();

      // Keep the cursor: rows below page 1 are unchanged, so "load more"
      // still continues from the last row already shown.
      state = state.copyWith(
        summary: resp.summary ?? state.summary,
        items: (added.isEmpty && !replaced) ? cur : [...added, ...kept],
      );
    } catch (_) {
      // Offline or a server hiccup: keep what is shown.
    } finally {
      _liveBusy = false;
    }
  }

  Future<void> fetchMore() async {
    if (!state.hasMore || state.isLoadingMore || state.isInitialLoading) return;
    await fetch(reset: false);
  }

  static String _ymd(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final da = d.day.toString().padLeft(2, '0');
    return '$y-$m-$da';
  }

  TransactionFilters _sanitizeFilters(
    TransactionFilters filters,
    TransactionFilterAvailable? available,
  ) {
    if (available == null) return filters;

    int? sectorId = filters.sectorId;
    int? categoryId = filters.categoryId;
    int? productId = filters.productId;
    int? brandId = filters.brandId;

    bool categoryMatchesSector(int? selectedCategoryId, int? selectedSectorId) {
      if (selectedCategoryId == null || selectedSectorId == null) return true;
      TransactionFilterCategoryOption? category;
      for (final entry in available.categories) {
        if (entry.id == selectedCategoryId) {
          category = entry;
          break;
        }
      }
      if (category == null || category.sectorId == null) return true;
      return category.sectorId == selectedSectorId;
    }

    bool productMatchesSector(int? selectedProductId, int? selectedSectorId) {
      if (selectedProductId == null || selectedSectorId == null) return true;
      TransactionFilterProductOption? product;
      for (final entry in available.products) {
        if (entry.id == selectedProductId) {
          product = entry;
          break;
        }
      }
      if (product == null || product.sectorId == null) return true;
      return product.sectorId == selectedSectorId;
    }

    bool brandMatches(
      int? selectedBrandId,
      int? selectedSectorId,
      int? selectedProductId,
    ) {
      if (selectedBrandId == null) return true;
      TransactionFilterBrandOption? brand;
      for (final entry in available.brands) {
        if (entry.id == selectedBrandId) {
          brand = entry;
          break;
        }
      }
      if (brand == null) return true;
      if (selectedSectorId != null &&
          brand.sectorId != null &&
          brand.sectorId != selectedSectorId) {
        return false;
      }
      if (selectedProductId != null &&
          brand.productId != null &&
          brand.productId != selectedProductId) {
        return false;
      }
      return true;
    }

    if (!categoryMatchesSector(categoryId, sectorId)) {
      categoryId = null;
    }
    if (!productMatchesSector(productId, sectorId)) {
      productId = null;
    }
    if (!brandMatches(brandId, sectorId, productId)) {
      brandId = null;
    }

    return filters.copyWith(
      categoryId: categoryId,
      productId: productId,
      brandId: brandId,
    );
  }

  List<TransactionListItem> _mergeItems(
    List<TransactionListItem> base,
    List<TransactionListItem> incoming,
  ) {
    final out = <TransactionListItem>[];
    final seen = <int>{};

    for (final item in [...base, ...incoming]) {
      if (seen.add(item.id)) {
        out.add(item);
      }
    }
    return out;
  }

  Future<void> fetch({required bool reset}) async {
    if (state.loading && !(reset && state.isRefreshing)) return;

    final initial = reset && state.items.isEmpty;
    state = state.copyWith(
      isInitialLoading: initial,
      isRefreshing: reset && !initial,
      isLoadingMore: !reset,
      errorMessage: null,
    );

    try {
      final now = DateTime.now();
      final df = state.filters.from ?? now.subtract(const Duration(days: 1));
      final dt = state.filters.to ?? now;

      final resp = await TransactionService.instance.list(
        dateFrom: _ymd(df),
        dateTo: _ymd(dt),
        limit: state.filters.limit,
        cursor: reset ? null : state.cursor,
        includeSummary: reset,
        includeFilters: reset,
        includeBalance: true,
        currency: (state.filters.currency?.trim().isEmpty ?? true)
            ? null
            : state.filters.currency,
        status: (state.filters.status?.trim().isEmpty ?? true)
            ? null
            : state.filters.status,
        statusGroup: state.filters.statusGroup,
        q: (state.filters.q?.trim().isEmpty ?? true) ? null : state.filters.q,
        userId: state.filters.userId,
        sectorId: state.filters.sectorId,
        categoryId: state.filters.categoryId,
        productId: state.filters.productId,
        brandId: state.filters.brandId,
        brandNotNull: state.filters.brandNotNull,
      );

      final nextFilterData = reset ? (resp.filters ?? state.filterData) : state.filterData;
      var nextFilters = state.filters;
      final selected = resp.filters?.selected;
      if (reset && selected != null) {
        nextFilters = nextFilters.applyBackendSelected(selected);
      }
      nextFilters = _sanitizeFilters(nextFilters, nextFilterData?.available);

      state = state.copyWith(
        meta: resp.meta,
        summary: reset ? (resp.summary ?? state.summary) : state.summary,
        filterData: nextFilterData,
        items: reset ? _mergeItems(const [], resp.items) : _mergeItems(state.items, resp.items),
        hasMore: resp.meta.hasMore,
        cursor: resp.meta.nextCursor,
        filters: nextFilters,
        isInitialLoading: false,
        isRefreshing: false,
        isLoadingMore: false,
        errorMessage: null,
      );
    } catch (e) {
      state = state.copyWith(
        isInitialLoading: false,
        isRefreshing: false,
        isLoadingMore: false,
        errorMessage: e.toString(),
      );
    }
  }
}

final transactionHistoryProvider =
    StateNotifierProvider<TransactionHistoryNotifier, TransactionHistoryState>(
        (ref) => TransactionHistoryNotifier());

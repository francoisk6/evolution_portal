import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';
import 'session_provider.dart';

class FavoriteBrand {
  final int brandId;
  final String label;
  final String productLabel;
  final String avatar;
  final int? groupDetailId;
  final int? groupSubdetailId;
  final bool available;

  const FavoriteBrand({
    required this.brandId,
    required this.label,
    this.productLabel = '',
    this.avatar = '',
    this.groupDetailId,
    this.groupSubdetailId,
    this.available = true,
  });

  factory FavoriteBrand.fromJson(Map m) {
    int? id(dynamic v) {
      final n = int.tryParse('${v ?? ''}');
      return (n == null || n <= 0) ? null : n;
    }

    final label = '${m['label'] ?? ''}'.trim();
    return FavoriteBrand(
      brandId: id(m['brand_id']) ?? 0,
      label: label.isNotEmpty ? label : '${m['name'] ?? ''}'.trim(),
      productLabel: '${m['product_label'] ?? ''}'.trim(),
      avatar: '${m['avatar'] ?? ''}'.trim(),
      groupDetailId: id(m['group_detail_id']),
      groupSubdetailId: id(m['group_subdetail_id']),
      available: m['available'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'brand_id': brandId,
        'label': label,
        'product_label': productLabel,
        'avatar': avatar,
        'group_detail_id': groupDetailId,
        'group_subdetail_id': groupSubdetailId,
        'available': available,
      };

  /// Can be opened in the app (its brand page is known).
  bool get canOpen => groupDetailId != null;
}

class FavoriteBrandsState {
  final List<FavoriteBrand> items;
  final bool supported;
  final bool loaded;
  const FavoriteBrandsState({
    this.items = const [],
    this.supported = true,
    this.loaded = false,
  });

  bool contains(int brandId) => items.any((e) => e.brandId == brandId);
}

/// Brands the user starred: a quick row on Home. Saved on the account and
/// cached on the device.
class FavoriteBrandsNotifier extends StateNotifier<FavoriteBrandsState> {
  FavoriteBrandsNotifier(this._ref) : super(const FavoriteBrandsState()) {
    _ref.listen<bool>(sessionProvider.select((s) => s.loggedIn), (prev, next) {
      if (next) {
        load();
      } else {
        state = const FavoriteBrandsState();
      }
    });
    if (_ref.read(sessionProvider).loggedIn) load();
  }

  final Ref _ref;
  static const _kCache = 'favorite_brands.cache';
  bool _loading = false;

  Future<void> _cache(List<FavoriteBrand> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _kCache, jsonEncode(items.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> load() async {
    if (_loading) return;
    _loading = true;
    try {
      if (!state.loaded) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final raw = prefs.getString(_kCache);
          if (raw != null && mounted) {
            final list = (jsonDecode(raw) as List)
                .whereType<Map>()
                .map(FavoriteBrand.fromJson)
                .toList();
            state = FavoriteBrandsState(items: list, loaded: true);
          }
        } catch (_) {}
      }
      final m = await ApiService.instance.getFavoriteBrands();
      final list = ((m['results'] as List?) ?? const [])
          .whereType<Map>()
          .map(FavoriteBrand.fromJson)
          .where((e) => e.brandId > 0)
          .toList();
      if (!mounted) return;
      state = FavoriteBrandsState(items: list, loaded: true);
      await _cache(list);
    } catch (e) {
      if (!mounted) return;
      final notFound =
          '$e'.contains('404') || '$e'.toLowerCase().contains('not found');
      state = FavoriteBrandsState(
        items: state.items,
        loaded: true,
        supported: state.supported && !notFound,
      );
    } finally {
      _loading = false;
    }
  }

  /// Stars / unstars at once; reverts and rethrows when the server refuses.
  Future<void> toggle(int brandId, {FavoriteBrand? hint}) async {
    final before = state.items;
    final on = state.contains(brandId);
    state = FavoriteBrandsState(
      items: on
          ? before.where((e) => e.brandId != brandId).toList()
          : [...before, hint ?? FavoriteBrand(brandId: brandId, label: '')],
      loaded: true,
      supported: state.supported,
    );
    try {
      if (on) {
        await ApiService.instance.deleteFavoriteBrand(brandId);
      } else {
        final m = await ApiService.instance.postFavoriteBrand(brandId);
        final row = FavoriteBrand.fromJson(m);
        if (mounted) {
          state = FavoriteBrandsState(
            items: [
              for (final e in state.items) e.brandId == brandId ? row : e
            ],
            loaded: true,
            supported: state.supported,
          );
        }
      }
      if (mounted) await _cache(state.items);
    } catch (_) {
      if (mounted) {
        state = FavoriteBrandsState(
            items: before, loaded: true, supported: state.supported);
      }
      rethrow;
    }
  }
}

final favoriteBrandsProvider =
    StateNotifierProvider<FavoriteBrandsNotifier, FavoriteBrandsState>(
        (ref) => FavoriteBrandsNotifier(ref));

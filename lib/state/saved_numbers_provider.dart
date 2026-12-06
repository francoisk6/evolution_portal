import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';
import 'session_provider.dart';

class SavedNumber {
  final int id;
  final String number;
  final String name;
  const SavedNumber({required this.id, required this.number, required this.name});

  factory SavedNumber.fromJson(Map m) => SavedNumber(
        id: int.tryParse('${m['id'] ?? 0}') ?? 0,
        number: '${m['number'] ?? ''}'.trim(),
        name: '${m['name'] ?? ''}'.trim(),
      );

  Map<String, dynamic> toJson() => {'id': id, 'number': number, 'name': name};

  /// "Ali (03123456)" or just the number.
  String get display => name.isEmpty ? number : '$name ($number)';
}

String normalizeNumber(String v) => v.replaceAll(RegExp(r'[\s\-().]'), '');

class SavedNumbersState {
  final List<SavedNumber> items;

  /// False on an older backend without the endpoint: the save buttons hide.
  final bool supported;
  final bool loaded;
  const SavedNumbersState({
    this.items = const [],
    this.supported = true,
    this.loaded = false,
  });

  SavedNumber? find(String number) {
    final n = normalizeNumber(number);
    if (n.isEmpty) return null;
    for (final s in items) {
      if (normalizeNumber(s.number) == n) return s;
    }
    return null;
  }
}

/// Receiver numbers the user saved with a name ("Ali - Alfa"). Kept on the
/// account (all devices) and cached on the device so suggestions show
/// offline and on the first frame.
class SavedNumbersNotifier extends StateNotifier<SavedNumbersState> {
  SavedNumbersNotifier(this._ref) : super(const SavedNumbersState()) {
    _ref.listen<bool>(sessionProvider.select((s) => s.loggedIn), (prev, next) {
      if (next) {
        load();
      } else {
        state = const SavedNumbersState();
      }
    });
    if (_ref.read(sessionProvider).loggedIn) load();
  }

  final Ref _ref;
  static const _kCache = 'saved_numbers.cache';
  bool _loading = false;

  Future<void> _cache(List<SavedNumber> items) async {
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
                .map(SavedNumber.fromJson)
                .toList();
            state = SavedNumbersState(items: list, loaded: true);
          }
        } catch (_) {}
      }
      final m = await ApiService.instance.getSavedNumbers();
      final list = ((m['results'] as List?) ?? const [])
          .whereType<Map>()
          .map(SavedNumber.fromJson)
          .where((e) => e.id > 0 && e.number.isNotEmpty)
          .toList();
      if (!mounted) return;
      state = SavedNumbersState(items: list, loaded: true);
      await _cache(list);
    } catch (e) {
      if (!mounted) return;
      final notFound = '$e'.contains('404') || '$e'.toLowerCase().contains('not found');
      state = SavedNumbersState(
        items: state.items,
        loaded: true,
        supported: state.supported && !notFound,
      );
    } finally {
      _loading = false;
    }
  }

  void _put(List<SavedNumber> items) {
    items.sort((a, b) {
      final c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return c != 0 ? c : a.number.compareTo(b.number);
    });
    state = SavedNumbersState(items: items, loaded: true, supported: state.supported);
    _cache(items);
  }

  /// Saves (or renames) a number. Throws with the server's reason.
  Future<SavedNumber> save(String number, String name) async {
    final m = await ApiService.instance
        .postSavedNumber(number: number.trim(), name: name.trim());
    final row = SavedNumber.fromJson(m);
    if (mounted) {
      _put([...state.items.where((e) => e.id != row.id), row]);
    }
    return row;
  }

  Future<void> update(int id, {String? number, String? name}) async {
    final m = await ApiService.instance
        .patchSavedNumber(id, number: number?.trim(), name: name?.trim());
    final row = SavedNumber.fromJson(m);
    if (mounted) {
      _put([...state.items.where((e) => e.id != id), row]);
    }
  }

  Future<void> remove(int id) async {
    await ApiService.instance.deleteSavedNumber(id);
    if (mounted) _put(state.items.where((e) => e.id != id).toList());
  }
}

final savedNumbersProvider =
    StateNotifierProvider<SavedNumbersNotifier, SavedNumbersState>(
        (ref) => SavedNumbersNotifier(ref));

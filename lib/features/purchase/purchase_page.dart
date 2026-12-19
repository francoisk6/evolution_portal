import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/online_purchase_order.dart';
import '../../routing/route_names.dart';
import '../../services/api_service.dart';
import '../../state/pending_orders_provider.dart';
import '../../state/current_balance_provider.dart';
import '../../state/currency_provider.dart';
import '../../state/online_brand_selection_provider.dart';
import '../../state/online_customer_info_provider.dart';
import '../../state/online_purchase_criteria_provider.dart';
import '../../state/nav_history_provider.dart';
import '../../state/page_refresh_provider.dart';
import '../../state/session_provider.dart';
import '../../state/purchase_prefill_provider.dart';
import '../../state/saved_numbers_provider.dart';
import '../../state/online_flow_state_provider.dart';
import '../../utils/contact_phone_picker.dart';
import '../../utils/money_format.dart';
import '../../utils/note_actions.dart';
import '../../utils/note_pretty.dart';
import '../../widgets/error_message.dart';
import '../../widgets/grid_scroll_container.dart';
import '../../widgets/page_nav.dart';
import '../../widgets/history_text_field.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/save_number_dialog.dart';
import '../../utils/notify.dart';
import '../../app/app_theme.dart';

class PurchasePage extends ConsumerStatefulWidget {
  const PurchasePage({super.key});

  @override
  ConsumerState<PurchasePage> createState() => _PurchasePageState();
}

class _PurchasePageState extends ConsumerState<PurchasePage> {
  final _pinCtl = TextEditingController();
  final _fullNameCtl = TextEditingController();
  final _dealerTotalCtl = TextEditingController();
  final _customerTotalCtl = TextEditingController();
  final _quantityCtl = TextEditingController();
  final FocusNode _qtyFocus = FocusNode();
  final _pageScrollController = ScrollController();

  Map<String, String>? _pendingParamValues;
  double? _pendingPageScrollOffset;

  // Used for instant re-pricing on quantity changes.
  // _unitNativeCost is derived from server total_native_cost / quantity.
  num? _unitNativeCost;
  double _profitPct = 0; // profit_percentage
  double _sellingProfitPct = 0; // selling_profit_percentage

  final Map<String, TextEditingController> _paramCtrls = {};

  OnlinePurchaseOrderData? _order;
  bool _loading = false;
  bool _posting = false;
  bool _lookupBusy = false;

  // "Validate" button (brands with validity_check). The result belongs to the
  // values fingerprinted in _validityKey; buying needs a successful check of
  // the CURRENT values, so editing a checked field clears it.
  bool _validityBusy = false;
  String? _validityKey;
  bool? _validityValid;
  // False when the provider answered but can't check this service's IDs
  // (e.g. "Name check not configured"): buying is allowed, shown in amber.
  bool _validityChecked = true;
  String? _validityMessage;

  // Sector cooldown (wait_for_same_purchase_in_seconds): the provider refuses
  // a second order for the same ID inside its window, so the server holds Buy
  // back until it has passed and the button counts down. The countdown belongs
  // to the values fingerprinted in _cooldownKey: other values unlock Buy.
  String? _cooldownKey;
  DateTime? _cooldownUntil;
  String? _cooldownProbedKey;
  Timer? _cooldownTicker;
  Timer? _cooldownDebounce;
  int _cooldownSeq = 0;

  String? _error;
  bool _showPriceDetails = true;

  // Quantity may be initially unknown. We send 0 to the preview endpoint,
  // allowing the backend to treat it as "use minimum/default".
  // This avoids an initial preview call with quantity=1 followed by a
  // corrective second call.
  int _quantity = 0;
  String? _activeCurrency; // code (LBP/USD)

  String _orderUuid = _uuidV4();
  int _reqSeq = 0;

  // Smaller, denser UI
  static const double _fsBase = 13;
  static const double _fsLabel = 12;
  static const double _fsHeader = 14;

  static const String _cableVisionSlaveRefillBrandName =
      'CABLE VISION SLAVE REFILL';
  static const String _slaveQuantityParamName =
      'SLAVE QUANTITY [1,2,3]';

  String get _selectionFlowKey {
    final sel = ref.read(onlineBrandSelectionProvider);
    if (sel == null) return '';
    return '${sel.subdetailId}|${sel.brandId}';
  }

  void _persistPurchaseFlow() {
    if (!mounted) return;
    final key = _selectionFlowKey;
    if (key.isEmpty) return;

    ref.read(onlineFlowProvider.notifier).savePurchase(
          OnlinePurchaseFlowState(
            selectionKey: key,
            pin: _pinCtl.text,
            fullName: _fullNameCtl.text,
            quantity: _quantity > 0 ? _quantity : 0,
            showPriceDetails: _showPriceDetails,
            params: {
              for (final entry in _paramCtrls.entries) entry.key: entry.value.text,
            },
            criteriaInfo: () {
              final criteria = _criteriaInfoFromProviders();
              return criteria == null ? null : Map<String, dynamic>.from(criteria);
            }(),
            pageScrollOffset: _pageScrollController.hasClients
                ? _pageScrollController.offset
                : (_pendingPageScrollOffset ?? 0),
            orderUuid: _orderUuid,
          ),
        );
  }

  void _restorePurchaseFlowIfAny() {
    final saved = ref.read(onlineFlowProvider).purchase;
    final key = _selectionFlowKey;
    if (saved == null || key.isEmpty || saved.selectionKey != key) return;

    if (saved.pin.isNotEmpty) _pinCtl.text = saved.pin;
    if (saved.fullName.isNotEmpty) _fullNameCtl.text = saved.fullName;
    if (saved.quantity > 0) {
      _quantity = saved.quantity;
      _quantityCtl.text = saved.quantity.toString();
    }
    // showDealerPrice already folds in the per-user flag, the end-user
    // collapse and the staff exemption.
    _showPriceDetails =
        saved.showPriceDetails && ref.read(sessionProvider).showDealerPrice;
    _pendingParamValues = Map<String, String>.from(saved.params);
    _pendingPageScrollOffset = saved.pageScrollOffset;
    // Restore the idempotency key so a page refresh reuses the same UUID.
    if (saved.orderUuid.isNotEmpty) _orderUuid = saved.orderUuid;
    // Only restore saved criteria if the brand page hasn't already set fresh criteria.
    // If the provider is non-null, the brand page just set updated options before navigating
    // here, and restoring the old saved criteria would cause stale prices.
    if (saved.criteriaInfo != null &&
        saved.criteriaInfo!.isNotEmpty &&
        ref.read(onlinePurchaseCriteriaProvider) == null) {
      final restoredCriteria = Map<String, dynamic>.from(saved.criteriaInfo!);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(onlinePurchaseCriteriaProvider.notifier).state = restoredCriteria;
      });
    }
  }

  void _restoreScrollPosition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pending = _pendingPageScrollOffset;
      if (pending == null || !_pageScrollController.hasClients) return;
      final max = _pageScrollController.position.maxScrollExtent;
      _pageScrollController.jumpTo(pending.clamp(0, max));
      _pendingPageScrollOffset = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _showPriceDetails = ref.read(sessionProvider).showDealerPrice;
    _restorePurchaseFlowIfAny();

    _pinCtl.addListener(_persistPurchaseFlow);
    _fullNameCtl.addListener(_persistPurchaseFlow);
    _quantityCtl.addListener(_persistPurchaseFlow);
    _quantityCtl.addListener(_onFormFieldChanged);
    _pageScrollController.addListener(_persistPurchaseFlow);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Prefer the server/session active currency (same one shown in the top chips)
      // so the purchase page does not default to LBP when USD is currently active.
      final serverActive = ref
          .read(currentBalanceProvider.notifier)
          .activeCurrency
          ?.trim()
          .toUpperCase();

      if (serverActive != null && serverActive.isNotEmpty) {
        // Keep legacy currencyProvider in sync (used by this page listeners).
        final cs = ref.read(currencyProvider);
        final idx = cs.all.indexWhere(
          (c) => c.code.trim().toUpperCase() == serverActive,
        );
        if (idx >= 0) {
          final desiredId = cs.all[idx].id;
          if (cs.selectedId != desiredId) {
            ref.read(currencyProvider.notifier).select(desiredId);
          }
        }
        _activeCurrency = serverActive;
      } else {
        _activeCurrency = _currencyCode(ref.read(currencyProvider));
      }
      _bootstrap();
      _restoreScrollPosition();
      _persistPurchaseFlow();
    });
  }

  @override
  void dispose() {
    _persistPurchaseFlow();
    _cooldownTicker?.cancel();
    _cooldownDebounce?.cancel();
    _pageScrollController.dispose();
    _qtyFocus.dispose();
    _pinCtl.dispose();
    _fullNameCtl.dispose();
    _dealerTotalCtl.dispose();
    _customerTotalCtl.dispose();
    _quantityCtl.dispose();
    for (final c in _paramCtrls.values) {
      c.dispose();
    }
    _paramCtrls.clear();
    super.dispose();
  }

  // ───────────────────── data helpers ─────────────────────

  static String _currencyCode(CurrencyState s) {
    final chosen = s.all.firstWhere(
      (c) => c.id == s.selectedId,
      orElse: () => s.all.isNotEmpty
          ? s.all.first
          : const Currency(id: 0, code: 'USD', symbol: r'$', available: 0),
    );
    return chosen.code.trim().toUpperCase();
  }

  Map<String, dynamic>? _criteriaInfoFromProviders() {
    // 1) Explicit criteria (e.g. CV flow)
    final explicit = ref.read(onlinePurchaseCriteriaProvider);
    if (explicit != null && explicit.isNotEmpty) {
      return _sanitizeCriteriaInfoIfNeeded(explicit);
    }

    // 2) Customer-info payload (Power Ogero / Moonet / etc.)
    final info = ref.read(onlineCustomerInfoProvider);
    final d = info?.response.data;
    if (d != null && d.isNotEmpty) return _sanitizeCriteriaInfoIfNeeded(d);

    return null;
  }

  /// Remove duplicated / legacy keys for CV criteria payloads.
  ///
  /// We only sanitize when the payload is explicitly identified as CV
  /// (method == "cv" or has CV-specific keys).
  Map<String, dynamic> _sanitizeCriteriaInfoIfNeeded(Map<String, dynamic> raw) {
    final method = _pickStr(raw['method']).toLowerCase();
    final looksCv = method == 'cv' ||
        raw.containsKey('cv_option_ids') ||
        raw.containsKey('cv_master') ||
        raw.containsKey('cv_quantity');

    if (!looksCv) return raw;

    final out = <String, dynamic>{};
    // Strict, non-duplicated CV schema.
    const keys = <String>[
      'has_info',
      'method',
      'full_name',
      'cv_master',
      'cv_quantity',
      'cv_option_ids',
      'cv_option_keys',
      'cv_option_labels',
      'receiver_number',
      'cv_slaves',
      'cv_slave_count',
    ];
    for (final k in keys) {
      if (raw.containsKey(k)) out[k] = raw[k];
    }

    // Normalize receiver_number from legacy aliases (without keeping duplicates).
    final receiver = _pickStr(out['receiver_number']).isNotEmpty
        ? _pickStr(out['receiver_number'])
        : (_pickStr(raw['cv_receiver_number']).isNotEmpty
            ? _pickStr(raw['cv_receiver_number'])
            : _pickStr(raw['reciever_number']));
    if (receiver.isNotEmpty) {
      out['receiver_number'] = receiver;
      // If cv_master is missing, set it to receiver_number (common CV convention).
      if (_pickStr(out['cv_master']).isEmpty) {
        out['cv_master'] = receiver;
      }
    }

    // Ensure flags.
    out['has_info'] = true;
    out['method'] = 'cv';
    return out;
  }

  static String _pickStr(dynamic v) {
    if (v == null) return '';
    final s = v.toString().trim();
    if (s.isEmpty || s == 'null') return '';
    return s;
  }

  static bool _asBool(dynamic v) {
    if (v == null) return false;
    if (v is bool) return v;
    final s = v.toString().toLowerCase().trim();
    return s == 'true' || s == '1' || s == 'yes' || s == 'y';
  }

  static String _pipesToLines(String s) {
    final raw = s.trim();
    if (!raw.contains('|')) return raw;
    final parts = raw
        .split('|')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && e != 'null' && e != '-')
        .toList(growable: false);
    return parts.isEmpty ? raw : parts.join('\n');
  }

  int? _quantityFromCriteria(Map<String, dynamic>? c) {
    if (c == null) return null;
    // CV: cv_quantity
    // Generic: quantity/qty/qte (some flows may carry it in criteria_info)
    dynamic v = c['cv_quantity'];
    v ??= c['quantity'];
    v ??= c['Quantity'];
    v ??= c['qty'];
    v ??= c['qte'];
    if (v == null) return null;

    final n = int.tryParse(v.toString().trim());
    if (n == null || n <= 0) return null;
    return n;
  }

  String? _fullNameFromCriteria(Map<String, dynamic>? c) {
    if (c == null) return null;
    final s1 = _pickStr(c['full_name']);
    if (s1.isNotEmpty) return s1;
    final s2 = _pickStr(c['fullName']);
    return s2.isEmpty ? null : s2;
  }

  String? _fullNameFromParamsDefaults(Map<String, dynamic> d) {
    if (d.isEmpty) return null;
    final v = _pickStr(d['full_name']);
    return v.isEmpty ? null : v;
  }

  int? _quantityFromParamsDefaults(
      Map<String, dynamic> d, OnlinePurchaseOrderData data) {
    if (d.isEmpty) return null;
    dynamic v = d['quantity'];
    v ??= d['Quantity'];
    if (v == null) return null;

    final s = v.toString().trim();
    if (s.isEmpty || s == 'null') return null;

    final n = int.tryParse(s);
    if (n == null || n <= 0) return null;

    // If the API provides a list, only accept values that exist in that list.
    if (data.quantityValuesIsList) {
      final allowed = data.quantityValues
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty && e != 'null')
          .toSet();
      return allowed.contains(n.toString()) ? n : null;
    }

    final minQ = _minQ(data);
    final maxQ = _maxQ(data);
    return n.clamp(minQ, maxQ);
  }

  bool _isCableVisionSlaveRefillBrand(OnlinePurchaseOrderData data) {
    return data.brand.name.trim().toUpperCase() ==
        _cableVisionSlaveRefillBrandName;
  }

  bool _isSlaveQuantityParam(String paramName) {
    return paramName.trim().toUpperCase() == _slaveQuantityParamName;
  }

  String? _slaveQuantityParamKey(OnlinePurchaseOrderData data) {
    if (!_isCableVisionSlaveRefillBrand(data)) return null;

    for (final p in data.params) {
      if (_isSlaveQuantityParam(p)) return p;
    }
    for (final key in data.paramsDefaults.keys) {
      if (_isSlaveQuantityParam(key)) return key;
    }
    return null;
  }

  int _clampSlaveQuantity(dynamic rawValue) {
    final raw = rawValue?.toString().trim() ?? '';
    final parsed = int.tryParse(raw);
    final safe = parsed ?? 1;
    return safe.clamp(1, 3);
  }

  int _currentSlaveQuantity(OnlinePurchaseOrderData data) {
    final key = _slaveQuantityParamKey(data);
    if (key == null) return 1;

    final ctl = _paramCtrls[key];
    if (ctl != null && ctl.text.trim().isNotEmpty) {
      return _clampSlaveQuantity(ctl.text);
    }

    return _clampSlaveQuantity(data.paramsDefaults[key]);
  }

  int? _enteredQuantityFromInput(OnlinePurchaseOrderData data) {
    final raw = _quantityCtl.text.trim();
    if (raw.isNotEmpty) {
      final parsed = int.tryParse(raw);
      if (parsed == null || parsed < 1) return null;
      return _normalizeRequestedQty(
        data,
        parsed,
        fallbackQty: _quantity > 0 ? _quantity : data.quantity,
      );
    }

    if (_quantity > 0) {
      return _normalizeRequestedQty(
        data,
        _quantity,
        fallbackQty: data.quantity,
      );
    }

    if (data.quantity > 0) {
      return _normalizeRequestedQty(
        data,
        data.quantity,
        fallbackQty: data.quantity,
      );
    }

    return null;
  }

  int? _effectiveQuantityForDisplay(OnlinePurchaseOrderData data,
      {int? originalQtyOverride}) {
    final original = originalQtyOverride ?? _enteredQuantityFromInput(data);
    if (original == null || original < 1) return null;

    if (!_isCableVisionSlaveRefillBrand(data)) {
      return original;
    }

    return original * _currentSlaveQuantity(data);
  }

  int _quantityForDisplayedPricing(OnlinePurchaseOrderData data,
      {int? originalQtyOverride}) {
    final effective = _effectiveQuantityForDisplay(
      data,
      originalQtyOverride: originalQtyOverride,
    );
    if (effective != null && effective > 0) return effective;

    final fallbackOriginal = originalQtyOverride ??
        (_quantity > 0
            ? _normalizeRequestedQty(data, _quantity, fallbackQty: data.quantity)
            : (data.quantity > 0 ? data.quantity : _minQ(data)));

    if (_isCableVisionSlaveRefillBrand(data)) {
      return fallbackOriginal * _currentSlaveQuantity(data);
    }

    return fallbackOriginal;
  }

  String _effectiveQuantityText(OnlinePurchaseOrderData data) {
    final original = _enteredQuantityFromInput(data);
    final slaveQty = _currentSlaveQuantity(data);
    final effective = _effectiveQuantityForDisplay(data);

    if (original == null || original < 1 || effective == null || effective < 1) {
      return 'Effective quantity: enter quantity ≥ 1';
    }

    return 'Effective quantity: $original × $slaveQty = $effective';
  }

  String _effectiveQuantityCompactText(OnlinePurchaseOrderData data) {
    final original = _enteredQuantityFromInput(data);
    final slaveQty = _currentSlaveQuantity(data);
    final effective = _effectiveQuantityForDisplay(data);

    if (original == null || original < 1 || effective == null || effective < 1) {
      return '—';
    }

    if (slaveQty == 1) return effective.toString();
    return '$original × $slaveQty = $effective';
  }

  void _syncDisplayedPricingControllers(OnlinePurchaseOrderData data,
      {int? originalQtyOverride}) {
    _updateUnitPricingFromOrder(data);
    _applyPricingToControllers(
      data,
      _quantityForDisplayedPricing(
        data,
        originalQtyOverride: originalQtyOverride,
      ),
    );
  }

  void _refreshDisplayedPricing(OnlinePurchaseOrderData data,
      {int? originalQtyOverride}) {
    setState(() {
      _syncDisplayedPricingControllers(
        data,
        originalQtyOverride: originalQtyOverride,
      );
    });
  }

  bool _commitQuantityForSubmit(OnlinePurchaseOrderData data) {
    if (data.disableQuantity) return true;

    final raw = _quantityCtl.text.trim();
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 1) {
      _snack('Quantity must be at least 1.', error: true);
      return false;
    }

    final normalized = _normalizeRequestedQty(
      data,
      parsed,
      fallbackQty: data.quantity > 0 ? data.quantity : _minQ(data),
    );

    _quantity = normalized;
    final normalizedText = normalized.toString();
    if (_quantityCtl.text.trim() != normalizedText) {
      _quantityCtl.text = normalizedText;
    }

    _syncDisplayedPricingControllers(
      data,
      originalQtyOverride: normalized,
    );
    _persistPurchaseFlow();
    return true;
  }

  String _historyKeyForParam(String param) {
    final key = param
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    return key.isEmpty ? 'purchase.param.generic' : 'purchase.param.$key';
  }

  void _bootstrap() {
    // Pre-seed quantity/full name from criteria_info (notably CV pricing flow)
    // to avoid an initial order-preview request with quantity=1.
    final criteria = _criteriaInfoFromProviders();

    final qCrit = _quantityFromCriteria(criteria);
    if (_quantity <= 0) {
      if (qCrit != null && qCrit > 0) {
        _quantity = qCrit;
        final qs = qCrit.toString();
        if (_quantityCtl.text.trim() != qs) {
          _quantityCtl.text = qs;
        }
      } else {
        // Unknown quantity: keep it at 0 so the backend can use its minimum/default.
        _quantity = 0;
        if (_quantityCtl.text.trim().isNotEmpty) {
          _quantityCtl.clear();
        }
      }
    } else {
      final qs = _quantity.toString();
      if (_quantityCtl.text.trim() != qs) {
        _quantityCtl.text = qs;
      }
    }

    final fnCrit = _fullNameFromCriteria(criteria);
    if ((_fullNameCtl.text.trim().isEmpty) &&
        fnCrit != null &&
        fnCrit.trim().isNotEmpty) {
      _fullNameCtl.text = fnCrit.trim();
    }

    _loadOrder();
  }

  // ───────────────────── UI helpers ─────────────────────

  InputDecoration _dec({
    String? hint,
    required bool hasValue,
    bool requiredField = false,
    bool enabled = true,
    Widget? suffix,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: _fsLabel),
      isDense: true,
      border: const OutlineInputBorder(),
      filled: true,
      fillColor: !enabled
          ? AppColors.of(context).softSurface
          : (requiredField && !hasValue)
              ? AppColors.of(context).failedBg
              : AppColors.of(context).successBg,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      suffixIcon: suffix,
    );
  }

  static num? _parseNum(dynamic v) {
    if (v == null) return null;
    if (v is num) return v;
    final s = v.toString().trim();
    if (s.isEmpty || s == 'null') return null;
    return num.tryParse(s);
  }

  void _updateUnitPricingFromOrder(OnlinePurchaseOrderData d) {
    // Some flows (notably CV) may carry their effective quantity in criteria_info.
    // We prefer it for unit-cost derivation to avoid mismatches when the API returns
    // a different quantity field.
    int baseQty = d.quantity;
    final method = _pickStr(d.criteriaInfo['method']).toLowerCase();
    if (method == 'cv') {
      final v = d.criteriaInfo['cv_quantity'] ?? d.criteriaInfo['quantity'];
      final n = int.tryParse((v ?? '').toString().trim());
      if (n != null && n > 0) baseQty = n;
    }

    final qty = max(1, baseQty);
    final nativeTotal = _parseNum(d.totals.totalNativeCost) ?? 0;
    _unitNativeCost = nativeTotal / qty;
    _profitPct = d.profitPercentage;
    _sellingProfitPct = d.sellingProfitPercentage;
  }

  String _dealerTotalTextFor(OnlinePurchaseOrderData d, int qty) {
    final unit = _unitNativeCost ?? 0;
    final native = unit * max(1, qty);
    if (_profitPct > 0) {
      final dealer = native * (1 + (_profitPct / 100.0));
      return MoneyFormat.format(dealer, currencyCode: d.currency);
    }
    final fallback = _parseNum(d.totals.totalDealer);
    if (fallback != null) {
      final baseQty = max(1, d.quantity);
      final unitDealer = fallback / baseQty;
      return MoneyFormat.format(unitDealer * max(1, qty),
          currencyCode: d.currency);
    }
    return MoneyFormat.format(native, currencyCode: d.currency);
  }

  String _customerTotalTextFor(OnlinePurchaseOrderData d, int qty) {
    final unit = _unitNativeCost ?? 0;
    final native = unit * max(1, qty);
    if (_profitPct > 0 || _sellingProfitPct > 0) {
      final dealer = native * (1 + (_profitPct / 100.0));
      final customer = dealer * (1 + (_sellingProfitPct / 100.0));
      return MoneyFormat.format(customer, currencyCode: d.currency);
    }
    final fallback = _parseNum(d.totals.totalCustomer);
    if (fallback != null) {
      final baseQty = max(1, d.quantity);
      final unitCustomer = fallback / baseQty;
      return MoneyFormat.format(unitCustomer * max(1, qty),
          currencyCode: d.currency);
    }
    return MoneyFormat.format(native, currencyCode: d.currency);
  }

  void _applyPricingToControllers(OnlinePurchaseOrderData d, int qty) {
    _dealerTotalCtl.text = _dealerTotalTextFor(d, qty);
    _customerTotalCtl.text = _customerTotalTextFor(d, qty);
  }

  int _minQ(OnlinePurchaseOrderData d) => d.quantityMin > 0 ? d.quantityMin : 1;
  int _maxQ(OnlinePurchaseOrderData d) =>
      d.quantityMax > 0 ? d.quantityMax : 999999999;

  int _normalizeRequestedQty(OnlinePurchaseOrderData d, int requestedQty,
      {int? fallbackQty}) {
    // If the API provides a list of selectable quantities, we must stick to the list.
    if (d.quantityValuesIsList) {
      final items = d.quantityValues
          .map((e) => int.tryParse(e.toString().trim()))
          .whereType<int>()
          .toList(growable: false);
      if (items.isNotEmpty) {
        if (items.contains(requestedQty)) return requestedQty;
        if (fallbackQty != null && items.contains(fallbackQty)) {
          return fallbackQty;
        }
        if (d.quantityMin > 0 && items.contains(d.quantityMin)) {
          return d.quantityMin;
        }
        return items.first;
      }
      // List flag true, but list empty => fall back to clamping.
    }

    final minQ = _minQ(d);
    final maxQ = _maxQ(d);
    return requestedQty.clamp(minQ, maxQ);
  }

  void _applyQuantityClamped(OnlinePurchaseOrderData d, int newQty,
      {bool reload = true}) {
    final minQ = _minQ(d);
    final maxQ = _maxQ(d);
    final clamped = newQty.clamp(minQ, maxQ);

    // Always reflect clamped value in the controller.
    final s = clamped.toString();
    if (_quantityCtl.text.trim() != s) {
      _quantityCtl.text = s;
    }

    if (clamped == _quantity) {
      // Still re-apply prices (covers cases where profit pct arrives later).
      _syncDisplayedPricingControllers(d, originalQtyOverride: clamped);
      setState(() {});
      return;
    }

    setState(() {
      _quantity = clamped;
      _syncDisplayedPricingControllers(d, originalQtyOverride: clamped);
    });

    if (reload) {
      _loadOrder(quantityOverride: clamped);
    }
  }

  void _applyManualQuantityFromText(OnlinePurchaseOrderData d, String raw,
      {bool reload = true}) {
    final n = int.tryParse(raw.trim());
    if (n == null) {
      // Revert to last known good quantity.
      _applyQuantityClamped(d, _quantity, reload: reload);
      return;
    }
    _applyQuantityClamped(d, n, reload: reload);
  }

  Widget _topLabel(String label, Widget field) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: _fsLabel,
            fontWeight: FontWeight.w600,
            color: AppColors.of(context).muted,
          ),
        ),
        const SizedBox(height: 6),
        field,
      ],
    );
  }

  static String _prettyLabel(String raw) {
    var s = raw.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.isEmpty) return s;
    final parts = s.split(' ');
    final titled = parts.map((p) {
      final low = p.toLowerCase();
      if (low == 'id') return 'ID';
      if (p.isEmpty) return p;
      return p[0].toUpperCase() + p.substring(1);
    }).join(' ');
    return titled;
  }

  /// Label shown for a param: the admin's `params_descr` override verbatim
  /// when set, else the prettified param name. Only the label changes - the
  /// value is still stored and sent under the original [param] key.
  String _paramLabel(OnlinePurchaseOrderData data, String param) =>
      data.descrFor(param) ?? _prettyLabel(param);

  TextInputType _paramKeyboardType(String paramName) {
    final low = paramName.toLowerCase();
    if (low.contains('phone') ||
        low.contains('mobile') ||
        low.contains('account') ||
        ContactPhonePicker.looksLikePhoneHint(paramName)) {
      return TextInputType.phone;
    }
    return TextInputType.text;
  }

  static String _fmt(String raw, String currencyCode) {
    final s = raw.trim();
    final n = num.tryParse(s);
    if (n == null) return s;
    return MoneyFormat.format(n, currencyCode: currencyCode);
  }

  Future<String?> _promptPin({String? errorText}) async {
    // Keep last entered PIN in controller (session-only), but do not show it on the page.
    final ctl = _pinCtl;

    // IMPORTANT: inside the dialog callbacks, always pop using the dialog
    // context, then navigate using the page context (after the dialog closes).
    final pageCtx = context;
    final pageRouter = GoRouter.of(pageCtx);

    return showDialog<String>(
      context: pageCtx,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return AlertDialog(
          title: const Text('Enter PIN'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (errorText != null && errorText.trim().isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      errorText.trim(),
                      style: TextStyle(
                          color: Theme.of(dialogCtx).colorScheme.error),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: ctl,
                  autofocus: true,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(4),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'PIN',
                    hintText: '4 digits',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(dialogCtx).pop(null);
                // Navigate after the dialog is removed from the overlay.
                Future.microtask(() {
                  if (!mounted) return;
                  pageRouter.go(R.home);
                });
              },
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                final p = ctl.text.trim();
                if (p.length < 4) return; // keep dialog open
                Navigator.of(dialogCtx).pop(p);
              },
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  Future<bool> _confirmProceed({required OnlinePurchaseOrderData data}) async {
    final brandName = data.brand.cleanName.isNotEmpty
        ? data.brand.cleanName
        : data.brand.name;
    final originalQty = _enteredQuantityFromInput(data) ?? _quantity;
    final effectiveQty = _effectiveQuantityForDisplay(
      data,
      originalQtyOverride: originalQty,
    );
    final slaveQty = _currentSlaveQuantity(data);
    final currency =
        _activeCurrency ?? _currencyCode(ref.read(currencyProvider));
    final total = _customerTotalCtl.text.trim();

    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Confirm purchase'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(brandName),
                const SizedBox(height: 8),
                Text(
                  _isCableVisionSlaveRefillBrand(data)
                      ? 'Quantity: $originalQty × $slaveQty = ${effectiveQty ?? '—'}'
                      : 'Quantity: $originalQty',
                ),
                if (total.isNotEmpty) Text('Total: $total $currency'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Proceed'),
            ),
          ],
        );
      },
    );

    return ok == true;
  }

  void _snack(String msg, {bool error = false}) {
    final m = msg.trim();
    if (m.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: error ? Colors.red.shade700 : Colors.green.shade700,
        content: Text(m),
        duration: error ? kErrorSnackDuration : kSuccessSnackDuration,
        showCloseIcon: error,
        closeIconColor: Colors.white,
      ),
    );
  }

  bool _looksLikePinError(String msg) {
    final m = msg.trim().toLowerCase();
    if (m.isEmpty) return false;
    if (!m.contains('pin')) return false;

    for (final k in const [
      'invalid',
      'incorrect',
      'wrong',
      'required',
      'verify',
      'verification',
      'not match',
      'mismatch',
    ]) {
      if (m.contains(k)) return true;
    }

    // If the backend mentions PIN at all, treat it as a PIN-related error.
    return true;
  }

  // ───────────────────── order load / submit ─────────────────────

  void _syncParamControllers(OnlinePurchaseOrderData data) {
    // Remove controllers for params that no longer exist.
    final keep = data.params.toSet();
    final toRemove = _paramCtrls.keys.where((k) => !keep.contains(k)).toList();
    for (final k in toRemove) {
      _paramCtrls[k]?.dispose();
      _paramCtrls.remove(k);
    }

    // Add missing controllers and apply restored/server defaults (once).
    for (final p in data.params) {
      final existed = _paramCtrls.containsKey(p);
      final ctl = _paramCtrls.putIfAbsent(p, () => TextEditingController());
      if (!existed) {
        ctl.addListener(_persistPurchaseFlow);
        ctl.addListener(_onFormFieldChanged);
      }

      final restored = _pendingParamValues?[p];
      if (restored != null && restored.trim().isNotEmpty && ctl.text.trim().isEmpty) {
        ctl.text = restored;
      }

      final def = data.paramsDefaults[p];
      if (def != null && ctl.text.trim().isEmpty) {
        ctl.text = def.toString();
      }
    }

    _pendingParamValues = null;
    _applyPrefill(data);
  }

  /// "Buy again" / starred brand opened with a number: put it into the first
  /// input (and the name) once, only where the user has typed nothing.
  void _applyPrefill(OnlinePurchaseOrderData data) {
    final prefill = ref.read(purchasePrefillProvider);
    final sel = ref.read(onlineBrandSelectionProvider);
    if (prefill == null || sel == null) return;
    // Consumed either way: a prefill never follows the user to another brand.
    ref.read(purchasePrefillProvider.notifier).state = null;
    if (prefill.brandId != sel.brandId) return;
    if (data.params.isNotEmpty && prefill.number.isNotEmpty) {
      final ctl = _paramCtrls[data.params.first];
      if (ctl != null && ctl.text.trim().isEmpty) ctl.text = prefill.number;
    }
    if (prefill.name.isNotEmpty && _fullNameCtl.text.trim().isEmpty) {
      _fullNameCtl.text = prefill.name;
    }
  }

  Future<void> _loadOrder({int? quantityOverride}) async {
    final sel = ref.read(onlineBrandSelectionProvider);
    if (sel == null) {
      setState(() {
        _order = null;
        _error = 'No brand selected.';
        _loading = false;
      });
      return;
    }

    final currency =
        _activeCurrency ?? _currencyCode(ref.read(currencyProvider));
    final criteria = _criteriaInfoFromProviders();
    // Prefer CV quantity from criteria_info when present so we don't issue an
    // initial request with quantity=1 followed by a corrected request.
    final desiredQty =
        quantityOverride ?? _quantityFromCriteria(criteria) ?? _quantity;
    _quantity = desiredQty;

    final seq = ++_reqSeq;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final resp = await ApiService.instance.getOnlinePurchaseOrder(
        currency: currency,
        brandId: sel.brandId,
        groupSubdetailId: sel.subdetailId,
        quantity: desiredQty,
        criteriaInfo: criteria,
      );

      if (!mounted || seq != _reqSeq) return;

      final data = resp.data;
      if (data == null) {
        throw Exception(resp.error ?? resp.message);
      }

      final targetQty = (quantityOverride == null)
          ? (_quantity > 0
              ? _normalizeRequestedQty(
                  data,
                  _quantity,
                  fallbackQty: data.quantity,
                )
              : (_quantityFromParamsDefaults(data.paramsDefaults, data) ??
                  (data.quantityMin > 0 ? data.quantityMin : data.quantity)))
          : _normalizeRequestedQty(
              data,
              quantityOverride,
              fallbackQty: data.quantity,
            );

      setState(() {
        _order = data;
        _quantity = targetQty;
        _activeCurrency = data.currency.trim().toUpperCase().isEmpty
            ? currency
            : data.currency.trim().toUpperCase();
      });

      // Keep quantity field in sync (mainly for non-list quantities).
      final qStr = _quantity.toString();
      if (_quantityCtl.text != qStr) {
        _quantityCtl.text = qStr;
      }
      final fn = _fullNameFromParamsDefaults(data.paramsDefaults);
      if ((_fullNameCtl.text.trim().isEmpty) &&
          fn != null &&
          fn.trim().isNotEmpty) {
        _fullNameCtl.text = fn.trim();
      }

      _syncParamControllers(data);
      // Restored / prefilled / "Buy again" values: ask now, not on a keystroke.
      _scheduleCooldownProbe(force: true);

      // Pricing: derive unit cost + apply profit percentages.
      _syncDisplayedPricingControllers(data, originalQtyOverride: _quantity);
      _persistPurchaseFlow();

      // If our initial requested quantity differs from the quantity we decided to display
      // (params_defaults.quantity OR quantity_min), reload once so totals match.
      // IMPORTANT: when desiredQty is 0, it means "quantity unspecified" and we rely on
      // the backend to apply its minimum/default, so we must NOT issue a second request.
      if (quantityOverride == null &&
          desiredQty > 0 &&
          desiredQty != targetQty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _loadOrder(quantityOverride: targetQty);
        });
      }
    } catch (e) {
      if (!mounted || seq != _reqSeq) return;
      setState(() {
        _order = null;
        _error = e.toString();
      });
    } finally {
      if (mounted && seq == _reqSeq) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _submit({bool goHomeAfterSuccess = false}) async {
    if (_posting) return;
    if (_cooldownLeft > 0) return; // Buy shows the countdown

    // Superusers and staff may browse brands/prices but must not purchase.
    if (ref.read(sessionProvider).isAdmin) {
      _snack('Superusers and staff cannot perform brand purchases.',
          error: true);
      return;
    }

    final data = _order;
    final sel = ref.read(onlineBrandSelectionProvider);
    if (data == null || sel == null) return;

    if (!_commitQuantityForSubmit(data)) {
      return;
    }

    // Validate params
    final params = <String, String>{};
    for (final e in _paramCtrls.entries) {
      final v = e.value.text.trim();
      if (v.isEmpty) {
        _snack('Missing: ${e.key}', error: true);
        return;
      }
      params[e.key] = v;
    }

    if (!_validityPassed(data)) {
      _snack('Press Validate first.', error: true);
      return;
    }

    final currency =
        _activeCurrency ?? _currencyCode(ref.read(currencyProvider));
    final usePinOnOrder = ref.read(sessionProvider).usePinOnOrder;

    // If PIN is disabled for orders, show a confirmation dialog instead.
    if (!usePinOnOrder) {
      final ok = await _confirmProceed(data: data);
      if (!mounted) return;
      if (!ok) return;
    }

    // Build criteria payload.
    // IMPORTANT: Prefer the server-returned criteria_info from the order-preview.
    // This avoids sending duplicated legacy CV keys that may exist in the brand-page provider.
    final baseCrit = (data.criteriaInfo.isNotEmpty)
        ? Map<String, dynamic>.from(data.criteriaInfo)
        : (Map<String, dynamic>.from(_criteriaInfoFromProviders() ?? const {}));

    final crit = _sanitizeCriteriaInfoIfNeeded(baseCrit);

    // Ensure full_name is up to date (without introducing extra CV aliases).
    final fullName = _fullNameCtl.text.trim();
    if (fullName.isNotEmpty) {
      crit['full_name'] = fullName;
    }

    // CV flow: keep criteria consistent and non-duplicated.
    final method = _pickStr(crit['method']).toLowerCase();
    if (method == 'cv') {
      // Prefer receiver_number coming from the required params input.
      String? receiver;
      for (final e in params.entries) {
        final k = e.key.toLowerCase();
        if (k.contains('receiver')) {
          final v = e.value.trim();
          if (v.isNotEmpty) {
            receiver = v;
            break;
          }
        }
      }
      if (receiver != null) {
        crit['receiver_number'] = receiver;
        if (crit.containsKey('cv_master')) {
          crit['cv_master'] = receiver;
        }
      }

      if (crit.containsKey('cv_quantity')) {
        crit['cv_quantity'] = _quantity.toString();
      }

      // Re-sanitize to drop any accidental duplicates and enforce the strict CV schema.
      final sanitized = _sanitizeCriteriaInfoIfNeeded(crit);
      crit
        ..clear()
        ..addAll(sanitized);
    }

    setState(() => _posting = true);

    try {
      // Submit order. If PIN is enabled, allow retries when PIN verification fails.
      OnlinePurchasePostResponse resp;

      if (usePinOnOrder) {
        OnlinePurchasePostResponse? okResp;
        String? pinErr;

        for (var attempt = 0; attempt < 5; attempt++) {
          var p = _pinCtl.text.trim();
          if (p.length < 4) {
            if (attempt > 0) _pinCtl.clear();
            final entered = await _promptPin(errorText: pinErr);
            if (!mounted) return;
            if (entered == null) return;
            p = entered.trim();
          }

          if (p.length < 4) {
            pinErr = 'PIN must be 4 digits.';
            continue;
          }

          try {
            okResp = await ApiService.instance.postOnlinePurchaseOrder(
              orderUuid: _orderUuid,
              currency: currency,
              brandId: sel.brandId,
              groupSubdetailId: sel.subdetailId,
              quantity: _quantity,
              pin: p,
              clientname: '',
              params: params,
              criteriaInfo: crit.isEmpty ? null : crit,
            );
            break;
          } catch (e) {
            final msg = e.toString().replaceFirst('Exception: ', '').trim();
            if (_looksLikePinError(msg) && attempt < 4) {
              pinErr =
                  msg.isNotEmpty ? msg : 'Incorrect PIN. Please try again.';
              _pinCtl.clear();
              continue;
            }
            rethrow;
          }
        }

        if (okResp == null) {
          _snack('PIN verification failed.', error: true);
          return;
        }

        resp = okResp;
      } else {
        resp = await ApiService.instance.postOnlinePurchaseOrder(
          orderUuid: _orderUuid,
          currency: currency,
          brandId: sel.brandId,
          groupSubdetailId: sel.subdetailId,
          quantity: _quantity,
          pin: null,
          clientname: '',
          params: params,
          criteriaInfo: crit.isEmpty ? null : crit,
        );
      }

      // Still processing → follow it live (badge + toast when it settles).
      final placed = resp.transaction;
      if (placed != null) {
        ref.read(pendingOrdersProvider.notifier).track(
              placed.id,
              placed.status,
              label: placed.clientnumber,
              byEmail: data.brand.byEmail,
            );
      }

      // Refresh current-balance ASAP.
      await ref
          .read(currentBalanceProvider.notifier)
          .refreshBalances(force: true);

      if (!mounted) return;

      final next = AppColors.of(context).isV2
          ? await _showV2PurchaseResult(
              resp: resp,
              currency: currency,
              data: data,
              params: params,
            )
          : await _showPurchaseSubmittedDialog(
              resp: resp,
              currency: currency,
              data: data,
              goHomeAfterSuccess: goHomeAfterSuccess,
            );

      if (!mounted) return;
      if (next == _AfterPurchase.again) {
        // Same brand again: a fresh order key (the last one is spent), the PIN
        // asked again, fresh prices; the typed number and name stay so the
        // user can change or keep them.
        setState(() => _orderUuid = _uuidV4());
        _pinCtl.clear();
        _persistPurchaseFlow();
        _loadOrder();
        return;
      }
      if (goHomeAfterSuccess) {
        // Clear transient state so returning to Brands starts clean.
        ref.read(onlineFlowProvider.notifier).resetAll();
        ref.read(onlineBrandSelectionProvider.notifier).state = null;
        ref.read(onlinePurchaseCriteriaProvider.notifier).state = null;
        ref.read(onlineCustomerInfoProvider.notifier).state = null;
        context.go(R.home);
      }
    } catch (e) {
      if (!mounted) return;
      _startCooldownFromRefusal(e);
      _snack(e.toString(), error: true);
    } finally {
      if (mounted) {
        setState(() => _posting = false);
      }
    }
  }

  // ───────────────────── same-purchase cooldown ─────────────────────

  /// Brand + every entered param, or null while one is still empty (the
  /// server only matches complete inputs).
  String? _currentCooldownKey() {
    final data = _order;
    if (data == null || data.params.isEmpty) return null;
    final values = <String>[];
    for (final p in data.params) {
      final v = (_paramCtrls[p]?.text ?? '').trim();
      if (v.isEmpty) return null;
      values.add(v);
    }
    return '${data.brand.id}|${values.join('\u0001')}';
  }

  /// Seconds left before the CURRENT values may be bought again.
  int get _cooldownLeft {
    final until = _cooldownUntil;
    if (until == null || _cooldownKey == null) return 0;
    if (_cooldownKey != _currentCooldownKey()) return 0;
    final ms = until.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  String _cooldownText(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  void _startCooldown(String key, int seconds) {
    if (!mounted || seconds <= 0) return;
    _cooldownTicker?.cancel();
    setState(() {
      _cooldownKey = key;
      _cooldownUntil = DateTime.now().add(Duration(seconds: seconds));
    });
    _cooldownTicker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final until = _cooldownUntil;
      if (until == null || !DateTime.now().isBefore(until)) {
        t.cancel();
        _cooldownTicker = null;
        setState(() {
          _cooldownKey = null;
          _cooldownUntil = null;
          // Over: a later return to these values asks the server again.
          _cooldownProbedKey = null;
        });
        return;
      }
      setState(() {});
    });
  }

  /// The purchase POST was refused for the cooldown: count down from the
  /// server's figure. Only when the error is that response (lastEnvelope is
  /// the latest request's, which may not be this purchase).
  void _startCooldownFromRefusal(Object error) {
    final body = ApiService.instance.lastEnvelope?.body;
    final wait = ApiService.retryAfterSeconds(body);
    final message = (body?['message'] ?? '').toString().trim();
    final key = _currentCooldownKey();
    if (wait <= 0 || key == null || message.isEmpty) return;
    if (!error.toString().contains(message)) return;
    _cooldownProbedKey = key;
    _startCooldown(key, wait);
  }

  /// Ask the server, once per distinct set of values (debounced while
  /// typing), whether these values are still inside the sector's window.
  void _scheduleCooldownProbe({bool force = false}) {
    final key = _currentCooldownKey();
    if (key == null) {
      _cooldownDebounce?.cancel();
      return;
    }
    if (!force && key == _cooldownProbedKey) return;
    // Staff and superusers cannot buy: nothing to count down.
    if (ref.read(sessionProvider).isAdmin) return;
    _cooldownDebounce?.cancel();
    _cooldownDebounce = Timer(
      const Duration(milliseconds: 400),
      () => _probeCooldown(key),
    );
  }

  Future<void> _probeCooldown(String key) async {
    final data = _order;
    if (!mounted || data == null || key != _currentCooldownKey()) return;
    _cooldownProbedKey = key;
    final seq = ++_cooldownSeq;
    final params = <String, String>{
      for (final p in data.params) p: (_paramCtrls[p]?.text ?? '').trim(),
    };
    final left = await ApiService.instance.postOnlinePurchaseCooldown(
      brandId: data.brand.id,
      params: params,
    );
    if (!mounted || seq != _cooldownSeq || key != _currentCooldownKey()) {
      return;
    }
    if (left > 0) _startCooldown(key, left);
  }

  // Text colours follow the theme (were fixed greys).
  Color get _dialogFg => Theme.of(context).colorScheme.onSurface;
  Color get _dialogFgSoft => AppColors.of(context).muted;

  bool _dialogDataNotEmpty(dynamic v) {
    if (v == null) return false;
    if (v is String) {
      final s = v.trim();
      if (s.isEmpty) return false;
      if (s == '-' || s.toLowerCase() == 'null') return false;
      if (s == '{}' || s == '[]') return false;
      return true;
    }
    if (v is Map) return v.isNotEmpty;
    if (v is List) return v.isNotEmpty;
    return true;
  }

  Map<String, dynamic> _purchaseNoteForDisplay({
    required OnlinePurchaseTransaction tx,
    required OnlinePurchaseOrderData data,
  }) {
    if (tx.note.isEmpty) return const <String, dynamic>{};

    final note = <String, dynamic>{...tx.note};

    final brandName = _pickStr(note['Brand']).isNotEmpty
        ? _pickStr(note['Brand'])
        : (data.brand.cleanName.isNotEmpty
            ? data.brand.cleanName
            : data.brand.name);
    final quantity = _pickStr(note['Quantity']).isNotEmpty
        ? _pickStr(note['Quantity'])
        : _quantity.toString();

    note.remove('Brand');
    note.remove('brand');
    note.remove('Quantity');
    note.remove('quantity');

    final merged = <String, dynamic>{
      'Brand': brandName,
      'Quantity': quantity,
    };

    for (final entry in note.entries) {
      if (_dialogDataNotEmpty(entry.value)) {
        merged[entry.key] = entry.value;
      }
    }

    return merged;
  }

  Future<_AfterPurchase?> _showPurchaseSubmittedDialog({
    required OnlinePurchasePostResponse resp,
    required String currency,
    required OnlinePurchaseOrderData data,
    required bool goHomeAfterSuccess,
  }) async {
    final tx = resp.transaction;
    final clientName = _fullNameCtl.text.trim();
    final clientLabel = tx == null
        ? ''
        : (clientName.isNotEmpty && tx.clientnumber.isNotEmpty
            ? '$clientName (${tx.clientnumber})'
            : (clientName.isNotEmpty ? clientName : tx.clientnumber));
    final noteForDisplay = tx == null
        ? const <String, dynamic>{}
        : ensureNoteFields(
            _purchaseNoteForDisplay(tx: tx, data: data),
            status: tx.status,
            client: clientLabel,
            brand: data.brand.cleanName.isNotEmpty
                ? data.brand.cleanName
                : data.brand.name,
          );
    final noteText = prettyNote(noteForDisplay);

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        TextStyle labelStyle() => TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: _dialogFgSoft,
            );

        Widget kv(String k, String v) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 120, child: Text(k, style: labelStyle())),
                Expanded(
                  child: Text(
                    v,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _dialogFg,
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final content = SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Purchase submitted',
                      style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                            color: _dialogFg,
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                  ),
                  Text(
                    tx?.currency.isNotEmpty == true ? tx!.currency : currency,
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          color: _dialogFg,
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              kv('Message', resp.message),
              if (tx != null) ...[
                kv('Transaction ID', tx.id.toString()),
                kv('Status', tx.status),
                kv('Client #', tx.clientnumber),
                kv(
                    'Brand',
                    data.brand.cleanName.isNotEmpty
                        ? data.brand.cleanName
                        : data.brand.name),
                kv('Customer price',
                    '${_fmt(tx.customerPrice, currency)} $currency'),
              ],
              if (noteForDisplay.isNotEmpty) ...[
                const Divider(height: 24),
                Text(
                  'Note',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        color: _dialogFg,
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                      ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: buildPrettyNoteWidget(
                    noteForDisplay,
                    baseStyle: const TextStyle(fontSize: 12, height: 1.25),
                    keyStyle: TextStyle(
                      fontSize: 12,
                      height: 1.25,
                      fontWeight: FontWeight.w900,
                      color: AppColors.of(context).failed,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

        final mq = MediaQuery.of(ctx);
        final maxDialogWidth = mq.size.width < 600
            ? (mq.size.width - 24).clamp(280.0, 520.0)
            : 760.0;

        Widget actionsBar(BoxConstraints constraints) {
          final compact = constraints.maxWidth < 360;

          Widget actionBtn({
            required VoidCallback? onPressed,
            required IconData icon,
            required String label,
          }) {
            if (compact) {
              return IconButton(
                tooltip: label,
                onPressed: onPressed,
                icon: Icon(icon),
              );
            }

            return TextButton.icon(
              onPressed: onPressed,
              icon: Icon(icon),
              label: Text(label, style: const TextStyle(fontSize: 12)),
            );
          }

          return Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: compact ? 2 : 4,
            runSpacing: 4,
            children: [
              if (noteText.isNotEmpty)
                actionBtn(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: noteText));
                    if (!ctx.mounted) return;
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      const SnackBar(content: Text('Copied')),
                    );
                  },
                  icon: Icons.copy,
                  label: 'Copy',
                ),
              if (noteText.isNotEmpty)
                actionBtn(
                  onPressed: () async {
                    final ok = await shareText(
                      noteText,
                      title: tx == null
                          ? 'Purchase submitted'
                          : 'Transaction #${tx.id}',
                    );
                    if (!ctx.mounted) return;
                    if (!ok) {
                      await Clipboard.setData(ClipboardData(text: noteText));
                      if (!ctx.mounted) return;
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(
                          content: Text('Copied (share not available)'),
                        ),
                      );
                    }
                  },
                  icon: Icons.share,
                  label: 'Share',
                ),
              if (noteText.isNotEmpty)
                actionBtn(
                  onPressed: () async {
                    final ok = await printText(
                      tx == null
                          ? 'Purchase submitted'
                          : 'Transaction #${tx.id}',
                      noteText,
                    );
                    if (!ctx.mounted) return;
                    if (!ok) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(
                          content:
                              Text('Print is not available on this platform'),
                        ),
                      );
                    }
                  },
                  icon: Icons.print,
                  label: 'Print',
                ),
              if (!goHomeAfterSuccess)
                actionBtn(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    Future.microtask(() {
                      if (!mounted) return;
                      context.go(R.home);
                    });
                  },
                  icon: Icons.home_outlined,
                  label: 'Home',
                ),
              actionBtn(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: Icons.close,
                label: goHomeAfterSuccess ? 'OK' : 'Close',
              ),
            ],
          );
        }

        return Dialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: mq.size.width < 600 ? 12 : 28,
            vertical: mq.size.height < 700 ? 12 : 24,
          ),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: mq.size.width < 600 ? 280 : 520,
              maxWidth: maxDialogWidth,
              maxHeight: mq.size.height * 0.90,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(child: content),
                  const SizedBox(height: 12),
                  const Divider(height: 1),
                  const SizedBox(height: 8),
                  LayoutBuilder(
                    builder: (context, constraints) => actionsBar(constraints),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    return null;
  }

  /// V2 result screen after a purchase: a big status mark, the amount, the
  /// receiver and order number, the voucher/PIN note with Copy, Share and
  /// Print, "Save number", and two clear next steps: Buy again (same brand,
  /// stays here) or Done (Home). Processing orders keep updating on their
  /// own through the pending-orders tracker.
  Future<_AfterPurchase?> _showV2PurchaseResult({
    required OnlinePurchasePostResponse resp,
    required String currency,
    required OnlinePurchaseOrderData data,
    required Map<String, String> params,
  }) async {
    final tx = resp.transaction;
    final brandName =
        data.brand.cleanName.isNotEmpty ? data.brand.cleanName : data.brand.name;
    final clientName = _fullNameCtl.text.trim();
    final number = (tx?.clientnumber.trim().isNotEmpty == true)
        ? tx!.clientnumber.trim()
        : (params.values.isNotEmpty ? params.values.first.trim() : '');
    final clientLabel = clientName.isNotEmpty && number.isNotEmpty
        ? '$clientName ($number)'
        : (clientName.isNotEmpty ? clientName : number);
    final noteForDisplay = tx == null
        ? const <String, dynamic>{}
        : ensureNoteFields(
            _purchaseNoteForDisplay(tx: tx, data: data),
            status: tx.status,
            client: clientLabel,
            brand: brandName,
          );
    final noteText = prettyNote(noteForDisplay);
    final status = tx?.status ?? '';
    final ok = isSuccessStatus(status);
    final processing = tx == null || isInProgressStatus(status);
    final cur = (tx?.currency.isNotEmpty == true) ? tx!.currency : currency;

    return showDialog<_AfterPurchase>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        final ac = AppColors.of(ctx);
        final cs = Theme.of(ctx).colorScheme;
        final text = Theme.of(ctx).textTheme;
        final color = ok ? ac.success : (processing ? ac.pending : ac.failed);
        final icon = ok
            ? Icons.check_rounded
            : (processing ? Icons.schedule_rounded : Icons.close_rounded);
        final title = ok
            ? 'Order completed'
            : (processing ? 'Order placed' : 'Order not completed');
        final mq = MediaQuery.of(ctx);

        Widget info(String k, String v) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 92,
                    child: Text(k,
                        style: text.bodySmall?.copyWith(color: ac.muted)),
                  ),
                  Expanded(
                    child: SelectableText(v,
                        style: text.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            );

        void toast(String m) => ScaffoldMessenger.maybeOf(ctx)
            ?.showSnackBar(SnackBar(content: Text(m)));

        return Dialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: mq.size.width < 600 ? 12 : 28,
            vertical: mq.size.height < 700 ? 12 : 24,
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 520,
              maxHeight: mq.size.height * .92,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: .6, end: 1),
                            duration: const Duration(milliseconds: 380),
                            curve: Curves.easeOutBack,
                            builder: (_, v, child) =>
                                Transform.scale(scale: v, child: child),
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: color.withValues(alpha: .14),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(icon, color: color, size: 34),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(title,
                            textAlign: TextAlign.center,
                            style: text.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800)),
                        if (resp.message.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(resp.message.trim(),
                              textAlign: TextAlign.center,
                              style: text.bodySmall?.copyWith(color: ac.muted)),
                        ],
                        if (processing) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Its status updates here and in Activity by itself.',
                            textAlign: TextAlign.center,
                            style: text.bodySmall?.copyWith(color: ac.muted),
                          ),
                        ],
                        if (tx != null) ...[
                          const SizedBox(height: 14),
                          Text(
                            '$cur ${_fmt(tx.customerPrice, cur)}',
                            textAlign: TextAlign.center,
                            style: text.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                          decoration: BoxDecoration(
                            color: ac.softSurface,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            children: [
                              info('Brand', brandName),
                              if (number.isNotEmpty) info('Number', clientLabel),
                              if (tx != null) info('Order', '#${tx.id}'),
                              if (status.isNotEmpty) info('Status', status),
                            ],
                          ),
                        ),
                        if (noteForDisplay.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                            decoration: BoxDecoration(
                              border: Border.all(color: ac.border),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: buildPrettyNoteWidget(
                                    noteForDisplay,
                                    baseStyle: const TextStyle(
                                        fontSize: 12.5, height: 1.3),
                                    keyStyle: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.3,
                                      fontWeight: FontWeight.w800,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Copy',
                                  icon: const Icon(Icons.copy_rounded, size: 20),
                                  onPressed: () async {
                                    await Clipboard.setData(
                                        ClipboardData(text: noteText));
                                    toast('Copied');
                                  },
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 4,
                          children: [
                            if (noteText.isNotEmpty)
                              TextButton.icon(
                                onPressed: () async {
                                  final shared = await shareText(noteText,
                                      title: tx == null
                                          ? 'Purchase'
                                          : 'Transaction #${tx.id}');
                                  if (!shared) {
                                    await Clipboard.setData(
                                        ClipboardData(text: noteText));
                                    toast('Copied (share not available)');
                                  }
                                },
                                icon: const Icon(Icons.share_outlined, size: 18),
                                label: const Text('Share'),
                              ),
                            if (noteText.isNotEmpty)
                              TextButton.icon(
                                onPressed: () async {
                                  final printed = await printText(
                                      tx == null
                                          ? 'Purchase'
                                          : 'Transaction #${tx.id}',
                                      noteText);
                                  if (!printed) {
                                    toast('Print is not available here');
                                  }
                                },
                                icon: const Icon(Icons.print_outlined, size: 18),
                                label: const Text('Print'),
                              ),
                            if (number.isNotEmpty &&
                                ref.read(savedNumbersProvider).supported)
                              Consumer(builder: (cctx, cref, _) {
                                final saved =
                                    cref.watch(savedNumbersProvider).find(number);
                                return TextButton.icon(
                                  onPressed: () => showSaveNumberDialog(
                                      cctx, cref,
                                      number: number, name: clientName),
                                  icon: Icon(
                                      saved == null
                                          ? Icons.bookmark_add_outlined
                                          : Icons.bookmark_rounded,
                                      size: 18),
                                  label: Text(saved == null
                                      ? 'Save number'
                                      : 'Saved as ${saved.name.isEmpty ? number : saved.name}'),
                                );
                              }),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 6, 22, 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () =>
                              Navigator.pop(ctx, _AfterPurchase.again),
                          icon: const Icon(Icons.replay_rounded, size: 18),
                          label: const Text('Buy again'),
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(46)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: () =>
                              Navigator.pop(ctx, _AfterPurchase.done),
                          style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(46)),
                          child: const Text('Done'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _uuidV4() {
    final r = Random.secure();
    int nextInt(int max) => r.nextInt(max);
    String hex(int v, int width) => v.toRadixString(16).padLeft(width, '0');

    final bytes = List<int>.generate(16, (_) => nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;

    return '${hex(bytes[0], 2)}${hex(bytes[1], 2)}${hex(bytes[2], 2)}${hex(bytes[3], 2)}-'
        '${hex(bytes[4], 2)}${hex(bytes[5], 2)}-'
        '${hex(bytes[6], 2)}${hex(bytes[7], 2)}-'
        '${hex(bytes[8], 2)}${hex(bytes[9], 2)}-'
        '${hex(bytes[10], 2)}${hex(bytes[11], 2)}${hex(bytes[12], 2)}${hex(bytes[13], 2)}${hex(bytes[14], 2)}${hex(bytes[15], 2)}';
  }

  // ───────────────────── dictionary lookup ─────────────────────

  static String _pickClientName(Map<String, dynamic> row) {
    for (final entry in row.entries) {
      if (entry.key.toLowerCase() == 'clientname') {
        return (entry.value ?? '').toString().trim();
      }
    }
    return '';
  }

  Future<void> _showLookupDialog({
    required OnlinePurchaseOrderData data,
    required String dataKey,
    TextEditingController? targetCtrl,
  }) async {
    if (_lookupBusy) return;
    setState(() => _lookupBusy = true);

    List<Map<String, dynamic>>? results;
    String? fetchError;

    try {
      final username = ref.read(sessionProvider).username;
      results = await ApiService.instance.getProductDictionaryLookup(
        user: username,
        product: data.brand.product,
        dataKey: dataKey,
      );
    } catch (e) {
      fetchError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      if (mounted) setState(() => _lookupBusy = false);
    }

    if (!mounted) return;

    if (fetchError != null) {
      _snack(fetchError, error: true);
      return;
    }

    if (results == null || results.isEmpty) {
      _snack('No results found.');
      return;
    }

    final showValueCol = dataKey != 'clientname' &&
        results.any((r) => (r[dataKey]?.toString() ?? '').isNotEmpty);

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Select client',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showValueCol)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text('Name',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.of(context).muted)),
                        ),
                        Text(_paramLabel(data, dataKey),
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.of(context).muted)),
                      ],
                    ),
                  ),
                const Divider(height: 1),
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: results!.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final row = results![i];
                    final clientname = _pickClientName(row);
                    final value = showValueCol
                        ? (row[dataKey] ?? '').toString()
                        : '';
                    return ListTile(
                      dense: true,
                      title: Text(clientname,
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                      trailing: (showValueCol && value.isNotEmpty)
                          ? Text(value,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.of(context).muted))
                          : null,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        if (clientname.isNotEmpty) {
                          _fullNameCtl.text = clientname;
                        }
                        if (value.isNotEmpty && targetCtrl != null) {
                          targetCtrl.text = value;
                        }
                        setState(() {});
                        _persistPurchaseFlow();
                      },
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  // ───────────────────── validity check ─────────────────────

  String _validityFingerprint(OnlinePurchaseOrderData data) =>
      '${data.brand.id}|${data.validityParams.map((p) => (_paramCtrls[p]?.text ?? '').trim()).join('|')}';

  /// Whether Buy may proceed. No check, or a non-blocking check (backend
  /// `validity_blocking: false`, Validate is optional): always. Blocking:
  /// only once the current values passed a check.
  bool _validityPassed(OnlinePurchaseOrderData data) {
    if (!data.validityCheck || !data.validityBlocking) return true;
    return _validityOk(data);
  }

  /// The current values got a valid (green or amber) answer.
  bool _validityOk(OnlinePurchaseOrderData data) =>
      _validityValid == true && _validityKey == _validityFingerprint(data);

  void _clearValidityIfStale(OnlinePurchaseOrderData data) {
    if (_validityKey == null) return;
    if (_validityKey == _validityFingerprint(data)) return;
    _validityKey = null;
    _validityValid = null;
    _validityChecked = true;
    _validityMessage = null;
  }

  Future<void> _runValidityCheck(OnlinePurchaseOrderData data) async {
    if (_validityBusy) return;
    final params = <String, String>{};
    for (final p in data.validityParams) {
      final v = (_paramCtrls[p]?.text ?? '').trim();
      if (v.isEmpty) {
        _snack('Missing: ${_paramLabel(data, p)}', error: true);
        return;
      }
      params[p] = v;
    }

    final key = _validityFingerprint(data);
    setState(() {
      _validityBusy = true;
      _validityKey = key;
      _validityValid = null;
      _validityChecked = true;
      _validityMessage = null;
    });
    try {
      final body = await ApiService.instance.postOnlinePurchaseValidityCheck(
        brandId: data.brand.id,
        params: params,
      );
      // The dealer edited the field while we were waiting: drop the answer.
      if (!mounted || _validityKey != key) return;
      final d = body['data'] is Map ? body['data'] as Map : const {};
      final valid = body['success'] == true && d['valid'] == true;
      // Older backends send no `checked`: treat their answer as a real check.
      final checked = d['checked'] != false;
      var msg = (body['message'] ?? '').toString().trim();
      if (msg.isEmpty) msg = valid ? 'Valid' : 'Not valid';
      setState(() {
        _validityValid = valid;
        _validityChecked = checked;
        _validityMessage = msg;
      });
    } catch (e) {
      if (!mounted || _validityKey != key) return;
      setState(() {
        _validityValid = false;
        _validityMessage = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) setState(() => _validityBusy = false);
    }
  }

  /// The first validity param's field with the Validate button on its right
  /// and the result (or a reminder) underneath.
  Widget _withValidity(OnlinePurchaseOrderData data, Widget field) {
    // A red result keeps the button enabled so the dealer can re-check.
    final passed = _validityOk(data);
    final hasResult = _validityMessage != null &&
        _validityKey == _validityFingerprint(data);

    Widget status;
    if (hasResult) {
      final ok = _validityValid == true;
      // Amber: the provider answered but can't check IDs for this service.
      final unchecked = ok && !_validityChecked;
      final color = unchecked
          ? AppColors.of(context).pending
          : (ok ? AppColors.of(context).success : AppColors.of(context).failed);
      final icon = unchecked
          ? Icons.info_outline
          : (ok ? Icons.check_circle : Icons.error_outline);
      status = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              _validityMessage!,
              style: TextStyle(fontSize: _fsLabel, color: color),
            ),
          ),
        ],
      );
    } else {
      status = Text(
        data.validityBlocking
            ? 'Press Validate before buying.'
            : 'Optional: press Validate to check the ID.',
        style: TextStyle(fontSize: _fsLabel, color: AppColors.of(context).muted),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: field),
            const SizedBox(width: 8),
            SizedBox(
              height: 40,
              child: OutlinedButton(
                onPressed: _validityBusy || passed
                    ? null
                    : () => _runValidityCheck(data),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  visualDensity: VisualDensity.compact,
                ),
                child: _validityBusy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 1.5),
                      )
                    : Text(
                        passed
                            ? (_validityChecked ? 'Validated' : 'Checked')
                            : 'Validate',
                        style: const TextStyle(fontSize: _fsBase)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        status,
      ],
    );
  }

  Widget _lookupSuffixBtn({
    required OnlinePurchaseOrderData data,
    required String dataKey,
    TextEditingController? targetCtrl,
  }) {
    return IconButton(
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(),
      tooltip: 'Lookup',
      icon: _lookupBusy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            )
          : Icon(Icons.search, size: 18, color: AppColors.of(context).muted),
      onPressed: _lookupBusy
          ? null
          : () => _showLookupDialog(
                data: data,
                dataKey: dataKey,
                targetCtrl: targetCtrl,
              ),
    );
  }

  // ───────────────────── build ─────────────────────

  /// Brand label shown on the purchase page.
  ///
  /// Normal users see the clean brand name. Superusers and staff see the
  /// alternate name (`name_alt`), which carries the internal "*xx" marker
  /// stripped from the clean name. Falls back to the clean name when
  /// `name_alt` is empty.
  String _brandLabel(OnlinePurchaseOrderData data) {
    final clean = data.brand.cleanName.isNotEmpty
        ? data.brand.cleanName
        : data.brand.name;

    // isAdmin is staff-or-superuser, the same audience the view-only banner
    // on this page addresses.
    if (!ref.read(sessionProvider).isAdmin) return clean;

    final alt = data.brand.nameAlt.trim();
    return alt.isNotEmpty ? alt : clean;
  }

  @override
  Widget build(BuildContext context) {
    // Riverpod: ref.listen must be inside build (not initState).
    ref.listen<int>(pageRefreshPulseProvider, (prev, next) {
      if (prev == next) return;
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent != true) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _loadOrder();
      });
    });

    ref.listen<CurrencyState>(currencyProvider, (prev, next) {
      final code = _currencyCode(next);
      if (_activeCurrency == null) {
        _activeCurrency = code;
        return;
      }
      if (_activeCurrency == code) return;

      _activeCurrency = code;
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent != true) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _loadOrder();
      });
    });

    final data = _order;

    // Superusers and staff may browse brands/prices but cannot purchase.
    final purchaseDenied = ref.watch(sessionProvider).isAdmin;
    final nextEnabled = !_posting &&
        !_loading &&
        _order != null &&
        !purchaseDenied &&
        _missingField(_order!) == null &&
        _validityPassed(_order!) &&
        _cooldownLeft == 0;
    final cooldownLeft = _cooldownLeft;

    // Prefer returning to the exact previous location (brands tab + query params)
    // rather than a hard-coded route that may require path params.
    final backTarget = ref.watch(navHistoryProvider).previous ?? R.home;

    return PageNav(
        config: PageNavConfig(
          onBack: () => context.go(backTarget),
          // V2 buys from its own "Buy now" button; V1 has no other button.
          showNext: !AppColors.of(context).isV2,
          nextEnabled: nextEnabled,
          nextLabel:
              cooldownLeft > 0 ? 'Wait ${_cooldownText(cooldownLeft)}' : 'Buy',
          onNext: nextEnabled ? () => _submit(goHomeAfterSuccess: true) : null,
        ),
        child: GridScrollContainer(
          controller: _pageScrollController,
          child: LayoutBuilder(
            builder: (context, c) {
              final isMobile = c.maxWidth < 720;
              if (AppColors.of(context).isV2) {
                return Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1020),
                    child: _v2Body(data,
                        isMobile: isMobile, purchaseDenied: purchaseDenied),
                  ),
                );
              }
              final body = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_loading) ...[
                    const Center(child: CircularProgressIndicator()),
                  ] else if (_error != null) ...[
                    ErrorMessage(message: _error!),
                  ] else if (data == null) ...[
                    const Center(child: Text('No order data.')),
                  ] else ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              _brandLabel(data),
                              style: const TextStyle(
                                fontSize: _fsHeader,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (purchaseDenied) ...[
                              const SizedBox(height: 6),
                              Text(
                                'View only — superusers and staff cannot '
                                'perform brand purchases.',
                                style: TextStyle(
                                  fontSize: _fsLabel,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.of(context).pending,
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            _accountDetailsBlock(data),
                            const SizedBox(height: 10),
                            _buildPurchaseInputs(data, isMobile: isMobile),
                            if (data.cvNoteJson.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                data.cvNoteJson.toString(),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              );

              if (isMobile) return body;
              return Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: body,
                ),
              );
            },
          ),
        ));
  }

  Widget _buildPurchaseInputs(OnlinePurchaseOrderData data,
      {required bool isMobile}) {
    final leftChildren = <Widget>[];

    // Full name at the top
    final lookupDataKey =
        data.params.isNotEmpty ? data.params.first : 'clientname';
    final lookupTargetCtrl =
        data.params.isNotEmpty ? _paramCtrls[data.params.first] : null;
    leftChildren.add(
      _topLabel(
        'Full name',
        HistoryTextField(
          historyKey: 'purchase.full_name',
          controller: _fullNameCtl,
          textInputAction: TextInputAction.next,
          style: const TextStyle(fontSize: _fsBase),
          decoration: _dec(
            hint: 'Customer name',
            hasValue: _fullNameCtl.text.trim().isNotEmpty,
            suffix: _lookupSuffixBtn(
              data: data,
              dataKey: lookupDataKey,
              targetCtrl: lookupTargetCtrl,
            ),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
    );

    // Params (account number / phone number, etc.)
    if (data.params.isNotEmpty) {
      for (final p in data.params) {
        final ctl = _paramCtrls.putIfAbsent(p, () {
          final c = TextEditingController();
          c.addListener(_persistPurchaseFlow);
          c.addListener(_onFormFieldChanged);
          return c;
        });
        final validityField = data.validityCheck &&
            data.validityParams.isNotEmpty &&
            data.validityParams.first == p;
        final paramField = HistoryTextField(
          historyKey: _historyKeyForParam(p),
          controller: ctl,
          textInputAction: TextInputAction.next,
          keyboardType: _paramKeyboardType(data.descrFor(p) ?? p),
          style: const TextStyle(fontSize: _fsBase),
          decoration: _dec(
            hint: _paramLabel(data, p),
            hasValue: ctl.text.trim().isNotEmpty,
            requiredField: true,
            suffix: _lookupSuffixBtn(
              data: data,
              dataKey: p,
              targetCtrl: ctl,
            ),
          ),
          onChanged: (_) {
            if (data.validityParams.contains(p)) {
              _clearValidityIfStale(data);
            }
            if (_isCableVisionSlaveRefillBrand(data) &&
                _isSlaveQuantityParam(p)) {
              _refreshDisplayedPricing(data);
              return;
            }
            setState(() {});
          },
        );
        leftChildren.add(const SizedBox(height: 10));
        leftChildren.add(
          _topLabel(
            _paramLabel(data, p),
            validityField ? _withValidity(data, paramField) : paramField,
          ),
        );
      }
    }

    // Quantity
    leftChildren.add(const SizedBox(height: 10));
    leftChildren.add(
      _topLabel(
        'Quantity',
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _quantityWidget(data),
            const SizedBox(height: 4),
            Text(
              'Min: ${data.quantityMin}   Max: ${data.quantityMax}',
              style: TextStyle(
                fontSize: 11,
                color: AppColors.of(context).muted,
              ),
            ),
            if (_isCableVisionSlaveRefillBrand(data)) ...[
              const SizedBox(height: 4),
              Text(
                _effectiveQuantityText(data),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.of(context).muted,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final left = Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: leftChildren,
        ),
      ),
    );

    final right = Align(
      alignment: Alignment.topRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: AppColors.of(context).isV2 ? 360 : 320),
        child: AppColors.of(context).isV2
            ? _v2Summary(data)
            : _priceSummaryCard(data),
      ),
    );

    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          left,
          const SizedBox(height: 12),
          right,
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(flex: 5, child: left),
        const SizedBox(width: 16),
        Flexible(flex: 3, child: right),
      ],
    );
  }

  // ───────────────────────────── V2 layout ─────────────────────────────
  // Same fields, checks and submit as V1; only the presentation differs.

  bool get _canBuy =>
      !_posting &&
      !_loading &&
      _order != null &&
      !ref.read(sessionProvider).isAdmin &&
      _missingField(_order!) == null &&
      _validityPassed(_order!) &&
      _cooldownLeft == 0;

  /// First thing still needed before buying (a required field's label or
  /// the quantity), or null when the form is complete. Same checks _submit
  /// makes, so Buy stays disabled instead of failing with "Missing: ...".
  String? _missingField(OnlinePurchaseOrderData data) {
    for (final p in data.params) {
      if ((_paramCtrls[p]?.text ?? '').trim().isEmpty) {
        return _paramLabel(data, p);
      }
    }
    if (!data.disableQuantity) {
      final q = int.tryParse(_quantityCtl.text.trim());
      if (q == null || q < 1) return 'Quantity';
    }
    return null;
  }

  // Redraw Buy only when the form flips between complete and incomplete,
  // not on every keystroke.
  bool? _formComplete;
  void _onFormFieldChanged() {
    // Some fields are filled in from code while building (_quantityWidget):
    // setState there would throw, so wait for the frame to finish.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _onFormFieldChanged());
      return;
    }
    final data = _order;
    if (data == null || !mounted) return;
    _scheduleCooldownProbe();
    final complete = _missingField(data) == null;
    if (complete != _formComplete) {
      setState(() => _formComplete = complete);
    } else if (_cooldownTicker != null) {
      // Editing the ID away from a counting-down one unlocks Buy at once.
      setState(() {});
    }
  }

  Widget _v2Body(OnlinePurchaseOrderData? data,
      {required bool isMobile, required bool purchaseDenied}) {
    final ac = AppColors.of(context);
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final pad = EdgeInsets.all(ac.gap(16));

    if (data == null) {
      if (_loading) {
        return SkeletonPulse(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: const [
                SkeletonBox(height: 76, radius: 20),
                SizedBox(height: 12),
                SkeletonBox(height: 46, radius: 12),
                SizedBox(height: 10),
                SkeletonBox(height: 46, radius: 12),
                SizedBox(height: 10),
                SkeletonBox(height: 46, radius: 12),
                SizedBox(height: 16),
                SkeletonBox(height: 120, radius: 20),
              ],
            ),
          ),
        );
      }
      if (_error != null) {
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              ErrorMessage(message: _error!),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _loadOrder,
                icon: const Icon(Icons.refresh),
                label: const Text('Try again'),
              ),
            ],
          ),
        );
      }
      return const Padding(
        padding: EdgeInsets.only(top: 40),
        child: Center(child: Text('No order data.')),
      );
    }

    final brand = _brandLabel(data);
    // The sector is our provider: superusers only.
    final showSector = ref.watch(sessionProvider).isSuperuser;
    final sub = [data.brand.product, if (showSector) data.brand.sector]
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && e.toLowerCase() != brand.toLowerCase())
        .join(' · ');
    final initials = brand.trim().isEmpty
        ? '?'
        : brand.trim().characters.first.toUpperCase();
    final details = _accountDetailsBlock(data);

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Thin bar while prices refresh (quantity change, currency switch)
          // instead of blanking the form.
          SizedBox(
            height: 3,
            child: _loading
                ? const LinearProgressIndicator(minHeight: 3)
                : const SizedBox.shrink(),
          ),
          const SizedBox(height: 6),
          Container(
            padding: pad,
            decoration: BoxDecoration(
              color: ac.softSurface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.primary.withValues(alpha: .16)),
            ),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(initials,
                      style: text.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800, color: cs.primary)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(brand,
                          style: text.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800)),
                      if (sub.isNotEmpty)
                        Text(sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(color: ac.muted)),
                      if (purchaseDenied)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'View only — superusers and staff cannot buy.',
                            style: text.bodySmall?.copyWith(
                                color: ac.pending, fontWeight: FontWeight.w600),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (details is! SizedBox) ...[details, const SizedBox(height: 12)],
          Container(
            padding: pad,
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: ac.border),
            ),
            child: _buildPurchaseInputs(data, isMobile: isMobile),
          ),
          if (data.cvNoteJson.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(data.cvNoteJson.toString(),
                style: text.bodySmall?.copyWith(color: ac.muted)),
          ],
        ],
      ),
    );
  }

  /// V2 price summary: "You pay" in large type, your cost (eye toggle),
  /// quantity, and one big Buy button doing exactly what the top Buy does.
  Widget _v2Summary(OnlinePurchaseOrderData data) {
    final ac = AppColors.of(context);
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final currency = data.currency.trim().toUpperCase();
    final dealerText = _dealerTotalCtl.text.trim();
    final customerText = _customerTotalCtl.text.trim();
    final hasDealerPrice = dealerText.isNotEmpty &&
        dealerText != '—' &&
        ref.watch(sessionProvider).showDealerPrice;
    final canBuy = _canBuy;
    final cooldownLeft = _cooldownLeft;
    final missing = _missingField(data);
    final needsValidate = !_validityPassed(data);

    Widget line(String k, String v, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Expanded(
                child: Text(k, style: text.bodySmall?.copyWith(color: ac.muted)),
              ),
              Text(v,
                  style: (strong ? text.bodyMedium : text.bodySmall)?.copyWith(
                      fontWeight: strong ? FontWeight.w800 : FontWeight.w600)),
            ],
          ),
        );

    return Container(
      padding: EdgeInsets.all(ac.gap(16)),
      decoration: BoxDecoration(
        color: ac.softSurface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('You pay',
                    style: text.bodySmall?.copyWith(color: ac.muted)),
              ),
              if (hasDealerPrice)
                InkWell(
                  borderRadius: BorderRadius.circular(99),
                  onTap: () {
                    setState(() => _showPriceDetails = !_showPriceDetails);
                    _persistPurchaseFlow();
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      _showPriceDetails
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: ac.muted,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              '${customerText.isEmpty ? '—' : customerText} $currency',
              style: text.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800, color: cs.primary),
            ),
          ),
          const SizedBox(height: 8),
          if (_showPriceDetails && hasDealerPrice)
            line('Your cost', '$dealerText $currency'),
          if (_isCableVisionSlaveRefillBrand(data)) ...[
            line('Entered qty',
                _enteredQuantityFromInput(data)?.toString() ?? '—'),
            line('Slave qty', _currentSlaveQuantity(data).toString()),
            line('Effective qty', _effectiveQuantityCompactText(data),
                strong: true),
          ] else
            line('Quantity', _quantity > 0 ? '$_quantity' : '—'),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed:
                canBuy ? () => _submit(goHomeAfterSuccess: true) : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            icon: _posting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(
                    cooldownLeft > 0
                        ? Icons.hourglass_bottom_rounded
                        : Icons.shopping_bag_outlined,
                    size: 20),
            label: Text(_posting
                ? 'Buying…'
                : cooldownLeft > 0
                    ? 'Wait ${_cooldownText(cooldownLeft)}'
                    : 'Buy now'),
          ),
          if (missing != null && !_posting)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Fill in: $missing',
                  textAlign: TextAlign.center,
                  style: text.bodySmall?.copyWith(color: ac.muted)),
            )
          else if (needsValidate && !_posting)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Press Validate first.',
                  textAlign: TextAlign.center,
                  style: text.bodySmall?.copyWith(color: ac.pending)),
            ),
        ],
      ),
    );
  }

  Widget _priceSummaryCard(OnlinePurchaseOrderData data) {
    final currency = data.currency.trim().toUpperCase();
    final dealerText = _dealerTotalCtl.text.trim();
    final customerText = _customerTotalCtl.text.trim();
    // An end user is the customer, and the server holds the two prices equal
    // there, so the dealer row and its eye toggle would only repeat the number
    // already shown as "Customer cost". Staff are exempt - they run the
    // workspace and the API sends them the dealer figures.
    final hasDealerPrice = dealerText.isNotEmpty &&
        dealerText != '—' &&
        ref.watch(sessionProvider).showDealerPrice;
    final enteredQty = _enteredQuantityFromInput(data);
    final slaveQty = _currentSlaveQuantity(data);

    Widget row(String label, String value, {bool emphasize = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: emphasize ? (_fsLabel + 1) : _fsLabel,
                  fontWeight: FontWeight.w800,
                  color: AppColors.of(context).failed,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '${value.isEmpty ? '—' : value} $currency',
              style: TextStyle(
                fontSize: emphasize ? (_fsBase + 4) : _fsBase,
                fontWeight: emphasize ? FontWeight.w900 : FontWeight.w800,
                color: AppColors.of(context).success,
              ),
            ),
          ],
        ),
      );
    }

    Widget qtyInfoRow(String label, String value, {bool emphasize = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: emphasize ? FontWeight.w800 : FontWeight.w700,
                  color: AppColors.of(context).muted,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              value,
              style: TextStyle(
                fontSize: emphasize ? 12 : 11,
                fontWeight: emphasize ? FontWeight.w900 : FontWeight.w700,
                color:
                    emphasize ? Theme.of(context).colorScheme.onSurface : AppColors.of(context).muted,
              ),
            ),
          ],
        ),
      );
    }

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: AppColors.of(context).border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Prices',
                    style: TextStyle(
                      fontSize: _fsHeader,
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                if (hasDealerPrice)
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: Icon(
                      _showPriceDetails
                          ? Icons.visibility
                          : Icons.visibility_off,
                      size: 18,
                      color: AppColors.of(context).muted,
                    ),
                    onPressed: () {
                      setState(() => _showPriceDetails = !_showPriceDetails);
                      _persistPurchaseFlow();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (_isCableVisionSlaveRefillBrand(data)) ...[
              qtyInfoRow('Entered qty', enteredQty?.toString() ?? '—'),
              qtyInfoRow('Slave qty', slaveQty.toString()),
              qtyInfoRow(
                'Effective qty',
                _effectiveQuantityCompactText(data),
                emphasize: true,
              ),
              const Divider(height: 12),
            ],
            if (_showPriceDetails && hasDealerPrice) ...[
              row('Dealer cost', dealerText),
              const Divider(height: 12),
            ],
            row('Customer cost', customerText, emphasize: true),
          ],
        ),
      ),
    );
  }

  Widget _accountDetailsBlock(OnlinePurchaseOrderData data) {
    final sel = ref.watch(onlineBrandSelectionProvider);
    final info = ref.watch(onlineCustomerInfoProvider);
    // Only use customer-info if it matches the current selected subdetail.
    final infoData = (info != null &&
            sel != null &&
            info.groupSubdetailId == sel.subdetailId)
        ? info.response.data
        : null;

    // Criteria can contain CV receiver details (we inject them from the CV lookup).
    final crit = Map<String, dynamic>.from(
        _criteriaInfoFromProviders() ?? data.criteriaInfo);

    final type = _pickStr(crit['cv_type']).isNotEmpty
        ? _pickStr(crit['cv_type'])
        : _pickStr(infoData?['type']);

    final masterPkg = _pickStr(crit['cv_master_account_type']).isNotEmpty
        ? _pickStr(crit['cv_master_account_type'])
        : (_pickStr(infoData?['master_account_type']).isNotEmpty
            ? _pickStr(infoData?['master_account_type'])
            : _pickStr(infoData?['master_package']));

    final expiry = _pickStr(crit['cv_master_expiry_date']).isNotEmpty
        ? _pickStr(crit['cv_master_expiry_date'])
        : _pickStr(infoData?['master_expiry_date']);

    final masterPkgLines = _pipesToLines(masterPkg);

    // has_info marker (set on the brand page) allows us to show provider details
    // for non-CV flows too.
    final hasInfo = _asBool(crit['has_info']) ||
        (infoData != null && (infoData.isNotEmpty == true));

    // Build a small set of generic provider fields (Power Ogero/Moonet/etc.).
    final generalRows = <MapEntry<String, String>>[];

    void addGeneral(String label, String value) {
      final v = value.trim();
      if (v.isEmpty || v == 'null' || v == '-') return;
      generalRows.add(MapEntry(label, v));
    }

    if (hasInfo && infoData != null && infoData.isNotEmpty) {
      final acc = _pickStr(infoData['account_number']);
      final accId = _pickStr(infoData['account_id']);

      if (acc.isNotEmpty && accId.isNotEmpty && acc == accId) {
        addGeneral('Account ID', accId);
      } else {
        addGeneral('Account', acc);
        addGeneral('Account ID', accId);
      }

      addGeneral('Name', _pickStr(infoData['full_name']));
      addGeneral('Plan', _pickStr(infoData['current_plan']));
      addGeneral('Expiry', _pickStr(infoData['expiry_date']));
      addGeneral('Idle days', _pickStr(infoData['idle_days']));
      addGeneral('Invoices', _pickStr(infoData['total_invoices']));
      addGeneral('Amount', _pickStr(infoData['amount_cur']));
      addGeneral('Fees', _pickStr(infoData['fees_cur']));
      addGeneral('Total', _pickStr(infoData['total_amount_cur']));
    }

    final hasCv =
        type.isNotEmpty || masterPkgLines.isNotEmpty || expiry.isNotEmpty;
    final hasAny = hasCv || generalRows.isNotEmpty;
    if (!hasAny) return const SizedBox.shrink();

    Text row(String k, String v) {
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$k  ',
              style: TextStyle(
                fontSize: _fsLabel,
                fontWeight: FontWeight.w700,
                color: AppColors.of(context).failed,
              ),
            ),
            TextSpan(
              text: v,
              style: TextStyle(fontSize: _fsLabel, color: AppColors.of(context).success),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border.all(color: AppColors.of(context).border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.info_outline, size: 16),
              SizedBox(width: 8),
              Text('ACCOUNT DETAILS',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 10),
          if (type.isNotEmpty) row('Type', type),
          if (type.isNotEmpty &&
              (masterPkgLines.isNotEmpty || expiry.isNotEmpty))
            const SizedBox(height: 6),
          if (masterPkgLines.isNotEmpty) row('Master package', masterPkgLines),
          if (masterPkgLines.isNotEmpty && expiry.isNotEmpty)
            const SizedBox(height: 6),
          if (expiry.isNotEmpty) row('Master expiry', expiry),
          if (generalRows.isNotEmpty) ...[
            if (hasCv) const SizedBox(height: 10),
            ...generalRows.map((e) {
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: row(e.key, e.value),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _quantityWidget(OnlinePurchaseOrderData data) {
    // Only disable quantity when the server explicitly requests it.
    final qtyDisabled = data.disableQuantity;

    final minQ = _minQ(data);
    final maxQ = _maxQ(data);

    // Keep _quantity within range (do not fight user while typing).
    if (!_qtyFocus.hasFocus) {
      if (_quantity < minQ) _quantity = minQ;
      if (_quantity > maxQ) _quantity = maxQ;

      final qStr = _quantity.toString();
      if (_quantityCtl.text.trim() != qStr) {
        _quantityCtl.text = qStr;
      }
    }

    final items = data.quantityValues
        .map((e) => int.tryParse(e.toString().trim()))
        .whereType<int>()
        .toList(growable: false);

    if (qtyDisabled) {
      return TextFormField(
        enabled: false,
        controller: _quantityCtl,
        style: const TextStyle(fontSize: _fsBase),
        decoration: _dec(
          hint: 'Quantity',
          hasValue: true,
          enabled: false,
        ),
      );
    }

    // If the API provides a list of selectable quantities, use a dropdown.
    if (data.quantityValuesIsList && items.isNotEmpty) {
      if (!items.contains(_quantity)) {
        final preferred =
            (data.quantityMin > 0 && items.contains(data.quantityMin))
                ? data.quantityMin
                : items.first;
        _quantity = preferred;
        _quantityCtl.text = preferred.toString();
      }

      final effective = items.contains(_quantity) ? _quantity : items.first;
      _quantity = effective;

      return DropdownButtonFormField<int>(
        initialValue: effective,
        items: items
            .map(
              (q) => DropdownMenuItem<int>(
                value: q,
                child: Text(
                  q.toString(),
                  style: const TextStyle(fontSize: _fsBase),
                ),
              ),
            )
            .toList(growable: false),
        onChanged: (v) {
          if (v == null) return;
          _applyQuantityClamped(data, v, reload: true);
        },
        decoration: _dec(
          hint: 'Select quantity',
          hasValue: true,
          requiredField: true,
        ),
      );
    }

    // Otherwise, allow manual numeric quantity within min/max.
    final current = _quantityCtl.text.trim();
    final n = int.tryParse(current);
    final inRange = n != null && n >= minQ && n <= maxQ;

    return Focus(
      focusNode: _qtyFocus,
      onFocusChange: (hasFocus) {
        if (!hasFocus) {
          _applyManualQuantityFromText(data, _quantityCtl.text, reload: true);
        }
      },
      child: TextFormField(
        controller: _quantityCtl,
        keyboardType: TextInputType.number,
        style: const TextStyle(fontSize: _fsBase),
        decoration: _dec(
          hint: 'Quantity',
          hasValue: inRange,
          requiredField: true,
        ),
        onChanged: (_) {
          _refreshDisplayedPricing(data);
        },
        onFieldSubmitted: (v) =>
            _applyManualQuantityFromText(data, v, reload: true),
        onEditingComplete: () {
          _applyManualQuantityFromText(data, _quantityCtl.text, reload: true);
          FocusScope.of(context).unfocus();
        },
      ),
    );
  }
}

/// What the user chose on the purchase result screen.
enum _AfterPurchase { again, done }

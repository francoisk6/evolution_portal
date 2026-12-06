import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app_theme.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';

// Device copy of the chosen look, so the right theme shows on the very first
// frame (and on the login screen) before /me answers. The account value
// (Profile.app_design / app_theme) wins whenever the server sends it.
const _kAppDesign = 'app_design';
const _kAppTheme = 'app_theme';

// Device-only preferences (not on the account: they depend on the screen).
const _kCompact = 'ui.compact';
const _kLowBalance = 'ui.low_balance';
const _kOrderAlerts = 'ui.order_alerts';

class SessionState extends ChangeNotifier {
  AppDesign _appDesign = AppDesign.v2;
  ThemeMode _themeMode = ThemeMode.system;
  bool _compact = false;
  Map<String, double> _lowBalance = const {};
  bool _orderAlerts = true;
  bool _ready = false;
  bool _loggedIn = false;
  String? _avatarUrl;
  bool? _usePinOnOrder;
  bool _hideDealerPrice = false;
  String _workspaceTiers = 'dealers';
  bool _isStaff = false;
  bool _isSuperuser = false;
  bool _batchRefillEnabled = false;
  String _username = '';

  bool get ready => _ready;
  bool get loggedIn => _loggedIn;
  // Upgrade http:// → https:// so mixed-content errors don't crash
  // CachedNetworkImage on HTTPS deployments.
  String? get avatarUrl {
    final u = _avatarUrl;
    if (u == null || u.isEmpty) return u;
    return u.startsWith('http:') ? u.replaceFirst('http:', 'https:') : u;
  }
  bool get usePinOnOrder => _usePinOnOrder ?? true;
  /// Selling tiers of the workspace this session belongs to.
  /// 'dealers'   - super-dealer -> dealers -> customers
  /// 'end_users' - admin sells to customers directly, no middle dealer
  String get workspaceTiers => _workspaceTiers;

  /// True when the signed-in user buys for themselves rather than to resell.
  /// They see one price and are addressed as a customer, not a dealer.
  bool get isEndUserWorkspace => _workspaceTiers == 'end_users';

  /// In an end-user workspace the buyer is the customer, so only the customer
  /// column is shown. The server already holds the two equal there: the catalog
  /// sync clears brand.native_customer_price and seeds
  /// selling_profit_percentage=1, so customer_price == dealer_price.
  ///
  /// Staff are exempt: they run the workspace and need their own cost and
  /// dealer price. The API sends those to child staff, so collapsing the view
  /// for everyone would blind the operator to figures it is deliberately
  /// returning.
  bool get hideDealerPrice =>
      _hideDealerPrice || (isEndUserWorkspace && !isAdmin);
  bool get showDealerPrice => !hideDealerPrice;
  bool get isStaff => _isStaff;
  bool get isSuperuser => _isSuperuser;
  bool get isAdmin => _isStaff || _isSuperuser;
  /// Per-user opt-in (Profile.batch_refill_enabled), set by a superuser.
  bool get batchRefillEnabled => _batchRefillEnabled;
  String get username => _username;
  AppDesign get appDesign => _appDesign;
  ThemeMode get themeMode => _themeMode;

  /// V2 Compact spacing on this device.
  bool get compact => _compact;

  /// Low-balance warning limit per currency code (this device); absent = off.
  Map<String, double> get lowBalance => _lowBalance;

  /// Alert (system notification) when an order finishes while the app is in
  /// the background. On by default.
  bool get orderAlerts => _orderAlerts;

  Future<void> setCompact(bool v) async {
    if (_compact == v) return;
    _compact = v;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kCompact, v);
    } catch (_) {}
  }

  /// [limit] null or <= 0 turns the warning off for [currency].
  Future<void> setLowBalance(String currency, double? limit) async {
    final code = currency.trim().toUpperCase();
    if (code.isEmpty) return;
    final next = Map<String, double>.of(_lowBalance);
    if (limit == null || limit <= 0) {
      next.remove(code);
    } else {
      next[code] = limit;
    }
    _lowBalance = next;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kLowBalance, jsonEncode(next));
    } catch (_) {}
  }

  Future<void> setOrderAlerts(bool v) async {
    if (_orderAlerts == v) return;
    _orderAlerts = v;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kOrderAlerts, v);
    } catch (_) {}
  }

  SessionState() {
    _bootstrap();
  }

  Map<String, dynamic> _extractData(dynamic raw) {
    if (raw is Map<String, dynamic>) {
      final data = raw['data'];
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return data.cast<String, dynamic>();
      return raw;
    }
    if (raw is Map) return raw.cast<String, dynamic>();
    return const <String, dynamic>{};
  }

  void _applyUserFlags(Map<String, dynamic> data, {bool appearance = true}) {
    final profile = data['profile'];
    final profileMap = profile is Map<String, dynamic>
        ? profile
        : (profile is Map ? profile.cast<String, dynamic>() : const <String, dynamic>{});

    _usePinOnOrder = _asBool(profileMap['use_pin_on_order'] ?? data['use_pin_on_order']);
    _hideDealerPrice = _asBool(profileMap['hide_dealer_price'] ?? data['hide_dealer_price']);
    final tiers = (profileMap['workspace_tiers'] ?? data['workspace_tiers'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (tiers.isNotEmpty) _workspaceTiers = tiers;
    _isStaff = _asBool(data['is_staff'] ?? profileMap['is_staff']);
    _isSuperuser = _asBool(data['is_superuser'] ?? profileMap['is_superuser']);
    _batchRefillEnabled = _asBool(
        profileMap['batch_refill_enabled'] ?? data['batch_refill_enabled']);
    final u = (data['username'] ?? profileMap['username'] ?? '').toString().trim();
    if (u.isNotEmpty) _username = u;

    // Only when the server sent them: an older backend omits both fields and
    // must not reset the device's choice. Skipped for the cached profile at
    // start-up (it can be older than the device's last choice).
    if (!appearance) return;
    final design = (profileMap['app_design'] ?? data['app_design'])?.toString() ?? '';
    final theme = (profileMap['app_theme'] ?? data['app_theme'])?.toString() ?? '';
    if (design.isNotEmpty || theme.isNotEmpty) {
      if (design.isNotEmpty) _appDesign = appDesignFromString(design);
      if (theme.isNotEmpty) _themeMode = themeModeFromString(theme);
      _persistAppearance();
    }
  }

  Future<void> _persistAppearance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kAppDesign, appDesignToString(_appDesign));
      await prefs.setString(_kAppTheme, themeModeToString(_themeMode));
    } catch (_) {
      // Best-effort cache only.
    }
  }

  /// Profile "Design" / "Theme" pickers: applies at once, then saves to the
  /// account. On failure the previous look is restored and the error rethrown.
  Future<void> setAppearance({AppDesign? design, ThemeMode? themeMode}) async {
    final oldDesign = _appDesign;
    final oldMode = _themeMode;
    if (design != null) _appDesign = design;
    if (themeMode != null) _themeMode = themeMode;
    notifyListeners();
    await _persistAppearance();
    if (!_loggedIn) return;
    try {
      final updated = await ApiService.instance.updateProfileMultipartBytes(
        appDesign: design == null ? null : appDesignToString(design),
        appTheme: themeMode == null ? null : themeModeToString(themeMode),
      );
      await afterLogin(updated);
    } catch (_) {
      _appDesign = oldDesign;
      _themeMode = oldMode;
      notifyListeners();
      await _persistAppearance();
      rethrow;
    }
  }

  Future<void> _bootstrap() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('auth_token');
      _loggedIn = token != null && token.isNotEmpty;
      _avatarUrl = prefs.getString('user_avatar_url');
      _appDesign = appDesignFromString(prefs.getString(_kAppDesign));
      _themeMode = themeModeFromString(prefs.getString(_kAppTheme));
      _compact = prefs.getBool(_kCompact) ?? false;
      _orderAlerts = prefs.getBool(_kOrderAlerts) ?? true;
      try {
        final raw = prefs.getString(_kLowBalance);
        if (raw != null && raw.isNotEmpty) {
          final m = jsonDecode(raw);
          if (m is Map) {
            _lowBalance = {
              for (final e in m.entries)
                if (double.tryParse('${e.value}') != null)
                  '${e.key}'.toUpperCase(): double.parse('${e.value}'),
            };
          }
        }
      } catch (_) {}

      // Best-effort: load persisted user_json and extract profile flags.
      try {
        final raw = prefs.getString('user_json');
        if (raw != null && raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          final data = _extractData(decoded);
          // The cached profile may predate the last Design/Theme change on
          // this device (refreshing in Dark came back Light), so the device's
          // own saved choice wins when there is one; the fresh /me below
          // still syncs a change made on another device.
          final hasDeviceChoice = prefs.containsKey(_kAppDesign) ||
              prefs.containsKey(_kAppTheme);
          _applyUserFlags(data, appearance: !hasDeviceChoice);
        }
      } catch (_) {
        // ignore
      }
    } catch (_) {
      // SharedPreferences unavailable — treat as logged out.
    } finally {
      _ready = true;
      notifyListeners();
    }
    if (_loggedIn) _refreshFromServer();
  }

  /// Re-read /me on start so profile flags an admin changed (PIN on order,
  /// hide dealer price, workspace tiers) apply without a re-login. A 401 is
  /// left to getMe(), which already drops the stale token.
  Future<void> _refreshFromServer() async {
    try {
      final me = await AuthService.instance.me();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('user_json', jsonEncode(me));
      _applyUserFlags(_extractData(me));
      notifyListeners();
    } catch (_) {
      // Offline, server error or disposed by a scope reset: keep the
      // persisted flags.
    }
  }

  bool _asBool(dynamic v) {
    if (v == null) return false;
    if (v is bool) return v;
    final s = v.toString().trim().toLowerCase();
    return s == 'true' || s == '1' || s == 'yes' || s == 'y';
  }

  Future<void> setLoggedIn(bool v) async {
    _loggedIn = v;
    notifyListeners();
  }

  Future<void> setAvatarUrl(String? url) async {
    _avatarUrl = url;
    final prefs = await SharedPreferences.getInstance();
    if (url == null || url.isEmpty) {
      await prefs.remove('user_avatar_url');
    } else {
      await prefs.setString('user_avatar_url', url);
    }
    notifyListeners();
  }

  /// Call this right after a successful login.
  /// Expects the "me" dict you already store in SharedPreferences.
  Future<void> afterLogin(Map<String, dynamic> me) async {
    _loggedIn = true;
    final data = _extractData(me);
    final profile = data['profile'];
    final profileMap = profile is Map<String, dynamic>
        ? profile
        : (profile is Map ? profile.cast<String, dynamic>() : const <String, dynamic>{});
    final avatar = profileMap['avatar']?.toString();
    // Only update when the server returned the field; null means absent, not "no avatar".
    if (avatar != null) await setAvatarUrl(avatar.isEmpty ? null : avatar);
    _applyUserFlags(data);
    notifyListeners();
  }

  /// Save avatar URL from a login response to SharedPreferences WITHOUT
  /// notifying listeners. Called before AppStateScope.reset() so the new
  /// ProviderScope's _bootstrap() picks up the avatar from prefs directly.
  Future<void> persistLoginDataForReset(Map<String, dynamic> me) async {
    final data = _extractData(me);
    final profile = data['profile'];
    final profileMap = profile is Map<String, dynamic>
        ? profile
        : (profile is Map ? profile.cast<String, dynamic>() : const <String, dynamic>{});
    final avatar = profileMap['avatar']?.toString();
    final prefs = await SharedPreferences.getInstance();
    if (avatar == null || avatar.isEmpty) {
      await prefs.remove('user_avatar_url');
    } else {
      final url = avatar.startsWith('http:')
          ? avatar.replaceFirst('http:', 'https:')
          : avatar;
      await prefs.setString('user_avatar_url', url);
    }
  }

  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
    await prefs.remove('user_json');
    await prefs.remove('user_avatar_url');
    _loggedIn = false;
    _avatarUrl = null;
    _usePinOnOrder = null;
    _hideDealerPrice = false;
    _workspaceTiers = 'dealers';
    _isStaff = false;
    _isSuperuser = false;
    _batchRefillEnabled = false;
    notifyListeners();
  }
}

final sessionProvider =
    ChangeNotifierProvider<SessionState>((ref) => SessionState());

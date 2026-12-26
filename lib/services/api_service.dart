import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app/app_env.dart';
import '../data/models/online_brand_payload.dart';
import '../data/models/online_customer_info.dart';
import '../data/models/online_cv_receiver_info.dart';
import '../data/models/online_purchase_order.dart';
import '../data/models/version_info.dart';
import 'api_envelope.dart';

class DownloadedFile {
  final List<int> bytes;
  final String filename;
  final String? contentType;

  const DownloadedFile({
    required this.bytes,
    required this.filename,
    this.contentType,
  });
}

class DownloadCancelledException implements Exception {
  final String message;

  const DownloadCancelledException([this.message = 'Request cancelled.']);

  @override
  String toString() => message;
}

class DownloadCancelToken {
  bool _isCancelled = false;
  http.Client? _client;

  bool get isCancelled => _isCancelled;

  void attach(http.Client client) {
    if (_isCancelled) {
      client.close();
      return;
    }
    _client = client;
  }

  void detach(http.Client client) {
    if (identical(_client, client)) {
      _client = null;
    }
  }

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    _client?.close();
    _client = null;
  }
}

class MaintenanceModeException implements Exception {
  const MaintenanceModeException();
  @override
  String toString() => 'Service temporarily unavailable for maintenance.';
}

class ApiService {
  ApiService._();
  static final ApiService instance = ApiService._();
  static final ValueNotifier<bool> maintenanceMode = ValueNotifier<bool>(false);

  String get _base => AppEnv.base;
  String get _authBase => AppEnv.authBase;
  String get _balanceBase => AppEnv.balanceBase;

  String? _token;

  // Expose the last response so UI can read server {message}/{error}
  ApiEnvelope? _lastEnv;
  ApiEnvelope? get lastEnvelope => _lastEnv;
  String? get lastServerMessage => _lastEnv?.message;
  String? get lastServerError => _lastEnv?.humanError;

  // ───────────────── helpers ─────────────────
  Future<void> _ensureTokenLoaded() async {
    if (_token != null) return;
    final p = await SharedPreferences.getInstance();
    _token = p.getString('auth_token');
  }

  /// Force re-read of the persisted token.
  ///
  /// IMPORTANT (web): right after writing SharedPreferences, a subsequent read
  /// can briefly return an empty value. We must never clobber a valid in-memory
  /// token with that transient empty read, otherwise the next request will miss
  /// the Authorization header and trigger a false "Session expired".
  Future<void> _forceReloadToken({bool allowClear = false}) async {
    final p = await SharedPreferences.getInstance();
    final t = p.getString('auth_token');

    if (t != null && t.isNotEmpty) {
      _token = t;
      return;
    }

    // Keep existing non-empty token unless explicitly asked to clear.
    if (allowClear) {
      _token = null;
    }
  }

  Future<void> _saveToken(String? token) async {
    final p = await SharedPreferences.getInstance();
    if (token == null || token.isEmpty) {
      await p.remove('auth_token');
      _token = null;
    } else {
      await p.setString('auth_token', token);
      _token = token;
    }
  }

  Future<bool> isAuthenticated() async {
    await _ensureTokenLoaded();
    return _token != null && _token!.isNotEmpty;
  }

  Map<String, String> _jsonHeaders({
    bool auth = false,
    bool includeContentType = true,
  }) {
    final h = <String, String>{
      'Accept': 'application/json',
    };
    if (includeContentType) {
      h['Content-Type'] = 'application/json';
    }
    if (auth && _token != null && _token!.isNotEmpty) {
      h['Authorization'] = 'Token $_token';
    }
    return h;
  }

  String _bodyText(http.Response res) {
    // Some backend responses omit charset in Content-Type. When that happens,
    // package:http can default to ISO-8859-1, which corrupts Arabic text.
    // Decode using UTF-8 from raw bytes (fallback to res.body if needed).
    // NOTE (web): BrowserClient sometimes yields an empty bodyBytes while
    // res.body contains the response text. Never return empty if body exists.
    if (res.bodyBytes.isEmpty) {
      return res.body;
    }
    try {
      return utf8.decode(res.bodyBytes);
    } catch (_) {
      return res.body;
    }
  }

  Future<Map<String, dynamic>> _getJsonMap(
    Uri url, {
    bool auth = false,
  }) async {
    if (auth) await _ensureTokenLoaded();
    final res = await http.get(url,
        headers: _jsonHeaders(auth: auth, includeContentType: false));
    final text = _bodyText(res);
    Map<String, dynamic> body = const <String, dynamic>{};
    if (text.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) {
          body = decoded;
        } else if (decoded is Map) {
          body = decoded.cast<String, dynamic>();
        } else {
          body = <String, dynamic>{'data': decoded};
        }
      } catch (_) {
        body = <String, dynamic>{'detail': text};
      }
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final env = ApiEnvelope(status: res.statusCode, body: body);
      _lastEnv = env;
      _fail(env, 'Request failed (HTTP ${env.status}).');
    }
    return body;
  }

  ApiEnvelope _envelope(http.Response res) {
    final isJson = (res.headers['content-type'] ?? '')
        .toLowerCase()
        .contains('application/json');

    Map<String, dynamic>? body;
    if (isJson) {
      final text = _bodyText(res);
      if (text.isNotEmpty) {
        try {
          body = jsonDecode(text) as Map<String, dynamic>;
        } catch (_) {
          body = {'detail': text, 'status': res.statusCode};
        }
      }
    }

    final env = ApiEnvelope(status: res.statusCode, body: body);
    _lastEnv = env; // remember for UI notices
    return env;
  }

  Never _fail(ApiEnvelope env, String fallback) {
    if (env.status == 503) {
      maintenanceMode.value = true;
      throw const MaintenanceModeException();
    }
    throw Exception(env.humanError ?? fallback);
  }

  void _throwIfMaintenance(int status) {
    if (status == 503) {
      maintenanceMode.value = true;
      throw const MaintenanceModeException();
    }
  }

  Future<void> _persistUserJsonFrom(Map<String, dynamic> payload) async {
    final prefs = await SharedPreferences.getInstance();
    final user = (payload['data'] is Map<String, dynamic>)
        ? payload['data'] as Map<String, dynamic>
        : payload;
    await prefs.setString('user_json', jsonEncode(user));
  }

  // ───────────────── VERSION ─────────────────

  /// GET /api/version/  → { api_version, gui_version, web_version }
  ///
  /// Endpoint is expected to return a plain JSON object (not wrapped in the
  /// standard {success,message,data} envelope).
  Future<VersionInfo> getVersionInfo() async {
    await _ensureTokenLoaded();

    final packageInfo = await PackageInfo.fromPlatform();
    final guiVersion = _composeGuiVersionPayload(packageInfo);
    final guiPlatform = _resolveGuiPlatform();

    final url = Uri.parse('${_base}version/').replace(
      queryParameters: <String, String>{
        'gui_version': guiVersion,
        'gui_platform': guiPlatform,
      },
    );

    final res = await http.get(
      url,
      headers: _jsonHeaders(auth: true, includeContentType: false),
    );

    // Try to decode JSON regardless of headers (some dev servers omit content-type).
    final text = _bodyText(res);
    Map<String, dynamic> body = const <String, dynamic>{};
    if (text.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) body = decoded;
      } catch (_) {
        body = const <String, dynamic>{};
      }
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      // Use ApiEnvelope to extract a human-friendly error if backend returns DRF shape.
      final env = ApiEnvelope(status: res.statusCode, body: body);
      _lastEnv = env;
      _fail(env, 'Failed to load versions (HTTP ${env.status}).');
    }

    return VersionInfo.fromJson(body);
  }

  String _composeGuiVersionPayload(PackageInfo info) {
    final version = info.version.trim();
    final build = info.buildNumber.trim();

    if (version.isEmpty && build.isEmpty) return 'UNKNOWN';
    if (version.isEmpty) return build;
    if (build.isEmpty) return version;

    return '$version+$build';
  }

  String _resolveGuiPlatform() {
    if (kIsWeb) return 'WEB';

    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'ANDROID';
      case TargetPlatform.iOS:
        return 'IOS';
      case TargetPlatform.windows:
        return 'WINDOWS';
      case TargetPlatform.macOS:
        return 'MACOS';
      case TargetPlatform.linux:
        return 'LINUX';
      case TargetPlatform.fuchsia:
        return 'UNKNOWN';
    }
  }

  // ───────────────── AUTH ─────────────────

  /// POST /api/auth/login/  { username, password, pin }  (email tolerated)
  Future<Map<String, dynamic>> login({
    required String usernameOrEmail,
    required String password,
    required String pin,
  }) async {
    final url = Uri.parse('${_authBase}login/');
    final res = await http.post(
      url,
      headers: _jsonHeaders(),
      body: jsonEncode({
        'username': usernameOrEmail,
        'email': usernameOrEmail, // tolerated by your API
        'password': password,
        'pin': pin,
      }),
    );
    final env = _envelope(res);

    if (res.statusCode == 401) {
      await logout();
      _fail(env, 'Invalid credentials.');
    }
    if (!env.ok) _fail(env, 'Login failed (HTTP ${env.status}).');

    final t = env.token;
    if (t == null || t.isEmpty) {
      _fail(env, 'Login succeeded but token missing in response.');
    }
    await _saveToken(t);

    final me = env.dataMap; // includes profile + token
    await _persistUserJsonFrom(me);
    return me;
  }

  /// Set the currently-active auth token (used for account switching).
  ///
  /// This updates both in-memory token and SharedPreferences('auth_token').
  Future<void> setAuthToken(String? token) async {
    await _saveToken(token);
  }

  /// POST /api/auth/register/  { username, email, phone_number, password, password2, first_name?, last_name? }
  Future<Map<String, dynamic>> register({
    required String username,
    required String email,
    required String phoneNumber,
    required String password,
    required String password2,
    String? firstName,
    String? lastName,
  }) async {
    final url = Uri.parse('${_authBase}register/');
    final res = await http.post(
      url,
      headers: _jsonHeaders(),
      body: jsonEncode({
        'username': username,
        'email': email,
        'phone_number': phoneNumber,
        'password': password,
        'password2': password2,
        'first_name': firstName ?? '',
        'last_name': lastName ?? '',
      }),
    );
    final env = _envelope(res);
    if (!env.ok) _fail(env, 'Registration failed (HTTP ${env.status}).');

    // If token returned after register → auto-login
    final t = env.token;
    if (t != null && t.isNotEmpty) {
      await _saveToken(t);
      await _persistUserJsonFrom(env.dataMap);
    }
    return env.dataMap;
  }

  /// GET /api/auth/me/
  Future<Map<String, dynamic>> getMe() async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}me/');
    final res = await http.get(url,
        headers: _jsonHeaders(auth: true, includeContentType: false));
    final env = _envelope(res);

    if (res.statusCode == 401) {
      await logout();
      _fail(env, 'Session expired. Please login again.');
    }
    if (!env.ok) _fail(env, 'Failed to load profile.');
    return env.dataMap;
  }

  /// POST /api/auth/logout/  (204)
  Future<void> logout() async {
    // IMPORTANT: call server logout *with* the current token first.
    // If we clear the token before the POST, the backend will return 401.
    await _ensureTokenLoaded();
    final token = _token;

    // Wipe the local session first, so logging out is instant even on a slow
    // or dead network.
    await _saveToken(null);
    final p = await SharedPreferences.getInstance();
    await p.remove('user_json');

    // Then revoke the token on the server with the captured value (best
    // effort, not awaited, time-limited). It only ever names the OLD token,
    // so a quick re-login cannot be affected.
    if (token != null && token.isNotEmpty) {
      final url = Uri.parse('${_authBase}logout/');
      http
          .post(
            url,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Authorization': 'Token $token',
            },
          )
          .timeout(const Duration(seconds: 8))
          .then((_) {}, onError: (_) {});
    }
  }

  /// POST /api/auth/change-password/  { old_password, new_password } → rotates token
  Future<String> changePassword({
    required String oldPassword,
    required String newPassword,
  }) async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}change-password/');
    final res = await http.post(
      url,
      headers: _jsonHeaders(auth: true),
      body: jsonEncode(
          {'old_password': oldPassword, 'new_password': newPassword}),
    );
    final env = _envelope(res);
    if (!env.ok) {
      if (res.statusCode == 401) await logout();
      _fail(env, 'Failed to change password (HTTP ${env.status}).');
    }
    final newToken = env.dataMap['token']?.toString();
    if (newToken == null || newToken.isEmpty) {
      _fail(env, 'Password changed, but no token returned.');
    }
    await _saveToken(newToken);
    return newToken;
  }

  /// POST /api/auth/verify-email/send/ → emails the verification link
  Future<String> sendEmailVerification() async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}verify-email/send/');
    final res = await http.post(url, headers: _jsonHeaders(auth: true));
    final env = _envelope(res);
    if (!env.ok) {
      if (res.statusCode == 401) await logout();
      _fail(env, 'Failed to send the email (HTTP ${env.status}).');
    }
    return env.message ?? 'Verification email sent.';
  }

  /// POST /api/auth/set-pin/  { pin: "1234" }  (null/empty to clear)
  Future<void> setPin(String? pin) async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}set-pin/');
    final res = await http.post(
      url,
      headers: _jsonHeaders(auth: true),
      body: jsonEncode({'pin': pin}),
    );
    final env = _envelope(res);
    if (!env.ok) {
      if (res.statusCode == 401) await logout();
      _fail(env, 'Failed to set PIN (HTTP ${env.status}).');
    }
  }

  /// PATCH /api/auth/profile/ — JSON (nested) or form (flat) compatibility
  /// If JSON nested fails with 400, we retry with flat JSON like your test.py.
  Future<Map<String, dynamic>> updateProfileJson({
    String? username,
    String? firstName,
    String? lastName,
    String? email,
    String? pin,
    bool? usePinOnOrder,
    bool? hideDealerPrice,
    String? bio,
    String? phoneNumber,
    String? defaultCurrency,
    int? uiVersion,
  }) async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}profile/');

    // Try nested JSON first
    final nested = {
      'user': {
        if (username != null) 'username': username,
        if (firstName != null) 'first_name': firstName,
        if (lastName != null) 'last_name': lastName,
        if (email != null) 'email': email,
      },
      'profile': {
        if (pin != null) 'pin': pin,
        if (usePinOnOrder != null) 'use_pin_on_order': usePinOnOrder,
        if (hideDealerPrice != null) 'hide_dealer_price': hideDealerPrice,
        if (bio != null) 'bio': bio,
        if (phoneNumber != null) 'phone_number': phoneNumber,
        if (defaultCurrency != null) 'default_currency': defaultCurrency,
        if (uiVersion != null) 'ui_version': uiVersion,
      },
    };

    var res = await http.patch(url,
        headers: _jsonHeaders(auth: true), body: jsonEncode(nested));
    var env = _envelope(res);

    // If view prefers flat (like your test.py with form-data), retry with flat JSON
    if (res.statusCode == 400) {
      final flat = {
        if (username != null) 'username': username,
        if (firstName != null) 'first_name': firstName,
        if (lastName != null) 'last_name': lastName,
        if (email != null) 'email': email,
        if (pin != null) 'pin': pin,
        if (usePinOnOrder != null) 'use_pin_on_order': usePinOnOrder,
        if (hideDealerPrice != null) 'hide_dealer_price': hideDealerPrice,
        if (bio != null) 'bio': bio,
        if (phoneNumber != null) 'phone_number': phoneNumber,
        if (defaultCurrency != null) 'default_currency': defaultCurrency,
        if (uiVersion != null) 'ui_version': uiVersion,
      };
      res = await http.patch(url,
          headers: _jsonHeaders(auth: true), body: jsonEncode(flat));
      env = _envelope(res);
    }

    if (!env.ok) {
      if (res.statusCode == 401) await logout();
      _fail(env, 'Failed to update profile (HTTP ${env.status}).');
    }
    await _persistUserJsonFrom(env.dataMap);
    return env.dataMap;
  }

  /// PATCH /api/auth/profile/ — Multipart (avatar upload, flat fields)
  /// (Use JSON version on web; fromPath isn’t supported on Flutter Web)
  Future<Map<String, dynamic>> updateProfileMultipart({
    String? username,
    String? firstName,
    String? lastName,
    String? email,
    String? pin,
    bool? usePinOnOrder,
    bool? hideDealerPrice,
    String? bio,
    String? phoneNumber,
    String? defaultCurrency,
    int? uiVersion,
    Uri? avatarFileUri, // Uri.file(path) on mobile/desktop
  }) async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}profile/');
    final req = http.MultipartRequest('PATCH', url);

    if (_token != null && _token!.isNotEmpty) {
      req.headers['Authorization'] = 'Token $_token';
      req.headers['Accept'] = 'application/json';
    }

    if (username != null) req.fields['username'] = username;
    if (firstName != null) req.fields['first_name'] = firstName;
    if (lastName != null) req.fields['last_name'] = lastName;
    if (email != null) req.fields['email'] = email;
    if (pin != null) req.fields['pin'] = pin;
    if (usePinOnOrder != null) {
      req.fields['use_pin_on_order'] = usePinOnOrder ? 'true' : 'false';
    }
    if (hideDealerPrice != null) {
      req.fields['hide_dealer_price'] = hideDealerPrice ? 'true' : 'false';
    }
    if (bio != null) req.fields['bio'] = bio;
    if (phoneNumber != null) req.fields['phone_number'] = phoneNumber;
    if (defaultCurrency != null) {
      req.fields['default_currency'] = defaultCurrency;
    }
    if (uiVersion != null) {
      req.fields['ui_version'] = uiVersion.toString();
    }

    if (avatarFileUri != null) {
      final file = await http.MultipartFile.fromPath(
          'avatar', avatarFileUri.toFilePath());
      req.files.add(file);
    }

    final streamed = await req.send();
    final res = await http.Response.fromStream(streamed);
    final env = _envelope(res);

    if (!env.ok) {
      if (res.statusCode == 401) await logout();
      _fail(env, 'Failed to update profile (HTTP ${env.status}).');
    }
    await _persistUserJsonFrom(env.dataMap);
    return env.dataMap;
  }

  /// PATCH /api/auth/profile/ — Multipart (avatar upload from bytes, works on web)
  Future<Map<String, dynamic>> updateProfileMultipartBytes({
    String? username,
    String? firstName,
    String? lastName,
    String? email,
    String? pin,
    bool? usePinOnOrder,
    bool? hideDealerPrice,
    String? catalogSort,
    String? appDesign,
    String? appTheme,
    String? bio,
    String? phoneNumber,
    String? defaultCurrency,
    int? uiVersion,
    List<int>? avatarBytes,
    String? avatarFilename,
  }) async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}profile/');
    final req = http.MultipartRequest('PATCH', url);

    if (_token != null && _token!.isNotEmpty) {
      req.headers['Authorization'] = 'Token $_token';
      req.headers['Accept'] = 'application/json';
    }

    if (username != null) req.fields['username'] = username;
    if (firstName != null) req.fields['first_name'] = firstName;
    if (lastName != null) req.fields['last_name'] = lastName;
    if (email != null) req.fields['email'] = email;
    if (pin != null) req.fields['pin'] = pin;
    if (usePinOnOrder != null) {
      req.fields['use_pin_on_order'] = usePinOnOrder ? 'true' : 'false';
    }
    if (hideDealerPrice != null) {
      req.fields['hide_dealer_price'] = hideDealerPrice ? 'true' : 'false';
    }
    if (catalogSort != null) req.fields['catalog_sort'] = catalogSort;
    if (appDesign != null) req.fields['app_design'] = appDesign;
    if (appTheme != null) req.fields['app_theme'] = appTheme;
    if (bio != null) req.fields['bio'] = bio;
    if (phoneNumber != null) req.fields['phone_number'] = phoneNumber;
    if (defaultCurrency != null)
      req.fields['default_currency'] = defaultCurrency;
    if (uiVersion != null) req.fields['ui_version'] = uiVersion.toString();

    if (avatarBytes != null && avatarBytes.isNotEmpty) {
      req.files.add(http.MultipartFile.fromBytes(
        'avatar',
        avatarBytes,
        filename: avatarFilename ?? 'avatar.jpg',
      ));
    }

    final streamed = await req.send();
    final res = await http.Response.fromStream(streamed);
    final env = _envelope(res);

    if (!env.ok) {
      if (res.statusCode == 401) await logout();
      _fail(env, 'Failed to update profile (HTTP ${env.status}).');
    }

    await _persistUserJsonFrom(env.dataMap);
    return env.dataMap;
  }

  /// POST /api/auth/revoke-token/
  Future<void> revokeToken() async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}revoke-token/');
    final res = await http.post(url, headers: _jsonHeaders(auth: true));
    final env = _envelope(res);
    if (!env.ok) _fail(env, 'Failed to revoke token (HTTP ${env.status}).');
    await logout();
  }

  /// GET /api/auth/online-users/
  Future<List<dynamic>> onlineUsers() async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}online-users/');
    final res = await http.get(url, headers: _jsonHeaders(auth: true));
    final env = _envelope(res);
    if (!env.ok) {
      if (res.statusCode == 401) await logout();
      _fail(env, 'Failed to fetch online users (HTTP ${env.status}).');
    }
    return env.dataList;
  }

  /// POST /api/auth/force-logout-all/
  Future<String?> forceLogoutAllUsers() async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}force-logout-all/');
    final res = await http.post(url, headers: _jsonHeaders(auth: true));
    final env = _envelope(res);
    if (!env.ok) _fail(env, 'Failed to force logout (HTTP ${env.status}).');
    return env.message;
  }

  /// POST /api/auth/change-currency/  { currency: "USD" }
  Future<String?> changeCurrency(dynamic currency) async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_authBase}change-currency/');
    final payload = {'currency': currency?.toString()};
    final res = await http.post(url,
        headers: _jsonHeaders(auth: true), body: jsonEncode(payload));
    final env = _envelope(res);
    if (!env.ok) {
      if (res.statusCode == 401) await logout();
      _fail(env, 'Failed to change currency (HTTP ${env.status}).');
    }
    return env.currentCurrency; // {data: {current_currency: "..."}}
  }

  // ───────────────── BALANCE ─────────────────

  /// GET /api/balance/current-balance/
  /// Returns: { user_id, default_currency, items:[{currency,balance,...}] }
  Future<Map<String, dynamic>> getCurrentBalance({int? userId}) async {
    await _ensureTokenLoaded();
    final qp = (userId != null) ? '?user=$userId' : '';
    final url = Uri.parse('${_balanceBase}current-balance/$qp');
    final res = await http.get(url, headers: _jsonHeaders(auth: true));
    final env = _envelope(res);

    if (res.statusCode == 401) {
      await logout();
      _fail(env, 'Session expired. Please login again.');
    }
    if (!env.ok) _fail(env, 'Failed to load current balance.');
    return env.dataMap;
  }

  /// POST /api/balance/add/  { lbp_amount: "5000", usd_amount: "5" }
  Future<Map<String, dynamic>> addBalance({
    String? lbpAmount,
    String? usdAmount,
  }) async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_balanceBase}add/');
    final payload = {
      if (lbpAmount != null) 'lbp_amount': lbpAmount,
      if (usdAmount != null) 'usd_amount': usdAmount,
    };
    final res = await http.post(url,
        headers: _jsonHeaders(auth: true), body: jsonEncode(payload));
    final env = _envelope(res);

    if (res.statusCode == 401) {
      await logout();
      _fail(env, 'Session expired. Please login again.');
    }
    if (!env.ok) _fail(env, 'Failed to add balance.');
    // Usually returns { message, new_balances: [...] } under data
    return env.dataMap;
  }

  /// GET /api/balance/schema/
  Future<Map<String, dynamic>> getBalanceSchema() async {
    await _ensureTokenLoaded();
    final url = Uri.parse('${_balanceBase}schema/');
    final res = await http.get(url, headers: _jsonHeaders(auth: true));
    final env = _envelope(res);

    if (res.statusCode == 401) {
      await logout();
      _fail(env, 'Session expired. Please login again.');
    }
    if (!env.ok) _fail(env, 'Failed to load balance schema.');
    return env.dataMap;
  }

  /// GET /api/balance/history/?page=...&date_from=YYYY-MM-DD&...
  /// Returns the inner `data`: { count, page, page_size, results: [...] }
  Future<Map<String, dynamic>> getBalanceHistory({
    int page = 1,
    int? pageSize,
    DateTime? dateFrom,
    DateTime? dateTo,
    bool? status,
    int? currencyId,
    bool? distinctUsers,
    List<int>? userIds,
    bool? includeFilters,
  }) async {
    await _ensureTokenLoaded();

    String fmt(DateTime dt) {
      final y = dt.year.toString().padLeft(4, '0');
      final m = dt.month.toString().padLeft(2, '0');
      final d = dt.day.toString().padLeft(2, '0');
      return '$y-$m-$d';
    }

    final qp = <String, String>{'page': page.toString()};
    if (pageSize != null) qp['page_size'] = pageSize.toString();
    if (dateFrom != null) qp['date_from'] = fmt(dateFrom);
    if (dateTo != null) qp['date_to'] = fmt(dateTo);
    if (status != null) qp['status'] = status.toString(); // "true"/"false"
    if (currencyId != null) qp['currency'] = currencyId.toString();
    if (distinctUsers != null) qp['distinct_users'] = distinctUsers.toString();
    if (userIds != null && userIds.isNotEmpty) {
      qp['user_ids'] = userIds.join(',');
    }
    if (includeFilters != null) {
      qp['include_filters'] = includeFilters ? '1' : '0';
    }

    final uri =
        Uri.parse('${_balanceBase}history/').replace(queryParameters: qp);
    final res = await http.get(uri, headers: _jsonHeaders(auth: true));
    final env = _envelope(res);

    if (res.statusCode == 401) {
      await logout();
      _fail(env, 'Session expired. Please login again.');
    }
    if (!env.ok) _fail(env, 'Failed to load balance history.');
    return env.dataMap;
  }

  // ───────────────── HOME ─────────────────

  /// GET /api/home/groups-with-products/
  /// Returns a list of sections:
  /// [ { id, name, details: [ { id, name, avatar } ] } ]
  Future<List<dynamic>> getGroupsWithProducts() async {
    await _ensureTokenLoaded();

    // Prefer a dedicated base if you expose it; otherwise fall back to base + "home/".
    final String base =
        (AppEnv.homeBase.isNotEmpty) ? AppEnv.homeBase : '${AppEnv.base}home/';

    final url = Uri.parse('${base}groups-with-products/');
    final res = await http.get(url, headers: _jsonHeaders(auth: true));

    // Auth handling
    if (res.statusCode == 401) {
      await logout();
      throw Exception('Session expired. Please login again.');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      _throwIfMaintenance(res.statusCode);
      throw Exception('Failed to load groups (HTTP ${res.statusCode}).');
    }

    // Decode raw JSON (this endpoint returns a plain list)
    final ct = (res.headers['content-type'] ?? '').toLowerCase();
    if (!ct.contains('application/json')) {
      throw Exception('Unexpected response type from server.');
    }

    final decoded = jsonDecode(_bodyText(res));

    if (decoded is List) {
      return decoded; // happy path (plain list)
    }

    if (decoded is Map<String, dynamic>) {
      // Be tolerant if backend wraps under {data: [...] } or {results: [...] }
      final maybe = decoded['data'] ?? decoded['results'];
      if (maybe is List) return maybe;
    }

    // Nothing usable
    return <dynamic>[];
  }

  /// GET /api/home/products-without-groups/
  /// Returns a plain list:
  /// [ { id: <string>, name, alt, sector_name, ... } ]
  Future<List<dynamic>> getProductsWithoutGroups() async {
    await _ensureTokenLoaded();

    final String base =
        (AppEnv.homeBase.isNotEmpty) ? AppEnv.homeBase : '${AppEnv.base}home/';

    final url = Uri.parse('${base}products-without-groups/');
    final res = await http.get(url, headers: _jsonHeaders(auth: true));

    if (res.statusCode == 401) {
      await logout();
      throw Exception('Session expired. Please login again.');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      _throwIfMaintenance(res.statusCode);
      throw Exception(
          'Failed to load products without groups (HTTP ${res.statusCode}).');
    }

    final ct = (res.headers['content-type'] ?? '').toLowerCase();
    if (!ct.contains('application/json')) {
      throw Exception('Unexpected response type from server.');
    }

    final decoded = jsonDecode(_bodyText(res));

    if (decoded is List) {
      return decoded;
    }

    if (decoded is Map<String, dynamic>) {
      final maybe = decoded['data'] ?? decoded['results'];
      if (maybe is List) return maybe;
    }

    return <dynamic>[];
  }

// ───────────────── ONLINE ─────────────────

  /// GET /api/online/group-details/{groupDetailId}/brands/?gsd={optionalSubdetailId}&currency={LBP|USD}
  /// Returns a single "screen payload" (tabs + brands for active tab only).
  Future<OnlineBrandsPayload> getOnlineBrandsPayload({
    required int groupDetailId,
    required String currency,
    int? gsd,
  }) async {
    // Ensure we have an in-memory token. Do NOT blindly overwrite a valid
    // in-memory token with a transient empty SharedPreferences read.
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    // Prefer a dedicated base if you expose it; otherwise fall back to base + "home/".
    final String base = (AppEnv.onlineBase.isNotEmpty)
        ? AppEnv.onlineBase
        : '${AppEnv.base}online/';

    final qp = <String, String>{'currency': currency.toUpperCase()};
    if (gsd != null) qp['gsd'] = gsd.toString();

    final url = Uri.parse('${base}group-details/$groupDetailId/brands/')
        .replace(queryParameters: qp);

    http.Response res = await http.get(url, headers: _jsonHeaders(auth: true));

    // If credentials were not provided right after login, retry a couple times
    // with a short backoff and a token reload.
    if (res.statusCode == 401) {
      for (final ms in const [60, 180]) {
        await Future.delayed(Duration(milliseconds: ms));
        await _forceReloadToken();
        if (_token == null || _token!.isEmpty) continue;
        res = await http.get(url, headers: _jsonHeaders(auth: true));
        if (res.statusCode != 401) break;
      }
    }

    if (res.statusCode == 401) {
      // Only clear the session if we *actually* have a token and it's still rejected.
      if (_token != null && _token!.isNotEmpty) {
        await logout();
      }
      throw Exception('Session expired. Please login again.');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      _throwIfMaintenance(res.statusCode);
      throw Exception('Failed to load brands (HTTP ${res.statusCode}).');
    }

    final ct = (res.headers['content-type'] ?? '').toLowerCase();
    if (!ct.contains('application/json')) {
      throw Exception('Unexpected response type from server.');
    }

    final decoded = jsonDecode(_bodyText(res));
    if (decoded is Map<String, dynamic>) {
      return OnlineBrandsPayload.fromJson(decoded);
    }

    throw Exception('Unexpected brands response shape.');
  }

  /// GET /api/online/product-details/brands/?q=<string>&search=<mode>&gsd=<optionalSubdetailId>&currency={LBP|USD}
  ///
  /// Used by Home "Other Products" cards where we don't have a numeric groupDetailId.
  /// The backend response schema matches getOnlineBrandsPayload().
  Future<OnlineBrandsPayload> getOnlineProductBrandsPayload({
    required String q,
    String? searchMode,
    required String currency,
    int? gsd,
  }) async {
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    final String base = (AppEnv.onlineBase.isNotEmpty)
        ? AppEnv.onlineBase
        : '${AppEnv.base}online/';

    final qp = <String, String>{
      'currency': currency.toUpperCase(),
      'q': q,
    };
    final sm = (searchMode ?? '').trim();
    if (sm.isNotEmpty) qp['search'] = sm;
    if (gsd != null) qp['gsd'] = gsd.toString();

    final url = Uri.parse('${base}product-details/brands/')
        .replace(queryParameters: qp);

    http.Response res = await http.get(url, headers: _jsonHeaders(auth: true));

    if (res.statusCode == 401) {
      for (final ms in const [60, 180]) {
        await Future.delayed(Duration(milliseconds: ms));
        await _forceReloadToken();
        if (_token == null || _token!.isEmpty) continue;
        res = await http.get(url, headers: _jsonHeaders(auth: true));
        if (res.statusCode != 401) break;
      }
    }

    if (res.statusCode == 401) {
      if (_token != null && _token!.isNotEmpty) {
        await logout();
      }
      throw Exception('Session expired. Please login again.');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      _throwIfMaintenance(res.statusCode);
      // Backend typically returns {"detail": "..."} for no match; keep it readable.
      Map<String, dynamic>? decoded;
      try {
        final text = _bodyText(res);
        if (text.isNotEmpty) {
          final d = jsonDecode(text);
          if (d is Map<String, dynamic>) decoded = d;
        }
      } catch (_) {
        // ignore JSON parse errors; fall back to generic HTTP message
      }

      final detail = decoded?['detail']?.toString().trim();
      if (detail != null && detail.isNotEmpty) {
        throw Exception(detail);
      }
      throw Exception('Failed to load brands (HTTP ${res.statusCode}).');
    }

    final ct = (res.headers['content-type'] ?? '').toLowerCase();
    if (!ct.contains('application/json')) {
      throw Exception('Unexpected response type from server.');
    }

    final decoded = jsonDecode(_bodyText(res));
    if (decoded is Map<String, dynamic>) {
      return OnlineBrandsPayload.fromJson(decoded);
    }

    throw Exception('Unexpected brands response shape.');
  }

  /// GET /api/online/customer-info/?account_number=...&group_subdetail_id=...
  ///
  /// Used when a subdetail tab has `has_info=true` (customer lookup before showing brands).
  Future<OnlineCustomerInfoResponse> getOnlineCustomerInfo({
    required String accountNumber,
    required int groupSubdetailId,
    String? currency,
  }) async {
    await _ensureTokenLoaded();

    final base = AppEnv.onlineBase;
    final qp = <String, String>{
      'account_number': accountNumber.trim(),
      'group_subdetail_id': groupSubdetailId.toString(),
    };

    final c = (currency ?? '').trim();
    if (c.isNotEmpty) {
      qp['currency'] = c;
    }

    final url = Uri.parse('${base}customer-info/').replace(queryParameters: qp);

    http.Response res = await http.get(url, headers: _jsonHeaders(auth: true));

    // Retry on early 401 right after login (same pattern as other online endpoints).
    if (res.statusCode == 401) {
      for (final ms in const [60, 180]) {
        await Future.delayed(Duration(milliseconds: ms));
        await _forceReloadToken();
        if (_token == null || _token!.isEmpty) continue;
        res = await http.get(url, headers: _jsonHeaders(auth: true));
        if (res.statusCode != 401) break;
      }
    }

    if (res.statusCode == 401) {
      if (_token != null && _token!.isNotEmpty) {
        await logout();
      }
      throw Exception('Session expired. Please login again.');
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      _throwIfMaintenance(res.statusCode);
      Map<String, dynamic>? decoded;
      try {
        final text = _bodyText(res);
        if (text.isNotEmpty) {
          final d = jsonDecode(text);
          if (d is Map<String, dynamic>) decoded = d;
        }
      } catch (_) {
        // fallthrough
      }

      String? _firstNonEmpty(Map<String, dynamic>? m) {
        if (m == null) return null;
        for (final k in const ['message', 'error', 'detail']) {
          final v = m[k];
          if (v == null) continue;
          final s = v.toString().trim();
          if (s.isNotEmpty) return s;
        }
        return null;
      }

      final msg = _firstNonEmpty(decoded);
      if (msg != null && msg.isNotEmpty) {
        throw Exception(msg);
      }

      throw Exception('Failed to load customer info (HTTP ${res.statusCode}).');
    }

    final decoded = jsonDecode(_bodyText(res));
    if (decoded is Map<String, dynamic>) {
      return OnlineCustomerInfoResponse.fromJson(decoded);
    }
    throw Exception('Unexpected customer-info response shape.');
  }

  /// GET /api/online/product-dictionary/lookup/
  ///
  /// Pass either [product] or [groupTab] (not both).
  Future<List<Map<String, dynamic>>> getProductDictionaryLookup({
    required String user,
    String? product,
    int? groupTab,
    required String dataKey,
  }) async {
    await _ensureTokenLoaded();

    final qp = <String, String>{
      'user': user.trim(),
      'data_key': dataKey.trim(),
    };
    if (product != null && product.trim().isNotEmpty) {
      qp['product'] = product.trim();
    }
    if (groupTab != null) {
      qp['group_tab'] = groupTab.toString();
    }

    final url = Uri.parse('${AppEnv.onlineBase}product-dictionary/lookup/')
        .replace(queryParameters: qp);

    http.Response res = await http.get(url, headers: _jsonHeaders(auth: true));

    if (res.statusCode == 401) {
      for (final ms in const [60, 180]) {
        await Future.delayed(Duration(milliseconds: ms));
        await _forceReloadToken();
        if (_token == null || _token!.isEmpty) continue;
        res = await http.get(url, headers: _jsonHeaders(auth: true));
        if (res.statusCode != 401) break;
      }
    }

    if (res.statusCode == 401) {
      if (_token != null && _token!.isNotEmpty) await logout();
      throw Exception('Session expired. Please login again.');
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      _throwIfMaintenance(res.statusCode);
      throw Exception('Lookup failed (HTTP ${res.statusCode}).');
    }

    final decoded = jsonDecode(_bodyText(res));
    if (decoded is List) {
      return decoded.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  /// POST /api/online/cv/receiver-info/
  ///
  /// Body: {"receiver_number": "..."}
  Future<OnlineCvReceiverInfoResponse> postOnlineCvReceiverInfo({
    required String receiverNumber,
  }) async {
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    final base = AppEnv.onlineBase;
    final url = Uri.parse('${base}cv/receiver-info/');

    http.Response res = await http.post(
      url,
      headers: _jsonHeaders(auth: true),
      body: jsonEncode({'receiver_number': receiverNumber.trim()}),
    );

    // Retry on early 401 right after login (same pattern as other online endpoints).
    if (res.statusCode == 401) {
      for (final ms in const [60, 180]) {
        await Future.delayed(Duration(milliseconds: ms));
        await _forceReloadToken();
        if (_token == null || _token!.isEmpty) continue;
        res = await http.post(
          url,
          headers: _jsonHeaders(auth: true),
          body: jsonEncode({'receiver_number': receiverNumber.trim()}),
        );
        if (res.statusCode != 401) break;
      }
    }

    if (res.statusCode == 401) {
      if (_token != null && _token!.isNotEmpty) {
        await logout();
      }
      throw Exception('Session expired. Please login again.');
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      _throwIfMaintenance(res.statusCode);
      Map<String, dynamic>? decoded;
      try {
        final t = _bodyText(res);
        if (t.isNotEmpty) {
          final d = jsonDecode(t);
          if (d is Map<String, dynamic>) decoded = d;
        }
      } catch (_) {
        // ignore
      }

      String? _firstNonEmpty(Map<String, dynamic>? m) {
        if (m == null) return null;
        for (final k in const ['message', 'error', 'detail']) {
          final v = m[k];
          if (v == null) continue;
          final s = v.toString().trim();
          if (s.isNotEmpty) return s;
        }
        return null;
      }

      final msg = _firstNonEmpty(decoded);
      if (msg != null && msg.isNotEmpty) {
        throw Exception(msg);
      }

      throw Exception('Receiver lookup failed (HTTP ${res.statusCode}).');
    }

    final decoded = jsonDecode(_bodyText(res));
    if (decoded is Map<String, dynamic>) {
      return OnlineCvReceiverInfoResponse.fromJson(decoded);
    }

    throw Exception('Unexpected receiver-info response shape.');
  }

  /// GET /api/online/prepaid/stock-by-brand/
  ///
  /// Prepaid card stock grouped by brand, with cascading filters.
  /// `*_ids` are sent as comma lists (?brand_ids=1,2). Single + list are merged
  /// server-side. Returns the raw envelope:
  /// { success, message, applied, brand_count, total_quantity, results: [...] }
  Future<Map<String, dynamic>> getPrepaidStockByBrand({
    List<int>? sectorIds,
    List<int>? categoryIds,
    List<int>? productIds,
    List<int>? brandIds,
    String? search,
    String? consumed,
    String? order,
  }) async {
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    final base = AppEnv.onlineBase;

    final qp = <String, String>{};
    void addIds(String key, List<int>? ids) {
      if (ids != null && ids.isNotEmpty) qp[key] = ids.join(',');
    }

    addIds('sector_ids', sectorIds);
    addIds('category_ids', categoryIds);
    addIds('product_ids', productIds);
    addIds('brand_ids', brandIds);

    final q = (search ?? '').trim();
    if (q.isNotEmpty) qp['search'] = q;
    final c = (consumed ?? '').trim();
    if (c.isNotEmpty) qp['consumed'] = c;
    final o = (order ?? '').trim();
    if (o.isNotEmpty) qp['order'] = o;

    final url = Uri.parse('${base}prepaid/stock-by-brand/')
        .replace(queryParameters: qp.isEmpty ? null : qp);

    return _getJsonMap(url, auth: true);
  }

  // ───────────────── TERRANET STOCK (superuser) ─────────────────

  /// GET /api/online/terranet/stock/
  ///
  /// Last completed stock reading with its age. Never blocks — the reading
  /// itself is taken by [refreshTerranetStock]. Read-only: nothing here can
  /// spend a card.
  Future<Map<String, dynamic>> getTerranetStock() async {
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    final url = Uri.parse('${AppEnv.onlineBase}terranet/stock/');
    return _getJsonMap(url, auth: true);
  }

  /// POST /api/online/terranet/stock/refresh/
  ///
  /// Queues a reading — 202 with a job_id, or 200 with queued:false when one is
  /// already running (that job is reused rather than stacking another).
  ///
  /// Explicit user action ONLY. The reading drives the same single browser
  /// worker that places refills and issues vouchers, so a refresh taken during
  /// trading puts a real purchase about 40 seconds behind it. Never call this
  /// from a timer, a cron, or a pull-to-refresh.
  Future<Map<String, dynamic>> refreshTerranetStock() async {
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    final url = Uri.parse('${AppEnv.onlineBase}terranet/stock/refresh/');
    final res = await http.post(url, headers: _jsonHeaders(auth: true));
    final env = _envelope(res);
    if (!env.ok) {
      _fail(env,
          'Failed to queue a TerraNet stock reading (HTTP ${env.status}).');
    }
    return env.body ?? const <String, dynamic>{};
  }

  // ───────────────── ACCOUNT / ORDER ─────────────────

  /// GET /api/account/online-purchase/
  ///
  /// Used to render the purchase page (pricing + required params) before submitting the order.
  Future<OnlinePurchaseOrderResponse> getOnlinePurchaseOrder({
    required String currency,
    required int brandId,
    required int groupSubdetailId,
    required int quantity,
    Map<String, dynamic>? criteriaInfo,
  }) async {
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    final String base = '${AppEnv.base}account/';

    final qp = <String, String>{
      'brand_id': brandId.toString(),
      'currency': currency.trim().toUpperCase(),
      'quantity': quantity.toString(),
      'group_subdetail_id': groupSubdetailId.toString(),
    };

    if (criteriaInfo != null && criteriaInfo.isNotEmpty) {
      qp['criteria_info'] = jsonEncode(criteriaInfo);
    }

    final url =
        Uri.parse('${base}online-purchase/').replace(queryParameters: qp);

    http.Response res = await http.get(url, headers: _jsonHeaders(auth: true));

    if (res.statusCode == 401) {
      await logout();
      throw Exception('Session expired. Please login again.');
    }

    final decodedAny = () {
      try {
        return jsonDecode(_bodyText(res));
      } catch (_) {
        return null;
      }
    }();

    _lastEnv = ApiEnvelope(
      status: res.statusCode,
      body: decodedAny is Map<String, dynamic> ? decodedAny : null,
    );

    if (res.statusCode < 200 || res.statusCode >= 300) {
      _throwIfMaintenance(res.statusCode);
      String? _firstNonEmpty(Map<String, dynamic>? m) {
        if (m == null) return null;
        for (final k in const ['message', 'error', 'detail']) {
          final v = m[k];
          if (v == null) continue;
          final s = v.toString().trim();
          if (s.isNotEmpty) return s;
        }
        return null;
      }

      final msg = _firstNonEmpty(
          decodedAny is Map<String, dynamic> ? decodedAny : null);
      if (msg != null && msg.isNotEmpty) {
        throw Exception(msg);
      }
      throw Exception('Order preview failed (HTTP ${res.statusCode}).');
    }

    if (decodedAny is Map<String, dynamic>) {
      final r = OnlinePurchaseOrderResponse.fromJson(decodedAny);
      if (!r.success) {
        throw Exception(r.error ?? r.message);
      }
      return r;
    }

    throw Exception('Unexpected order preview response shape.');
  }

  /// POST /api/account/online-purchase/
  ///
  /// Submits an order created by the purchase page.
  Future<OnlinePurchasePostResponse> postOnlinePurchaseOrder({
    required String orderUuid,
    required String currency,
    required int brandId,
    required int groupSubdetailId,
    required int quantity,
    String? pin,
    String? clientname,
    required Map<String, String> params,
    Map<String, dynamic>? criteriaInfo,
  }) async {
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    final String base = '${AppEnv.base}account/';
    final url = Uri.parse('${base}online-purchase/');

    final body = <String, dynamic>{
      'order_uuid': orderUuid,
      'brand_id': brandId,
      'currency': currency.trim().toUpperCase(),
      'quantity': quantity,
      'group_subdetail_id': groupSubdetailId,
      'clientname': (clientname ?? '').trim(),
      'params': params,
    };

    // Only include PIN when it's used (backend can decide to enforce/ignore).
    if (pin != null) {
      body['pin'] = pin;
    }

    if (criteriaInfo != null && criteriaInfo.isNotEmpty) {
      body['criteria_info'] = criteriaInfo;
    }

    http.Response res = await http.post(
      url,
      headers: _jsonHeaders(auth: true),
      body: jsonEncode(body),
    );

    if (res.statusCode == 401) {
      await logout();
      throw Exception('Session expired. Please login again.');
    }

    final decodedAny = () {
      try {
        return jsonDecode(_bodyText(res));
      } catch (_) {
        return null;
      }
    }();

    _lastEnv = ApiEnvelope(
      status: res.statusCode,
      body: decodedAny is Map<String, dynamic> ? decodedAny : null,
    );

    if (res.statusCode < 200 || res.statusCode >= 300) {
      _throwIfMaintenance(res.statusCode);
      String? _firstNonEmpty(Map<String, dynamic>? m) {
        if (m == null) return null;
        for (final k in const ['message', 'error', 'detail']) {
          final v = m[k];
          if (v == null) continue;
          final s = v.toString().trim();
          if (s.isNotEmpty) return s;
        }
        return null;
      }

      final msg = _firstNonEmpty(
          decodedAny is Map<String, dynamic> ? decodedAny : null);
      if (msg != null && msg.isNotEmpty) {
        throw Exception(msg);
      }
      throw Exception('Purchase failed (HTTP ${res.statusCode}).');
    }

    if (decodedAny is Map<String, dynamic>) {
      final r = OnlinePurchasePostResponse.fromJson(decodedAny);
      if (!r.success) {
        throw Exception(r.error ?? r.message);
      }
      return r;
    }

    throw Exception('Unexpected purchase response shape.');
  }

  /// POST /api/account/online-purchase/cooldown/
  ///
  /// Seconds left before this brand's sector may be bought again with these
  /// params (the provider refuses a second order for the same ID inside its
  /// window). Drives the Buy-button countdown. Advisory: any failure (old
  /// server without the endpoint, network) returns 0; the purchase POST still
  /// refuses on the server.
  Future<int> postOnlinePurchaseCooldown({
    required int brandId,
    required Map<String, String> params,
  }) async {
    try {
      await _ensureTokenLoaded();
      if (_token == null || _token!.isEmpty) return 0;

      final url = Uri.parse('${AppEnv.base}account/online-purchase/cooldown/');
      final res = await http.post(
        url,
        headers: _jsonHeaders(auth: true),
        body: jsonEncode({'brand_id': brandId, 'params': params}),
      );
      if (res.statusCode != 200) return 0;

      final decoded = jsonDecode(_bodyText(res));
      if (decoded is! Map) return 0;
      final data = decoded['data'];
      if (data is! Map) return 0;
      return retryAfterSeconds(data);
    } catch (_) {
      return 0;
    }
  }

  /// `retry_after_seconds` from a response body (purchase refusal or the
  /// cooldown probe), 0 when absent.
  static int retryAfterSeconds(Map? body) {
    final v = body?['retry_after_seconds'];
    final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    return n > 0 ? n : 0;
  }

  /// POST /api/account/online-purchase/validity-check/
  ///
  /// The purchase page's "Validate" button: checks the player/account ID with
  /// the provider. Returns the JSON body for every status (400 = missing input
  /// or provider unavailable, 429 = too many checks) so the caller can show
  /// `message`; only a 401 throws. On success: data = {valid, name, message}.
  Future<Map<String, dynamic>> postOnlinePurchaseValidityCheck({
    required int brandId,
    required Map<String, String> params,
  }) async {
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    final url =
        Uri.parse('${AppEnv.base}account/online-purchase/validity-check/');

    final res = await http.post(
      url,
      headers: _jsonHeaders(auth: true),
      body: jsonEncode({'brand_id': brandId, 'params': params}),
    );

    if (res.statusCode == 401) {
      await logout();
      throw Exception('Session expired. Please login again.');
    }
    _throwIfMaintenance(res.statusCode);

    dynamic decoded;
    try {
      decoded = jsonDecode(_bodyText(res));
    } catch (_) {
      decoded = null;
    }
    if (decoded is Map) {
      final body = decoded.cast<String, dynamic>();
      if ((body['message'] ?? '').toString().trim().isEmpty) {
        body['message'] = res.statusCode == 429
            ? 'Too many checks. Please wait a minute.'
            : 'The ID check failed (HTTP ${res.statusCode}).';
      }
      return body;
    }
    return <String, dynamic>{
      'success': false,
      'message': 'The ID check failed (HTTP ${res.statusCode}).',
    };
  }

  /// POST /api/account/online-purchase/order-check/
  ///
  /// IMPORTANT: this endpoint can return HTTP 400 with a valid JSON body
  /// like {success:false, message:"Order not found"}. We must NOT throw on
  /// non-2xx here; the caller decides how to present the message.
  Future<Map<String, dynamic>> postOnlinePurchaseOrderCheck({
    required String orderNumber,
    required String sectorName,
    required int transactionId,
  }) async {
    await _ensureTokenLoaded();
    if (_token == null || _token!.isEmpty) {
      await _forceReloadToken();
    }

    final url = Uri.parse('${AppEnv.base}account/online-purchase/order-check/');

    http.Response res = await http.post(
      url,
      headers: _jsonHeaders(auth: true),
      body: jsonEncode({
        'order_number': orderNumber,
        'sector_name': sectorName,
        'transaction_id': transactionId,
      }),
    );

    if (res.statusCode == 401) {
      await logout();
      throw Exception('Session expired. Please login again.');
    }

    final text = _bodyText(res);
    dynamic decodedAny;
    if (text.trim().isNotEmpty) {
      try {
        decodedAny = jsonDecode(text);
      } catch (_) {
        decodedAny = null;
      }
    }

    Map<String, dynamic> body;
    if (decodedAny is Map<String, dynamic>) {
      body = decodedAny;
    } else if (decodedAny is Map) {
      body = decodedAny.cast<String, dynamic>();
    } else {
      // Non-JSON body or JSON that isn't an object.
      body = <String, dynamic>{
        'success': false,
        'message': 'Invalid provider response',
        if (text.trim().isNotEmpty) 'detail': text,
      };
    }

    // Remember server message for UI banners/snackbars.
    _lastEnv = ApiEnvelope(status: res.statusCode, body: body);

    // Return body regardless of HTTP status; caller uses success/message.
    return body;
  }

  String? _parseFilenameFromContentDisposition(String? header) {
    final raw = header?.trim();
    if (raw == null || raw.isEmpty) return null;

    final star = RegExp(r"filename\*=UTF-8''([^;]+)", caseSensitive: false)
        .firstMatch(raw);
    if (star != null) {
      final encoded = star.group(1)?.trim();
      if (encoded != null && encoded.isNotEmpty) {
        return Uri.decodeFull(encoded).replaceAll('"', '').trim();
      }
    }

    final normal =
        RegExp(r'filename="?([^";]+)"?', caseSensitive: false).firstMatch(raw);
    final value = normal?.group(1)?.trim();
    if (value == null || value.isEmpty) return null;
    return value.replaceAll('"', '').trim();
  }

  Future<DownloadedFile> _getBinary(
    Uri url, {
    bool auth = false,
    String? fallbackFilename,
    DownloadCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const DownloadCancelledException();
    }
    if (auth) await _ensureTokenLoaded();

    final headers = <String, String>{
      'Accept':
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet, application/octet-stream, application/json',
    };
    if (auth && _token != null && _token!.isNotEmpty) {
      headers['Authorization'] = 'Token $_token';
    }

    final client = http.Client();
    cancelToken?.attach(client);

    late final http.Response res;
    try {
      res = await client.get(url, headers: headers);
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) {
        throw const DownloadCancelledException();
      }
      rethrow;
    } finally {
      cancelToken?.detach(client);
      client.close();
    }

    if (cancelToken?.isCancelled ?? false) {
      throw const DownloadCancelledException();
    }

    final contentType = res.headers['content-type']?.trim();

    if (res.statusCode < 200 || res.statusCode >= 300) {
      final text = _bodyText(res);
      Map<String, dynamic> body = const <String, dynamic>{};
      if (text.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map<String, dynamic>) {
            body = decoded;
          } else if (decoded is Map) {
            body = decoded.cast<String, dynamic>();
          } else {
            body = <String, dynamic>{'detail': text};
          }
        } catch (_) {
          body = <String, dynamic>{'detail': text};
        }
      }
      final env = ApiEnvelope(status: res.statusCode, body: body);
      _lastEnv = env;
      _fail(env, 'Request failed (HTTP ${env.status}).');
    }

    if ((contentType ?? '').toLowerCase().contains('application/json')) {
      final text = _bodyText(res);
      Map<String, dynamic> body = const <String, dynamic>{};
      if (text.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map<String, dynamic>) {
            body = decoded;
          } else if (decoded is Map) {
            body = decoded.cast<String, dynamic>();
          } else {
            body = <String, dynamic>{'detail': text};
          }
        } catch (_) {
          body = <String, dynamic>{'detail': text};
        }
      }
      final env = ApiEnvelope(status: res.statusCode, body: body);
      _lastEnv = env;
      _fail(env, 'Export returned JSON instead of a file.');
    }

    final filename = _parseFilenameFromContentDisposition(
          res.headers['content-disposition'],
        ) ??
        fallbackFilename ??
        'export.bin';

    return DownloadedFile(
      bytes: res.bodyBytes,
      filename: filename,
      contentType: contentType,
    );
  }

  // ───────────────── ACCOUNT / TRANSACTIONS ─────────────────

  /// GET /api/account/transactions/
  ///
  /// Returns a plain JSON object:
  /// { meta, summary?, items: [...] }
  Future<Map<String, dynamic>> getTransactions({
    String? dateFrom,
    String? dateTo,
    int limit = 50,
    String? cursor,
    bool includeSummary = true,
    bool includeFilters = true,
    bool includeBalance = true,
    String? currency,
    String? status,
    String? statusGroup,
    String? q,
    int? userId,
    int? sectorId,
    int? categoryId,
    int? productId,
    int? brandId,
    bool? brandNotNull,
  }) async {
    final qp = <String, String>{
      if (statusGroup != null && statusGroup.isNotEmpty)
        'status_group': statusGroup,
      if (dateFrom != null && dateFrom.isNotEmpty) 'date_from': dateFrom,
      if (dateTo != null && dateTo.isNotEmpty) 'date_to': dateTo,
      'limit': '$limit',
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      'include_summary': includeSummary ? '1' : '0',
      'include_filters': includeFilters ? '1' : '0',
      'include_balance': includeBalance ? '1' : '0',
      if (currency != null && currency.trim().isNotEmpty)
        'currency': currency.trim().toUpperCase(),
      if (status != null && status.trim().isNotEmpty) 'status': status.trim(),
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      if (userId != null) 'user_id': '$userId',
      if (sectorId != null) 'sector_id': '$sectorId',
      if (categoryId != null) 'category_id': '$categoryId',
      if (productId != null) 'product_id': '$productId',
      if (brandId != null) 'brand_id': '$brandId',
      if (brandNotNull != null) 'brand_not_null': brandNotNull ? '1' : '0',
    };

    final url = Uri.parse('${AppEnv.base}account/transactions/')
        .replace(queryParameters: qp);
    return _getJsonMap(url, auth: true);
  }

  /// GET /api/account/transactions/status/?ids=1,2,3
  ///
  /// Returns { items: [{id, status}] } — current status only, for refreshing
  /// rows still in progress without reloading the list.
  Future<Map<String, dynamic>> getTransactionStatuses({
    required List<int> ids,
  }) async {
    final url = Uri.parse('${AppEnv.base}account/transactions/status/')
        .replace(queryParameters: {'ids': ids.join(',')});
    return _getJsonMap(url, auth: true);
  }

  /// GET /api/account/transactions/today/
  ///
  /// Today's completed sales for the Home card:
  /// { date, count, processing, currencies: [{currency, count,
  ///   customer_price, dealer_price?, d_profit?}] }. Throws on an older
  /// backend without the endpoint (callers hide the card).
  Future<Map<String, dynamic>> getTransactionsToday() async {
    final url = Uri.parse('${AppEnv.base}account/transactions/today/');
    return _getJsonMap(url, auth: true);
  }

  /// GET /api/account/transactions/daily/?days=N
  ///
  /// Completed sales per day for the Wallet chart: {from, to, days,
  /// currencies: [{currency, count, days: [{date, count, customer_price,
  /// d_profit?, a_profit?}]}]}. Throws on an older backend (chart hidden).
  Future<Map<String, dynamic>> getTransactionsDaily({int days = 30}) async {
    final url = Uri.parse('${AppEnv.base}account/transactions/daily/')
        .replace(queryParameters: {'days': '$days'});
    return _getJsonMap(url, auth: true);
  }

  // ───────────────── SAVED NUMBERS / STARRED BRANDS ─────────────────

  /// GET /api/auth/saved-numbers/ -> {results: [{id, number, name}]}
  Future<Map<String, dynamic>> getSavedNumbers() {
    final url = Uri.parse('${AppEnv.authBase}saved-numbers/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  /// Saves a number with a name; the same number again renames it.
  Future<Map<String, dynamic>> postSavedNumber({
    required String number,
    required String name,
  }) {
    final url = Uri.parse('${AppEnv.authBase}saved-numbers/');
    return _sendJsonMap(url,
        method: 'POST', auth: true, body: {'number': number, 'name': name});
  }

  Future<Map<String, dynamic>> patchSavedNumber(
    int id, {
    String? number,
    String? name,
  }) {
    final url = Uri.parse('${AppEnv.authBase}saved-numbers/$id/');
    return _sendJsonMap(url, method: 'PATCH', auth: true, body: {
      if (number != null) 'number': number,
      if (name != null) 'name': name,
    });
  }

  Future<Map<String, dynamic>> deleteSavedNumber(int id) {
    final url = Uri.parse('${AppEnv.authBase}saved-numbers/$id/');
    return _sendJsonMap(url, method: 'DELETE', auth: true);
  }

  /// GET /api/auth/favorite-brands/ -> {results: [{brand_id, label, name,
  /// product_label, avatar, group_detail_id, group_subdetail_id, available}]}
  Future<Map<String, dynamic>> getFavoriteBrands() {
    final url = Uri.parse('${AppEnv.authBase}favorite-brands/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> postFavoriteBrand(int brandId) {
    final url = Uri.parse('${AppEnv.authBase}favorite-brands/');
    return _sendJsonMap(url,
        method: 'POST', auth: true, body: {'brand_id': brandId});
  }

  Future<Map<String, dynamic>> deleteFavoriteBrand(int brandId) {
    final url = Uri.parse('${AppEnv.authBase}favorite-brands/$brandId/');
    return _sendJsonMap(url, method: 'DELETE', auth: true);
  }

  /// GET /api/account/transactions/<id>/
  Future<Map<String, dynamic>> getTransactionDetail({
    required int id,
    bool includeBalance = false,
  }) async {
    final url = Uri.parse('${AppEnv.base}account/transactions/$id/')
        .replace(queryParameters: {
      'include_balance': includeBalance ? '1' : '0',
    });
    return _getJsonMap(url, auth: true);
  }

  /// Superuser only: cancel a Failed transaction with a negative "Reconciled"
  /// row instead of deleting it. Throws with the server's reason when refused.
  Future<Map<String, dynamic>> postTransactionReconcile({required int id}) async {
    final url = Uri.parse('${AppEnv.base}account/transactions/$id/reconcile/');
    return _sendJsonMap(url, method: 'POST', auth: true);
  }

  /// Export filtered transactions to Excel.
  ///
  /// Tries a few common endpoint shapes to tolerate backend route differences.
  Future<DownloadedFile> exportTransactionsExcel({
    String? dateFrom,
    String? dateTo,
    String? currency,
    String? status,
    String? q,
    int? userId,
    int? sectorId,
    int? categoryId,
    int? productId,
    int? brandId,
    bool? brandNotNull,
    DownloadCancelToken? cancelToken,
  }) async {
    final qp = <String, String>{
      if (dateFrom != null && dateFrom.isNotEmpty) 'date_from': dateFrom,
      if (dateTo != null && dateTo.isNotEmpty) 'date_to': dateTo,
      if (currency != null && currency.trim().isNotEmpty)
        'currency': currency.trim().toUpperCase(),
      if (status != null && status.trim().isNotEmpty) 'status': status.trim(),
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      if (userId != null) 'user_id': '$userId',
      if (sectorId != null) 'sector_id': '$sectorId',
      if (categoryId != null) 'category_id': '$categoryId',
      if (productId != null) 'product_id': '$productId',
      if (brandId != null) 'brand_id': '$brandId',
      if (brandNotNull != null) 'brand_not_null': brandNotNull ? '1' : '0',
    };

    final fallbackFilename = [
          'transaction_history',
          if (dateFrom != null && dateFrom.isNotEmpty) dateFrom,
          if (dateTo != null && dateTo.isNotEmpty) dateTo,
        ].join('_') +
        '.xlsx';

    final candidates = <Uri>[
      Uri.parse('${AppEnv.base}account/transactions/export/excel/')
          .replace(queryParameters: qp),
      Uri.parse('${AppEnv.base}account/transactions/export/')
          .replace(queryParameters: qp),
      Uri.parse('${AppEnv.base}account/transactions/excel/')
          .replace(queryParameters: qp),
    ];

    Object? lastError;
    for (var i = 0; i < candidates.length; i++) {
      final url = candidates[i];
      try {
        return await _getBinary(
          url,
          auth: true,
          fallbackFilename: fallbackFilename,
          cancelToken: cancelToken,
        );
      } catch (e) {
        lastError = e;
        final msg = e.toString().toLowerCase();
        final isLast = i == candidates.length - 1;
        final looksLike404 = msg.contains('404') || msg.contains('not found');
        if (!looksLike404 || isLast) rethrow;
      }
    }

    throw Exception(lastError?.toString() ?? 'Failed to export Excel file.');
  }

  /// GET account/dashboard/overview/ -> { meta, options, data }: everything the
  /// dashboard page draws, with the same period last year.
  Future<Map<String, dynamic>> getDashboardOverview({
    required String dateFrom,
    required String dateTo,
    required String chartTo,
    required String reportCurrency,
    String? group,
    int? userId,
  }) async {
    final url = Uri.parse('${AppEnv.base}account/dashboard/overview/')
        .replace(queryParameters: {
      'date_from': dateFrom,
      'date_to': dateTo,
      'chart_to': chartTo,
      'report_currency': reportCurrency,
      if (group != null) 'group': group,
      if (userId != null) 'user_id': '$userId',
    });
    return _getJsonMap(url, auth: true);
  }

  /// The signed-in user's saved dashboard charts.
  Future<List<Map<String, dynamic>>> getDashboardCharts() async {
    final m = await _getJsonMap(
        Uri.parse('${AppEnv.base}account/dashboard/charts/'),
        auth: true);
    return [
      for (final c in (m['charts'] as List?) ?? const [])
        if (c is Map) c.cast<String, dynamic>()
    ];
  }

  /// Adds a chart, or updates it when [id] is given.
  Future<Map<String, dynamic>> saveDashboardChart(
          int? id, Map<String, dynamic> body) =>
      _sendJsonMap(
        Uri.parse(
            '${AppEnv.base}account/dashboard/charts/${id == null ? '' : '$id/'}'),
        method: id == null ? 'POST' : 'PATCH',
        auth: true,
        body: body,
      );

  Future<void> deleteDashboardChart(int id) => _sendJsonMap(
        Uri.parse('${AppEnv.base}account/dashboard/charts/$id/'),
        method: 'DELETE',
        auth: true,
      );

  Future<Map<String, dynamic>> _sendJsonMap(
    Uri url, {
    required String method,
    bool auth = false,
    Map<String, dynamic>? body,
    Duration? timeout,
  }) async {
    if (auth) await _ensureTokenLoaded();

    late final Future<http.Response> pending;
    switch (method.toUpperCase()) {
      case 'POST':
        pending = http.post(
          url,
          headers: _jsonHeaders(auth: auth),
          body: body == null ? null : jsonEncode(body),
        );
        break;
      case 'PATCH':
        pending = http.patch(
          url,
          headers: _jsonHeaders(auth: auth),
          body: body == null ? null : jsonEncode(body),
        );
        break;
      case 'DELETE':
        pending = http.delete(
          url,
          headers: _jsonHeaders(auth: auth),
          body: body == null ? null : jsonEncode(body),
        );
        break;
      case 'GET':
        pending = http.get(url, headers: _jsonHeaders(auth: auth));
        break;
      default:
        throw Exception('Unsupported method: $method');
    }

    // `package:http` has no deadline of its own — without this a stalled
    // long-running job would keep the caller waiting forever.
    final http.Response res = timeout == null
        ? await pending
        : await pending.timeout(
            timeout,
            onTimeout: () => throw Exception(
              'Request timed out after ${timeout.inSeconds}s.',
            ),
          );

    final text = _bodyText(res);
    Map<String, dynamic> parsed = const <String, dynamic>{};
    if (text.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) {
          parsed = decoded;
        } else if (decoded is Map) {
          parsed = decoded.cast<String, dynamic>();
        } else {
          parsed = <String, dynamic>{'data': decoded};
        }
      } catch (_) {
        parsed = <String, dynamic>{'detail': text};
      }
    }

    if (res.statusCode == 401) {
      await logout();
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final env = ApiEnvelope(status: res.statusCode, body: parsed);
      _lastEnv = env;
      _fail(env, 'Request failed (HTTP ${env.status}).');
    }

    return parsed;
  }

  // ───────────────── PROVIDER BALANCE (main superusers) ─────────────────

  Uri _providerBalanceUrl(String path, [Map<String, String>? query]) =>
      Uri.parse('${AppEnv.base}provider-balance/$path/')
          .replace(queryParameters: query);

  Future<Map<String, dynamic>> getProviderBalance(String path,
          [Map<String, String>? query]) =>
      _sendJsonMap(_providerBalanceUrl(path, query),
          method: 'GET', auth: true);

  /// The live check waits on the provider, so it gets a longer deadline.
  Future<Map<String, dynamic>> postProviderBalance(
          String path, Map<String, dynamic> body) =>
      _sendJsonMap(_providerBalanceUrl(path),
          method: 'POST',
          auth: true,
          body: body,
          timeout: const Duration(seconds: 150));

  /// Uploads the workbook. Nothing is stored unless [save] is true.
  Future<Map<String, dynamic>> importProviderBalance({
    required int provider,
    required List<int> bytes,
    required String filename,
    String? tab,
    bool save = false,
  }) async {
    await _ensureTokenLoaded();
    final req = http.MultipartRequest('POST', _providerBalanceUrl('import'))
      ..headers.addAll(_jsonHeaders(auth: true, includeContentType: false))
      ..fields['provider'] = '$provider'
      ..files.add(
          http.MultipartFile.fromBytes('file', bytes, filename: filename));
    if (tab != null) req.fields['sheet'] = tab;
    if (save) req.fields['save'] = 'true';
    final env = _envelope(await http.Response.fromStream(await req.send()));
    if (!env.ok) {
      if (env.status == 401) await logout();
      _fail(env, 'Import failed (HTTP ${env.status}).');
    }
    return env.body ?? const <String, dynamic>{};
  }

  // ───────────────── WORKSPACE OPS ─────────────────

  Future<Map<String, dynamic>> getWorkspaceStatus() {
    final url = Uri.parse('${AppEnv.base}account/workspace-status/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> getWorkspaces() {
    final url = Uri.parse('${AppEnv.base}account/workspaces/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> getWorkspaceAuditSummary({
    bool verifyRemote = false,
    int limit = 200,
    int sampleLimit = 20,
  }) {
    final safeLimit = limit < 1 ? 1 : (limit > 10000 ? 10000 : limit);
    final safeSampleLimit =
        sampleLimit < 1 ? 1 : (sampleLimit > 500 ? 500 : sampleLimit);
    final qp = <String, String>{
      if (verifyRemote) 'verify_remote': '1',
      'limit': '$safeLimit',
      'sample_limit': '$safeSampleLimit',
    };
    final url = Uri.parse('${AppEnv.base}account/workspace-audit-summary/')
        .replace(queryParameters: qp);
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> workspaceTransactionCleanup({
    required String workspaceSlug,
    required int localTransactionId,
    required bool dryRun,
  }) {
    final url =
        Uri.parse('${AppEnv.base}account/workspace-transaction-cleanup/');
    return _sendJsonMap(
      url,
      method: 'POST',
      auth: true,
      body: <String, dynamic>{
        'workspace_slug': workspaceSlug.trim(),
        'local_transaction_id': localTransactionId,
        'dry_run': dryRun,
      },
    );
  }

  // ───────────────── ONLINE / CATALOG UPDATES ─────────────────

  /// Triggers one brand catalog-update job.
  ///
  /// [key] is the URL segment (e.g. `g2g`, `online_cards`, `cablevision`).
  Future<Map<String, dynamic>> runCatalogUpdate({
    required String key,
    required Duration timeout,
  }) {
    final url = Uri.parse('${AppEnv.onlineBase}catalog-updates/$key/run/');
    return _sendJsonMap(url, method: 'POST', auth: true, timeout: timeout);
  }

  // ───────────────── ONLINE / ALFA-TOUCH RESTRICTION ─────────────────

  /// Preview: active Alfa/Touch brands and which ones still lack a rule.
  Future<Map<String, dynamic>> getInputRuleRestrictPlan() {
    final url = Uri.parse('${AppEnv.onlineBase}input-rules/restrict-active/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  /// Tags the given brands; the server re-checks each one against its plan.
  Future<Map<String, dynamic>> applyInputRuleRestrict(List<int> brandIds) {
    final url = Uri.parse('${AppEnv.onlineBase}input-rules/restrict-active/');
    return _sendJsonMap(
      url,
      method: 'POST',
      auth: true,
      body: <String, dynamic>{'brand_ids': brandIds},
    );
  }

  // ───────────────── ONLINE / USER BRAND PROFIT ─────────────────

  Future<Map<String, dynamic>> getUserBrandProfitFilters({
    int? groupId,
    int? sectorId,
    int? categoryId,
    int? productId,
    String? productPrefix,
    int? productTypeId,
    int? brandId,
  }) {
    final qp = <String, String>{
      if (groupId != null) 'group_id': '$groupId',
      if (sectorId != null) 'sector_id': '$sectorId',
      if (categoryId != null) 'category_id': '$categoryId',
      if (productId != null) 'product_id': '$productId',
      if (productPrefix != null) 'product_prefix': productPrefix,
      if (productTypeId != null) 'product_type_id': '$productTypeId',
      if (brandId != null) 'brand_id': '$brandId',
    };
    final url = Uri.parse('${AppEnv.onlineBase}user-brand-profit/filters/')
        .replace(queryParameters: qp.isEmpty ? null : qp);
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> getUserBrandProfitList({
    int? groupId,
    int? userId,
    List<int>? userIds,
    int? sectorId,
    int? categoryId,
    int? productId,
    String? productPrefix,
    int? productTypeId,
    int? brandId,
    bool? deactivated,
    String? search,
    int page = 1,
    int pageSize = 20,
  }) {
    final qp = <String, String>{
      if (groupId != null) 'group_id': '$groupId',
      if (userId != null) 'user_id': '$userId',
      if (userIds != null && userIds.isNotEmpty) 'user_ids': userIds.join(','),
      if (sectorId != null) 'sector_id': '$sectorId',
      if (categoryId != null) 'category_id': '$categoryId',
      if (productId != null) 'product_id': '$productId',
      if (productPrefix != null) 'product_prefix': productPrefix,
      if (productTypeId != null) 'product_type_id': '$productTypeId',
      if (brandId != null) 'brand_id': '$brandId',
      if (deactivated != null) 'deactivated': deactivated ? 'true' : 'false',
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      'page': '$page',
      'page_size': '$pageSize',
    };
    final url = Uri.parse('${AppEnv.onlineBase}user-brand-profit/')
        .replace(queryParameters: qp);
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> bulkUpsertUserBrandProfit({
    int? groupId,
    int? userId,
    List<int>? userIds,
    int? sectorId,
    int? categoryId,
    int? productId,
    String? productPrefix,
    int? productTypeId,
    int? brandId,
    String? profitPercentage,
    String? sellingProfitPercentage,
    bool overrideExisting = false,
    bool useStandardPercentage = false,
  }) {
    final url = Uri.parse('${AppEnv.onlineBase}user-brand-profit/bulk-upsert/');
    return _sendJsonMap(
      url,
      method: 'POST',
      auth: true,
      body: <String, dynamic>{
        if (groupId != null) 'group_id': groupId,
        if (userId != null) 'user_id': userId,
        if (userIds != null && userIds.isNotEmpty) 'user_ids': userIds,
        if (sectorId != null) 'sector_id': sectorId,
        if (categoryId != null) 'category_id': categoryId,
        if (productId != null) 'product_id': productId,
        if (productPrefix != null) 'product_prefix': productPrefix,
        if (productTypeId != null) 'product_type_id': productTypeId,
        if (brandId != null) 'brand_id': brandId,
        if (!useStandardPercentage && profitPercentage != null)
          'profit_percentage': profitPercentage.trim(),
        if (!useStandardPercentage && sellingProfitPercentage != null)
          'selling_profit_percentage': sellingProfitPercentage.trim(),
        if (useStandardPercentage) 'use_standard_percentage': true,
        'override_existing': overrideExisting,
      },
    );
  }

  Future<Map<String, dynamic>> getUserBrandProfitDetail(int id) {
    final url = Uri.parse('${AppEnv.onlineBase}user-brand-profit/$id/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> updateUserBrandProfit(
    int id,
    Map<String, dynamic> body,
  ) {
    final url = Uri.parse('${AppEnv.onlineBase}user-brand-profit/$id/');
    return _sendJsonMap(url, method: 'PATCH', auth: true, body: body);
  }

  Future<void> deleteUserBrandProfit(int id) async {
    final url = Uri.parse('${AppEnv.onlineBase}user-brand-profit/$id/');
    await _sendJsonMap(url, method: 'DELETE', auth: true);
  }

  // ───────────────── ONLINE / PRICING GROUPS ─────────────────

  Future<Map<String, dynamic>> getPricingGroups({String? search}) {
    final s = search?.trim() ?? '';
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/')
        .replace(queryParameters: s.isEmpty ? null : {'search': s});
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> getPricingGroup(int id) {
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/$id/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  /// Create (id == null) or update a group. `body` keys: name,
  /// profit_percentage, selling_profit_percentage (null = keep), note,
  /// category_ids, product_ids, brand_ids, dry_run.
  Future<Map<String, dynamic>> savePricingGroup(int? id, Map<String, dynamic> body) {
    final url = Uri.parse(id == null
        ? '${AppEnv.onlineBase}pricing-groups/'
        : '${AppEnv.onlineBase}pricing-groups/$id/');
    return _sendJsonMap(url, method: id == null ? 'POST' : 'PATCH', auth: true, body: body);
  }

  Future<Map<String, dynamic>> deletePricingGroup(int id) {
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/$id/');
    return _sendJsonMap(url, method: 'DELETE', auth: true);
  }

  Future<Map<String, dynamic>> reapplyPricingGroup(int id) {
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/$id/reapply/');
    return _sendJsonMap(url, method: 'POST', auth: true);
  }

  Future<Map<String, dynamic>> getPricingGroupLogs(int id) {
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/$id/logs/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> undoPricingGroupLog(int logId) {
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/logs/$logId/undo/');
    return _sendJsonMap(url, method: 'POST', auth: true);
  }

  Future<Map<String, dynamic>> getPricingGroupOptions({
    required String kind,
    String? search,
    int? withinGroup,
    int limit = 50,
    int offset = 0,
    bool all = false,
    int? categoryId,
    List<int>? productIds,
    String status = 'active', // server default
  }) {
    final qp = <String, String>{
      'kind': kind,
      if (status != 'active') 'status': status,
      if (all) 'all': '1' else 'limit': '$limit',
      if (offset > 0) 'offset': '$offset',
      if (categoryId != null) 'category_id': '$categoryId',
      if (productIds != null && productIds.isNotEmpty) 'product_ids': productIds.join(','),
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      if (withinGroup != null) 'within_group': '$withinGroup',
    };
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/options/')
        .replace(queryParameters: qp);
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> getPricingGroupDealers({String? search, int? groupId}) {
    final qp = <String, String>{
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      if (groupId != null) 'group_id': '$groupId',
    };
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/users/')
        .replace(queryParameters: qp.isEmpty ? null : qp);
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> getPricingGroupDealer(int userId) {
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/users/$userId/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  /// One dealer x every group, item by item (read-only).
  Future<Map<String, dynamic>> getPricingGroupDealerOverview(
    int userId, {
    String type = 'all',
    String? search,
    bool unpricedOnly = false,
    int limit = 50,
    int offset = 0,
    int? categoryId,
    List<int>? productIds,
  }) {
    final qp = <String, String>{
      'type': type,
      'limit': '$limit',
      if (offset > 0) 'offset': '$offset',
      if (unpricedOnly) 'filter': 'unpriced',
      if (categoryId != null) 'category_id': '$categoryId',
      if (productIds != null && productIds.isNotEmpty) 'product_ids': productIds.join(','),
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
    };
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/users/$userId/overview/')
        .replace(queryParameters: qp);
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  /// `body` keys: active, items ([{kind, id, state}]) or the older
  /// excluded_category_ids / excluded_product_ids / excluded_brand_ids,
  /// on_overlap, dry_run.
  Future<Map<String, dynamic>> savePricingGroupLink(
    int userId,
    int groupId,
    Map<String, dynamic> body,
  ) {
    final url = Uri.parse('${AppEnv.onlineBase}pricing-groups/users/$userId/groups/$groupId/');
    return _sendJsonMap(url, method: 'PATCH', auth: true, body: body);
  }

  // ───────────────── NOTIFICATIONS ─────────────────

  Future<Map<String, dynamic>> getNotifications({
    int limit = 20,
    int offset = 0,
    bool unreadOnly = false,
    DateTime? since,
  }) {
    final safeLimit = limit < 1 ? 20 : (limit > 200 ? 200 : limit);
    final safeOffset = offset < 0 ? 0 : offset;
    final qp = <String, String>{
      'limit': '$safeLimit',
      'offset': '$safeOffset',
      if (unreadOnly) 'unread_only': 'true',
      if (since != null) 'since': since.toUtc().toIso8601String(),
    };
    final url =
        Uri.parse('${AppEnv.base}notifications/').replace(queryParameters: qp);
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> getNotificationUnreadCount() {
    final url = Uri.parse('${AppEnv.base}notifications/unread-count/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> pollNotifications() {
    final url = Uri.parse('${AppEnv.base}notifications/poll/');
    return _sendJsonMap(url, method: 'GET', auth: true);
  }

  Future<Map<String, dynamic>> markNotificationsRead(List<int> ids) {
    final url = Uri.parse('${AppEnv.base}notifications/mark-read/');
    return _sendJsonMap(
      url,
      method: 'POST',
      auth: true,
      body: <String, dynamic>{'ids': ids},
    );
  }

  Future<Map<String, dynamic>> markAllNotificationsRead() {
    final url = Uri.parse('${AppEnv.base}notifications/mark-all-read/');
    return _sendJsonMap(url, method: 'POST', auth: true);
  }

  Future<Map<String, dynamic>> markSingleNotificationRead(int id) {
    final url = Uri.parse('${AppEnv.base}notifications/mark-read/$id/');
    return _sendJsonMap(url, method: 'POST', auth: true);
  }

  Future<Map<String, dynamic>> deleteNotification(int id) {
    final url = Uri.parse('${AppEnv.base}notifications/delete/$id/');
    return _sendJsonMap(url, method: 'POST', auth: true);
  }

  Future<Map<String, dynamic>> runNotificationAction(
    String rawUrl, {
    String method = 'POST',
  }) {
    final url = _resolveAgainstApiBase(rawUrl);
    final normalizedMethod =
        method.trim().isEmpty ? 'POST' : method.trim().toUpperCase();
    return _sendJsonMap(url, method: normalizedMethod, auth: true);
  }

  Uri _resolveAgainstApiBase(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      throw Exception('Notification action URL is empty.');
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.hasScheme) {
      return parsed;
    }
    final baseUri = Uri.parse(AppEnv.base);
    return baseUri.resolve(trimmed);
  }
}

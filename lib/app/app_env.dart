import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show kIsWeb, debugPrint, defaultTargetPlatform, TargetPlatform;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

enum AppEnvMode { dev, prod }

class WorkspaceConfig {
  final String slug;
  final String displayName;

  /// Workspace API root, without the trailing /api path.
  /// Example: https://api.evolution-portal.com
  final String apiBaseUrl;

  const WorkspaceConfig({
    required this.slug,
    required this.displayName,
    required this.apiBaseUrl,
  });

  String get apiRoot => _trimRightSlash(apiBaseUrl);
  String get apiPathBase => '${_trimRightSlash(apiBaseUrl)}/api/';

  static String _trimRightSlash(String value) =>
      value.trim().replaceFirst(RegExp(r'/+$'), '');
}

class AppEnv {
  AppEnv._();

  /// Switch to [AppEnvMode.dev] for local development, [AppEnvMode.prod] for release builds.
  /// **************************************************************************************

  static const AppEnvMode envMode = AppEnvMode.prod;

  /// **************************************************************************************
  /// ****************************e**********************************************************

  static const String _workspacePrefsKey = 'selected_workspace_slug';
  static const String _workspaceCachePrefsKey = 'workspace_list_cache';

  /// Build-time workspace lock, for standalone branded builds:
  ///
  ///   flutter build apk --flavor dmp \
  ///     --dart-define=WORKSPACE_SLUG=dmp \
  ///     --dart-define=WORKSPACE_NAME=DMP \
  ///     --dart-define=API_BASE_URL=https://dmpapi.evolution-portal.com
  ///
  /// A locked build talks only to its own workspace: no switcher, and no call
  /// to any other host. Workspace API domains are fixed, so there is nothing to
  /// resolve at runtime and nothing to depend on being reachable.
  static const String _buildWorkspaceSlug =
      String.fromEnvironment('WORKSPACE_SLUG');
  static const String _buildWorkspaceName =
      String.fromEnvironment('WORKSPACE_NAME');
  static const String _buildApiBaseUrl = String.fromEnvironment('API_BASE_URL');

  /// True when this build was pinned to a single workspace at compile time.
  static bool get isBuildLocked =>
      _buildWorkspaceSlug.isNotEmpty && _buildApiBaseUrl.isNotEmpty;

  /// Public web root used by Flutter Web workspace auto-selection.
  ///
  /// Rules:
  /// - evolution-portal.com / www.evolution-portal.com => Main
  /// - <workspace-slug>.evolution-portal.com => matching workspace
  /// - API host aliases below are also accepted for safety.
  static const String webRootHost = 'evolution-portal.com';

  /// Custom web domains that serve one workspace's web app from outside
  /// [webRootHost]. Each pins the session to its workspace and talks to the API
  /// host on its own domain rather than the registry's evolution-portal.com one.
  static const Map<String, WorkspaceConfig> _customWebHosts = {
    '81212800.net': _onlineCellphonesCustomHost,
    'www.81212800.net': _onlineCellphonesCustomHost,
  };
  static const WorkspaceConfig _onlineCellphonesCustomHost = WorkspaceConfig(
    slug: 'onlinecellphones',
    displayName: 'On-line-Cellphones',
    apiBaseUrl: 'https://api.81212800.net',
  );

  // Android emulator can't reach the host via 'localhost' — use 10.0.2.2.
  // Physical Android device: change this to your machine's LAN IP instead.
  static String get _devHost {
    if (kIsWeb) return 'localhost';
    if (defaultTargetPlatform == TargetPlatform.android) return '10.0.2.2';
    return 'localhost';
  }

  /// Compile-time fallback. Also the seed the app starts from before any
  /// cached or fetched list is available, so a cold start with no network
  /// still reaches Main.
  static WorkspaceConfig get _bakedWorkspace {
    if (isBuildLocked) {
      return WorkspaceConfig(
        slug: _buildWorkspaceSlug,
        displayName: _buildWorkspaceName.isNotEmpty
            ? _buildWorkspaceName
            : _buildWorkspaceSlug,
        apiBaseUrl: _buildApiBaseUrl,
      );
    }
    return WorkspaceConfig(
      slug: 'main',
      displayName: 'Main',
      apiBaseUrl: envMode == AppEnvMode.prod
          ? 'https://api.evolution-portal.com'
          : 'http://$_devHost:8010',
    );
  }

  static List<WorkspaceConfig> _workspaces = <WorkspaceConfig>[_bakedWorkspace];

  static List<WorkspaceConfig> get workspaces =>
      List<WorkspaceConfig>.unmodifiable(_workspaces);

  static WorkspaceConfig get defaultWorkspace => _workspaces.first;

  static WorkspaceConfig _selectedWorkspace = defaultWorkspace;
  static bool _webHostWorkspaceLocked = false;

  /// Slug named by the current web host, when it names one. Kept even while it
  /// is still unresolvable (the workspace list has not arrived yet) so the pin
  /// can be applied the moment the list lands.
  static String? _pendingHostSlug;

  /// Workspace resolved by asking the host's own API who it is. Held separately
  /// because a later registry refresh replaces [_workspaces] wholesale, and a
  /// registry that has not been told about this workspace would otherwise drop
  /// the one entry the current session depends on.
  static WorkspaceConfig? _hostResolvedWorkspace;

  static WorkspaceConfig get selectedWorkspace => _selectedWorkspace;
  static bool get isWebHostWorkspaceLocked => _webHostWorkspaceLocked;

  /// True when the user must not be offered a workspace choice: either the web
  /// host pins it, or this is a standalone branded build.
  static bool get isWorkspaceLocked => _webHostWorkspaceLocked || isBuildLocked;

  /// Slug of the product's own workspace (the non-tenant one).
  static String get mainSlug => _bakedWorkspace.slug;

  /// Product brand shown in the header when no tenant name applies.
  /// Overridable per build: --dart-define=BRAND_NAME=...
  static const String _brandName =
      String.fromEnvironment('BRAND_NAME', defaultValue: 'Evolution');

  /// Name rendered by the header wordmark.
  ///
  /// A standalone build always shows its own workspace name. The
  /// multi-workspace build keeps the product brand while Main is selected and
  /// shows the workspace name otherwise, so a switch is visible in the header.
  static String get brandName {
    if (_selectedWorkspace.slug.toLowerCase() == 'main') return _brandName;
    if (isBuildLocked) {
      return _buildWorkspaceName.isNotEmpty
          ? _buildWorkspaceName
          : _buildWorkspaceSlug;
    }
    if (_selectedWorkspace.slug.toLowerCase() ==
        _bakedWorkspace.slug.toLowerCase()) {
      return _brandName;
    }
    return _selectedWorkspace.displayName;
  }

  /// Name used wherever the app names itself in prose: the window/tab title,
  /// the drawer copyright line, the About owner row.
  ///
  /// Main keeps "Evolution Portal"; a tenant workspace carries its own name,
  /// so a DMP session reads "DMP Portal" throughout. A workspace already named
  /// "... Portal" is left alone rather than doubled.
  static String get portalName {
    final name = brandName.trim();
    if (name.isEmpty) return '$_brandName Portal';
    if (name.toLowerCase().endsWith('portal')) return name;
    return '$name Portal';
  }

  /// True when a switcher is worth showing at all.
  static bool get canSwitchWorkspace =>
      !isWorkspaceLocked && _workspaces.length > 1;

  /// Runtime API base with the existing app contract: must end with /api/.
  static String get base => _selectedWorkspace.apiPathBase;
  static String get authBase => '${base}auth/';
  static String get balanceBase => '${base}balance/';
  static String get homeBase => '${base}home/';
  static String get onlineBase => '${base}online/';

  static String get batchBase => '${base}batch/';

  static String get adminBase => '${_selectedWorkspace.apiRoot}/admin/';
  static String get adminAutologinUrl =>
      '${_selectedWorkspace.apiRoot}/admin-autologin/';

  static Future<void> initWorkspace() async {
    // Standalone branded build: exactly one workspace, no switching, and no
    // call to any other host.
    if (isBuildLocked) {
      _workspaces = <WorkspaceConfig>[_bakedWorkspace];
      _selectedWorkspace = _workspaces.first;
      _webHostWorkspaceLocked = false;
      return;
    }

    // Reset to the baked seed first so init is idempotent: a second call with
    // an unreadable cache must fall back cleanly rather than inherit whatever
    // the previous call left behind.
    _workspaces = <WorkspaceConfig>[_bakedWorkspace];

    // Restore the last known list, so a cold start with no network still offers
    // whatever was available last time instead of collapsing to Main.
    await _loadCachedWorkspaces();

    // A custom domain names its workspace and API host outright: nothing to
    // resolve, so a first visit does not wait on the network.
    final customHostWorkspace = _customWebHostWorkspace();
    if (customHostWorkspace != null) {
      _pendingHostSlug = null;
      _selectedWorkspace = customHostWorkspace;
      _webHostWorkspaceLocked = true;
      return;
    }

    // A <slug>.evolution-portal.com host names its workspace even when that
    // slug is not in the list yet, which is the normal case on a browser that
    // has never loaded the app: no cache, so the list is still just the seed.
    _pendingHostSlug = _webHostWorkspaceSlug();

    var hostWorkspace = _workspaceFromCurrentWebHost();
    if (hostWorkspace == null && _pendingHostSlug != null) {
      // The host asks for a workspace the cached list cannot resolve. Resolving
      // it is worth the wait: silently falling back to Main would point login
      // at the wrong API.
      //
      // Ask the workspace's own API host first. It is the authority on its own
      // identity and its domain follows from the slug, so this succeeds on a
      // first visit even before the main registry knows the workspace exists.
      hostWorkspace = await _resolveWorkspaceFromOwnApiHost(_pendingHostSlug!);

      // Otherwise fall back to the main registry, which covers a workspace
      // whose API host does not follow the naming convention.
      if (hostWorkspace == null) {
        await refreshWorkspaces();
        hostWorkspace = _workspaceFromCurrentWebHost();
      }
    }

    if (hostWorkspace != null) {
      _selectedWorkspace = hostWorkspace;
      _webHostWorkspaceLocked = true;
      return;
    }

    _pendingHostSlug = null;
    _hostResolvedWorkspace = null;
    _webHostWorkspaceLocked = false;
    final prefs = await SharedPreferences.getInstance();
    final savedSlug = prefs.getString(_workspacePrefsKey);
    _selectedWorkspace = workspaceBySlug(savedSlug) ?? defaultWorkspace;
  }

  /// Refresh the workspace list from the server.
  ///
  /// Deliberately best-effort: it never throws and never blocks login. A
  /// failure just leaves the cached (or baked) list in place. Returns whether
  /// the list was actually updated.
  static Future<bool> refreshWorkspaces({
    Duration timeout = const Duration(seconds: 6),
  }) async {
    // A locked build has nothing to discover, and dev mode points at localhost
    // ports the server knows nothing about.
    if (isBuildLocked || envMode != AppEnvMode.prod) return false;

    final uri = Uri.parse('${_bakedWorkspace.apiRoot}/api/workspaces/');
    try {
      final response = await http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(timeout);
      if (response.statusCode != 200) return false;

      final parsed = _parseWorkspaces(response.body);
      if (parsed.isEmpty) return false;

      _workspaces = parsed;
      _mergeHostResolvedWorkspace();
      _reconcileSelection();

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_workspaceCachePrefsKey, response.body);
      return true;
    } catch (error) {
      debugPrint('AppEnv.refreshWorkspaces failed: $error');
      return false;
    }
  }

  static Future<void> _loadCachedWorkspaces() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_workspaceCachePrefsKey);
      if (cached == null || cached.isEmpty) return;
      final parsed = _parseWorkspaces(cached);
      if (parsed.isNotEmpty) {
        _workspaces = parsed;
        _mergeHostResolvedWorkspace();
      }
    } catch (error) {
      debugPrint('AppEnv._loadCachedWorkspaces failed: $error');
    }
  }

  static List<WorkspaceConfig> _parseWorkspaces(String body) {
    final result = <WorkspaceConfig>[];
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return result;
      final entries = decoded['workspaces'];
      if (entries is! List) return result;

      for (final entry in entries) {
        if (entry is! Map) continue;
        final slug = (entry['slug'] ?? '').toString().trim();
        final url = (entry['api_base_url'] ?? '').toString().trim();
        if (slug.isEmpty || url.isEmpty) continue;
        final name = (entry['name'] ?? '').toString().trim();
        result.add(WorkspaceConfig(
          slug: slug,
          displayName: name.isNotEmpty ? name : slug,
          apiBaseUrl: url,
        ));
      }
    } catch (error) {
      debugPrint('AppEnv._parseWorkspaces failed: $error');
    }
    return result;
  }

  /// Ask `<slug>api.<webRootHost>` to identify itself.
  ///
  /// The workspace API hosts are named after their slug (see the standalone
  /// build example above), and every one of them serves the workspace list
  /// endpoint, so a subdomain visit can be resolved without the main registry
  /// having been updated. Best-effort: returns null on any failure, and only
  /// accepts an entry that actually claims the requested slug.
  static Future<WorkspaceConfig?> _resolveWorkspaceFromOwnApiHost(
    String slug, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (envMode != AppEnvMode.prod) return null;

    final uri = Uri.parse('https://${slug}api.$webRootHost/api/workspaces/');
    try {
      final response = await http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(timeout);
      if (response.statusCode != 200) return null;

      final normalized = slug.toLowerCase();
      for (final workspace in _parseWorkspaces(response.body)) {
        if (workspace.slug.toLowerCase() != normalized) continue;
        _hostResolvedWorkspace = workspace;
        _mergeHostResolvedWorkspace();
        return workspace;
      }
    } catch (error) {
      debugPrint('AppEnv._resolveWorkspaceFromOwnApiHost failed: $error');
    }
    return null;
  }

  /// Add the host-resolved workspace to [_workspaces] when the current list
  /// does not already carry its slug.
  static void _mergeHostResolvedWorkspace() {
    final resolved = _hostResolvedWorkspace;
    if (resolved == null) return;

    final normalized = resolved.slug.toLowerCase();
    for (final workspace in _workspaces) {
      if (workspace.slug.toLowerCase() == normalized) return;
    }
    _workspaces = <WorkspaceConfig>[..._workspaces, resolved];
  }

  /// Keep the current selection pointing at a workspace that still exists,
  /// picking up any change to its base URL. Falls back to the first entry when
  /// the selected workspace is gone from the list.
  static void _reconcileSelection() {
    // A custom domain keeps its own API host; the registry entry for the same
    // slug carries the evolution-portal.com one.
    final customHostWorkspace = _customWebHostWorkspace();
    if (customHostWorkspace != null) {
      _selectedWorkspace = customHostWorkspace;
      _webHostWorkspaceLocked = true;
      return;
    }

    // A host-pinned session follows its host, not whatever happened to be
    // selected while the slug was still unresolvable.
    final pendingSlug = _pendingHostSlug;
    if (pendingSlug != null) {
      final hostWorkspace = workspaceBySlug(pendingSlug);
      if (hostWorkspace != null) {
        _selectedWorkspace = hostWorkspace;
        _webHostWorkspaceLocked = true;
        return;
      }
    }

    final current = _selectedWorkspace.slug.toLowerCase();
    for (final workspace in _workspaces) {
      if (workspace.slug.toLowerCase() == current) {
        _selectedWorkspace = workspace;
        return;
      }
    }
    _selectedWorkspace = _workspaces.first;
  }

  static Future<void> selectWorkspace(String slug) async {
    // A locked build or a host-pinned web session must never change workspace.
    if (isBuildLocked) return;

    if (_webHostWorkspaceLocked) return;

    final next = workspaceBySlug(slug) ?? defaultWorkspace;
    _selectedWorkspace = next;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_workspacePrefsKey, next.slug);
  }

  static WorkspaceConfig? workspaceBySlug(String? slug) {
    if (slug == null || slug.trim().isEmpty) return null;
    final normalized = slug.trim().toLowerCase();
    for (final workspace in workspaces) {
      if (workspace.slug.toLowerCase() == normalized) return workspace;
    }
    return null;
  }

  /// Workspace pinned by a custom web domain, or null on any other host.
  ///
  /// Slug and API host are fixed by [_customWebHosts]; the display name follows
  /// the registry when it knows the workspace, so a rename there still shows.
  static WorkspaceConfig? _customWebHostWorkspace() {
    if (!kIsWeb) return null;
    final pinned = _customWebHosts[Uri.base.host.trim().toLowerCase()];
    if (pinned == null) return null;
    final known = workspaceBySlug(pinned.slug);
    return WorkspaceConfig(
      slug: pinned.slug,
      displayName: known?.displayName ?? pinned.displayName,
      apiBaseUrl: pinned.apiBaseUrl,
    );
  }

  static WorkspaceConfig? _workspaceFromCurrentWebHost() {
    if (!kIsWeb) return null;

    final host = Uri.base.host.trim().toLowerCase();
    if (_isLocalOrEmptyWebHost(host)) return null;

    // Root production web host must always use Main and must not allow manual
    // workspace switching on web.
    if (host == webRootHost || host == 'www.$webRootHost') {
      return defaultWorkspace;
    }

    // Keep the previous API-host safety behavior. This is useful if the web app
    // is ever opened through an API alias during testing/deployment.
    for (final workspace in workspaces) {
      final apiHost = Uri.tryParse(workspace.apiBaseUrl)?.host.toLowerCase();
      if (apiHost != null && apiHost.isNotEmpty && host == apiHost) {
        return workspace;
      }
    }

    // Production subdomain routing:
    // <slug>.evolution-portal.com => workspace with that slug, when one is
    // registered in [workspaces] above.
    final subdomain = _webHostWorkspaceSlug();
    if (subdomain != null) {
      final workspace = workspaceBySlug(subdomain);
      if (workspace != null) return workspace;
    }

    // Unknown web hosts keep the existing manual selector behavior. This keeps
    // localhost, staging, preview, and IP-based deployments flexible.
    return null;
  }

  /// Workspace slug named by the current web host, or null when the host names
  /// none (root host, www, localhost, an API alias, or a non-production host).
  ///
  /// Purely syntactic: it does not require the slug to be a known workspace,
  /// which is what lets a first visit to an unseen subdomain still be pinned.
  static String? _webHostWorkspaceSlug() {
    if (!kIsWeb) return null;

    final host = Uri.base.host.trim().toLowerCase();
    if (_isLocalOrEmptyWebHost(host)) return null;
    if (host == webRootHost || host == 'www.$webRootHost') return null;

    final suffix = '.$webRootHost';
    if (!host.endsWith(suffix)) return null;

    final subdomain = host.substring(0, host.length - suffix.length);
    if (subdomain.isEmpty || subdomain == 'www') return null;
    // A multi-label subdomain is not a slug.
    if (subdomain.contains('.')) return null;
    return subdomain;
  }

  static bool _isLocalOrEmptyWebHost(String host) {
    if (host.isEmpty || host == 'localhost' || host == '127.0.0.1') {
      return true;
    }
    if (host == '[::1]' || host == '::1') return true;
    return false;
  }

  /// Optional shared store URL fallback.
  ///
  /// Keep empty to let Android auto-build the Google Play URL from the package
  /// name. For iOS you should fill [iosStoreUrl] with the App Store link.
  static const String storeUrl = '';

  /// Optional platform-specific store URLs.
  static const String androidStoreUrl = '';
  static const String iosStoreUrl = '';

  /// How often the app should re-check the version endpoint while running.
  static const Duration forceUpdateCheckInterval = Duration(minutes: 2);
}

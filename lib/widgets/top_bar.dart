import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:cached_network_image/cached_network_image.dart';

import '../routing/route_names.dart';
import '../app/app_theme.dart';
import '../state/session_provider.dart';
import '../app/app_cache_manager.dart';
import 'brand_logo.dart';
import 'notification_bell.dart';

class TopBar extends ConsumerWidget {
  const TopBar({super.key});

  Widget _adminButton(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.go(R.adminPanel),
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.primary.withValues(alpha: 0.30), width: 2),
            color: cs.surface,
          ),
          child: Center(
            child: Icon(Icons.admin_panel_settings_outlined, color: cs.onSurface),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);

    ImageProvider? foreground;
    final url = session.avatarUrl;
    if (url != null && url.isNotEmpty) {
      foreground = CachedNetworkImageProvider(
        url,
        cacheManager: AppCacheManager.images,
      );
    }

    return AppBar(
      leading: Builder(
        builder: (context) => IconButton(
          icon: const Icon(Icons.menu),
          onPressed: () => Scaffold.maybeOf(context)?.openDrawer(),
          tooltip: 'Menu',
        ),
      ),
      // Brand sits right next to the menu button, left-aligned on every
      // platform, and shrinks to fit instead of overflowing on narrow phones.
      centerTitle: false,
      titleSpacing: 0,
      title: Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          onTap: () => context.go(R.home),
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: BrandLogo(),
          ),
        ),
      ),
      actions: [
        if (session.appDesign == AppDesign.v2)
          IconButton(
            tooltip: Theme.of(context).brightness == Brightness.dark
                ? 'Light mode'
                : 'Dark mode',
            icon: Icon(Theme.of(context).brightness == Brightness.dark
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined),
            onPressed: () async {
              final dark = Theme.of(context).brightness == Brightness.dark;
              try {
                await ref.read(sessionProvider).setAppearance(
                    themeMode: dark ? ThemeMode.light : ThemeMode.dark);
              } catch (_) {
                // setAppearance already restored the previous look.
              }
            },
          ),
        if (session.isAdmin) _adminButton(context),
        const NotificationBell(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8.0),
          child: InkWell(
            onTap: () => context.go(R.accountProfile),
            child: CircleAvatar(
              radius: 16,
              backgroundImage: const AssetImage('assets/logo.png'),
              foregroundImage: foreground,
              onForegroundImageError: foreground != null ? (_, __) {} : null,
            ),
          ),
        ),
        // Logout lives in the side menu (under About).
        const SizedBox(width: 8),
      ],
    );
  }
}

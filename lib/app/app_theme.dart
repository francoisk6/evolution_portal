import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

bool _isMobilePlatform() {
  if (kIsWeb) return false;

  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
    case TargetPlatform.iOS:
      return true;
    case TargetPlatform.macOS:
    case TargetPlatform.windows:
    case TargetPlatform.linux:
    case TargetPlatform.fuchsia:
      return false;
  }
}

ThemeData buildV2LightTheme() {
  const bg = Colors.white;
  const surface = Colors.white;

  final isMobile = _isMobilePlatform();
  final scrollbarThickness = isMobile ? 1.0 : 6.0;

  final scheme = const ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF1E88E5),
    onPrimary: Colors.white,
    secondary: Color(0xFF43A047),
    onSecondary: Colors.white,
    surface: surface,
    onSurface: Color(0xFF3C3E40),
    error: Colors.red,
    onError: Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    appBarTheme: const AppBarTheme(
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: Color(0xFF333333),
      ),
    ),
    cardTheme: CardThemeData(
      color: surface.withValues(alpha: 0.9),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: const DividerThemeData(
      color: Color(0xFFE4E6E8),
      thickness: 1,
    ),
    bottomNavigationBarTheme: const BottomNavigationBarThemeData(
      elevation: 12,
      showUnselectedLabels: true,
      type: BottomNavigationBarType.fixed,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbVisibility: const WidgetStatePropertyAll(true),
      trackVisibility: const WidgetStatePropertyAll(true),
      interactive: true,
      radius: Radius.circular(isMobile ? 3 : 10),
      thickness: WidgetStatePropertyAll<double>(scrollbarThickness),
      minThumbLength: isMobile ? 18 : 44,
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (isMobile) {
          if (states.contains(WidgetState.dragged)) {
            return const Color(0xFFB8B8B8).withValues(alpha: 0.32);
          }
          if (states.contains(WidgetState.hovered)) {
            return const Color(0xFFBDBDBD).withValues(alpha: 0.22);
          }
          return const Color(0xFFC6C6C6).withValues(alpha: 0.12);
        }

        if (states.contains(WidgetState.dragged)) {
          return const Color(0xFFB0B0B0).withValues(alpha: 0.95);
        }
        if (states.contains(WidgetState.hovered)) {
          return const Color(0xFFB8B8B8).withValues(alpha: 0.88);
        }
        return const Color(0xFFC2C2C2).withValues(alpha: 0.80);
      }),
      trackColor: WidgetStatePropertyAll(
        isMobile
            ? const Color(0xFFEAEAEA).withValues(alpha: 0.03)
            : const Color(0xFFE6E6E6).withValues(alpha: 0.70),
      ),
      trackBorderColor: WidgetStatePropertyAll(
        isMobile
            ? const Color(0xFFE0E0E0).withValues(alpha: 0.03)
            : const Color(0xFFDADADA).withValues(alpha: 0.65),
      ),
      crossAxisMargin: isMobile ? 0 : 2,
      mainAxisMargin: isMobile ? 0 : 2,
    ),
  );
}

// ─────────────── Designs: V1 Classic / V2 Clean × light / dark ───────────────
//
// buildV2LightTheme() above is the historical name of today's look; it is the
// V1 Classic light theme and is kept byte-for-byte so V1 users see no change.
// Everything else is built from soft tokens by _buildTheme().

/// GUI designs a user can pick in Profile (Profile.app_design on the server).
enum AppDesign { v1, v2 }

AppDesign appDesignFromString(String? v) =>
    v == 'v1' ? AppDesign.v1 : AppDesign.v2;

String appDesignToString(AppDesign d) => d == AppDesign.v1 ? 'v1' : 'v2';

/// Profile.app_theme on the server: 'light' | 'dark' | 'system'.
ThemeMode themeModeFromString(String? v) {
  switch (v) {
    case 'light':
      return ThemeMode.light;
    case 'dark':
      return ThemeMode.dark;
    default:
      return ThemeMode.system;
  }
}

String themeModeToString(ThemeMode m) {
  switch (m) {
    case ThemeMode.light:
      return 'light';
    case ThemeMode.dark:
      return 'dark';
    case ThemeMode.system:
      return 'system';
  }
}

/// Colours the Material scheme has no slot for. Pages read them with
/// `AppColors.of(context)` instead of hard-coding Color(0x...), so they follow
/// the active design and light/dark mode.
@immutable
class AppColors extends ThemeExtension<AppColors> {
  /// Lightly tinted panel: balance card, selected chip, highlighted row.
  final Color softSurface;
  final Color border;

  /// Secondary text: captions, hints, timestamps.
  final Color muted;
  final Color success;
  final Color successBg;
  final Color pending;
  final Color pendingBg;
  final Color failed;
  final Color failedBg;

  /// Active design, so widgets can switch layout without Riverpod.
  final AppDesign design;
  bool get isV2 => design == AppDesign.v2;

  /// V2 "Compact" spacing (Profile, this device): tighter cards and lists.
  final bool compact;

  /// [comfortable] spacing, reduced when Compact is on.
  double gap(double comfortable) => compact ? comfortable * 0.66 : comfortable;

  const AppColors({
    required this.softSurface,
    required this.border,
    required this.muted,
    required this.success,
    required this.successBg,
    required this.pending,
    required this.pendingBg,
    required this.failed,
    required this.failedBg,
    required this.design,
    this.compact = false,
  });

  static AppColors of(BuildContext context) =>
      Theme.of(context).extension<AppColors>() ?? _v1LightColors;

  @override
  AppColors copyWith({
    Color? softSurface,
    Color? border,
    Color? muted,
    Color? success,
    Color? successBg,
    Color? pending,
    Color? pendingBg,
    Color? failed,
    Color? failedBg,
    AppDesign? design,
    bool? compact,
  }) {
    return AppColors(
      softSurface: softSurface ?? this.softSurface,
      border: border ?? this.border,
      muted: muted ?? this.muted,
      success: success ?? this.success,
      successBg: successBg ?? this.successBg,
      pending: pending ?? this.pending,
      pendingBg: pendingBg ?? this.pendingBg,
      failed: failed ?? this.failed,
      failedBg: failedBg ?? this.failedBg,
      design: design ?? this.design,
      compact: compact ?? this.compact,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      softSurface: l(softSurface, other.softSurface),
      border: l(border, other.border),
      muted: l(muted, other.muted),
      success: l(success, other.success),
      successBg: l(successBg, other.successBg),
      pending: l(pending, other.pending),
      pendingBg: l(pendingBg, other.pendingBg),
      failed: l(failed, other.failed),
      failedBg: l(failedBg, other.failedBg),
      design: t < 0.5 ? design : other.design,
      compact: t < 0.5 ? compact : other.compact,
    );
  }
}

// Status colours are shared by both designs; only the surfaces differ.
const _lightStatus = (
  success: Color(0xFF0F7A43),
  successBg: Color(0xFFE3F6EC),
  pending: Color(0xFFB45309),
  pendingBg: Color(0xFFFFF4E0),
  failed: Color(0xFFC81E1E),
  failedBg: Color(0xFFFDE8E8),
);
const _darkStatus = (
  success: Color(0xFF4ADE80),
  successBg: Color(0xFF0F2E1F),
  pending: Color(0xFFFBBF5C),
  pendingBg: Color(0xFF3A2A10),
  failed: Color(0xFFF87171),
  failedBg: Color(0xFF3A1414),
);

final _v1LightColors = AppColors(
  softSurface: const Color(0xFFEEF4FB),
  border: const Color(0xFFE4E6E8),
  muted: const Color(0xFF80868B),
  success: _lightStatus.success,
  successBg: _lightStatus.successBg,
  pending: _lightStatus.pending,
  pendingBg: _lightStatus.pendingBg,
  failed: _lightStatus.failed,
  failedBg: _lightStatus.failedBg,
  design: AppDesign.v1,
);

/// One design × brightness worth of base colours.
class _Tokens {
  final AppDesign design;
  final Brightness brightness;
  final Color bg;
  final Color surface;
  final Color ink;
  final Color muted;
  final Color border;
  final Color primary;
  final Color onPrimary;
  final Color accent;
  final Color soft;
  final double radius;
  final String? fontFamily;

  const _Tokens({
    required this.design,
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.border,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.soft,
    required this.radius,
    this.fontFamily,
  });

  AppColors get colors {
    final dark = brightness == Brightness.dark;
    final s = dark ? _darkStatus : _lightStatus;
    // Dark mode: status backgrounds are a soft tint of the status colour over
    // the card surface (the old fixed deep green / red read heavy, e.g. on
    // required form fields). Light mode keeps its pastels.
    Color bg(Color status, Color fixed) =>
        dark ? Color.alphaBlend(status.withValues(alpha: .14), surface) : fixed;
    return AppColors(
      softSurface: soft,
      border: border,
      muted: muted,
      success: s.success,
      successBg: bg(s.success, s.successBg),
      pending: s.pending,
      pendingBg: bg(s.pending, s.pendingBg),
      failed: s.failed,
      failedBg: bg(s.failed, s.failedBg),
      design: design,
    );
  }
}

const _v1Dark = _Tokens(
  design: AppDesign.v1,
  brightness: Brightness.dark,
  bg: Color(0xFF16181C),
  surface: Color(0xFF1E2126),
  ink: Color(0xFFE3E6EA),
  muted: Color(0xFF9AA0A8),
  border: Color(0xFF2C3036),
  primary: Color(0xFF8AB8EC),
  onPrimary: Color(0xFF0F1A2A),
  accent: Color(0xFF7FD1A4),
  soft: Color(0xFF232C38),
  radius: 16,
);

const _v2Light = _Tokens(
  design: AppDesign.v2,
  brightness: Brightness.light,
  bg: Color(0xFFF6F8FB),
  surface: Colors.white,
  ink: Color(0xFF2A3140),
  muted: Color(0xFF7B8494),
  border: Color(0xFFE9EDF3),
  primary: Color(0xFF5B8DEF),
  onPrimary: Colors.white,
  accent: Color(0xFF43B98A),
  soft: Color(0xFFEDF2FD),
  radius: 20,
  fontFamily: 'PlusJakartaSans',
);

const _v2Dark = _Tokens(
  design: AppDesign.v2,
  brightness: Brightness.dark,
  bg: Color(0xFF13171E),
  surface: Color(0xFF1B212B),
  ink: Color(0xFFE6EAF1),
  muted: Color(0xFF939CAB),
  border: Color(0xFF2A313D),
  primary: Color(0xFF93B5F7),
  onPrimary: Color(0xFF0E1830),
  accent: Color(0xFF7FD1A4),
  soft: Color(0xFF222C3D),
  radius: 20,
  fontFamily: 'PlusJakartaSans',
);

/// Theme for [design] in [brightness]. Used for both MaterialApp.theme and
/// MaterialApp.darkTheme; ThemeMode (Light / Dark / System) picks between them.
///
/// [compact] (V2 only) tightens spacing; V1 Classic ignores it.
ThemeData buildAppTheme(AppDesign design, Brightness brightness,
    {bool compact = false}) {
  final light = brightness == Brightness.light;
  switch (design) {
    case AppDesign.v1:
      return light
          ? buildV2LightTheme().copyWith(extensions: [_v1LightColors])
          : _buildTheme(_v1Dark);
    case AppDesign.v2:
      return _buildTheme(light ? _v2Light : _v2Dark, compact: compact);
  }
}

ThemeData _buildTheme(_Tokens t, {bool compact = false}) {
  final isMobile = _isMobilePlatform();
  final dark = t.brightness == Brightness.dark;
  final inputRadius = BorderRadius.circular(t.radius * 0.6);
  final tint = Color.alphaBlend(t.primary.withValues(alpha: 0.18), t.surface);

  final scheme = ColorScheme.fromSeed(
    seedColor: t.primary,
    brightness: t.brightness,
  ).copyWith(
    primary: t.primary,
    onPrimary: t.onPrimary,
    secondary: t.accent,
    onSecondary: dark ? const Color(0xFF0E1A14) : Colors.white,
    surface: t.surface,
    onSurface: t.ink,
    onSurfaceVariant: t.muted,
    surfaceContainerLowest: t.bg,
    surfaceContainerLow: t.bg,
    surfaceContainer: t.surface,
    surfaceContainerHigh: t.soft,
    surfaceContainerHighest: t.soft,
    outline: t.border,
    outlineVariant: t.border,
    error: dark ? const Color(0xFFF87171) : const Color(0xFFD64545),
    onError: dark ? const Color(0xFF2A0D0D) : Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    fontFamily: t.fontFamily,
    brightness: t.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: t.bg,
    canvasColor: t.surface,
    appBarTheme: AppBarTheme(
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: t.surface,
      foregroundColor: t.ink,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: t.ink,
      ),
    ),
    cardTheme: CardThemeData(
      color: t.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(t.radius),
        side: BorderSide(color: t.border),
      ),
    ),
    dividerTheme: DividerThemeData(color: t.border, thickness: 1),
    dialogTheme: DialogThemeData(
      backgroundColor: t.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(t.radius),
      ),
    ),
    drawerTheme: DrawerThemeData(backgroundColor: t.surface),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.surface,
      border: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: BorderSide(color: t.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: BorderSide(color: t.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: inputRadius,
        borderSide: BorderSide(color: t.primary, width: 1.5),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: t.soft,
      selectedColor: tint,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: TextStyle(color: t.ink, fontWeight: FontWeight.w600),
    ),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      elevation: 0,
      backgroundColor: t.surface,
      selectedItemColor: t.primary,
      unselectedItemColor: t.muted,
      showUnselectedLabels: true,
      type: BottomNavigationBarType.fixed,
    ),
    navigationBarTheme: NavigationBarThemeData(
      elevation: 0,
      backgroundColor: t.surface,
      indicatorColor: tint,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: t.surface,
      indicatorColor: tint,
      selectedIconTheme: IconThemeData(color: t.primary),
      unselectedIconTheme: IconThemeData(color: t.muted),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbVisibility: const WidgetStatePropertyAll(true),
      trackVisibility: const WidgetStatePropertyAll(true),
      interactive: true,
      radius: Radius.circular(isMobile ? 3 : 10),
      thickness: WidgetStatePropertyAll<double>(isMobile ? 1.0 : 6.0),
      minThumbLength: isMobile ? 18 : 44,
      thumbColor: WidgetStateProperty.resolveWith((states) {
        final a = states.contains(WidgetState.dragged)
            ? (isMobile ? 0.32 : 0.55)
            : states.contains(WidgetState.hovered)
                ? (isMobile ? 0.22 : 0.42)
                : (isMobile ? 0.12 : 0.30);
        return t.ink.withValues(alpha: a);
      }),
      trackColor: WidgetStatePropertyAll(
        t.border.withValues(alpha: isMobile ? 0.03 : 0.70),
      ),
      trackBorderColor: WidgetStatePropertyAll(
        t.border.withValues(alpha: isMobile ? 0.03 : 0.65),
      ),
      crossAxisMargin: isMobile ? 0 : 2,
      mainAxisMargin: isMobile ? 0 : 2,
    ),
    visualDensity: compact ? VisualDensity.compact : null,
    extensions: [t.colors.copyWith(compact: compact)],
  );
}

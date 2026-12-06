import '../app/app_env.dart';

/// The API returns media as "/media/..."; make it absolute against the
/// workspace host (…/api/ → /) and force https.
String mediaUrl(String avatar) {
  final a = avatar.trim();
  if (a.isEmpty) return '';
  if (a.startsWith('http')) {
    return a.startsWith('https') ? a : a.replaceFirst('http:', 'https:');
  }
  final root = AppEnv.base.replaceFirst(RegExp(r'/api/?$'), '/');
  return '$root${a.replaceFirst(RegExp(r'^/'), '')}';
}

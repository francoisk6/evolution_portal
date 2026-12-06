// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;

bool get systemNotifySupported => html.Notification.supported;

String get systemNotifyPermission {
  if (!html.Notification.supported) return 'unsupported';
  return html.Notification.permission ?? 'default';
}

Future<String> requestSystemNotifyPermission() async {
  if (!html.Notification.supported) return 'unsupported';
  try {
    return await html.Notification.requestPermission();
  } catch (_) {
    return systemNotifyPermission;
  }
}

bool get appInBackground => html.document.hidden ?? false;

void showSystemNotification(String title, String body, {String? tag}) {
  if (systemNotifyPermission != 'granted') return;
  try {
    final n = html.Notification(title, body: body, tag: tag, icon: 'icons/Icon-192.png');
    n.onClick.listen((_) => n.close());
  } catch (_) {
    // Some browsers only allow notifications from a service worker.
  }
}
